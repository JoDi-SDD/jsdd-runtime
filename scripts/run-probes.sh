#!/usr/bin/env bash
# Run one of spec 008's probe jobs and print what it measured (AC-9, AC-10, AC-11).
# The probes exist only after `scripts/tf.sh apply -var probes=true`.
#   scripts/run-probes.sh sigterm   time from SIGTERM to the kill, on a 2-minute task timeout
#   scripts/run-probes.sh sidecar   does the task end when the main container exits and PostgreSQL still runs?
#   scripts/run-probes.sh build     the target's build command (probe.build_command) against the configured
#                                   database sidecar: exit, wall time, peak memory. Exists only when the command is set
set -uo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
probe="${1:?usage: run-probes.sh sigterm|sidecar|build}"
case "$probe" in
  sigterm|sidecar|build) ;;
  *) echo "unknown probe: $probe (usage: run-probes.sh sigterm|sidecar|build)" >&2; exit 2 ;;
esac
job="sdd-probe-$probe"

gcloud run jobs execute "$job" --region="$REGION" --project="$PROJECT" --wait
echo "execute exit: $?"

exec_name="$(gcloud run jobs executions list --job="$job" --region="$REGION" --project="$PROJECT" --format=json |
  jq -r 'sort_by(.metadata.creationTimestamp) | last | .metadata.name')"
desc="$(gcloud run jobs executions describe "$exec_name" --region="$REGION" --project="$PROJECT" --format=json)"
echo "$desc" | jq -r '"execution \(.metadata.name): start \(.status.startTime)  end \(.status.completionTime)  succeeded \(.status.succeededCount // 0)  failed \(.status.failedCount // 0)"'
end_epoch="$(echo "$desc" | jq -r '.status.completionTime // empty | sub("\\.[0-9]+";"") | fromdateiso8601')"

sleep 15   # let the logs arrive
logs="$(gcloud logging read "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"$job\" AND labels.\"run.googleapis.com/execution_name\"=\"$exec_name\"" \
  --project="$PROJECT" --limit=2000 --order=asc --format='value(textPayload)' | grep '^probe-')"

case "$probe" in
  sigterm)
    sig="$(echo "$logs" | awk '/^probe-sigterm/ {print $2; exit}')"
    last="$(echo "$logs" | awk '/^probe-tick/ {t=$2} END {print t}')"
    echo "SIGTERM at: ${sig:-none}; last tick at: ${last:-none}"
    [ -n "$sig" ] && [ -n "$last" ] && echo "kill came about $((last - sig + 1)) s after SIGTERM (last tick + 1 s)"
    ;;
  sidecar)
    main_exit="$(echo "$logs" | awk '/^probe-main-exit/ {print $2; exit}')"
    echo "main exit at: ${main_exit:-none}; execution completed at: ${end_epoch:-none}"
    [ -n "$main_exit" ] && [ -n "$end_epoch" ] && echo "task ended $((end_epoch - main_exit)) s after the main container exited"
    ;;
  build)
    echo "$logs" | grep -E '^probe-(build|memory)'
    ;;
esac
