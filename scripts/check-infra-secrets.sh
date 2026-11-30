#!/usr/bin/env bash
# No secret in the Terraform state (spec 007, AC-6): GitHub, Anthropic, and Google credential shapes.
set -euo pipefail
. "$(dirname "$0")/lib/config.sh"
cfg_tf_need   # for scripts/tf.sh below: stop before any call (spec 013 A1/G2, spec 014)
cd "$(dirname "$0")/.."

if [ -z "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ] && ! gcloud auth application-default print-access-token >/dev/null 2>&1; then
  GOOGLE_OAUTH_ACCESS_TOKEN="$(gcloud auth print-access-token)"
  export GOOGLE_OAUTH_ACCESS_TOKEN
fi

state="$(scripts/tf.sh state pull)"   # with the settings from config/runtime.yaml (spec 013)
[ -n "$state" ] || { echo "empty state" >&2; exit 1; }
if printf '%s' "$state" | grep -Eq 'sk-ant-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}|ya29\.[A-Za-z0-9_-]{20,}|1//0[A-Za-z0-9_-]{20,}|AIza[A-Za-z0-9_-]{35}|"private_key"'; then
  echo "the Terraform state holds a credential-shaped value" >&2
  exit 1
fi
echo "terraform state: no credential-shaped value"
