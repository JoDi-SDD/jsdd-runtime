# 007 · Verify report: Cost guards

**Round:** 2 · **Date:** 2026-11-10 · **Git range:** uncommitted working tree on `claude/next-work-item-26105e` (base `226240a`)
**Outcome:** converged
**Decision:** none needed
**Planned as:** A1 in plan.md

## Acceptance criteria

| AC | Result | Evidence | Gap |
| --- | --- | --- | --- |
| AC-1 | pass | T6 check: the README names versions for all three tools. Manual record: bootstrap, `terraform init` on the gcs backend, and a reviewed saved plan applied ("2 added, 0 changed, 0 destroyed"). `fmt -check` and `validate` pass | The final documented sequence (with the API enable step) was not replayed from a clean checkout; acceptable as a manual check |
| AC-2 | pass | `scripts/check-budget.sh`: `terraform plan -detailed-exitcode` exit 0, "no changes" | |
| AC-3 | pass | `scripts/check-budget.sh`: exactly one budget, EUR 20, `projects/<project number>`, thresholds 0.5/0.9/1.0, all `CURRENT_SPEND` | |
| AC-4 | pass | `scripts/spend-cap.sh --check`: "18 EUR on projects/<project number> services/152E-C115-5142, state CONFIGURED" | Pause and lift behavior is Google's, and can only be seen when a cap trips |
| AC-5 | pass | `gcloud storage buckets describe gs://sdd-runtime-tfstate --format='value(versioning_enabled)'` → `True` | |
| AC-6 | pass | `scripts/check-infra-secrets.sh`: no credential-shaped value in the state; `.venv/bin/pytest tests/test_secrets.py -k repository`: 1 passed, with the Google shapes added | |

## Requirements

| R | Verdict | Where | Gap |
| --- | --- | --- | --- |
| R1 | delivered | `infra/versions.tf:12-15`; `scripts/bootstrap-state.sh`; `scripts/spend-cap.sh` (DEC-42) | |
| R2 | delivered | `README.md` "Infrastructure": Google Cloud CLI 592+, jq 1.7, Terraform 1.17, sign-in, bootstrap, init, plan and apply (A1/T6) | |
| R3 | delivered | `infra/budget.tf:21` (project number); `infra/.terraform.lock.hcl`; `scripts/check-budget.sh` | |
| R4 | delivered | `infra/budget.tf` | |
| R5 | delivered | `scripts/spend-cap.sh` (create and `--check`) | |
| R6 | delivered | Billing account currency EUR (plan Approach); `infra/variables.tf` | |
| R7 | delivered | `infra/*.tf`, scripts pass the token only through `curl -K -`; `scripts/check-infra-secrets.sh` | |

## Unrequested behavior

- `scripts/bootstrap-state.sh` enables the Resource Manager and Budget APIs: recorded in Deviations.
- `scripts/check-budget.sh` and `scripts/check-infra-secrets.sh` export `GOOGLE_OAUTH_ACCESS_TOKEN` when there is no application-default login: recorded in Deviations.
- The scripts accept `PROJECT`, `REGION`, `BUCKET`, `BILLING_ACCOUNT` overrides from the environment, defaulting to the planned values. Harmless; no action.

## Plan drift

- None. Round 1's saved-plan drift is now Deviations row A1/G2.

## Proposed actions

None in round 2. Round 1's actions, both approved by the owner and done:


- **G1** R2 names no versions for gcloud and jq. Options: (a) fix the docs: name the versions used (gcloud and jq as installed today) in the README's tools line · `README.md` · check: manual: the Infrastructure section names a version for gcloud, jq and Terraform → AC-1 (R2); (b) change the spec: R2 asks for "the tools, and Terraform's version". Chosen: a (owner)
- **G2** record a Deviation in plan.md: the README and the first apply use a reviewed saved plan (`plan -out=tfplan`, `apply tfplan`), with `infra/tfplan` gitignored, because a blind apply is unsafe and was blocked in this session. Chosen: record it (owner)

Notes, no action proposed: the create mode of `scripts/spend-cap.sh` only checks that a cap with its name exists (`--check` catches a wrong amount or scope); `infra/.terraform.lock.hcl` holds hashes for darwin only, which spec 008 needs to extend if Terraform runs on Linux (Cloud Build).

## History

| Round | Date | Outcome | Decision |
| --- | --- | --- | --- |
| 1 | 2026-11-10 | gaps found | approved (owner, 2026-11-10) |
| 2 | 2026-11-10 | converged | none needed |
