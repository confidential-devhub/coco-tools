# Introduction

Container image with confidential containers (CoCo) related tools.

## Build

Source trees come from git submodules, so fetch them first:

```sh
git submodule update --init --recursive
export image=quay.io/<user>/coco-tools
podman build -t $image -f Containerfile .
```

## Tools

### Veritas

Computes RVPS reference values for Trustee. Requires a registry pull secret.

```sh
podman run --rm -v /path/to/pull-secret.json:/tmp/auth.json:z \
  $image veritas --platform baremetal --tee tdx \
  --ocp-version 4.20.15 --authfile /tmp/auth.json
```

See [veritas](https://github.com/confidential-devhub/veritas) for full usage.

### Image encryption

Creates CoCo-compatible encrypted images with the bundled `coco_keyprovider`
and `skopeo`; the upstream `coco-keyprovider` image is not required.

```sh
head -c 32 /dev/urandom > image-key

podman run --rm \
  -v "$PWD/image-key:/key:ro" \
  -v "$PWD/auth.json:/auth.json:ro" \
  -e REGISTRY_AUTH_FILE=/auth.json \
  $image encrypt-image \
  -k "$(base64 < image-key | tr -d '\n')" \
  -i kbs:///default/<repo>/<type>/<tag> \
  -s docker://quay.io/confidential-devhub/signed/fraud-detection:latest \
  -d docker://quay.io/<user>/fraud-detection-encrypted:latest
```

Register the key in the KBS, using the key id without the `kbs:///` prefix:

```sh
kbs-client --url https://KBS_URL config --admin-token-file admin-token \
  set-resource --path default/<repo>/<type>/<tag> --resource-file image-key
```

Notes:

- Source layers must be gzip-compressed. zstd layers are encrypted as
  `tar+zstd+encrypted`, which image-rs cannot decrypt.
- Encryption changes the image digest, so signatures and policies covering the
  source image no longer apply. Re-sign the encrypted image with `cosign` and
  update the image policy if required.
- `hack/smoke-test-encryption.sh <image>` encrypts a sample image and verifies
  that every layer decrypts as image-rs expects.

