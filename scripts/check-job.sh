#!/usr/bin/env bash
# Check the deployed job, its secrets, and its IAM (spec 008, AC-3, AC-4, AC-5; IAM updated by
# spec 009), and that
# Terraform has nothing to change.
set -euo pipefail
cd "$(dirname "$0")/.."

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region repo.name repo.branch run.model run.max_budget_usd run.max_turns \
  bot.name bot.email   # config/runtime.yaml (spec 013)
cfg_tf_need   # for scripts/tf.sh below: stop before any call (spec 013 A1/G2, spec 014)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
JOB_SA="sdd-run-job@$PROJECT.iam.gserviceaccount.com"
SCHED_SA="sdd-scheduler@$PROJECT.iam.gserviceaccount.com"
RCV_SA="sdd-receiver@$PROJECT.iam.gserviceaccount.com"
DB="$(cfg_database_json)"   # the configured test database, or null (spec 014, DEC-49)

if [ -z "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ] && ! gcloud auth application-default print-access-token >/dev/null 2>&1; then
  GOOGLE_OAUTH_ACCESS_TOKEN="$(gcloud auth print-access-token)"
  export GOOGLE_OAUTH_ACCESS_TOKEN
fi

fail() { echo "FAIL: $*" >&2; exit 1; }

tag="$(sed -n 's/^image_tag *= *"\(.*\)"/\1/p' infra/image.auto.tfvars)"
[ -n "$tag" ] || fail "no image_tag in infra/image.auto.tfvars"

# AC-5: the job's shape. gcloud prints the v1 (Knative) form of the job.
job="$(gcloud run jobs describe sdd-run --region="$REGION" --project="$PROJECT" --format=json)"
echo "$job" | jq -e --arg tag "$tag" --arg region "$REGION" --arg sa "$JOB_SA" \
  --arg url "$(cfg_repo_url)" --arg branch "$CFG_REPO_BRANCH" --arg model "$CFG_RUN_MODEL" \
  --arg budget "$CFG_RUN_MAX_BUDGET_USD" --arg turns "$CFG_RUN_MAX_TURNS" \
  --arg bot "$CFG_BOT_NAME" --arg email "$CFG_BOT_EMAIL" --argjson db "$DB" '
  .spec.template.spec.template.spec as $t
  | ($t.containers | map({(.name): .}) | add) as $c
  | (.metadata.labels["cloud.googleapis.com/location"] == $region)
  and ($t.serviceAccountName == $sa)
  and ($t.maxRetries == 0)
  and ($t.timeoutSeconds == "28800" or $t.timeoutSeconds == 28800)
  and ($c.run.image | endswith(":" + $tag))
  and ($c.run.resources.limits.cpu == "2") and ($c.run.resources.limits.memory == "8Gi")
  # Plain settings of the run container: the seven of DEC-41 and exactly what the database
  # section gives the run (spec 014), nothing else.
  and (($c.run.env | map(select(.value != null)) | map({(.name): .value}) | add)
       == ({REPO_URL: $url, REPO_BRANCH: $branch, CLAUDE_MODEL: $model, MAX_BUDGET_USD: $budget,
            MAX_TURNS: $turns, BOT_NAME: $bot, BOT_EMAIL: $email}
           + (($db.env // {}) | map_values(tostring))))
  # The sidecar: the configured database, or none.
  and (if $db == null then ($t.containers | length) == 1
       else ($t.containers | length) == 2
         and ($c.db.image == $db.image)
         and ($c.db.startupProbe.tcpSocket.port == $db.port)
         and (($c.db.env | map({(.name): .value}) | add)
              == ({POSTGRES_DB: $db.name, POSTGRES_USER: $db.user, POSTGRES_PASSWORD: $db.password} | map_values(tostring)))
       end)
' >/dev/null || fail "job shape (AC-5)"
if [ "$DB" = null ]; then sidecar="no database sidecar"; else sidecar="the configured db sidecar with probe"; fi
echo "job: $REGION, run:$tag 2 CPU / 8Gi, 0 retries, 8 h timeout, DEC-41 env, $sidecar: ok"

# AC-3: both tokens from secrets pinned to version 1; no plain env named like a token.
echo "$job" | jq -e '
  (.spec.template.spec.template.spec.containers[] | select(.name == "run") | .env) as $env
  | ([$env[] | select(.valueFrom.secretKeyRef != null) | {(.name): .valueFrom.secretKeyRef}] | add) as $s
  | $s.CLAUDE_CODE_OAUTH_TOKEN.name == "claude-oauth-token" and $s.CLAUDE_CODE_OAUTH_TOKEN.key == "1"
  and $s.GH_TOKEN.name == "github-token" and $s.GH_TOKEN.key == "1"
  and ([$env[] | select(.value != null) | .name | test("TOKEN|SECRET|KEY")] | any | not)
' >/dev/null || fail "secrets (AC-3)"
echo "secrets: CLAUDE_CODE_OAUTH_TOKEN and GH_TOKEN pinned to version 1, no token in plain env: ok"

# AC-4: least privilege.
members() { jq -c '[.bindings[]? | {role, members: (.members | sort)}] | sort_by(.role)'; }
job_iam="$(gcloud run jobs get-iam-policy sdd-run --region="$REGION" --project="$PROJECT" --format=json | members)"
# Since spec 009 the receiver starts the job; the schedule holds no role on it.
[ "$job_iam" = "[{\"role\":\"roles/run.jobsExecutor\",\"members\":[\"serviceAccount:$RCV_SA\"]},{\"role\":\"roles/run.viewer\",\"members\":[\"serviceAccount:$RCV_SA\"]}]" ] ||
  fail "job IAM is $job_iam (AC-4)"
for s in claude-oauth-token github-token; do
  s_iam="$(gcloud secrets get-iam-policy "$s" --project="$PROJECT" --format=json | members)"
  [ "$s_iam" = "[{\"role\":\"roles/secretmanager.secretAccessor\",\"members\":[\"serviceAccount:$JOB_SA\"]}]" ] ||
    fail "secret $s IAM is $s_iam (AC-4)"
done
proj_roles="$(gcloud projects get-iam-policy "$PROJECT" --format=json |
  jq -r --arg a "serviceAccount:$JOB_SA" --arg b "serviceAccount:$SCHED_SA" \
    '[.bindings[] | select(.members | index($a) or index($b)) | .role] | join(",")')"
[ -z "$proj_roles" ] || fail "project roles for the job or scheduler SA: $proj_roles (AC-4)"
echo "IAM: only sdd-receiver may run and read sdd-run; sdd-run-job reads only its two secrets; no project roles: ok"

# R3 of 007 / AC-5: nothing to change.
scripts/tf.sh plan -detailed-exitcode -no-color >/dev/null || fail "terraform plan shows changes"
echo "terraform plan: no changes"
