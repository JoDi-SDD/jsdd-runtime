# 011 · Verify report: Push a branch and open a pull request

**Round:** 2 · **Date:** 2026-11-11 · **Git range:** 587cd48..HEAD
**Outcome:** converged
**Decision:** none needed
**Planned as:** A1 in plan.md

## Acceptance criteria

| AC | Result | Evidence | Gap |
| --- | --- | --- | --- |
| AC-1 | pass (manual) | `scripts/check-pr-output.sh JoDi-27/sample-crm 9 done` PASS (ready, base main, open, unmerged, no approval, author JoDi-27, 4 bot commits, outcome `done`) | none |
| AC-2 | pass (manual) | `sdd-run-m96kc`: `check-real-run.sh … parked` PASS; `check-pr-output.sh … 10 parked` PASS (draft PR #10 says what waits) | G1 (Evidence table, filled during this verify) |
| AC-3 | pass | `test_run_leaves_its_branch[failed-1]`, `test_stop_pushes_the_branch_as_failed` | none; the session's side is kit behavior (note) |
| AC-4 | pass | `test_run_leaves_its_branch[done,parked,budget,failed]`, `test_entrypoint_calls_no_gh` | none; the session's own `gh` use rests on the kit's "Autopilot never merges" and the GCP checks |
| AC-5 | pass | `test_run_leaves_its_branch` (author and committer on every commit past main); `check-pr-output.sh` on #9 and #10 | none |
| AC-6 | pass | `tests/test_free_spec.py` (10 passed), `scripts/check-out-docs.sh` PASS; real dry run and `--yes` on sample-crm 003 | none |
| AC-7 | pass | `test_open_pr_refuses`, `test_gh_failure_refuses`; real refusal while sample-crm#7 was open | none |
| AC-8 | pass | `test_run_leaves_its_branch[budget-5]` (outcome `budget`, exit 5, no merge calls) | none; the budget draft PR is never seen for real, as the spec accepts |

Full suite: `PLATFORM=linux/arm64 .venv/bin/pytest tests` 102 passed (2026-11-11, rounds 1 and 2); round 2 reran `check-pr-output.sh` on #9 and #10, `check-out-docs.sh`, and T6's check, all passing.

## Requirements

| R | Verdict | Where | Gap |
| --- | --- | --- | --- |
| R1 | delivered | Kit runner's `run_commit_push`; pinned by `tests/test_entrypoint.py::test_run_leaves_its_branch` | none |
| R2 | delivered | Kit `/jsdd:auto` step 4; PR #9 | none |
| R3 | delivered | Kit step 4 with `--draft`; PR #10 | none |
| R4 | delivered | Kit: a failure never reaches step 4; the runner makes no `pr create` (test) | none |
| R5 | delivered | `image/entrypoint.sh` calls no `gh` (guard test); kit "Autopilot never merges"; `check-pr-output.sh` open, unmerged, unapproved checks | none (note: rests on autopilot mode, where the merge gate never passes) |
| R6 | delivered | `image/entrypoint.sh` git config; DEC-17; tests and `check-pr-output.sh` | none |
| R7 | delivered | `scripts/free-spec.sh`; README section; DEC-24 | none |
| R8 | delivered | `scripts/free-spec.sh` open pull request check (also fails closed) | none |
| R9 | delivered | Kit step 4 ("the budget ran out", `--draft`); exit 5 and `budget` pinned by the test | none |

## Unrequested behavior

- `scripts/free-spec.sh` also matches `refs/sdd-claims/run-<ID>`, as a defensive match. The plan's Design records it, so this is not a gap.
- `scripts/check-out-docs.sh` also checks the BACKLOG answer. This is bookkeeping and harmless.

## Plan drift

None unrecorded: round 1's drift is in plan.md Deviations A1/G2 and A1/G3; DEC-18 is dated by T6.

## Proposed actions

None. Round 1's G1 to G4 are closed (G1 in Evidence, G2 and G3 as Deviations, G4 by T6).

## History

| Round | Date | Outcome | Decision |
| --- | --- | --- | --- |
| 1 | 2026-11-11 | gaps found | approved (JoDi27) |
| 2 | 2026-11-11 | converged | none needed |
