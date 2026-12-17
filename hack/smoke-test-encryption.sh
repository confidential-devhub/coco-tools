#!/bin/bash
#
# Smoke test for the image encryption tooling in coco-tools.
#
# Encrypts a small public image with `encrypt-image` and verifies that every
# layer decrypts the way image-rs expects (media type, key unwrap, HMAC,
# decompression and uncompressed digest).
#
# Requirements: podman (or docker), network access to pull the source image and
# python:3-slim.
#
# Usage: hack/smoke-test-encryption.sh <coco-tools-image> [source-image]

set -euo pipefail

runtime=${CONTAINER_RUNTIME:-podman}
image=${1:-}
src=${2:-quay.io/podman/hello:latest}

if [[ -z "$image" ]]; then
	echo "usage: $0 <coco-tools-image> [source-image]" >&2
	exit 1
fi
[[ "$src" == docker://* ]] || src="docker://$src"

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT

head -c 32 /dev/urandom > "$workdir/key"

"$runtime" run --rm -v "$workdir:/work:z" "$image" \
	encrypt-image \
	-k "$(base64 < "$workdir/key" | tr -d '\n')" \
	-i kbs:///default/test-key/1 \
	-s "$src" \
	-d oci:/work/encrypted:latest

"$runtime" run --rm \
	-v "$workdir:/work:z" \
	-v "$script_dir:/hack:ro" \
	python:3-slim \
	sh -c 'pip install --quiet --disable-pip-version-check cryptography &&
		python /hack/verify-encrypted-image.py /work/encrypted /work/key'
