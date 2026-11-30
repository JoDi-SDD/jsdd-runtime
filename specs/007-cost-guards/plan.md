# 007 · Plan: Cost guards

## Approach

A new `infra/` folder is the one Terraform root for the `sdd-runtime` project. Its state lives in a versioned bucket, `gs://sdd-runtime-tfstate` in europe-west1. A small bootstrap script creates that bucket once, outside Terraform, because the `gcs` backend needs the bucket before `terraform init`. Terraform enables the Budget API and creates the €20 alerts budget.

The Cloud Run spend cap can't be created with Terraform or gcloud today: the `google` provider 8.11 has no spend-cap field, and gcloud has no flag for it. So a second script creates it through the Cloud Billing Budget API v1 with `curl`. The script is idempotent and has a `--check` mode that prints the cap's state. The README documents the whole setup from a fresh laptop.

The billing account `<billing account>` is in EUR (checked with `gcloud billing accounts describe`, 2026-11-10), so the amounts are €20 and €18 as written and R6's conversion does not apply.

## Constitution check

| Article | How the plan complies |
| --- | --- |
| P1 State lives in git | The runtime keeps no state. The Terraform state bucket is infrastructure bookkeeping, not runtime state; DEC-39 puts it there |
| P3 Cheap | The guards are the cost limit itself. A budget and a spend cap cost nothing; the state bucket holds a few KB (free tier) |
| 1 Happy path first | Default email recipients only; no Pub/Sub, Slack, or notification channels |
| 2 Tests prove ACs | Every AC has a command check: `terraform plan -detailed-exitcode`, `gcloud` listings, the cap script's `--check`, and a state grep. Only AC-1's first apply is a recorded manual check |
| 3 Small increments | 5 tasks, one commit each, `[007] Tn` messages |
| 5 Decisions written down | The cap-by-script choice becomes DEC-42, since later specs must not try to manage the cap in Terraform |
| 6 Verify current docs | Terraform 1.17.1, `hashicorp/google` 8.10/8.11, Budget API v1, spend-cap API, all checked 2026-11-10 (see Decisions) |
| Architecture: nothing runs all the time | Nothing in this spec runs |

## Design

```
infra/
  versions.tf      terraform { required_version "~> 1.17"; google "~> 8.10"; backend "gcs" { bucket = "sdd-runtime-tfstate", prefix = "infra" } }
  providers.tf     provider "google" { project, region = "europe-west1", billing_project = "sdd-runtime", user_project_override = true }
  variables.tf     project_id (default "sdd-runtime"), billing_account (default "<billing account>"), region (default "europe-west1")
  budget.tf        google_project_service billingbudgets; data google_project; google_billing_budget "monthly"
  .terraform.lock.hcl (committed)
scripts/
  bootstrap-state.sh   create gs://sdd-runtime-tfstate if missing: --location=europe-west1, uniform access, public access prevention; then --versioning
  spend-cap.sh         create the Cloud Run spend cap if missing; --check prints its spend cap state
```

**Budget** (`google_billing_budget.monthly`):

- `billing_account = var.billing_account`, `display_name = "sdd-runtime monthly €20"`.
- `budget_filter { projects = ["projects/${data.google_project.this.number}"], calendar_period = "MONTH" }`. This uses the project number, because the project ID gives a permanent diff (R3).
- `amount { specified_amount { currency_code = "EUR", units = "20" } }`.
- Three `threshold_rules` at 0.5, 0.9, 1.0 with `spend_basis = "CURRENT_SPEND"`.
- No `all_updates_rule`, so the default recipients (billing admins and users) get the emails.
- `depends_on = [google_project_service.billingbudgets]`; the API resource has `disable_on_destroy = false`.

**Provider and credentials:** the owner's user credentials (`gcloud auth application-default login`). With user credentials, the Budget API needs `billing_project` plus `user_project_override = true`, or it returns 403. Nothing in `infra/` holds a secret; the billing account ID is an identifier, not a credential.

**Spend cap** (`scripts/spend-cap.sh`):

- Gets a token with `gcloud auth print-access-token` and sends `x-goog-user-project: sdd-runtime`.
- Lists the budgets on the billing account and looks for one with `displayName` "sdd-runtime Cloud Run spend cap". If it is missing, it POSTs:
  - `budgetFilter`: `projects/<number>`, service `services/152E-C115-5142` (Cloud Run), `MONTH`, `EXCLUDE_ALL_CREDITS`;
  - `amount.specifiedAmount`: EUR 18;
  - `thresholdRules`: 0.5, 0.8, 1.0, which the API requires for a cap;
  - `notificationsRule.enableProjectLevelRecipients: true`;
  - `spendCap.inputState: CONFIGURED`.
- `--check` prints the cap's amount, scope and `spendCap.outputState`. It exits non-zero unless all of these hold: there is exactly one cap, its amount is EUR 18, its filter is `projects/<number>` plus `services/152E-C115-5142`, and its state is CONFIGURED or ENFORCED.
- The script prints no token.

```mermaid
flowchart LR
  boot[scripts/bootstrap-state.sh] --> bucket[(gs://sdd-runtime-tfstate<br/>versioned)]
  bucket --> tf[terraform -chdir=infra apply]
  tf --> api[billingbudgets API on]
  tf --> budget[€20 budget<br/>50/90/100% email]
  api --> cap[scripts/spend-cap.sh] --> spend[€18 Cloud Run cap<br/>pause, delete nothing]
```

## Requirement coverage

| Requirement | Covered by |
| --- | --- |
| R1 | `infra/versions.tf` gcs backend; `scripts/bootstrap-state.sh` (versioned bucket) |
| R2 | README "Infrastructure" section: Terraform install, `gcloud auth application-default login`, bootstrap, `terraform init`/`apply`, the cap script |
| R3 | Project number in the budget filter; committed lock file; `terraform plan -detailed-exitcode` |
| R4 | `google_billing_budget.monthly` |
| R5 | `scripts/spend-cap.sh` (Budget API v1 `spendCap`) |
| R6 | Billing account currency is EUR (checked); amounts stay €20 / €18, recorded in Approach |
| R7 | No secret in `infra/` or scripts; user credentials stay in gcloud's own files; state grep check |

## Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| 1 | Create the spend cap with an idempotent `curl` script against the Budget API v1, with a `--check` mode (DEC-42) | Console clicks recorded with a screenshot; Terraform `terraform_data` + `local-exec` wrapping curl | The `google` provider (8.11, 2026-11-10) and gcloud have no spend-cap support. A script can be repeated and checked; `local-exec` sees no drift and makes R3 harder; the console leaves nothing in the repo |
| 2 | Create the state bucket with a bootstrap script, not from the same Terraform state | A separate Terraform root for the bucket; let Terraform manage its own bucket after import | The backend needs the bucket before `init`; two gcloud commands are simpler than a second root |
| 3 | Terraform `~> 1.17` (1.17.1 installed), provider `hashicorp/google ~> 8.10`, lock file committed | Pin exact versions in `required_version`; use 8.11.0 | The docs recommend `~>` in root modules, and the lock file fixes the exact provider. 8.11.0 came out hours before planning. Homebrew's tap installs only the latest Terraform, so the README names the 1.17 line |
| 4 | Provider `billing_project = "sdd-runtime"` with `user_project_override = true` | A service account key for Terraform | Documented fix for the Budget API's 403 with user credentials. A key file would be a secret on disk |
| 5 | Billing account ID and project ID as variable defaults in `infra/variables.tf` | `terraform.tfvars` (often gitignored); env vars | One repository, one project (FR-CFG-01). They are identifiers, not secrets, and a fresh checkout applies without extra files |
| 7 | The cap excludes credits (`EXCLUDE_ALL_CREDITS`); the €20 budget keeps the default (credits included) | The cap including credits | The Budget API requires `EXCLUDE_ALL_CREDITS` for a spend cap. Counting gross cost makes the cap trip earlier, which is the safe side |
| 8 | `google_project_service.billingbudgets` with `disable_on_destroy = false` | The default (`true`) | A destroy would otherwise turn off the API the script-managed cap depends on |
| 6 | Bucket in europe-west1 | Multi-region `EU` | Same region as everything else (DEC-35); the cheapest option; state needs no multi-region copies |

## Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| AC-1 | Manual: the first `scripts/bootstrap-state.sh` + `terraform -chdir=infra init` + `apply` on the owner's account, recorded with the apply summary (T3) |
| AC-2 | `terraform -chdir=infra plan -detailed-exitcode` exits 0 (T3) |
| AC-3 | `gcloud billing budgets list --billing-account=… --format=json`, with `--billing-project=sdd-runtime`, checked by a `jq` filter for EUR 20, `projects/<number>` (from `gcloud projects describe`), thresholds 0.5/0.9/1.0, and `CURRENT_SPEND` on each (T3) |
| AC-4 | `scripts/spend-cap.sh --check`: a cap exists on Cloud Run for the project at EUR 18, and the state is CONFIGURED or ENFORCED (T4) |
| AC-5 | `gcloud storage buckets describe gs://sdd-runtime-tfstate --format='value(versioning_enabled)'` is `True` (T1) |
| AC-6 | `tests/test_secrets.py` (token shapes in the repository) and `terraform -chdir=infra state pull` grepped for token shapes, GitHub, Anthropic and Google (`ya29.`, `1//`, `AIza`, `"private_key"`), with the same Google shapes added to `tests/test_secrets.py` (T5) |

## Risks and unknowns

- **API just enabled:** the first apply can fail with 403 while the newly enabled Budget API propagates. The README says to re-run the apply.
- **Deduplication:** the API rejects two budgets with the same scope. The €20 budget covers all services and the cap covers only Cloud Run, so the scopes differ, but this is unverified. If the API rejects the cap for that reason, T4 stops and goes back to the owner with the error. Merging the two guards isn't possible, because a cap must cover one service and its alerts are fixed at 50/80/100%. The choice would be to keep the cap and drop the €20 alerts budget, or the reverse, and that changes R4 or R5.
- **Cap is not instant:** enforcement lags, and overage is billed. This is why the cap is €18 under the €20 limit (DEC-05).
- **Fixed cap alerts:** the cap's own alerts are fixed at 50/80/100%, separate from the budget's 50/90/100%. The owner gets two sets of emails.
- **Terraform not installed:** the owner's Mac has no Terraform. T1 installs it with Homebrew, which takes the latest release (1.17.x).
- **Permissions:** the owner needs Billing Account Administrator on the billing account (likely, as it is a personal account). T3 and T4 fail early if not.

## Deviations

| Change | Why |
| --- | --- |
| `scripts/bootstrap-state.sh` also enables `cloudresourcemanager.googleapis.com` and `billingbudgets.googleapis.com` (T3) | The first plan failed: Terraform reads the project through the Resource Manager API before it can enable anything itself, and the API was off in this project. Terraform still declares the Budget API |
| Locally, Terraform authenticates with `GOOGLE_OAUTH_ACCESS_TOKEN=$(gcloud auth print-access-token)` when no application-default login exists; the README documents both | The session had a gcloud login but no ADC; the token is short-lived and never written to disk |
| A1/G2: the README and the first apply use a reviewed saved plan (`terraform plan -out=tfplan`, then `terraform apply tfplan`), and `.gitignore` ignores `infra/tfplan`; the plan said a plain `terraform apply` | Applying exactly what was reviewed is safer, and a blind apply was blocked in this session |

## Amendments

### A1 · Verify round 1 (2026-11-10)

Source: verify-report.md round 1, approved by the owner (2026-11-10).

| Gap | Action | Became |
| --- | --- | --- |
| G1 | Fix the docs: name the gcloud and jq versions next to Terraform's in the README (option a) | T6 |
| G2 | Record a Deviation: apply a reviewed saved plan | Deviations row A1/G2 |

#### Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| AC-1 | `grep` of the README's Infrastructure section for a version of each tool (T6) |
