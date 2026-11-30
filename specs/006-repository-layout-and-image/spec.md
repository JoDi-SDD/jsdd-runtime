---
id: 006
title: "Repository layout and image"
type: feature
status: done
phase: 0
depends_on: []
refs: ["PLAN: Phase 0 / Foundations / Repository layout and image", "PLAN: Phase 0 / Exit criteria / real jsdd auto run in a local container", "DEC-04", "DEC-16", "DEC-19", "DEC-27", "DEC-31", "DEC-32", "DEC-33", "FR-RUN-02", "FR-CFG-02"]
updated: 2026-11-10
---

# 006 · Repository layout and image

## Problem

Every run of the runtime is one container: it starts, clones the configured repository, calls the kit's headless runner, and exits. Spike 004 proved that chain with a throwaway image under `specs/004-headless-jsdd-run/prototype/`, and settled what the image holds (DEC-31, DEC-32). Nothing in the repository builds the real image yet, and nothing tests it. Without it, the "Deployed empty job" foundation has nothing to deploy, and the Phase 1 items have no entrypoint to extend.

This spec delivers the PLAN.md Phase 0 foundation "Repository layout and image": the image, its entrypoint, and `pytest` tests that run the entrypoint in the image against a stub `claude` (DEC-04). It also delivers the Phase 0 exit criterion "a real `jsdd auto run` has taken a one-task spec on a toy repo to a pull request in a local container", as a recorded manual check with the new image. It covers FR-RUN-02 (clone into a fresh workspace) and FR-CFG-02 (the run's tokens are injected at start, never in the image or the repository); the webhook secret is FR-CFG-02b, with the receiver.

## Scope

**In:**

- A repository layout for the image, its entrypoint, and its tests, with one documented command to build the image and one (`pytest`) to test it.
- The image contents settled in spike 004: Claude Code and the jsdd plugin baked in at pinned versions, `jsdd` callable before any session, the tools and test-bed toolchain of DEC-32, a non-root user, and a PID 1 that passes stop signals on (DEC-16, DEC-19, DEC-31, DEC-32).
- An entrypoint that checks its settings, clones the configured repository and branch, calls `jsdd auto run` under the cloud profile with the model and caps it is given (DEC-27, DEC-33), and exits with the runner's exit code unchanged.
- Building and testing locally with Docker.
- One real run with the built image on the owner's machine, taking a one-task spec to a pull request.

**Out:**

- Mapping the runner's exit codes for the job (DEC-28), printing the session stream and event log (DEC-29), and printing `jsdd claims` after a run (DEC-34): Phase 1 "Run one spec with the kit's runner".
- Building the image in Cloud Build, storing it in Artifact Registry, the PostgreSQL sidecar, and anything on GCP (DEC-35 to DEC-40): Phase 0 "Deployed empty job".
- Per-spec git authorship (DEC-17); the entrypoint uses the bot identity from spike 004: Phase 1 "Push a branch and open a pull request".
- Passing a chosen spec ID to the runner: ND-07 (parallel runs). The runner takes the first spec in the kit's queue (P2).
- The webhook receiver: Phase 1 "Webhook-triggered run".

## User scenarios

### S1 · Build and test the image

The owner wants to build the image and run its tests on their Mac, so that a change to the image or entrypoint is checked before it is deployed.

1. The owner runs the documented build command; the image builds for the platform Cloud Run uses.
2. The owner runs `pytest`; the tests start containers from the image with a stub `claude` and check the tools, the user, the signal handling, the clone, the runner call, and the exit codes.
3. No Claude usage and no real repository are needed.

### S2 · A run

The job (later on Cloud Run, today a local `docker run`) wants to run the kit once against the configured repository, so that the first spec in the kit's queue moves forward.

1. The container starts with the repository, branch, tokens, model, and caps in its environment.
2. The entrypoint checks that every setting is there, clones the repository and branch into a fresh workspace, and calls the kit's runner.
3. The container exits with the runner's exit code.

### S3 · Stopping a run

The platform wants to stop a container (a timeout, or the owner), so that it ends within the grace period instead of waiting to be killed.

1. The platform sends a stop signal.
2. The signal reaches the running process and the container exits before the grace period runs out.

## Requirements

- **R1** The image shall contain Claude Code and the jsdd plugin at versions pinned in the repository, and neither shall update itself at run time (DEC-19, DEC-31).
- **R2** The image shall make `jsdd` callable by the entrypoint before any Claude session starts, from the same plugin copy the Claude session loads (DEC-31).
- **R3** The image shall contain the tools listed in DEC-32 and the test bed's toolchain (DEC-32).
- **R4** The entrypoint shall run as a non-root user, and that user shall not be able to change the baked plugin copy (DEC-16, DEC-31).
- **R5** When the container receives a stop signal, the image shall pass it to the running process, so that the container exits before the platform's grace period ends (DEC-32).
- **R6** (FR-CFG-02) The image and the repository shall hold no secrets; the Claude token and the git token reach the container only through its environment at start.
- **R7** (FR-RUN-02) When the container starts, the entrypoint shall clone the configured repository and branch into a fresh workspace, with the bot git identity.
- **R8** When the clone is ready, the entrypoint shall call the kit's runner under the cloud profile, with bypassed permissions and the model, budget cap, and turn cap from its environment, and shall add no spec choice, filtering, or claiming of its own (DEC-27, DEC-33, P2).
- **R9** When the runner exits, the entrypoint shall exit with the runner's exit code unchanged.
- **R10** If a required setting (repository, branch, Claude token, git token, model, budget cap, turn cap) is missing, then the entrypoint shall exit non-zero before cloning, with a message that names the missing setting and not its value.
- **R11** The repository shall build the image with one documented command, for the platform Cloud Run runs on, and `pytest` shall run the image tests.

## Acceptance criteria

- **AC-1** Given the built image, when its tool versions are read in a container, then Claude Code and jsdd report exactly the versions pinned in the repository, and Claude Code's auto-updater is off. (R1)
- **AC-2** Given a container from the image, when the entrypoint's user looks up `jsdd`, then it resolves to the real `bin/` of the baked plugin copy (not a symlink), and that user cannot create or change a file in the plugin copy. (R2, R4)
- **AC-3** Given a container from the image, when the tools of DEC-32 and the test bed's toolchain are called, then each one runs. (R3)
- **AC-4** Given a container from the image, when the entrypoint's user is read, then it is not root. (R4)
- **AC-5** Given a container whose entrypoint is waiting on a long-running stub, when it is stopped with a 10-second grace period, then it exits within that period with the code of a terminated process, not a killed one. (R5)
- **AC-6** Given the built image, when its configuration, its build history, and its files are searched for the test token values, then none is found, and no file in the repository holds a token. (R6)
- **AC-7** Given a test repository with a known branch head, when the container runs, then the workspace is a fresh clone of that branch at that head, and git in it uses the bot identity. (R7)
- **AC-8** Given a test repository with a spec queued for the runner and a stub `claude` that records its arguments, when the container runs, then the runner ran under the cloud profile and the stub received bypassed permissions and the configured model, budget cap, and turn cap, and no spec ID was passed by the entrypoint. (R8)
- **AC-9** Given a test repository with nothing queued, when the container runs, then it exits with the runner's "nothing to do" code; and given a stub `claude` that fails, when the container runs, then it exits with the runner's non-zero code. (R9)
- **AC-10** Given each required setting left out in turn, when the container runs, then it exits non-zero before any clone, and its output names the missing setting and shows no token value. (R10)
- **AC-11** Given a clean checkout, when the documented build command runs and then `pytest`, then the image builds for the platform Cloud Run runs on and every test passes. (R11)
- **AC-12** Given the built image, a database next to it as in spike 004, real tokens, and a one-task spec queued on the CRM test bed (or a toy repository), when the container runs once, then the runner exits 0 with `outcome: done`, a pull request is open for the run branch, and the session's start event lists the baked jsdd version from the plugin copy with no plugin errors. Manual check, recorded with the PR link and cost. (R1, R2, R7, R8, R9)

## Capability changes

| Row | Change | Requirements |
| --- | --- | --- |
| FR-RUN-02 | adds | R7 |
| FR-CFG-02 | adds | R6 |

## Open questions

- Q: How much does the entrypoint do in this spec? A: Check settings, clone, call `jsdd auto run`, and pass its exit code through. Exit mapping (DEC-28), log printing (DEC-29), and the claims report (DEC-34) stay in Phase 1 "Run one spec with the kit's runner". (owner, 2026-11-10)
- Q: Does this spec prove a real run to a PR with the new image? A: Yes, as a recorded manual check (AC-12); it delivers the Phase 0 exit criterion. (owner, 2026-11-10)
- Q: Where is the image built? A: Locally with Docker. Cloud Build and Artifact Registry belong to "Deployed empty job". (owner, 2026-11-10)
- Q: Where do the `pytest` tests run the entrypoint? A: Inside containers from the built image, so they check the real tools, PATH, user, and signal handling; Docker must be running. (owner, 2026-11-10)

## Changelog

- 2026-11-10 Created.
- 2026-11-10 Clarified with the owner: entrypoint scope, real run as a manual check, local Docker build, tests inside the image.
- 2026-11-10 Approved by the owner (via /jsdd:plan).
- 2026-11-10 Plan review: FR-CFG-02 split in docs/requirements.md; this spec covers the run's tokens (FR-CFG-02), the webhook secret moves to FR-CFG-02b with the receiver.
- 2026-11-10 Planned: plan.md and tasks.md (9 tasks), reviewed by sdd-reviewer.
- 2026-11-10 Implementation started (plan approved by the owner via /jsdd:implement).
- 2026-11-10 Verification round 1 found gaps; fixes approved, see verify-report.md.
- 2026-11-10 Amendment A1 planned from verification round 1 (T10, T11), reviewed by sdd-reviewer.
- 2026-11-10 Amendment A1 implementation started (approved by the owner via /jsdd:implement).
- 2026-11-10 Verification round 2 found gaps; fixes approved, see verify-report.md.
- 2026-11-10 Amendment A2 planned from verification round 2 (Deviation only, no tasks).
- 2026-11-10 Verified (round 3 converged) and closed; FR-RUN-02 and FR-CFG-02 merged into docs/capabilities/.
