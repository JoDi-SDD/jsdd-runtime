#!/usr/bin/env bash
# Check the monthly budget (€20 for the owner's deployment) (spec 007, AC-2 and AC-3): Terraform has nothing to change, and the
# billing account holds exactly one budget with the planned amount, scope and thresholds.
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.billing_account cost.currency cost.budget_amount   # spec 013
cfg_tf_need   # for scripts/tf.sh below: stop before any call (spec 013 A1/G2, spec 014)
PROJECT="$CFG_GCP_PROJECT"
BILLING_ACCOUNT="$CFG_GCP_BILLING_ACCOUNT"
cd "$(dirname "$0")/.."

# Without an application-default login, use the gcloud login's short-lived token.
if [ -z "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ] && ! gcloud auth application-default print-access-token >/dev/null 2>&1; then
  GOOGLE_OAUTH_ACCESS_TOKEN="$(gcloud auth print-access-token)"
  export GOOGLE_OAUTH_ACCESS_TOKEN
fi

# AC-2: exit 0 means no changes (2 would mean changes, 1 an error).
scripts/tf.sh plan -detailed-exitcode -no-color >/dev/null
echo "terraform plan: no changes"
name="$(scripts/tf.sh output -raw budget_display_name)"

number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
gcloud billing budgets list --billing-account="$BILLING_ACCOUNT" --billing-project="$PROJECT" --format=json |
  jq -e --arg proj "projects/$number" --arg name "$name" --arg units "$CFG_COST_BUDGET_AMOUNT" \
    --arg cur "$CFG_COST_CURRENCY" '
    map(select(.displayName == $name)) as $b
    | ($b | length == 1)
      and ($b[0].amount.specifiedAmount.units == $units)
      and ($b[0].amount.specifiedAmount.currencyCode == $cur)
      and ($b[0].budgetFilter.projects == [$proj])
      and ([$b[0].thresholdRules[].thresholdPercent] | sort == [0.5, 0.9, 1])
      and ($b[0].thresholdRules | all(.spendBasis == "CURRENT_SPEND"))' >/dev/null
echo "budget: $CFG_COST_CURRENCY $CFG_COST_BUDGET_AMOUNT on projects/$number, thresholds 50/90/100% of actual spend: ok"
