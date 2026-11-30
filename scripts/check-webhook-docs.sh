#!/usr/bin/env bash
# The webhook path is written down (spec 012, T12): the DEC-46 row, DEC-44's pointer to it, and the
# operating guide's webhook section with the rotation steps.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "FAIL: $*" >&2; exit 1; }
grep -q '^| DEC-46 | Webhook path |' docs/decisions.md || fail "no DEC-46 row"
grep '^| DEC-44 ' docs/decisions.md | grep -q 'DEC-46' || fail "DEC-44 does not point to DEC-46"
grep -q "^### The webhook secret and the repository's webhook$" docs/operating.md || fail "no webhook section in docs/operating.md"
grep -q 'gcloud secrets versions add github-webhook-secret' docs/operating.md || fail "no rotation step in docs/operating.md"
grep -q 'scripts/github-webhook.sh' docs/operating.md || fail "the operating guide does not name scripts/github-webhook.sh"
echo "DEC-46, DEC-44's pointer, and the operating guide's webhook section with rotation: ok"
