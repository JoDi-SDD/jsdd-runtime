#!/usr/bin/env bash
# Check that README.md documents configuring a runtime (spec 013, AC-6): the file, the template,
# SDD_CONFIG, yq, scripts/tf.sh, every key of the template, and every optional setting of
# spec 014 (CFG_TARGET_KEYS in scripts/lib/config.sh).
set -euo pipefail
cd "$(dirname "$0")/.."
command -v yq >/dev/null || { echo "yq not found: install mikefarah's yq 4 (brew install yq)" >&2; exit 1; }
grep -q '^## Configure a runtime$' README.md || { echo "README.md has no 'Configure a runtime' section" >&2; exit 1; }
for want in "config/runtime.yaml" "config/runtime.example.yaml" "SDD_CONFIG" "brew install yq" "scripts/tf.sh" "missing setting" "invalid setting"; do
  grep -qF -- "$want" README.md || { echo "README.md does not mention '$want'" >&2; exit 1; }
done
for key in $(yq '[.. | select(tag != "!!map") | path | join(".")] | .[]' config/runtime.example.yaml); do
  grep -qF -- "\`$key\`" README.md || { echo "README.md does not explain the key '$key'" >&2; exit 1; }
done
. scripts/lib/config.sh
for key in $CFG_TARGET_KEYS; do
  grep -qF -- "\`$key\`" README.md || { echo "README.md does not explain the optional key '$key'" >&2; exit 1; }
done
# Spec 014: the target's sections are optional, the image carries no fixed toolchain, the probe
# is the build probe, and the decisions say so.
for want in "sections are optional" "run-probes.sh sigterm|sidecar|build" "scripts/check-infra-render.sh"; do
  grep -qF -- "$want" README.md || { echo "README.md does not mention '$want'" >&2; exit 1; }
done
if grep -qE 'Java 25 for the CRM test bed|sigterm\|sidecar\|mvnw' README.md; then
  echo "README.md still describes the image's fixed Java toolchain or the mvnw probe" >&2; exit 1
fi
grep -q '^| DEC-49 |' docs/decisions.md || { echo "docs/decisions.md has no DEC-49 row" >&2; exit 1; }
grep '^| DEC-40 |' docs/decisions.md | grep -qF 'One run image per configuration' ||
  { echo "DEC-40 does not say 'One run image per configuration'" >&2; exit 1; }
echo "README.md documents the configuration: ok"
