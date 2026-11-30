---
id: 012
title: "Webhook-triggered run"
type: feature
status: done
phase: 1
depends_on: ["009"]
refs: ["PLAN: Phase 1 / Webhook-triggered run", "DEC-03", "DEC-22", "DEC-36", "DEC-37", "DEC-38", "DEC-44", "FR-RUN-01", "FR-CFG-02b", "FR-CFG-03", "FR-RUN-05"]
updated: 2026-11-11
---

# 012 · Webhook-triggered run

## Problem

Today a run starts only on the hourly sweep (spec 009), so a spec merged to the CRM's main branch can wait up to an hour before anything builds it. The intent is that a push starts a run within seconds (DEC-03, FR-RUN-01): GitHub sends a push webhook to the receiver, and the receiver starts a run unless one is going (DEC-22).

Spec 009 built the receiver with only the sweep path, and already moved the hourly sweep behind it with a Google-signed token. This spec adds the GitHub path to the same receiver: the signed push webhook (DEC-37), the webhook secret injected into the receiver (DEC-36, FR-CFG-02b), the rejection of unsigned calls (FR-CFG-03), and the race check that spec 009 left here, now that two callers exist (FR-RUN-05). It is the last open item of PLAN.md Phase 1.

## Scope

**In:**

- A webhook path on the existing receiver that accepts a GitHub push delivery only with a valid signature for the configured secret (DEC-37).
- Starting a run for a push to the configured branch, through the same overlap check as the sweep (DEC-22); every other push (run branches, tags, other branches) and every other event starts nothing (DEC-03).
- The webhook secret: generated outside the repository and Terraform state, stored as a secret, injected into the receiver at start (DEC-36), readable by the receiver's account only (DEC-38).
- The CRM test bed's push webhook pointing at the receiver, with that secret (the CRM has no webhook today; spike 004's test webhook is already gone).
- One log line per webhook call, like the sweep's.
- Checks: a cold-start reply well under GitHub's 10-second limit, and two simultaneous signed deliveries starting at most one run that does work.

**Out:**

- The sweep path, its token check, and the hourly schedule: done by spec 009 and unchanged here.
- Retrying failed deliveries: GitHub does not retry, and the hourly sweep is the safety net (DEC-37).
- Rotating the webhook secret: a manual step (a new version, a new pin, an apply, DEC-36), documented but not automated.
- Parallel runs and passing a spec ID to the run (ND-07): later, BACKLOG.
- A GitHub App instead of a repository webhook: rejected by DEC-37.

## User scenarios

### S1 · A spec lands on main

The owner merges a pull request (or pushes) to the CRM's main branch, so that the kit picks up the new or changed spec without waiting for the hourly sweep.

1. GitHub sends a signed push delivery for `refs/heads/main` to the receiver.
2. The receiver checks the signature, finds no run going, and starts one.
3. GitHub records a successful delivery; the run starts within a minute of the push.

### S2 · A push while a run is going

1. A run is building a spec.
2. The owner merges another pull request to main.
3. The receiver checks the signature, finds the run going, starts nothing, and replies with success. The next hourly sweep (or the next push) picks up the waiting spec.

### S3 · A run pushes its own branch

1. A run pushes `autopilot/<ID>-…` to open its pull request; GitHub sends a push delivery for that branch.
2. The receiver checks the signature, sees the push is not for the configured branch, starts nothing, and replies with success.

### S4 · Someone else calls the webhook path

The receiver is reachable from the internet (DEC-37).

1. A caller posts to the webhook path with no signature, or a wrong one.
2. The receiver rejects the call, starts nothing, and logs the rejection.

## Requirements

- **R1** (FR-RUN-01) When a push delivery with a valid signature for the configured branch reaches the receiver, the receiver shall start a run unless one is going, so that a run starts within a minute of the push.
- **R2** (FR-RUN-05) When a valid push delivery for the configured branch arrives while an execution of the job is running or pending, the receiver shall start no execution and shall reply with success.
- **R3** When a delivery with a valid signature is not a push to the configured branch (a push to another branch or a tag, or any other event, including GitHub's ping), the receiver shall start no execution and shall reply with success (DEC-03).
- **R4** (FR-CFG-03) If a call to the webhook path does not carry a signature that is valid for the configured secret and the exact body received, then the receiver shall reject it, start no execution, and never reveal the expected signature or the secret (DEC-37).
- **R5** (FR-CFG-02b) The webhook secret shall reach the receiver only as an injected secret at start, readable by the receiver's account and no other service account; its value shall not be in the image, the repository, the Terraform state, or the receiver's plain configuration (DEC-36, DEC-38).
- **R6** (FR-RUN-05) When two valid push deliveries for the configured branch arrive at the same moment, at most one run that does work shall result.
- **R7** When the receiver is idle and scaled to zero, a valid push delivery shall get its reply within 5 seconds, well under GitHub's 10-second limit.
- **R8** For each call to the webhook path, the receiver shall write one line to Cloud Logging saying whether it started an execution (with its name), skipped (with the going execution's name), ignored the delivery (with its event and ref), rejected the call, or failed to reach the job (with the error, starting nothing).
- **R9** The CRM test bed shall have one push webhook, delivering push events to the receiver's webhook path with the configured secret.

## Acceptance criteria

- **AC-1** Given a delivery body and the configured secret, when the signature check is tested under `pytest` with a valid signature, no signature, a malformed one, one for another secret, and one for a changed body, then only the valid one is accepted, the others are rejected with no execution started, and no reply or log line contains the secret or the expected signature. (R4)
- **AC-2** Given valid deliveries under `pytest` against a fake of the job's API, when they are a push to the configured branch with no run going, the same with a pending and with a running execution, a push to a run branch, a push to a tag, a branch deletion, and a ping, then exactly one execution starts for the first and none for the others, each replies with success, and each writes the matching log line. (R1, R2, R3, R8)
- **AC-3** Given no run going on the deployed job, when a commit is pushed to the CRM's main branch, then GitHub records a successful delivery, exactly one new execution starts within 60 seconds of the push, and the receiver's log line names it. (R1, R8, R9)
- **AC-4** Given a run going on the deployed job, when a commit is pushed to the CRM's main branch, then GitHub records a successful delivery, no new execution starts, and the receiver's log line says it skipped and names the going execution. (R2, R8)
- **AC-5** Given the deployed receiver, when the webhook path is called with no signature and with a wrong one, then each call is rejected, no execution starts, and each rejection is logged. (R4, R8)
- **AC-6** Given the deployed project, when the receiver's configuration, the secret's access bindings, the Terraform state, the image, and the repository are read, then the webhook secret reaches the receiver only as a secret pinned to a numbered version, only the receiver's account among the service accounts can read it, and its value appears nowhere else. (R5)
- **AC-7** Given the receiver scaled to zero (no request for at least 20 minutes), when a valid signed push delivery is sent, then the reply arrives within 5 seconds, measured from the sender, on three cold starts: two pushes to another branch and one to the configured branch, which also starts a run. (R7)
- **AC-8** Given no run going on the deployed job, when two valid signed push deliveries for the configured branch are sent at the same moment, then at most one new execution starts, or, if a second one starts, it ends without changing the repository and without driving a spec. (R6)
- **AC-9** Given the CRM test bed, when its webhooks are listed, then exactly one delivers push events to the receiver's webhook path, it is active, and its last ping succeeded. (R9)

## Capability changes

| Row | Change | Requirements |
| --- | --- | --- |
| FR-RUN-01 | adds | R1 |
| FR-RUN-05 | modifies | R2, R6 |
| FR-CFG-02b | adds | R5 |
| FR-CFG-03 | adds | R4 |

## Open questions

## Changelog

- 2026-11-11 Created.
- 2026-11-11 Approved by the owner (via /jsdd:plan).
- 2026-11-11 Planning: R9 no longer removes spike 004's webhook (the CRM has none today); R5 and AC-6 say "no other service account", since the project owner can read every secret.
- 2026-11-11 Plan review: AC-7 also times one cold push to the configured branch, the path that reaches the job's API.
- 2026-11-11 Planned: plan.md and tasks.md (12 tasks), reviewed by sdd-reviewer (1 blocking and 9 other findings, all applied).
- 2026-11-11 Implementation started (plan approved by the owner).
- 2026-11-11 Verification round 1 found gaps; fixes approved, see verify-report.md.
- 2026-11-11 Amendment A1 planned from verification round 1: T13 to T17 for G1 to G4; reviewed by sdd-reviewer (3 findings, applied).
- 2026-11-11 Implementing amendment A1 (approved by the owner).
- 2026-11-11 Verified (round 2 converged) and closed; FR-RUN-01, FR-CFG-02b and FR-CFG-03 added and FR-RUN-05 modified in docs/capabilities/run.md and cfg.md.
