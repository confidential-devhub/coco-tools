#!/usr/bin/env python3
"""Verify an encrypted OCI image layout the way image-rs decodes it.

For every layer this:
  - unwraps the layer key from the attestation-agent annotation (AES-GCM with
    the KEK, the wrapped_data/iv/wrap_type fields) like AA/CDH does,
  - verifies the layer HMAC-SHA256,
  - decrypts with AES-256-CTR,
  - applies the image-rs media type rule: +gzip+encrypted must decrypt to a
    gzip stream, +encrypted to a tar stream,
  - compares sha256(uncompressed layer) with the config diff_id.

Requires the `cryptography` package (pip install cryptography).

usage: verify-encrypted-image.py <oci-layout> <key-file>
"""
import base64
import gzip
import hashlib
import hmac
import json
import sys

try:
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
except ImportError:
    sys.exit("cryptography is required: pip install cryptography")

ANN_KEY = "org.opencontainers.image.enc.keys.provider.attestation-agent"
ANN_PUB = "org.opencontainers.image.enc.pubopts"


def b64(value):
    return base64.b64decode(value)


def blobs(layout):
    return f"{layout}/blobs/sha256"


def verify(layout, keyfile):
    kek = open(keyfile, "rb").read()
    index = json.load(open(f"{layout}/index.json"))
    manifest_digest = index["manifests"][0]["digest"].split(":", 1)[1]
    manifest = json.load(open(f"{blobs(layout)}/{manifest_digest}"))
    config_digest = manifest["config"]["digest"].split(":", 1)[1]
    config = json.load(open(f"{blobs(layout)}/{config_digest}"))
    diff_ids = config["rootfs"]["diff_ids"]

    for i, layer in enumerate(manifest["layers"]):
        media_type = layer["mediaType"]
        print(f"layer {i}: {media_type}")
        if "+zstd+encrypted" in media_type:
            print("  RESULT: FAIL (image-rs does not support zstd encrypted layers)")
            return False
        if "+encrypted" not in media_type:
            print("  RESULT: FAIL (layer is not encrypted)")
            return False

        annotations = layer["annotations"]
        packet = json.loads(b64(annotations[ANN_KEY]))
        pub = json.loads(b64(annotations[ANN_PUB]))

        private = json.loads(
            AESGCM(kek).decrypt(b64(packet["iv"]), b64(packet["wrapped_data"]), None)
        )
        symkey = b64(private["symkey"])
        nonce = b64(private["cipheroptions"]["nonce"])

        blob = open(f"{blobs(layout)}/{layer['digest'].split(':', 1)[1]}", "rb").read()
        mac = hmac.new(symkey, blob, hashlib.sha256).digest()
        if not hmac.compare_digest(mac, b64(pub["hmac"])):
            print("  RESULT: FAIL (layer HMAC mismatch)")
            return False

        decryptor = Cipher(algorithms.AES(symkey), modes.CTR(nonce)).decryptor()
        plain = decryptor.update(blob) + decryptor.finalize()

        if "+gzip+encrypted" in media_type:
            if plain[:2] != b"\x1f\x8b":
                print("  RESULT: FAIL (media type says gzip, plaintext is not gzip)")
                return False
            tar = gzip.decompress(plain)
        else:
            tar = plain

        if "sha256:" + hashlib.sha256(tar).hexdigest() != diff_ids[i]:
            print("  RESULT: FAIL (uncompressed digest does not match diff_id)")
            return False
        print("  ok")

    return True


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: verify-encrypted-image.py <oci-layout> <key-file>")
    ok = verify(sys.argv[1], sys.argv[2])
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
