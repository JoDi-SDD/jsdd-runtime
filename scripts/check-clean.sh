#!/usr/bin/env bash
# Build and test from a clean copy of the repository (spec 006, AC-11): only the files git
# tracks or would track (tracked + untracked, minus .gitignore), in a fresh temp directory,
# with its own venv. Catches anything the build or tests need that is only on this machine.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

git -C "$root" ls-files -z --cached --others --exclude-standard \
  | (cd "$root" && tar --null -T - -cf -) | tar -xf - -C "$dir"   # one tar reads the whole list
cd "$dir"
python3 -m venv .venv
.venv/bin/pip install -q -r requirements-dev.txt
# config/runtime.yaml is local and not committed (DEC-48): build with a fixture's configuration.
SDD_CONFIG="$dir/tests/fixtures/bare-runtime.yaml" scripts/build-image.sh >/dev/null
.venv/bin/pytest -q
