#!/usr/bin/env bash
# Point the target repository's push webhook at the receiver (spec 012, DEC-37, DEC-46), with the secret from
# Secret Manager, then ping it. Creates the hook if none delivers to the receiver; otherwise resends
# its config with the secret (GitHub drops a secret that isn't resent). Run it again after rotating
# the secret. Uses the owner's gh login (the `repo` scope covers repository hooks). The secret goes
# to gh on stdin, never in argv or output.
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region repo.name   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
CRM="$CFG_REPO_NAME"
VERSION="${VERSION:-1}" # the version pinned in infra/receiver.tf

number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
url="https://sdd-receiver-$number.$REGION.run.app/webhook"

WEBHOOK_KEY="$(gcloud secrets versions access "$VERSION" --secret=github-webhook-secret --project="$PROJECT")"
export WEBHOOK_KEY
config='{url: $url, content_type: "json", insecure_ssl: "0", secret: env.WEBHOOK_KEY}'

id="$(gh api "repos/$CRM/hooks" --jq "[.[] | select(.config.url == \"$url\") | .id][0] // empty")"
if [ -z "$id" ]; then
  id="$(jq -n --arg url "$url" "{name: \"web\", active: true, events: [\"push\"], config: $config}" |
    gh api -X POST "repos/$CRM/hooks" --input - --jq .id)"
  echo "created hook $id → $url"
else
  jq -n --arg url "$url" "$config" | gh api -X PATCH "repos/$CRM/hooks/$id/config" --input - >/dev/null
  echo "updated hook $id → $url (secret resent)"
fi

gh api -X POST "repos/$CRM/hooks/$id/pings" >/dev/null
sleep 5
gh api "repos/$CRM/hooks/$id" --jq '"last response: \(.last_response.code) \(.last_response.message)"'
