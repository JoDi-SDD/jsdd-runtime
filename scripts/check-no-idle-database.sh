#!/usr/bin/env bash
# Check that nothing database-related exists in the project while no run is going (spec 014,
# AC-7): the test database is a sidecar inside a job execution and nothing else (DEC-40, P3).
# Reads live GCP; changes nothing.
#   exit 0  the project is idle and holds no database
#   exit 1  something that could hold a database exists outside an execution
#   exit 2  an execution of sdd-run is running: the check is about the idle project, so run it
#           again when the execution ends
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"

fail() { echo "FAIL: $*" >&2; exit 1; }

running="$(gcloud run jobs executions list --job=sdd-run --region="$REGION" --project="$PROJECT" --format=json |
  jq '[.[] | select(.status.completionTime == null)] | length')"
if [ "$running" -ne 0 ]; then
  echo "an execution of sdd-run is running ($running): its database sidecar is expected. Run this check again when it ends." >&2
  exit 2
fi
echo "executions: none running"

# Always-on Cloud Run: only the receiver, which has no database.
services="$(gcloud run services list --project="$PROJECT" --format=json | jq -r '[.[].metadata.name] | sort | join(",")')"
[ "$services" = sdd-receiver ] || fail "Cloud Run services are '$services', not only sdd-receiver"
echo "Cloud Run services: only sdd-receiver"

# The products a database could live in. One whose API is not enabled has nothing to list.
enabled="$(gcloud services list --enabled --project="$PROJECT" --format='value(config.name)')"
count() { jq 'length'; }
for api in sqladmin alloydb compute; do
  if ! printf '%s\n' "$enabled" | grep -qx "$api.googleapis.com"; then
    echo "$api: API not enabled"
    continue
  fi
  case "$api" in
    sqladmin) n="$(gcloud sql instances list --project="$PROJECT" --format=json | count)" ;;
    alloydb)  n="$(gcloud alloydb clusters list --project="$PROJECT" --format=json | count)" ;;
    compute)  n="$(gcloud compute instances list --project="$PROJECT" --format=json | count)" ;;
  esac
  [ "$n" -eq 0 ] || fail "$api: $n instance(s) exist while no run is going"
  echo "$api: API enabled, no instances"
done
echo "no database exists outside a job execution: ok"
