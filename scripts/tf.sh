#!/usr/bin/env bash
# Runs terraform in infra/ with the deployment's settings from config/runtime.yaml (spec 013,
# DEC-48) and a short-lived token from the gcloud login, since there is no application-default
# login. Every Terraform call that takes a setting goes through here; the one exception is the
# offline `init -backend=false` of scripts/check-infra-render.sh, which takes none and reaches
# no backend (spec 014). Usage: scripts/tf.sh plan -out=tfplan
#   scripts/tf.sh init [-reconfigure]   adds -backend-config=bucket=<gcp.state_bucket>
set -euo pipefail
. "$(dirname "$0")/lib/config.sh"
cfg_tf_need   # CFG_TF_KEYS, and the database and probe sections when they are set (spec 014)

export TF_INPUT=0   # a missing variable fails instead of prompting
export TF_VAR_project_id="$CFG_GCP_PROJECT" TF_VAR_billing_account="$CFG_GCP_BILLING_ACCOUNT" \
  TF_VAR_region="$CFG_GCP_REGION" TF_VAR_repo="$CFG_REPO_NAME" TF_VAR_repo_branch="$CFG_REPO_BRANCH" \
  TF_VAR_claude_model="$CFG_RUN_MODEL" TF_VAR_max_budget_usd="$CFG_RUN_MAX_BUDGET_USD" \
  TF_VAR_max_turns="$CFG_RUN_MAX_TURNS" TF_VAR_bot_name="$CFG_BOT_NAME" TF_VAR_bot_email="$CFG_BOT_EMAIL" \
  TF_VAR_budget_currency="$CFG_COST_CURRENCY" TF_VAR_budget_amount="$CFG_COST_BUDGET_AMOUNT"
# The target's optional sections (spec 014, DEC-49): the database as JSON or null, and the
# build command or nothing.
TF_VAR_database="$(cfg_database_json)"
TF_VAR_build_command="$(cfg_build_command)"
export TF_VAR_database TF_VAR_build_command

cd "$SDD_ROOT/infra"
# A token already in the environment is used as it is (scripts/check-infra-render.sh sets one:
# its offline test reaches no API).
GOOGLE_OAUTH_ACCESS_TOKEN="${GOOGLE_OAUTH_ACCESS_TOKEN:-$(gcloud auth print-access-token)}"
export GOOGLE_OAUTH_ACCESS_TOKEN
if [ "${1:-}" = init ]; then
  shift
  exec terraform init -backend-config="bucket=$CFG_GCP_STATE_BUCKET" "$@"
fi
exec terraform "$@"
