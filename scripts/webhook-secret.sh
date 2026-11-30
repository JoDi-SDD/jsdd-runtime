#!/usr/bin/env bash
# Create the GitHub webhook secret in Secret Manager (spec 012, DEC-36, DEC-46): 32 random bytes as
# hex, with no trailing newline, as version 1 of github-webhook-secret. Created outside Terraform so
# the value never reaches its state. Never prints the value.
#
# Refuses to run if the secret exists. To rotate instead (docs/operating.md, "The receiver"):
#   openssl rand -hex 32 | tr -d '\n' | gcloud secrets versions add github-webhook-secret --data-file=-
# then pin the new version in infra/receiver.tf, apply, and run scripts/github-webhook.sh.
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
NAME=github-webhook-secret

if gcloud secrets describe "$NAME" --project="$PROJECT" >/dev/null 2>&1; then
  echo "$NAME already exists; rotate with a new version instead (see the comment at the top)" >&2
  exit 1
fi

openssl rand -hex 32 | tr -d '\n' |
  gcloud secrets create "$NAME" --project="$PROJECT" --replication-policy=automatic --data-file=-
gcloud secrets versions describe 1 --secret="$NAME" --project="$PROJECT" --format='value(name,state)'
