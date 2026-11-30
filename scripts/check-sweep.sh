#!/usr/bin/env bash
# Fire the sweep by hand and check what the receiver did (spec 009).
#   scripts/check-sweep.sh started   AC-2: nothing running → exactly one new execution, started by
#                                    sdd-receiver, ending in success; the log line names it
#   scripts/check-sweep.sh skipped   AC-3: an execution started by hand is going → no new execution,
#                                    the attempt succeeds, the log line names the running one
# Assumes the kit's queue on the test bed is empty, so a started run exits within a minute.
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
RCV_SA="sdd-receiver@$PROJECT.iam.gserviceaccount.com"
mode="${1:?usage: $0 started|skipped}"

fail() { echo "FAIL: $*" >&2; exit 1; }
executions() {
  gcloud run jobs executions list --job=sdd-run --region="$REGION" --project="$PROJECT" --format=json
}
short() { echo "${1##*/}"; }
going() { executions | jq -r '[.[] | select(.status.completionTime == null) | .metadata.name] | join(" ")'; }
execution() { gcloud run jobs executions describe "$(short "$1")" --region="$REGION" --project="$PROJECT" --format=json; }

# The receiver's log line for the sweep fired at $1 (RFC 3339), waiting up to 2 minutes.
receiver_line() {
  local since="$1" line=""
  for _ in $(seq 1 24); do
    sleep 5
    line="$(gcloud logging read "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"sdd-receiver\" AND jsonPayload.decision:* AND NOT jsonPayload.event:* AND NOT jsonPayload.delivery:* AND timestamp>=\"$since\"" \
      --project="$PROJECT" --order=asc --limit=1 --format=json | jq -c '.[0] // empty | {timestamp, decision: .jsonPayload.decision, execution: .jsonPayload.execution}')"
    [ -n "$line" ] && { echo "$line"; return; }
  done
  fail "no receiver log line within 2 minutes of $since"
}

# The Scheduler attempt for the sweep fired at $1: its HTTP code.
attempt_code() {
  local since="$1" code=""
  for _ in $(seq 1 12); do
    code="$(gcloud logging read "resource.type=\"cloud_scheduler_job\" AND resource.labels.job_id=\"sdd-run-hourly\" AND jsonPayload.@type=\"type.googleapis.com/google.cloud.scheduler.logging.AttemptFinished\" AND timestamp>=\"$since\"" \
      --project="$PROJECT" --order=asc --limit=1 --format=json | jq -r '.[0].jsonPayload.debugInfo // empty' | grep -oE '[0-9]{3}$' || true)"
    [ -n "$code" ] && { echo "$code"; return; }
    sleep 5
  done
  fail "no Scheduler attempt logged after $since"
}

wait_done() {
  local name="$1" e
  for _ in $(seq 1 60); do
    e="$(execution "$name")"
    [ "$(echo "$e" | jq -r '.status.completionTime // ""')" != "" ] && { echo "$e"; return; }
    sleep 5
  done
  fail "$(short "$name") did not finish within 5 minutes"
}

# Start from a quiet job, so the decision is the one this check expects.
for _ in $(seq 1 60); do [ -z "$(going)" ] && break; sleep 5; done
[ -z "$(going)" ] || fail "an execution is still going: $(going)"

before="$(executions | jq -c '[.[].metadata.name] | sort')"

case "$mode" in
started)
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  gcloud scheduler jobs run sdd-run-hourly --location="$REGION" --project="$PROJECT"
  line="$(receiver_line "$since")"
  echo "receiver: $line"
  [ "$(echo "$line" | jq -r .decision)" = started ] || fail "decision is not started (AC-2)"
  name="$(echo "$line" | jq -r .execution)"
  new="$(executions | jq -c --argjson b "$before" '[.[].metadata.name] | sort | . - $b')"
  [ "$(echo "$new" | jq length)" = 1 ] && [ "$(echo "$new" | jq -r '.[0]')" = "$(short "$name")" ] ||
    fail "new executions are $new, the log names $(short "$name") (AC-2)"
  e="$(wait_done "$name")"
  echo "$e" | jq -e --arg sa "$RCV_SA" '
    .metadata.annotations["run.googleapis.com/creator"] == $sa and (.status.succeededCount // 0) == 1
  ' >/dev/null || fail "$(short "$name") was not started by sdd-receiver or did not succeed (AC-2)"
  echo "$(short "$name"): started by sdd-receiver, succeeded ($(echo "$e" | jq -r '.status.startTime + " → " + .status.completionTime'))"
  echo "scheduler attempt: HTTP $(attempt_code "$since")"
  ;;
skipped)
  hand="$(gcloud run jobs execute sdd-run --region="$REGION" --project="$PROJECT" --async --format=json | jq -r .metadata.name)"
  [ -n "$hand" ] || fail "could not start an execution by hand"
  echo "started by hand: $hand"
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  gcloud scheduler jobs run sdd-run-hourly --location="$REGION" --project="$PROJECT"
  line="$(receiver_line "$since")"
  echo "receiver: $line"
  [ "$(echo "$line" | jq -r .decision)" = skipped ] || fail "decision is not skipped (AC-3); was the hand-started run already done?"
  [ "$(short "$(echo "$line" | jq -r .execution)")" = "$hand" ] || fail "the log names another execution (AC-3)"
  e="$(wait_done "$hand")"
  at="$(echo "$line" | jq -r .timestamp)"
  done_at="$(echo "$e" | jq -r .status.completionTime)"
  [[ "$done_at" > "$at" ]] || fail "$hand completed at $done_at, before the receiver's line at $at (AC-3)"
  echo "$hand was still going when the receiver skipped ($at < completion $done_at)"
  code="$(attempt_code "$since")"
  [ "$code" = 200 ] || fail "the Scheduler attempt got HTTP $code (AC-3)"
  echo "scheduler attempt: HTTP 200"
  sleep 20
  new="$(executions | jq -c --argjson b "$before" '[.[].metadata.name] | sort | . - $b')"
  [ "$new" = "[\"$hand\"]" ] || fail "new executions are $new; only $hand was expected (AC-3)"
  echo "no execution besides $hand: ok"
  ;;
*) fail "usage: $0 started|skipped" ;;
esac
