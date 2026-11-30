#!/usr/bin/env bash
# Build the run image with local Docker, with the target's toolchain from config/runtime.yaml
# (spec 014). Cloud Run runs linux/amd64, so that is the default.
#   PLATFORM=linux/arm64 scripts/build-image.sh   # a native build for a quick local run on Apple Silicon
#   IMAGE=my-tag scripts/build-image.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
ctx="$(mktemp -d)"
trap 'rm -rf "$ctx"' EXIT
"$root/scripts/render-image-context.sh" "$ctx"   # stops here on an incomplete toolchain
docker build --platform "${PLATFORM:-linux/amd64}" -t "${IMAGE:-sdd-runtime:dev}" "$ctx"
