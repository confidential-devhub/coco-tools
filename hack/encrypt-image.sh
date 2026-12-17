#!/bin/bash
#
# Encrypt a container image for Confidential Containers.
#
# Starts coco_keyprovider on localhost, waits for it and lets skopeo wrap the
# image layer keys through it. Derived from the guest-components script at
# attestation-agent/hack/encrypt-image.sh.
#
# The source image must use gzip-compressed layers: image-rs can only decrypt
# the tar+encrypted and tar+gzip+encrypted media types.

set -euo pipefail

usage="usage: $0 -k <base64 32-byte key> -i <key id> -s <source> -d <destination>"

while getopts ":k:i:s:d:h" opt; do
	case "$opt" in
	k) key=$OPTARG ;;
	i) key_id=$OPTARG ;;
	s) src=$OPTARG ;;
	d) dst=$OPTARG ;;
	h) echo "$usage"; exit 0 ;;
	*) echo "$usage" >&2; exit 1 ;;
	esac
done

if [[ -z "${key:-}" || -z "${key_id:-}" || -z "${src:-}" || -z "${dst:-}" ]]; then
	echo "$usage" >&2
	exit 1
fi

workdir=$(mktemp -d)
kp_pid=

cleanup() {
	if [[ -n "$kp_pid" ]]; then
		kill "$kp_pid" 2>/dev/null || true
	fi
	rm -rf "$workdir"
}
trap cleanup EXIT

key_path="$workdir/key"
(umask 077 && echo "$key" | base64 -d > "$key_path")
if [[ $(wc -c < "$key_path") -ne 32 ]]; then
	echo "key must be base64 of exactly 32 bytes" >&2
	exit 1
fi

export OCICRYPT_KEYPROVIDER_CONFIG="${OCICRYPT_KEYPROVIDER_CONFIG:-/etc/ocicrypt.conf}"

coco_keyprovider --socket 127.0.0.1:50000 > "$workdir/keyprovider.log" 2>&1 &
kp_pid=$!
sleep 1
if ! kill -0 "$kp_pid" 2>/dev/null; then
	cat "$workdir/keyprovider.log" >&2
	echo "failed to start coco_keyprovider" >&2
	exit 1
fi

params="provider:attestation-agent:keypath=${key_path}::keyid=${key_id}::algorithm=A256GCM"
skopeo copy --insecure-policy --encryption-key "$params" "$src" "$dst"
