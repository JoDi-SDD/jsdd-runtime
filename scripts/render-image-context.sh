#!/usr/bin/env bash
# Write the run image's build context into <dir>: a copy of image/ with the target's toolchain
# from config/runtime.yaml rendered into toolchain/ (spec 014, DEC-49). scripts/build-image.sh
# and scripts/cloud-build.sh build from it. An incomplete toolchain section stops it by name
# (exit 78) before anything is written.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
. "$root/scripts/lib/config.sh"
dest="${1:?usage: render-image-context.sh <dir>}"
cfg_target toolchain
mkdir -p "$dest"
cp -R "$root/image/." "$dest/"
cfg_toolchain_render "$dest/toolchain"
