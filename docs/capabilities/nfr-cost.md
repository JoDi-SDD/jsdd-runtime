# Cost (NFR-COST)

> How this area of the product works now. `docs/requirements.md` lists its rows in one line each; this document holds the detail. `/jsdd:verify` keeps it current: when a spec or baseline closes, its Capability changes are merged here. Edit it only through a spec.

## NFR-COST-01 · Cloud infrastructure costs at most €20 per month (GCP only; Claude usage is capped per run, DEC-20). Idle components scale to zero; no GKE cluster, no always-on database (a per-run test database is fine, DEC-40). A Cloud Run spend cap below the limit pauses Cloud Run for the rest of the month once passed (DEC-05).

Last changed: 013 (2026-11-27)

- The job shall run in the configured region with 2 vCPU and 8 GiB for the run, 0 retries, and an 8-hour task timeout, and shall cost nothing while no execution runs (DEC-28, DEC-30, DEC-35).
- The project shall have a monthly Cloud Run spend cap in the configured currency and amount (`cost.currency`, `cost.spend_cap_amount`; 18 EUR for the owner's deployment) that pauses the project's Cloud Run jobs and services once passed, deletes nothing, and lifts at the start of the next month.

**Proven by:** 013 AC-10, `pytest tests/test_config.py -k "spend-cap"` (another currency and amount reach the create call) and live `scripts/spend-cap.sh --check` (one cap, EUR 18, `projects/<project number>` and Cloud Run `services/152E-C115-5142`, state CONFIGURED, 2026-11-27); AC-5 of 008, by `scripts/check-job.sh`; AC-12 of 008: no Cloud Run service, VM or database exists, and the job bills only during executions.

## NFR-COST-02 · The GCP project has a €20 monthly budget that alerts at 50%, 90%, and 100%.

Last changed: 013 (2026-11-27)

- The project shall have a monthly budget in the configured currency and amount (`cost.currency`, `cost.budget_amount`; €20 for the owner's deployment), scoped to the project, that emails the billing account's recipients when actual spend passes 50%, 90%, and 100%.

**Proven by:** 013 AC-10, `pytest tests/test_config.py -k "test_tf_passes_every_setting or tf_variable_has_no_default_and_is_used or check_scripts_tf_budget"` (the budget planned with the configured currency and amount; the check accepts only that currency and amount) and live `scripts/check-budget.sh` (one budget "sdd-runtime monthly €20", EUR 20, the project number, thresholds 0.5/0.9/1.0 on `CURRENT_SPEND`, and a plan with no changes, 2026-11-27).

## History

| Date | Spec | Row | Change |
| --- | --- | --- | --- |
| 2026-11-10 | 007 | NFR-COST-01 | adds |
| 2026-11-10 | 007 | NFR-COST-02 | adds |
| 2026-11-11 | 008 | NFR-COST-01 | modifies |
| 2026-11-27 | 013 | NFR-COST-01 | modifies |
| 2026-11-27 | 013 | NFR-COST-02 | modifies |
