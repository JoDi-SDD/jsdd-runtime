#!/usr/bin/env bash
# The Cloud Run spend cap on the project (€18 for the owner's deployment) (spec 007 R5, DEC-05, DEC-42). Terraform and gcloud
# can't create spend caps yet, so this script calls the Cloud Billing Budget API v1 directly.
#
#   scripts/spend-cap.sh           create the cap if it is missing (safe to run again)
#   scripts/spend-cap.sh --check   print the cap; exit 1 unless it is the one planned and active
#
# Once passed, the cap pauses the project's Cloud Run jobs and services until the next month and
# deletes nothing. Its alerts are fixed by the API at 50%, 80% and 100%.
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.billing_account cost.currency cost.spend_cap_amount   # spec 013
PROJECT="$CFG_GCP_PROJECT"
BILLING_ACCOUNT="$CFG_GCP_BILLING_ACCOUNT"
NAME="sdd-runtime Cloud Run spend cap"
UNITS="$CFG_COST_SPEND_CAP_AMOUNT"
CURRENCY="$CFG_COST_CURRENCY"
CLOUD_RUN="services/152E-C115-5142"   # Cloud Run's billing service ID
API="https://billingbudgets.googleapis.com/v1/billingAccounts/$BILLING_ACCOUNT/budgets"

number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"

# The token goes only into curl's request headers, read from stdin, so it never shows in `ps`.
api() {
  local method="$1"; shift
  printf 'header = "Authorization: Bearer %s"\n' "$(gcloud auth print-access-token)" |
    curl -sS --fail-with-body -K - -X "$method" \
      -H "x-goog-user-project: $PROJECT" -H "Content-Type: application/json" "$@"
}

caps() {
  api GET "$API?pageSize=100" | jq --arg name "$NAME" '[.budgets[]? | select(.displayName == $name)]'
}

if [ "${1:-}" = "--check" ]; then
  found="$(caps)"
  echo "$found" | jq -r '.[] | "\(.displayName): \(.amount.specifiedAmount.units) \(.amount.specifiedAmount.currencyCode // "") on \(.budgetFilter.projects | join(",")) \(.budgetFilter.services | join(",")), state \(.spendCap.outputState // "none")"'
  echo "$found" | jq -e --arg proj "projects/$number" --arg svc "$CLOUD_RUN" --arg units "$UNITS" --arg cur "$CURRENCY" '
    length == 1
    and (.[0].amount.specifiedAmount.units == $units)
    and ((.[0].amount.specifiedAmount.currencyCode // $cur) == $cur)
    and (.[0].budgetFilter.projects == [$proj])
    and (.[0].budgetFilter.services == [$svc])
    and (.[0].spendCap.outputState == "CONFIGURED" or .[0].spendCap.outputState == "ENFORCED")' >/dev/null ||
    { echo "spend cap missing or not as planned" >&2; exit 1; }
  echo "spend cap: ok"
  exit 0
fi

if [ "$(caps | jq length)" -gt 0 ]; then
  echo "spend cap exists; nothing to do"
  exit 0
fi

body="$(jq -n --arg name "$NAME" --arg proj "projects/$number" --arg svc "$CLOUD_RUN" --arg units "$UNITS" --arg cur "$CURRENCY" '{
  displayName: $name,
  budgetFilter: {projects: [$proj], services: [$svc], creditTypesTreatment: "EXCLUDE_ALL_CREDITS", calendarPeriod: "MONTH"},
  amount: {specifiedAmount: {currencyCode: $cur, units: $units}},
  thresholdRules: [{thresholdPercent: 0.5}, {thresholdPercent: 0.8}, {thresholdPercent: 1.0}],
  notificationsRule: {enableProjectLevelRecipients: true},
  spendCap: {inputState: "CONFIGURED"}
}')"
api POST "$API" -d "$body" | jq '{name, displayName, spendCap}'
