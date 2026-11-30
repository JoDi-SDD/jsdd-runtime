---
id: 010
title: "Run one spec with the kit's runner"
type: feature
status: done
phase: 1
depends_on: ["009"]
refs: ["PLAN: Phase 1 / Run one spec with the kit's runner", "BACKLOG: Kit requests / stop-signal handling (runtime side: trap-and-wait or tini -g)", "DEC-13", "DEC-14", "DEC-18", "DEC-20", "DEC-23", "DEC-26", "DEC-27", "DEC-28", "DEC-29", "DEC-30", "DEC-34", "DEC-35", "FR-PICK-01", "FR-PICK-02", "FR-RUN-04", "FR-FLOW-01", "FR-FLOW-02", "FR-FLOW-03", "NFR-OBS-01"]
updated: 2026-11-11
---

# 010 · Run one spec with the kit's runner

## Problem

Spec 006 built the entrypoint that hands over to the kit's headless runner under its cloud profile, and specs 008 and 009 deployed it with an hourly sweep behind the receiver. So far every deployed run has found nothing to build: no run on GCP has yet taken a real spec through plan, implement, and verify. Three things are missing before one can be trusted:

- **Logs.** The runner keeps the Claude session stream and the kit's event log inside the clone, which dies with the container (DEC-29). A run that fails on GCP leaves nothing to read in Cloud Logging but the entrypoint's few lines (NFR-OBS-01). Leftover claims are invisible too (DEC-34).
- **Stopping.** When Cloud Run stops a run (task timeout or a cancel), it sends a stop signal and kills the container about 10 s later (DEC-30). Today the signal reaches the runner, which dies before it records anything, so the branch is never pushed and its work is lost. Spike 004 showed that when only the Claude session is stopped, the runner records the run as failed, commits, and pushes the branch (spec 006, verify G4).
- **A measured run.** DEC-20's caps and DEC-35's machine size are estimates from spike 005, to be retuned from a real run on GCP.

It delivers the PLAN.md Phase 1 item "Run one spec with the kit's runner", and settles its runtime side of the stop-signal kit request in BACKLOG.md.

## Scope

**In:**

- After the runner exits, however it ended, printing to the run's output: the runner's result document, the Claude session stream, the kit's event log, and the remote claims (DEC-29, DEC-34), with the two tokens' values masked.
- On a stop signal, stopping only the Claude session and waiting for the runner to record and push the branch (owner's choice, 2026-11-11, over `tini -g`).
- Confirming that the runtime adds no picking, filtering, or claiming of its own, and drives at most one spec per run (DEC-14, DEC-23, DEC-26; built in 006).
- One real run on GCP of one ready spec on the CRM test bed to a pull request, with wall time, peak memory, `total_cost_usd`, and `num_turns` recorded, and new values for DEC-20's caps and DEC-35's machine size proposed from it and applied once the owner approves them.

**Out:**

- Whether a draft PR on park counts as the output, the git author of DEC-17, and the documented way a human frees a spec (DEC-24): the "Push a branch and open a pull request" item.
- The GitHub webhook path: the "Webhook-triggered run" item.
- Reporting claims older than the task timeout from the sweep (DEC-34, second half): stays open in BACKLOG; the receiver never reads the repository.
- Releasing claims when a run fails or is stopped, and the runner's own stop-signal handling: kit requests in BACKLOG. A stopped run still leaves its claim for a human (DEC-24).
- Bumping the image's jsdd pin from 0.7.11: 0.7.12 changes only the task format, which a run doesn't depend on.
- Retries, recovery, and parallel runs: BACKLOG "Next".

## User scenarios

### S1 · A run builds a spec

The owner merges a ready spec into the CRM test bed and wants the runtime to take it to a pull request, so that they only review and merge.

1. The sweep starts a run; the entrypoint clones the repository and hands over to the kit's runner, which takes the first spec in the kit's queue.
2. The session plans, implements, and verifies the spec, pushes the run branch, and opens a pull request.
3. The runner exits; the entrypoint prints the result, the session stream, the event log, and the claims, and the execution ends as a success.
4. The owner reads the run in Cloud Logging and reviews the pull request.

### S2 · A run fails or parks

1. The session fails, runs out of budget, or parks the spec.
2. The runner records the outcome, commits it, and pushes the branch (no PR on a failure; a draft PR on a park, by the kit).
3. The entrypoint prints the same logs; a failure ends the execution as failed, a park as a success (DEC-28).
4. The owner finds the reason in Cloud Logging and the branch on the remote.

### S3 · Cloud Run stops a run

1. The task timeout is reached, or someone cancels the execution.
2. The entrypoint stops the Claude session only and waits for the runner.
3. The runner records the run as failed, commits, and pushes the branch with the work done so far, and the entrypoint prints the logs, all before Cloud Run kills the container.
4. The spec's claim stays on the remote for a human to clear (DEC-24).

### S4 · The owner retunes the caps

1. After the measured run, the owner reads its wall time, peak memory, cost, and turns, with proposed new values for the caps and the machine size.
2. The owner approves or changes them; the job is redeployed with the approved values, and DEC-20 and DEC-35 record them.

## Requirements

- **R1** (FR-FLOW-01, FR-PICK-01) When the clone is ready, the entrypoint shall start the kit's headless runner once, under the kit's cloud profile, in autopilot mode with no human prompts, with no spec ID, and with the configured model, budget cap, turn cap, and an unattended permission mode (DEC-13, DEC-20, DEC-27, DEC-33).
- **R2** (FR-PICK-01, FR-PICK-02) The runtime shall not choose, filter, order, or claim specs, and shall not read the kit's queue; which spec runs and its claim come only from the kit inside the run (DEC-14, DEC-23, DEC-26).
- **R3** (FR-RUN-04) A run shall start the kit's runner at most once, so it drives at most one spec.
- **R4** (FR-FLOW-02) The run's exit status shall come only from the runner's exit code, mapped as DEC-28 says, never from the session's text.
- **R5** (NFR-OBS-01, FR-FLOW-02) When the runner exits, whatever its exit code, the entrypoint shall print to the run's output, in this order and each under a line that names it: the runner's result document, the Claude session stream, the kit's event log, and the remote claims (DEC-29, DEC-34).
- **R6** (NFR-OBS-01) If one of the items of R5 is missing or cannot be read, then the entrypoint shall print a line saying which one, go on with the rest, and keep the run's exit status unchanged.
- **R7** (NFR-OBS-01) The entrypoint shall replace the values of the Claude token and the git token with a placeholder in everything it prints.
- **R8** (FR-FLOW-03) When the container receives a stop signal while the runner is going, the entrypoint shall pass the signal to the Claude session only, not to the runner, and wait for the runner to exit, then print R5's items and exit.
- **R9** (FR-FLOW-03) When a run is stopped as in R8, the run branch with the work committed so far shall be on the remote with its result recorded as failed, and no pull request, before the container is killed.
- **R10** (FR-FLOW-01, FR-FLOW-02) A real run on GCP shall take one ready spec of the CRM test bed to a pull request, and its wall time, peak memory, `total_cost_usd`, and `num_turns` shall be recorded; from them, new values for the budget cap, the turn cap, and the job's CPU and memory shall be proposed, and applied only once the owner approves them (DEC-20, DEC-35).

## Acceptance criteria

- **AC-1** Given a clone and a stub session, when the entrypoint runs under `pytest`, then the runner is started exactly once, under the cloud profile, with no spec ID and the configured flags, and the entrypoint's code contains no call that lists, filters, or claims specs (DEC-14, DEC-23). (R1, R2, R3)
- **AC-2** Given the runner exits 0, 3, 4, 1, 5, 6, and 7 in turn, when the entrypoint finishes under `pytest`, then it exits 0, 0, 0, 1, 5, 6, and 7, whatever the session printed. (R4)
- **AC-3** Given a run whose stub session writes a session stream and an event log, when the runner exits with success and again with a failure, then the output shows, each under its own named line and in R5's order, the runner's result document, the stream, the event log, and the claims list, and the exit status is the one of AC-2. (R5)
- **AC-4** Given a run where the result document, the session stream, or the event log is missing, when the runner exits, then the output says which item is missing, the other items are still printed, and the exit status is unchanged. (R6)
- **AC-5** Given sentinel values for both tokens, and a stub session that prints them in its stream and its event log, when the entrypoint prints R5's items, then neither sentinel appears anywhere in its output, and a placeholder appears where they were. (R7)
- **AC-6** Given a run in the image whose stub session has committed work and keeps running, when the container is sent a stop signal with a 10 s grace period, then the session is stopped, the runner is not signalled, the run branch is on the remote with the committed work and a result recorded as failed, no pull request is opened, R5's items are printed, and the container exits before the grace period ends. (R8, R9)
- **AC-7** Given a ready one-task spec on the CRM test bed, prepared by the owner, when the sweep or a manual start runs the deployed job, then the execution succeeds, a pull request for that spec is open with `run-result.json` showing `outcome: done`, Cloud Logging holds R5's items for the execution, and the run's wall time, peak memory, `total_cost_usd`, and `num_turns` are recorded in `tasks.md`. (R1, R3, R5, R10) Manual check.
- **AC-8** Given AC-7's measurements, when the proposed caps and machine size are put to the owner, then the values the owner approves are in the deployed job's configuration and in DEC-20 and DEC-35, each with its measured basis. (R10) Manual check.

## Capability changes

| Row | Change | Requirements |
| --- | --- | --- |
| FR-PICK-01 | adds | R1, R2 |
| FR-PICK-02 | adds | R2 |
| FR-RUN-04 | adds | R3 |
| FR-FLOW-01 | adds | R1, R10 |
| FR-FLOW-02 | adds | R4, R5, R10 |
| FR-FLOW-03 | adds | R8, R9 |
| NFR-OBS-01 | adds | R5, R6, R7 |

## Open questions

- Q: On a stop signal, trap-and-wait (signal only the session) or `tini -g` (signal the whole group)? A: Trap-and-wait, signalling only the Claude session, so the runner can record and push within the grace period; best effort, a slow push can still be cut off (owner, 2026-11-11).
- Q: Print `jsdd claims` after every run (DEC-34) in this spec? A: Yes, with the session stream and the event log; the sweep's report of old claims stays in BACKLOG (owner, 2026-11-11).
- Q: Where does the ready spec for the measured run come from? A: The owner prepares one small spec on sample-crm for autopilot before the run task, clearing any old run branch (owner, 2026-11-11).
- Q: Retune the caps and machine size here, or only measure? A: Propose new values from the measured run and apply them in this spec once the owner approves (owner, 2026-11-11).
- Q: Mask the tokens in printed output? A: Yes, replace both token values with a placeholder in everything the entrypoint prints (owner, 2026-11-11).

## Changelog

- 2026-11-11 Created from PLAN.md Phase 1 "Run one spec with the kit's runner"; five questions answered by the owner.
- 2026-11-11 Approved (by JoDi27, by running /jsdd:plan).
- 2026-11-11 Planned: plan.md and 8 tasks; sdd-reviewer round 1 (stop path finds the session as a grandchild under --json; log paths set by the entrypoint; printing tolerates errors) applied.
- 2026-11-11 Implementing (plan approved by JoDi27, by running /jsdd:implement).
- 2026-11-11 Verification round 1 found gaps; fixes approved, see verify-report.md.
- 2026-11-11 Amendment A1 planned: T9-T11 for verify round 1 gaps G1, G2, G4; G3 recorded as a Deviation; sdd-reviewer round 1 applied.
- 2026-11-11 Implementing amendment A1 (approved by JoDi27, by running /jsdd:implement).
- 2026-11-11 Verified (round 2, converged); done. Capability entries added for FR-PICK-01, FR-PICK-02, FR-RUN-04, FR-FLOW-01, FR-FLOW-02, FR-FLOW-03, NFR-OBS-01.
