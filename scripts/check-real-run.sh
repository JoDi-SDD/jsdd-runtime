#!/usr/bin/env bash
# Measure one real run of the deployed job (spec 010, AC-7). Waits for the execution to end, then
# prints its wall time, peak memory, the runner's outcome, pull request, cost, and turns, and fails
# unless it succeeded, the outcome is `done`, a pull request is named, and the logs hold the four
# sections. Usage: scripts/check-real-run.sh <execution name, for example sdd-run-abc12> [done|parked]
# The second argument is the expected outcome (default done; spec 011 adds parked, also a success
# with a pull request, a draft one, DEC-28).
#
# Peak memory comes from Cloud Monitoring's run.googleapis.com/container/memory/usage (bytes) for
# the `run` container, over the execution's time window: the metric has no execution label, and
# runs never overlap (DEC-22). It is sampled about once a minute, as a distribution per sample;
# the figure is the highest per-minute 99th percentile, so it is approximate. tmpfs_usage (the
# disk, which lives in RAM) is printed beside it.
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
exec_name="${1:?usage: $0 <execution name> [done|parked]}"
expect="${2:-done}"
case "$expect" in done|parked) ;; *) echo "usage: $0 <execution name> [done|parked]" >&2; exit 2 ;; esac

fail() { echo "FAIL: $*" >&2; exit 1; }

echo "execution: $exec_name"
while :; do
  desc="$(gcloud run jobs executions describe "$exec_name" --region="$REGION" --project="$PROJECT" --format=json)"
  [ -z "$(echo "$desc" | jq -r '.status.completionTime // empty')" ] || break
  sleep 30
done
start="$(echo "$desc" | jq -r '.status.startTime')"
end="$(echo "$desc" | jq -r '.status.completionTime')"
succeeded="$(echo "$desc" | jq -r '.status.succeededCount // 0')"
secs="$(echo "$desc" | jq -r '((.status.completionTime | sub("\\.[0-9]+";"") | fromdateiso8601) - (.status.startTime | sub("\\.[0-9]+";"") | fromdateiso8601))')"
printf 'start %s  end %s  succeeded %s\nwall time: %s s (%dh %02dm %02ds)\n' \
  "$start" "$end" "$succeeded" "$secs" $((secs / 3600)) $((secs % 3600 / 60)) $((secs % 60))

sleep 15   # logs and metrics reach their stores a little after the execution ends
entries="$(gcloud logging read "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"sdd-run\" AND labels.\"run.googleapis.com/execution_name\"=\"$exec_name\"" \
  --project="$PROJECT" --order=asc --format=json)"
# Cloud Run stores a stdout line that is valid JSON as jsonPayload, and any other line as textPayload.
logs="$(echo "$entries" | jq -r '.[] | .textPayload // (.jsonPayload | tojson)')"
missing=""
for name in "runner result" "session stream" "event log" "claims"; do
  # A here-string, not `echo | grep -q`: grep -q stops at the first match, and under pipefail
  # echo's SIGPIPE on a long log would read as a missing header.
  grep -qx "==== sdd-runtime: $name ====" <<<"$logs" || missing="$missing '$name'"
done
result="$(echo "$entries" | jq -c '[.[] | .jsonPayload | select(.schema? // "" | startswith("jsdd.auto-run/"))] | first // empty')"
if [ -n "$result" ]; then
  echo "$result" | jq -r '.data // {} | "spec: \(.spec)  outcome: \(.outcome)  exit: \(.exit)  branch: \(.branch)  pushed: \(.pushed)\npull request: \(.pr)\ncost_usd: \(.result.claude.cost_usd)  turns: \(.result.claude.turns)"'
else
  echo "runner result: not found in the logs"
fi

# peak <metric>: the highest per-minute 99th percentile of the run container, in GiB.
peak() {
  local token from to
  token="$(gcloud auth print-access-token)"
  from="$(date -u -d "$start - 2 minutes" +%FT%TZ 2>/dev/null || date -u -j -v-2M -f %Y-%m-%dT%H:%M:%S "${start%%.*}" +%FT%TZ)"
  to="$(date -u -d "$end + 2 minutes" +%FT%TZ 2>/dev/null || date -u -j -v+2M -f %Y-%m-%dT%H:%M:%S "${end%%.*}" +%FT%TZ)"
  curl -sf -G -H "Authorization: Bearer $token" \
    "https://monitoring.googleapis.com/v3/projects/$PROJECT/timeSeries" \
    --data-urlencode "filter=metric.type=\"run.googleapis.com/container/memory/$1\" AND resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"sdd-run\" AND metric.labels.container_name=\"run\"" \
    --data-urlencode "interval.startTime=$from" --data-urlencode "interval.endTime=$to" \
    --data-urlencode "aggregation.alignmentPeriod=60s" \
    --data-urlencode "aggregation.perSeriesAligner=ALIGN_PERCENTILE_99" |
    jq -r '[.timeSeries[]?.points[]?.value.doubleValue] | if length == 0 then "no data" else (max / 1073741824 * 100 | round / 100 | tostring) + " GiB" end'
}
# Metrics arrive a few minutes after the samples: try for up to 5 minutes.
mem="no data"
for _ in $(seq 1 10); do
  mem="$(peak usage)"; [ "$mem" = "no data" ] || break
  sleep 30
done
echo "peak memory (run container, approximate): $mem"
echo "peak tmpfs, the in-RAM disk (approximate): $(peak tmpfs_usage)"

[ "$succeeded" = 1 ] || fail "the execution did not succeed"
[ -z "$missing" ] || fail "the logs lack the sections$missing"
[ -n "$result" ] || fail "the logs lack the runner's JSON line"
echo "$result" | jq -e --arg o "$expect" '.data.outcome == $o' >/dev/null || fail "the outcome is not $expect"
echo "$result" | jq -e '.data.pr | type == "string" and length > 0' >/dev/null || fail "no pull request in the runner result"
echo "PASS: one spec taken to a pull request ($expect)"
