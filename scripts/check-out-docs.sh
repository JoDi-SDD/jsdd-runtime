#!/usr/bin/env bash
# Spec 011 T3: the operating guide documents what a run leaves and how to free a spec, and DEC-24 names
# the command.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "FAIL: $*" >&2; exit 1; }
doc="$(cat docs/operating.md)"
for want in "scripts/free-spec.sh" "--yes" "| done |" "| parked |" "| failed" "| budget" "bot.name" "id-<ID>"; do
  grep -qF -- "$want" <<<"$doc" || fail "docs/operating.md lacks '$want'"
done
grep -E '^\| DEC-24 \|' docs/decisions.md | grep -qF 'scripts/free-spec.sh' || fail "DEC-24 does not name scripts/free-spec.sh"
# Spec 013: the command takes only the spec's ID; the repository comes from config/runtime.yaml.
! grep -E '^\| DEC-24 \|' docs/decisions.md | grep -qF '<owner/name>' || fail "DEC-24 still shows the <owner/name> argument"
grep -qF "FR-OUT and DEC-11? Yes: spec 011" BACKLOG.md || fail "BACKLOG's FR-OUT question is not answered"
echo "PASS: run output and freeing a spec are documented"
