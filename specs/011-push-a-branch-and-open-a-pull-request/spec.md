---
id: 011
title: "Push a branch and open a pull request"
type: feature
status: done
phase: 1
depends_on: ["010"]
refs: ["PLAN: Phase 1 / Push a branch and open a pull request", "BACKLOG: Kit autopilot as the runtime's flow / Does autopilot's pull request step satisfy FR-OUT and DEC-11?", "DEC-11", "DEC-17", "DEC-18", "DEC-24", "DEC-30", "FR-OUT-01", "FR-OUT-02"]
updated: 2026-11-11
---

# 011 · Push a branch and open a pull request

## Problem

A run's only output is what it leaves on the remote: a branch of its own and a pull request a human reviews and merges (DEC-11). Spec 010's measured run already did this once on the happy path (PR JoDi-27/sample-crm#9, spec 002 `done`), but four things are still unsettled before FR-OUT can be called done:

- **Every outcome, not only `done`.** The kit opens a ready pull request when the spec is done, a draft one saying what waits when it parks or its wall-time budget runs out, and none when the run fails (it still pushes the branch, DEC-18). Only the first was seen on GCP, and nobody has said yet whether a draft pull request on a park counts as the run's output.
- **Who the work is credited to.** DEC-17 said commits carry the spec's author with a bot as committer. Today the bot is both author and committer (PR #9), and the pull request is opened as the owner of the git token. Crediting the spec's author would need the spec's ID before the run, which the runtime must not read (DEC-14, P2; spec 010 R2), so DEC-17 is revised to a bot for both.
- **Freeing a spec.** After a pull request is closed without merging, or a run is killed, the spec's branch and its claim stay on the remote and the kit skips it. DEC-24 promises one documented command for a human to clear them; it does not exist yet.
- **No merging by the runtime.** A human merges (DEC-06, DEC-11); nothing yet checks that a run never does.

It delivers the PLAN.md Phase 1 item "Push a branch and open a pull request" (FR-OUT-01, FR-OUT-02) and answers the BACKLOG question "Does autopilot's pull request step satisfy FR-OUT and DEC-11?".

## Scope

**In:**

- Confirming, for each outcome of a run (done, parked, failed), what is on the remote afterwards: the branch, and a ready, draft, or no pull request.
- Settling DEC-17's git identity for a run's commits and pull requests: the bot for both author and committer (DEC-17 revised).
- The one documented way a human frees a spec after a closed-unmerged pull request or a killed run: a script with a dry run (DEC-24).
- Confirming that a run never merges its own pull request.

**Out:**

- The pull request's title and body: the kit writes them (`jsdd pr`); a change is a kit request.
- Releasing claims automatically after a failed or stopped run, and recovery: kit request and BACKLOG "Next" (DEC-07).
- Reporting claims older than the task timeout (DEC-34, second half): stays open in BACKLOG.
- The GitHub webhook path: the "Webhook-triggered run" item.
- Crediting the spec's author on a run's commits: it needs the spec's ID before the run, which the runtime must not read; no kit request is filed for v0.

## User scenarios

### S1 · A done run leaves a pull request to review

The owner wants each finished spec as one pull request, so that they only review and merge.

1. A run takes a ready spec through plan, implement, and verify.
2. The spec's branch is on the remote with every commit of the run, and a ready pull request for it is open against the configured branch.
3. The owner reviews it and merges it; the run never merged it.

### S2 · A parked run leaves a draft pull request

1. A run reaches a decision only a person can make and parks the spec.
2. The branch is on the remote, and a draft pull request says what waits for the owner.
3. The owner settles it, and a later run picks the spec up again.

### S3 · A failed run leaves its branch

1. A run fails, hits the session's dollar or turn cap, or is stopped.
2. The branch is on the remote with the work committed so far and the result recorded as failed; no pull request is open.
3. The owner reads the reason in Cloud Logging and on the branch.

### S4 · The owner frees a spec

1. The owner closes a run's pull request without merging it, or a run was killed and left its claim.
2. The owner runs the one documented command for that spec.
3. The spec's run branch and its claims are gone from the remote, and the next run can take the spec again.

## Requirements

- **R1** (FR-OUT-01) When a run ends, whatever its outcome, the spec's work shall be on a branch of its own on the remote, holding every commit of the run and the kit's recorded result (DEC-18).
- **R2** (FR-OUT-02) When a run ends with the spec `done`, a ready pull request for that branch shall be open against the configured branch.
- **R3** (FR-OUT-02) When a run ends with the spec parked, a draft pull request for that branch shall be open against the configured branch, saying what waits for a person; that branch and draft pull request are the parked run's output.
- **R4** (FR-OUT-02) When a run fails, its session hits its dollar or turn cap, or it is stopped, no pull request shall be opened for its branch (DEC-18).
- **R9** (FR-OUT-02) When a run ends because the kit's wall-time budget is spent, a draft pull request for its branch shall be open against the configured branch, as for a park, and the execution shall end as failed (DEC-18, DEC-28).
- **R5** (FR-OUT-02) A run shall never merge, approve, or close a pull request; a human merges (DEC-06, DEC-11).
- **R6** (FR-OUT-01) A run's commits shall carry the runtime's bot identity as both author and committer, and its pull requests shall be opened as the owner of the run's git token (DEC-17).
- **R7** (FR-OUT-01) The runtime shall provide and document one command with which a human frees a spec: given the repository and the spec's ID, it lists the spec's run branch and claims on the remote, and only when the human confirms does it delete them, touching nothing else (DEC-24).
- **R8** (FR-OUT-01) If the spec's run branch has an open pull request when a human frees the spec, then the command shall delete nothing and say that the pull request must be closed first.

## Acceptance criteria

- **AC-1** Given spec 010's measured run (PR JoDi-27/sample-crm#9), when its branch and pull request are read, then the branch holds every commit of the run and `run-result.json` with `outcome: done`, the pull request is ready (not draft) against the configured branch, and it is not merged by the run. (R1, R2, R5) Manual check.
- **AC-2** Given a spec on the CRM test bed that the owner prepared to park, when the deployed job runs it, then the execution succeeds (DEC-28), its branch is on the remote with `outcome: parked`, and a draft pull request against the configured branch says what waits, and nothing is merged. (R1, R3, R5) Manual check.
- **AC-3** Given a run whose session fails, when it ends, then its branch is on the remote with a result recorded as failed and no pull request was created; spec 010's `test_stop_pushes_the_branch_as_failed` covers the stopped case. (R1, R4)
- **AC-4** Given a run under `pytest` with a stub `gh` that records every call, when the run ends done, parked, or failed, then no call merges, approves, or closes a pull request, and the entrypoint's own code calls none of them. (R5)
- **AC-5** Given a run under `pytest`, when it commits, then each commit's author and committer are the bot identity; and on AC-1's and AC-2's pull requests, every commit's author and committer are the bot and the pull request's author is the git token's owner. (R6)
- **AC-6** Given a test remote with a spec's run branch, its claim refs, another spec's branch and claims, and the configured branch, when the documented command is run for the first spec without confirming, then it lists exactly that spec's branch and claim refs and deletes nothing; when it is run again with confirmation, then only those are gone; and the command is in the README. (R7)
- **AC-7** Given a spec whose run branch has an open pull request, when the documented command is run for it, then nothing is deleted, the command says the pull request must be closed first, and it exits with a failure. (R8)
- **AC-8** Given a run under `pytest` whose kit wall-time budget is spent when the stub session ends, when the run ends, then its branch is on the remote with `outcome: budget`, the entrypoint exits 5, and no call merges, approves, or closes a pull request; the draft pull request is opened by the kit's pull request step, the same one AC-2 proves for a park. (R1, R9)

## Capability changes

| Row | Change | Requirements |
| --- | --- | --- |
| FR-OUT-01 | adds | R1, R6, R7, R8 |
| FR-OUT-02 | adds | R2, R3, R4, R5, R9 |

## Open questions

- Q: DEC-17's git identity: bot for both, spec author through a kit request, or the entrypoint reads the queue? A: The bot as both author and committer; pull requests stay opened as the git token's owner; DEC-17 revised (owner, 2026-11-11).
- Q: Does a draft pull request on a park count as the run's output? A: Yes; a park leaves the branch and a draft pull request, and the execution succeeds (DEC-28) (owner, 2026-11-11).
- Q: How does a human free a spec: a script or a README one-liner? A: A script with a dry run that lists what it would delete and deletes only on confirmation, tested against a local remote and documented in the README (owner, 2026-11-11).
- Q: Freeing a spec whose branch still has an open pull request: refuse or close it? A: Refuse, so an open review is never lost by accident (owner, 2026-11-11).
- Q: The kit opens a draft pull request when its wall-time budget runs out (`/jsdd:auto` step 4), which R4 said never happens: how is that outcome treated? A: Like a park: a draft pull request, and the execution fails (exit 5); a crash, a stop, or the session's caps leave none; R4 reworded, R9 and AC-8 added, DEC-18 aligned (owner, 2026-11-11, from the plan review).
- Q: Prove the park path with a real run on GCP or a local stub? A: A real run on GCP of a sample-crm spec the owner prepares to park (owner, 2026-11-11).

## Changelog

- 2026-11-11 Created from PLAN.md Phase 1 "Push a branch and open a pull request"; five questions answered by the owner; DEC-17 revised.
- 2026-11-11 Approved (by JoDi27, by running /jsdd:plan).
- 2026-11-11 Plan review: the kit opens a draft pull request when its wall-time budget runs out; R4 reworded, R9 and AC-8 added, by the owner's answer.
- 2026-11-11 Planned: plan.md and 5 tasks; sdd-reviewer round 1 applied (budget outcome opens a draft PR; park trigger is task.manual_check; run claim is local; id-<ID> refs kept; spec folder found by listing; Co-Authored-By trailers expected; R5 rests on the kit's skill).
- 2026-11-11 Implementing (plan approved by JoDi27, by running /jsdd:implement).
- 2026-11-11 Verification round 1 found gaps; fixes approved, see verify-report.md.
- 2026-11-11 Amendment A1 planned: T6 for verify round 1 gap G4; G2 and G3 recorded as Deviations; G1 done during verify; sdd-reviewer round 1 found nothing blocking.
- 2026-11-11 Implementing amendment A1 (approved by JoDi27, by running /jsdd:implement).
- 2026-11-11 Verified (round 2, converged); done. Capability entries added for FR-OUT-01 and FR-OUT-02.
