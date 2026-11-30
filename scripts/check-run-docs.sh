#!/usr/bin/env bash
# Spec 010 T5: the operating guide and DEC-29 both describe the run's four log sections and the masking.
set -euo pipefail
cd "$(dirname "$0")/.."
dec29=$(grep '^| DEC-29 |' docs/decisions.md)
for name in "runner result" "session stream" "event log" "claims"; do
  grep -q "sdd-runtime: $name" docs/operating.md || { echo "docs/operating.md does not name the '$name' section" >&2; exit 1; }
  printf '%s' "$dec29" | grep -q "\`$name\`" || { echo "DEC-29 does not name the '$name' section" >&2; exit 1; }
done
grep -q 'masked as `\*\*\*`' docs/operating.md || { echo "docs/operating.md does not mention the masking" >&2; exit 1; }
printf '%s' "$dec29" | grep -q 'masked' || { echo "DEC-29 does not mention the masking" >&2; exit 1; }
echo "docs/operating.md and DEC-29 describe the four sections and the masking"
