#!/usr/bin/env bash
# Fire the schedule by hand and check the run it starts (spec 008, AC-7): the execution
# succeeds within 60 s, its logs show the four sections (spec 010), the doctor passing and nothing
# to do, and the test bed's branches are unchanged. Assumes the kit's queue on the test bed is empty.
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region repo.name   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
REPO_URL="$(cfg_repo_url)"
LIMIT="${LIMIT:-60}"

fail() { echo "FAIL: $*" >&2; exit 1; }
latest() {
  gcloud run jobs executions list --job=sdd-run --region="$REGION" --project="$PROJECT" --format=json |
    jq -r 'sort_by(.metadata.creationTimestamp) | last | .metadata.name // ""'
}

before_refs="$(git ls-remote --heads "$REPO_URL" | sort)"
before_exec="$(latest)"

gcloud scheduler jobs run sdd-run-hourly --location="$REGION" --project="$PROJECT"

exec_name=""
for _ in $(seq 1 60); do
  sleep 2
  e="$(latest)"
  if [ -n "$e" ] && [ "$e" != "$before_exec" ]; then exec_name="$e"; break; fi
done
[ -n "$exec_name" ] || fail "no new execution within 2 minutes of firing the schedule"
echo "execution: $exec_name"

for _ in $(seq 1 120); do
  done_at="$(gcloud run jobs executions describe "$exec_name" --region="$REGION" --project="$PROJECT" \
    --format='value(status.completionTime)')"
  [ -n "$done_at" ] && break
  sleep 5
done
desc="$(gcloud run jobs executions describe "$exec_name" --region="$REGION" --project="$PROJECT" --format=json)"
echo "$desc" | jq -r '"start \(.status.startTime)  end \(.status.completionTime)  succeeded \(.status.succeededCount // 0)  failed \(.status.failedCount // 0)"'
echo "$desc" | jq -e '(.status.succeededCount // 0) == 1' >/dev/null || fail "the execution did not succeed"

secs="$(echo "$desc" | jq -r '((.status.completionTime | sub("\\.[0-9]+";"") | fromdateiso8601) - (.status.startTime | sub("\\.[0-9]+";"") | fromdateiso8601))')"
echo "duration: ${secs} s (limit ${LIMIT} s)"
[ "$secs" -le "$LIMIT" ] || fail "took ${secs} s, over ${LIMIT} s"

sleep 10   # logs reach Cloud Logging a little after the execution ends
entries="$(gcloud logging read "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"sdd-run\" AND labels.\"run.googleapis.com/execution_name\"=\"$exec_name\"" \
  --project="$PROJECT" --limit=1000 --order=asc --format=json)"
# Cloud Run stores a stdout line that is valid JSON as jsonPayload, and any other line as textPayload.
logs="$(echo "$entries" | jq -r '.[] | .textPayload // (.jsonPayload | tojson)')"
# The run prints four sections (spec 010); the runner's JSON is one line in `runner result`. Its
# unattended doctor (including the push and delete of a refs/sdd-claims/doctor-* probe ref) runs
# before the queue: a failing doctor ends the run with exit 2, so exit 3 with `nothing_to_do` shows
# the doctor passed.
for name in "runner result" "session stream" "event log" "claims"; do
  echo "$logs" | grep -qx "==== sdd-runtime: $name ====" || { echo "$logs" | tail -40; fail "logs lack the '$name' section"; }
done
result="$(echo "$entries" | jq -c '[.[] | .jsonPayload | select(.schema? // "" | startswith("jsdd.auto-run/"))] | first // empty')"
[ -n "$result" ] || { echo "$logs" | tail -40; fail "logs lack the runner's JSON line"; }
echo "$result" | jq -e '.exit == 3 and ([.errors[]?.code] | index("nothing_to_do"))' >/dev/null ||
  { echo "$result"; fail "the runner did not report nothing to do"; }
echo "logs: doctor passed (the runner reached the queue) and reported nothing to do (exit 3, mapped to 0)"

after_refs="$(git ls-remote --heads "$REPO_URL" | sort)"
[ "$before_refs" = "$after_refs" ] || fail "the test bed's branches changed"
echo "test bed: branches unchanged"
