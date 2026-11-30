#!/usr/bin/env bash
# Callers the deployed receiver must turn away (spec 009, AC-4): no token, a garbage token, a
# token for another audience, and a valid token from another account. Each must be rejected,
# logged as rejected, and start nothing. Needs the probes: scripts/tf.sh apply with
# -var receiver_probes=true; apply without it afterwards to remove them.
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
fail() { echo "FAIL: $*" >&2; exit 1; }

number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
url="https://sdd-receiver-$number.$REGION.run.app"
executions() { gcloud run jobs executions list --job=sdd-run --region="$REGION" --project="$PROJECT" --format=json | jq -c '[.[].metadata.name] | sort'; }

before="$(executions)"
since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

code="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$url/sweep")"
[ "$code" = 401 ] || fail "no token got HTTP $code"
echo "no token: HTTP 401"
code="$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Authorization: Bearer not.a-token.at-all" "$url/sweep")"
[ "$code" = 401 ] || fail "garbage token got HTTP $code"
echo "garbage token: HTTP 401"

# The Scheduler probes: their attempt's HTTP code from Scheduler's own log.
probe() {
  local job="$1" want="$2" t code=""
  t="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  gcloud scheduler jobs run "$job" --location="$REGION" --project="$PROJECT"
  for _ in $(seq 1 24); do
    sleep 5
    code="$(gcloud logging read "resource.type=\"cloud_scheduler_job\" AND resource.labels.job_id=\"$job\" AND jsonPayload.@type=\"type.googleapis.com/google.cloud.scheduler.logging.AttemptFinished\" AND timestamp>=\"$t\"" \
      --project="$PROJECT" --limit=1 --format=json | jq -r '.[0].jsonPayload.debugInfo // empty' | grep -oE '[0-9]{3}$' || true)"
    [ -n "$code" ] && break
  done
  [ "$code" = "$want" ] || fail "$job got HTTP ${code:-nothing}, expected $want"
  echo "$job: HTTP $code"
}
probe sdd-probe-wrong-audience 401
probe sdd-probe-wrong-account 403

# One rejected line per call, and no execution started.
for _ in $(seq 1 12); do
  lines="$(gcloud logging read "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"sdd-receiver\" AND jsonPayload.decision=\"rejected\" AND NOT jsonPayload.event:* AND NOT jsonPayload.delivery:* AND timestamp>=\"$since\"" \
    --project="$PROJECT" --order=asc --format=json | jq -c '[.[] | {status: .jsonPayload.status, reason: .jsonPayload.reason, caller: .jsonPayload.caller}]')"
  [ "$(echo "$lines" | jq length)" -ge 4 ] && break
  sleep 5
done
echo "$lines" | jq -c '.[]'
[ "$(echo "$lines" | jq length)" = 4 ] || fail "expected 4 rejected lines, got $(echo "$lines" | jq length)"
[ "$(echo "$lines" | jq -c '[.[].status] | sort')" = "[401,401,401,403]" ] || fail "rejected statuses are not 401, 401, 401, 403"
[ "$(executions)" = "$before" ] || fail "an execution was started"
echo "4 rejections logged, no execution started: ok"
