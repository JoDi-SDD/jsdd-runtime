# 010 · Verify report: Run one spec with the kit's runner

**Round:** 2 · **Date:** 2026-11-11 · **Git range:** main..HEAD (the `[010]` commits; A1 is 9f151a8, 921d419, 7df64fa)
**Outcome:** converged
**Decision:** none needed
**Planned as:** round 1's gaps: A1 in plan.md

## Acceptance criteria

| AC | Result | Evidence | Gap |
| --- | --- | --- | --- |
| AC-1 | pass | `pytest tests`: 87 passed; `test_runner_gets_the_configured_flags`, `test_runner_is_called_with_no_spec_id`, `test_runner_runs_under_the_cloud_profile`, `test_entrypoint_makes_no_queue_or_claim_calls` | none |
| AC-2 | pass | `test_exit_map` (0→0, 1→1, 2→2, 3→0, 4→0, 5→5, 6→6, 7→7); `test_sections_printed_in_order[1-1]` | none |
| AC-3 | pass | `test_sections_printed_in_order[0-0]` and `[1-1]`, `test_runner_result_is_one_line_of_json`; Cloud Logging for sdd-run-wpc2v and sdd-run-mlnkh | none |
| AC-4 | pass | `test_missing_session_stream_on_nothing_to_do`; `test_missing_items_are_named` (runner result, event log, claims fail, claims hang) | none (G1 closed by T9) |
| AC-5 | pass | `test_tokens_are_masked_in_every_section` | none |
| AC-6 | pass | `test_stop_pushes_the_branch_as_failed` | Runner not signalled is proven indirectly; accepted in round 1 |
| AC-7 | pass (manual) | sdd-run-mlnkh: spec 002, PR JoDi-27/sample-crm#9, `outcome: done`, 250 s, ~0.77 GiB, $0.61, 2 turns; `scripts/check-real-run.sh` passes | none |
| AC-8 | pass (manual) | Owner approved `MAX_BUDGET_USD` 15 → 5, the rest kept; `infra/job.tf`, DEC-20, DEC-35; `scripts/check-job.sh` passes (terraform plan: no changes) | none |

## Requirements

| R | Verdict | Where | Gap |
| --- | --- | --- | --- |
| R1 | delivered | image/entrypoint.sh:60-65 | none |
| R2 | delivered | image/entrypoint.sh:60; :152 `jsdd claims` only lists | none |
| R3 | delivered | image/entrypoint.sh:60 | none |
| R4 | delivered | image/entrypoint.sh:100-109, :163 | none |
| R5 | delivered | image/entrypoint.sh:135-161 | none |
| R6 | delivered | image/entrypoint.sh:113, :138-139, :145, :149, :154-160 | none |
| R7 | delivered | image/entrypoint.sh:116-133 | none |
| R8 | delivered | image/entrypoint.sh:68-102; the comment at :57-59 fixed by T10 | none |
| R9 | delivered | The runner's reconcile when only the session dies; AC-6 locally, best effort on GCP (DEC-45) | none |
| R10 | delivered | scripts/check-real-run.sh; infra/job.tf; DEC-20, DEC-35 | none |

## Unrequested behavior

- `scripts/check-real-run.sh` also prints peak tmpfs; harmless, DEC-35 cites it (as in round 1).

## Plan drift

- None unrecorded. The T10 comment is not in the deployed image 987da685cf0f until the next build (A1-2). The Evidence row for AC-4 was refreshed in this round.

## Proposed actions

None.

## History

| Round | Date | Outcome | Decision |
| --- | --- | --- | --- |
| 1 | 2026-11-11 | gaps found | approved (JoDi27) |
| 2 | 2026-11-11 | converged | none needed |
