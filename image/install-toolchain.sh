#!/usr/bin/env bash
# Installs the target's toolchain into the run image (spec 014, DEC-49). Run as root by the
# Dockerfile with the directory that holds two files, written by scripts/render-image-context.sh
# from config/runtime.yaml:
#   sources    one apt source per line: name, gpg_url, uri, suite, components (tab-separated)
#   packages   one apt package per line
# With both empty it does nothing: the image carries no target toolchain.
set -euo pipefail
dir="${1:?usage: install-toolchain.sh <dir>}"
[ -s "$dir/packages" ] || [ -s "$dir/sources" ] || exit 0

while IFS=$'\t' read -r name gpg_url uri suite components; do
  [ -n "$name" ] || continue
  curl -fsSL "$gpg_url" | gpg --dearmor -o "/usr/share/keyrings/$name.gpg"
  echo "deb [signed-by=/usr/share/keyrings/$name.gpg] $uri $suite $components" >"/etc/apt/sources.list.d/$name.list"
done <"$dir/sources"

apt-get update
xargs -r apt-get install -y --no-install-recommends <"$dir/packages"
rm -rf /var/lib/apt/lists/*
