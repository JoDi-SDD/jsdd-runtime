#!/usr/bin/env bash
# Check the deployed receiver and the schedule behind it (spec 009, AC-5, AC-6, AC-7).
#   scripts/check-receiver.sh service   the receiver's shape and IAM only (before the schedule moves)
#   scripts/check-receiver.sh           everything, the schedule included, and no Terraform changes
set -euo pipefail
cd "$(dirname "$0")/.."

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region repo.branch   # config/runtime.yaml (spec 013)
cfg_tf_need   # for scripts/tf.sh below: stop before any call (spec 013 A1/G2, spec 014)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
RCV_SA="sdd-receiver@$PROJECT.iam.gserviceaccount.com"
SCHED_SA="sdd-scheduler@$PROJECT.iam.gserviceaccount.com"
mode="${1:-all}"

if [ -z "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ]; then
  GOOGLE_OAUTH_ACCESS_TOKEN="$(gcloud auth print-access-token)"
  export GOOGLE_OAUTH_ACCESS_TOKEN
fi
fail() { echo "FAIL: $*" >&2; exit 1; }

number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
url="https://sdd-receiver-$number.$REGION.run.app"
tag="$(sed -n 's/^receiver_image_tag *= *"\(.*\)"/\1/p' infra/receiver-image.auto.tfvars)"

# AC-6 (R5): region, 0..1 instances, one request at a time, billed only during requests,
# public with no invoker check, and the deterministic URL the token audience relies on.
svc="$(gcloud run services describe sdd-receiver --region="$REGION" --project="$PROJECT" --format=json)"
echo "$svc" | jq -e --arg region "$REGION" --arg sa "$RCV_SA" --arg tag "$tag" --arg url "$url" \
  --arg branch "$CFG_REPO_BRANCH" '
  .spec.template as $t
  | ($t.metadata.annotations // {}) as $a
  | (.metadata.labels["cloud.googleapis.com/location"] == $region)
  and ((($a["autoscaling.knative.dev/minScale"] // "0") | tonumber) == 0)
  and ($a["autoscaling.knative.dev/maxScale"] == "1")
  and ($t.spec.containerConcurrency == 1)
  and ((($a["run.googleapis.com/cpu-throttling"] // "true") | tostring) == "true")
  and ($t.spec.serviceAccountName == $sa)
  and ($t.spec.containers[0].image | endswith("/receiver:" + $tag))
  and (.metadata.annotations["run.googleapis.com/invoker-iam-disabled"] == "true")
  and ((.metadata.annotations["run.googleapis.com/urls"] // "[]" | fromjson | index($url)) != null)
  and ([$t.spec.containers[0].env[] | .name] | sort == ["AUDIENCE", "BRANCH", "JOB", "SWEEP_SA", "WEBHOOK_SECRET"])
  and ([$t.spec.containers[0].env[] | select(.name == "BRANCH") | .value] == [$branch])
' >/dev/null || fail "receiver shape (AC-6)"
echo "receiver: $REGION, 0..1 instances, concurrency 1, CPU only during requests, public, branch $CFG_REPO_BRANCH, $url: ok"

# AC-7 (R6): the receiver may start and read sdd-run, and nothing else.
members() { jq -c '[.bindings[]? | {role, members: (.members | sort)}] | sort_by(.role)'; }
job_iam="$(gcloud run jobs get-iam-policy sdd-run --region="$REGION" --project="$PROJECT" --format=json | members)"
want_rcv="{\"role\":\"roles/run.jobsExecutor\",\"members\":[\"serviceAccount:$RCV_SA\"]},{\"role\":\"roles/run.viewer\",\"members\":[\"serviceAccount:$RCV_SA\"]}"
svc_iam="$(gcloud run services get-iam-policy sdd-receiver --region="$REGION" --project="$PROJECT" --format=json | members)"
[ "$svc_iam" = "[]" ] || fail "receiver service IAM is $svc_iam (AC-7)"
proj_roles="$(gcloud projects get-iam-policy "$PROJECT" --format=json |
  jq -r --arg a "serviceAccount:$RCV_SA" --arg b "serviceAccount:$SCHED_SA" \
    '[.bindings[] | select(.members | index($a) or index($b)) | .role] | join(",")')"
[ -z "$proj_roles" ] || fail "project roles for the receiver or scheduler SA: $proj_roles (AC-7)"

if [ "$mode" = service ]; then
  echo "$job_iam" | jq -e --arg sa "serviceAccount:$RCV_SA" '
    [.[] | select(.members | index($sa)) | .role] | sort == ["roles/run.jobsExecutor", "roles/run.viewer"]
  ' >/dev/null || fail "job IAM is $job_iam (AC-7)"
  echo "IAM: sdd-receiver holds jobsExecutor and viewer on sdd-run; no project roles; no service bindings: ok"
  exit 0
fi

[ "$job_iam" = "[$want_rcv]" ] || fail "job IAM is $job_iam (AC-7)"
echo "IAM: only sdd-receiver on sdd-run (jobsExecutor, viewer); sdd-scheduler holds no role: ok"

# AC-5 (R3): every 6 hours (DEC-47), to the receiver's /sweep, with an OIDC token from sdd-scheduler.
gcloud scheduler jobs describe sdd-run-hourly --location="$REGION" --project="$PROJECT" --format=json |
  jq -e --arg url "$url" --arg sa "$SCHED_SA" '
    .schedule == "0 */6 * * *" and .timeZone == "Etc/UTC" and .state == "ENABLED"
    and .httpTarget.uri == ($url + "/sweep") and .httpTarget.httpMethod == "POST"
    and .httpTarget.oidcToken.serviceAccountEmail == $sa
    and .httpTarget.oidcToken.audience == $url
    and (.httpTarget.oauthToken == null)
  ' >/dev/null || fail "schedule (AC-5)"
echo "schedule: 6-hourly POST $url/sweep with an OIDC token from sdd-scheduler: ok"

scripts/tf.sh plan -detailed-exitcode -no-color >/dev/null || fail "terraform plan shows changes"
echo "terraform plan: no changes"
