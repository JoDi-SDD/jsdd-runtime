# 009 · Verify report: Sweep behind the receiver

**Round:** 2 · **Date:** 2026-11-11 · **Git range:** a3bae60^..HEAD (the `[009]` commits)
**Outcome:** converged
**Decision:** none needed
**Planned as:** round 1's gaps: A1 in plan.md

## Acceptance criteria

| AC | Result | Evidence | Gap |
| --- | --- | --- | --- |
| AC-1 | pass | `pytest`: 77 passed; `test_decision` covers every execution state | none |
| AC-2 | pass | `scripts/check-sweep.sh started` (T7, T10 ×5); smoke run on image `e7b9d4628808` at 14:37 UTC (`sdd-run-8j7b2`) | none |
| AC-3 | pass | `scripts/check-sweep.sh skipped` (T7, T10 ×5); the skip path is unchanged by A1 | none |
| AC-4 | pass | unit tests for token cases; deployed `scripts/check-reject.sh` (T8): 401, 401, 401, 403; the 4xx handler is unchanged by A1 | none |
| AC-5 | pass | `scripts/check-receiver.sh` (round 2); T11 watch at 13:00 and 14:00 UTC | none |
| AC-6 | pass | `scripts/check-receiver.sh` (round 2, image `e7b9d4628808`, no Terraform changes); T11: 2.1 s billed, the idle instance's shutdown only | none |
| AC-7 | pass | `scripts/check-receiver.sh` IAM checks (round 2) | none |

## Requirements

| R | Verdict | Where | Gap |
| --- | --- | --- | --- |
| R1 | delivered | receiver/app.py:63-65, 117-120 | none |
| R2 | delivered | receiver/app.py:121-126 | none |
| R3 | delivered | infra/job.tf; live per `check-receiver.sh` | none |
| R4 | delivered | receiver/app.py:90-111, 135-146 | none |
| R5 | delivered | infra/receiver.tf; receiver/Dockerfile | none |
| R6 | delivered | infra/receiver.tf; infra/job.tf; live per `check-receiver.sh` | none |
| R7 | delivered | receiver/app.py:48-51, 122-124, 141-143, 150-167 | none (round 1's G1 closed by T12; `test_log_unexpected_error`) |

## Unrequested behavior

- receiver/app.py:101-102: a failure to fetch Google's certificates gives 502 and `error`. Noted in round 1; no action needed.

## Plan drift

- None unrecorded. Round 1's drift is Deviations row A1/G2.

## Proposed actions

None. Notes:
- R7's error line is proven by `test_log_api_error` and `test_log_unexpected_error`. No AC names it: the ACs prove the started, skipped and rejected lines. This is recorded in A1's test strategy.
- If `:run` succeeds but its reply has an unexpected shape, the receiver logs `error` although a run started. This is unlikely, since the API documents that shape, and the next sweep would still see the run.

## History

| Round | Date | Outcome | Decision |
| --- | --- | --- | --- |
| 1 | 2026-11-11 | gaps found | approved (owner, 2026-11-11) |
| 2 | 2026-11-11 | converged | none needed |
