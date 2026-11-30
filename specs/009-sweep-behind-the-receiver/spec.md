---
id: 009
title: "Sweep behind the receiver"
type: feature
status: done
phase: 1
depends_on: ["008"]
refs: ["PLAN: Phase 1 / Configured scheduled run (overlap check)", "PLAN: Phase 1 / Webhook-triggered run (sweep behind the receiver, OIDC)", "DEC-22", "DEC-35", "DEC-37", "DEC-38", "DEC-43", "FR-RUN-05", "FR-RUN-01b"]
updated: 2026-11-11
---

# 009 · Sweep behind the receiver

## Problem

Spec 008 deployed the run job and an hourly schedule that starts it directly (DEC-43). Nothing stops that schedule from starting a second run while a real one is still going, which breaks "one run at a time per repository" (DEC-10, FR-RUN-05). Today only remote claims keep two runs off the same spec (DEC-21), and the second run still costs a container and a doctor pass.

DEC-22 puts the overlap check in one place: the receiver checks whether the job already has an execution going and starts nothing if so, and the hourly sweep calls the receiver instead of the job. The receiver doesn't exist yet. On the owner's choice, this spec builds it with only the sweep path: an authenticated call from the schedule, the overlap check, and the start. The GitHub webhook path is added to the same receiver by the "Webhook-triggered run" spec.

It closes the last open piece of the PLAN.md Phase 1 item "Configured scheduled run" (FR-RUN-05), and brings forward from "Webhook-triggered run" the part that moves the hourly sweep behind the receiver (FR-RUN-01b).

## Scope

**In:**

- A receiver on GCP that scales to zero, runs at most one instance handling one request at a time, keeps no state, and never touches the repository (DEC-22, DEC-35, architecture checklist).
- The sweep's call: accepted only with a Google-signed token for the receiver's audience from the sweep's service account (DEC-37).
- The overlap check: start one job execution unless one is already running or pending (DEC-22).
- The hourly schedule calling the receiver instead of the job, and the schedule's direct right to start the job removed (DEC-43, DEC-38).
- Service accounts and roles for the receiver and the sweep (DEC-38).
- One log line per decision in Cloud Logging.

**Out:**

- The GitHub webhook path, its signature check, and the webhook secret (FR-RUN-01, FR-CFG-02b, FR-CFG-03): the "Webhook-triggered run" spec.
- The race check that two simultaneous calls start at most one run doing work: the "Webhook-triggered run" spec, where two callers exist. With the schedule as the only caller, calls don't overlap.
- Reporting claims older than the task timeout (DEC-34): the receiver never reads the repository, so where that report lives stays open (BACKLOG).
- Parallel runs and a dispatcher that passes a spec ID (ND-07): later, BACKLOG.

## User scenarios

### S1 · The hourly sweep with nothing running

The schedule wants to start a run every hour, so that specs are picked up without a human.

1. The schedule calls the receiver with its signed token.
2. The receiver finds no execution of the job running or pending.
3. The receiver starts one execution and logs that it started it, with its name.

### S2 · The hourly sweep while a run is going

1. A run started earlier (by a sweep, by hand, or later by a webhook) is still going.
2. The schedule calls the receiver.
3. The receiver starts nothing, logs that it skipped and which execution is going, and replies with success, so the schedule doesn't count the call as a failure.

### S3 · Someone else calls the receiver

The receiver is reachable from the internet (DEC-37).

1. A caller without a valid token from the sweep's account calls it.
2. The receiver rejects the call, starts nothing, and logs the rejection.

## Requirements

- **R1** (FR-RUN-05) When the sweep calls the receiver while an execution of the job is running or pending, the receiver shall start no execution and shall reply with success.
- **R2** (FR-RUN-05) When the sweep calls the receiver while no execution of the job is running or pending, the receiver shall start exactly one execution of the job.
- **R3** (FR-RUN-01b) The schedule shall call the receiver once every hour, with a Google-signed token from the sweep's service account, and shall no longer start the job directly.
- **R4** If a call reaches the receiver without a valid Google-signed token whose audience is the receiver and whose account is the sweep's service account, then the receiver shall reject it and start no execution (DEC-37).
- **R5** The receiver shall run in europe-west1, scale to zero when idle, run at most one instance, handle one request at a time, keep no state of its own, and never read or write the repository (DEC-22, DEC-35).
- **R6** Each service account shall hold only the roles it needs: the receiver's account may start the job and read its executions, and nothing else; the sweep's account holds no role; the schedule's earlier right to start the job directly is removed (DEC-38, DEC-43).
- **R7** For each call, the receiver shall write one line to Cloud Logging saying whether it started an execution (with its name), skipped (with the running or pending execution's name), rejected the call, or failed to reach the job (with the error, starting nothing).

## Acceptance criteria

- **AC-1** Given the job's latest execution in each state (none yet, pending, running, succeeded, failed, cancelled), when the receiver's decision is tested under `pytest` against a fake of the job's API, then it starts one execution for none, succeeded, failed, and cancelled, and starts none for pending and running, replying with success in every case. (R1, R2)
- **AC-2** Given no execution running on the deployed job, when the schedule's trigger is fired by hand, then exactly one new execution starts, run by the receiver's account, and it ends as a success on the CRM's empty queue; the receiver's log line says it started that execution. (R2, R3, R7)
- **AC-3** Given an execution started by hand that is still running on the deployed job, when the schedule's trigger is fired by hand, then no new execution starts, the schedule records the call as a success, and the receiver's log line says it skipped and names the running execution. (R1, R3, R7)
- **AC-4** Given the deployed receiver, when it is called with no token, with a Google-signed token for another audience, and with a valid token from another service account, then each call is rejected, no execution starts, and each rejection is logged. The token check is also covered under `pytest`. (R4, R7)
- **AC-5** Given the deployed schedule, when its configuration is read and two hours pass, then it targets the receiver hourly with the sweep's account, and two calls reached the receiver, each logged as started or skipped. (R3)
- **AC-6** Given the deployed project, when the receiver's configuration is read, then it is in europe-west1 with 0 minimum and 1 maximum instances and one request at a time; and given the time between two hourly calls, the receiver is billed only while it handles a request and while its instance starts or shuts down; an idle instance waiting for the next call is not billed. (R5)
- **AC-7** Given the deployed project, when the IAM bindings of the receiver's, the sweep's, and the job's service accounts and of the job are listed, then they match R6 and nothing more, and the schedule's account no longer holds the right to start the job. (R6)

## Capability changes

| Row | Change | Requirements |
| --- | --- | --- |
| FR-RUN-05 | adds | R1, R2 |
| FR-RUN-01b | modifies | R3 |

## Open questions

- Q: DEC-22 puts the overlap check in the receiver, which doesn't exist yet. How is FR-RUN-05 built? A: Build a minimal receiver now with only the sweep path; the webhook spec adds the GitHub path to it. (owner, 2026-11-11)

## Changelog

- 2026-11-11 Created, with the owner's choice of a minimal receiver for the sweep.
- 2026-11-11 Approved by the owner (via /jsdd:plan).
- 2026-11-11 Plan review: R7 also names the failed-to-reach-the-job line; AC-6 measures idle time between two hourly calls, since the schedule calls every hour.
- 2026-11-11 Planned: plan.md and tasks.md (10 tasks), reviewed by sdd-reviewer; DEC-44 added, DEC-22, DEC-34 and DEC-43 revised.
- 2026-11-11 Implementation started (plan approved by the owner).
- 2026-11-11 AC-6 reworded with the owner's agreement: Cloud Run also bills an instance's startup and shutdown, so the hour between calls is not zero (T11 measured 2.1 s, billed as the idle instance shut down at 13:15 UTC). The AC now allows those seconds and excludes idle waiting.
- 2026-11-11 Verification round 1 found gaps; fixes approved, see verify-report.md.
- 2026-11-11 Amendment A1 planned from verification round 1: T12 and T13 for G1, a Deviation for G2; reviewed by sdd-reviewer.
- 2026-11-11 Implementing amendment A1 (approved by the owner).
- 2026-11-11 Verified (round 2 converged) and closed; FR-RUN-05 added and FR-RUN-01b modified in docs/capabilities/run.md.
