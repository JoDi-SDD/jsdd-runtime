# 008 · Verify report: Deployed empty job

**Round:** 1 · **Date:** 2026-11-11 · **Git range:** the `[008]` commits on `claude/next-work-item-26105e` (base `226240a`, after `[007]` `c5aef84`)
**Outcome:** converged
**Decision:** none needed
**Planned as:**

The sdd-reviewer ran in verify mode at 2026-11-10 23:55 UTC, with every task ticked except T8 (waiting for the clock) and T9. Its gaps were closed before T8 and T9 were ticked: G1 by T8, G3, G4 and G6 by Deviations and an Evidence fix (`a87e9be`), and G5 by the owner's AC-7 rewording (`738b67d`). G2 is the owner's recorded choice (spec Open questions, BACKLOG). This round re-checked the rest live.

## Acceptance criteria

| AC | Result | Evidence | Gap |
| --- | --- | --- | --- |
| AC-1 | pass | T1 check: sample-crm `specs/jsdd.yml` lists `autopilot` and `claims: remote` | |
| AC-2 | pass | Cloud Build, 385 MiB compressed, 97 to 136 s builds; keep-last-3 policy set, dry run off; 4 versions present at 23:53 UTC; re-check 2026-11-11 10:02 UTC: exactly the 3 newest remain, deployed tag kept | |
| AC-3 | pass | `scripts/check-job.sh`; `scripts/check-infra-secrets.sh`; `pytest` 49 passed (reviewer run) | |
| AC-4 | pass | `scripts/check-job.sh`: job and secret IAM exact; no project roles for the job or scheduler SA | |
| AC-5 | pass | `scripts/check-job.sh`; `terraform plan` no changes | |
| AC-6 | pass | `tests/test_entrypoint.py`: `test_exit_map` 0..7 → 0,1,2,0,0,5,6,7; 27 passed | |
| AC-7 | pass | `scripts/check-empty-run.sh`: 47 to 51 s, succeeded, exit 3 `nothing_to_do`, no FIX lines, CRM heads unchanged (AC-7 as reworded 2026-11-11) | |
| AC-8 | pass | T8 check: schedule `0 * * * *` ENABLED; scheduled executions sdd-run-c6t97 (00:00) and sdd-run-42xnv (01:00) succeeded | |
| AC-9 | pass | sdd-probe-sigterm-b2wr5: SIGKILL about 10 s after SIGTERM | |
| AC-10 | pass | sdd-probe-sidecar-snpsw: task ended 4 s after main exit with PostgreSQL running; fallback not needed | |
| AC-11 | pass | sdd-probe-mvnw-psj8q: `./mvnw -B verify` exit 0 in 36 s; peak 1.19 GiB used (whole instance) | |
| AC-12 | pass | No Cloud Run service, no VM, no database; job bills only during executions; re-check 2026-11-11 10:02 UTC: billable instance time only in each hour's execution window | Billing report not readable from the CLI; glance on 2026-11-12 (BACKLOG) |

## Requirements

| R | Verdict | Where | Gap |
| --- | --- | --- | --- |
| R1 | delivered | sample-crm `specs/jsdd.yml` | |
| R2 | delivered | `infra/registry.tf`, `infra/build.tf`, `image/cloudbuild.yaml`, `scripts/cloud-build.sh` | |
| R3 | delivered | `infra/job.tf` (secret refs version "1", data sources only); `image/entrypoint.sh` (newline strip) | |
| R4 | delivered | `infra/job.tf` (secretAccessor per secret, jobsExecutor on the job only) | |
| R5 | delivered | `infra/job.tf` `run_env` | |
| R6 | delivered | `infra/job.tf` region, limits, `max_retries`, `timeout` | |
| R7 | delivered | `infra/job.tf` `db` sidecar with startup probe and `depends_on` | |
| R8 | delivered (condition not met) | T6 probe passed; T7 recorded not needed | |
| R9 | delivered | `infra/job.tf` `google_cloud_scheduler_job.hourly` | |
| R10 | delivered | `image/entrypoint.sh` exit mapping | |
| R11 | delivered | measured 47 to 51 s | |
| R12 | delivered | runner reaches the queue (exit 3), no FIX lines | |
| R13 | delivered | execution logs read from Cloud Logging | |

## Unrequested behavior

- The token newline strip in the entrypoint is recorded as a Deviation and tested.
- `attempt_deadline`, the bucket's `force_destroy` and public access prevention, and the build and probe timeouts are harmless details. The ones that matter are recorded in Deviations.

## Plan drift

None unrecorded. Deviations cover the BuildKit flag, the scheduler retry block, the token strip, the doctor evidence, the memory method, the scheduler deadline, the T8 check bound, and the extra builds.

## Proposed actions

None. The deferred evidence for AC-2 and AC-12 was re-checked on 2026-11-11 and passes; only a glance at the billing report remains (BACKLOG "Next").

## History

| Round | Date | Outcome | Decision |
| --- | --- | --- | --- |
| 1 | 2026-11-11 | converged | none needed |
