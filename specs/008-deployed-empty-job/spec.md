---
id: 008
title: "Deployed empty job"
type: feature
status: done
phase: 0
depends_on: ["007"]
refs: ["PLAN: Phase 0 / Foundations / Deployed empty job", "PLAN: Phase 0 / Exit criteria / the empty job is deployed on GCP", "PLAN: Phase 1 / Configured scheduled run (config, clone, empty exit, exit mapping)", "DEC-21", "DEC-25", "DEC-27", "DEC-28", "DEC-30", "DEC-35", "DEC-36", "DEC-38", "DEC-39", "DEC-40", "DEC-41", "FR-CFG-01", "FR-CFG-02", "FR-RUN-01b", "FR-RUN-03", "NFR-COST-01"]
updated: 2026-11-11
---

# 008 · Deployed empty job

## Problem

Spec 006 built the run image and proved it locally; spec 007 puts the cost guards and the Terraform setup in place. Nothing runs on GCP yet. This spec deploys the run as a scale-to-zero job in the `sdd-runtime` project, started every hour, pointed at the CRM test bed, with its test database next to it. It also runs the checks spike 005 left open that only a deployed job can answer: how long Cloud Run waits between the stop signal and the kill, whether the task ends while the database sidecar still runs, how long an empty run takes, and whether the test bed's build fits the machine size.

It is the second half of the PLAN.md Phase 0 foundation "Deployed empty job" and delivers the exit criterion "the empty job is deployed on GCP: the sweep starts it, it clones the CRM test-bed repo and exits". On the owner's choice it also brings forward from Phase 1 "Configured scheduled run" the one-repo configuration (FR-CFG-01), the hourly start (FR-RUN-01b, without the overlap check), the quick empty exit (FR-RUN-03), and the exit mapping of DEC-28, so that an hourly run with nothing to do counts as a success.

## Scope

**In:**

- The CRM test bed on its main branch with jsdd set up and a committed `specs/jsdd.yml` listing `manual` and `autopilot` modes and remote claims (DEC-21, DEC-27); confirmed, and added if missing.
- Building the run image in the cloud from this repository and storing it in a registry in europe-west1 that keeps the last 3 versions (DEC-39).
- The Claude setup token and the CRM's git token stored as secrets, pinned to numbered versions, with values added outside Terraform (DEC-36).
- Service accounts with the least privilege the job and the hourly start need (DEC-38).
- The job: europe-west1, 2 vCPU / 8 GiB, 0 retries, an 8-hour task timeout, the seven settings of DEC-41, and a PostgreSQL sidecar reached through `DB_URL` (DEC-28, DEC-30, DEC-35, DEC-40).
- An hourly schedule that starts the job directly (DEC-22 moves it behind the receiver later).
- The entrypoint's exit mapping (DEC-28): the runner's 0, 3 (nothing to do), and 4 (parked) become 0; every other code passes through unchanged.
- The deployed run is the real entrypoint: clone, the kit's runner with its doctor, and a real Claude session if the kit's queue has a spec (capped by DEC-20).
- Checks: the stop-signal gap, the sidecar's lifecycle (and the DEC-40 fallback if it fails), an empty run timed end to end, the test bed's build against the sidecar with wall time and peak memory, and the image's compressed size.

**Out:**

- The overlap check (FR-RUN-05) and moving the schedule behind the receiver: Phase 1 "Webhook-triggered run" (DEC-22). Until then, a second hourly start while a real run is going is possible; remote claims keep two runs off one spec (DEC-21).
- Printing the session stream and event log (DEC-29) and `jsdd claims` (DEC-34): Phase 1 "Run one spec with the kit's runner".
- Stop-signal handling for the Claude session (trap-and-wait or `tini -g`): Phase 1 "Run one spec"; this spec only measures the gap.
- Retuning DEC-20's caps and DEC-35's machine size from a real run: Phase 1 "Run one spec".
- Budget and spend cap: spec 007.

## User scenarios

### S1 · Deploy

The owner wants to deploy the job from this repository, so that every piece of it is reproducible and changed through code.

1. The owner adds the two secret values once, outside Terraform, following the documented steps.
2. The owner builds the image in the cloud and applies Terraform.
3. The job, its schedule, and its secrets exist; applying again changes nothing.

### S2 · An hourly run with nothing to do

The schedule wants to start a run every hour, so that specs are picked up without a human.

1. The schedule starts the job.
2. The run clones the CRM test bed, the kit's runner checks its setup and finds nothing to build.
3. The execution ends as a success within a minute, and its output is in Cloud Logging.

### S3 · An hourly run with a spec queued

1. The schedule starts the job; the kit's queue has a spec.
2. The kit's runner takes it through a real session, under the caps, with the database sidecar for the test bed's checks.
3. The execution ends as a success when the runner reports done, nothing to do, or parked, and as a failure otherwise.

### S4 · The checks

The owner wants the open facts about the deployed job measured, so that DEC-30, DEC-35, and DEC-40 rest on numbers.

1. The owner runs each probe and records its result in the spec's evidence.

## Requirements

- **R1** The CRM test bed's main branch shall have jsdd set up and a committed `specs/jsdd.yml` that lists the `manual` and `autopilot` modes and sets remote claims (DEC-21, DEC-27).
- **R2** The run image shall be built in the cloud from this repository and stored in a registry in europe-west1 that keeps the last 3 versions and deletes older ones (DEC-39).
- **R3** (FR-CFG-02) The job shall get the Claude setup token and the CRM's git token from stored secrets pinned to numbered versions, injected into its environment at start; no secret value shall be in the repository, the Terraform state, or the job's plain configuration (DEC-36).
- **R4** Each service account shall hold only the roles the job and the hourly start need: the job's account reads only its two secrets, and the schedule's account may only start this job (DEC-38).
- **R5** (FR-CFG-01) The job shall be configured with exactly one repository, branch, and git token: the CRM test bed and its main branch, with the model and caps of DEC-20 and DEC-33 (DEC-41).
- **R6** (NFR-COST-01) The job shall run in europe-west1 with 2 vCPU and 8 GiB for the run, 0 retries, and an 8-hour task timeout, and shall cost nothing while no execution runs (DEC-28, DEC-30, DEC-35).
- **R7** The job shall run a fresh PostgreSQL next to the run in each execution, which the run reaches through `DB_URL` (DEC-40).
- **R8** If the sidecar probe shows that a task does not end when the run exits while PostgreSQL still runs, then PostgreSQL shall move into the run image, started by the entrypoint and reached through the same `DB_URL`, and the sidecar shall be removed (DEC-40).
- **R9** (FR-RUN-01b) The schedule shall start the job once every hour.
- **R10** (FR-RUN-03) When the runner exits 0, 3, or 4, the entrypoint shall exit 0; when it exits with any other code, the entrypoint shall exit with that code unchanged (DEC-28).
- **R11** (FR-RUN-03) When the kit's queue has nothing to build, a run shall end as a successful execution within 60 seconds of starting, without changing the repository.
- **R12** When a run starts on the deployed job, the kit's unattended doctor shall pass, including its probe that pushes and deletes a claim ref with the CRM's git token (DEC-25, DEC-27).
- **R13** The deployed job's output shall be readable in Cloud Logging for each execution.

## Acceptance criteria

- **AC-1** Given the CRM test bed's main branch, when `specs/jsdd.yml` is read, then it lists `manual` and `autopilot` under modes and sets remote claims. (R1)
- **AC-2** Given a commit of this repository, when the documented cloud build runs, then the image is in the europe-west1 registry; and given four builds, the registry keeps the last 3. Recorded with the image's compressed size. (R2)
- **AC-3** Given the deployed job, when its configuration and the Terraform state are read, then both tokens come from secrets pinned to numbered versions and no token value appears in either, or in the repository. (R3)
- **AC-4** Given the deployed project, when the IAM bindings of the job's and the schedule's service accounts are listed, then they match R4 and nothing more. (R4)
- **AC-5** Given the deployed job, when its configuration is read, then it names the CRM test bed and main branch, the model and caps of DEC-20 and DEC-33, europe-west1, 2 vCPU / 8 GiB, 0 retries, an 8-hour timeout, the database sidecar (or, after R8, none), and `DB_URL`. (R5, R6, R7)
- **AC-6** Given a stub runner exiting 0, 1, 2, 3, 4, 5, 6, or 7, when the entrypoint runs in the image under `pytest`, then the container exits 0 for 0, 3, and 4 and with the same code for the others; and a missing setting still exits 78. (R10)
- **AC-7** Given an empty kit queue on the CRM, when the schedule's trigger is fired by hand, then the execution succeeds within 60 seconds of its start; the runner's output in Cloud Logging shows it reached the kit's queue and found nothing to do (exit 3, `nothing_to_do`) with no doctor FIX lines, which shows its unattended doctor, including the claim-ref probe, passed; and the CRM has no new branch or commit. Recorded with the execution's start and end times. (R9, R11, R12, R13)
- **AC-8** Given the deployed schedule, when its configuration is read and two hours pass, then it runs hourly and two executions were started by it. (R9)
- **AC-9** Given a probe job with a 2-minute timeout whose container logs when it gets the stop signal, when it times out, then the log shows the stop signal and the time to the kill is recorded. (DEC-30)
- **AC-10** Given a probe execution whose run exits while the database sidecar still runs, when it is watched, then either the task ends within a minute of the run's exit (the sidecar stays), or it does not and R8 is built: an execution with PostgreSQL inside the image then passes AC-11. Recorded with the timings. (R7, R8)
- **AC-11** Given a deployed execution running the CRM's `./mvnw -B verify` against the job's database, when it finishes, then the build passes and its wall time and peak memory are recorded against 8 GiB. (R6, R7)
- **AC-12** Given no execution running for an hour, when the project's Cloud Run billing for that hour is read, then the job cost nothing. Recorded. (R6)

## Capability changes

| Row | Change | Requirements |
| --- | --- | --- |
| FR-CFG-01 | adds | R5 |
| FR-CFG-02 | modifies | R3 |
| FR-RUN-01b | adds | R9 |
| FR-RUN-03 | adds | R10, R11 |
| NFR-COST-01 | modifies | R6 |

## Open questions

- Q: What does the deployed job run? A: The real entrypoint: clone, the kit's runner and doctor, and a real capped Claude session if a spec is queued. No separate empty mode. (owner, 2026-11-10)
- Q: Does this spec map the runner's exit codes (DEC-28)? A: Yes, brought forward from Phase 1, so empty hourly runs count as successes. (owner, 2026-11-10)
- Q: If the sidecar probe fails, is the DEC-40 fallback built now? A: Yes, as R8, conditional on the probe. (owner, 2026-11-10)
- Q: Split and deadline? A: Second of two specs after 007; done tonight. (owner, 2026-11-10)
- Q: AC-2's "4 builds keeps 3" and AC-12's idle-hour billing need Google's background cleanup and billing data, up to a day late. Close tonight? A: Yes, on what is visible tonight: the cleanup policy configuration, and the absence of always-on resources. A BACKLOG item re-checks both the next day. (owner, 2026-11-10)

## Changelog

- 2026-11-10 Created, with the owner's answers on the job's run, the exit mapping, and the sidecar fallback.
- 2026-11-10 Approved by the owner (via /jsdd:plan).
- 2026-11-10 Plan review: FR-RUN-03 reworded to "within a minute" to match R11; NFR-COST-01 says "no always-on database" to match R7 and DEC-40.
- 2026-11-10 Planned: plan.md and tasks.md (9 tasks), reviewed by sdd-reviewer.
- 2026-11-10 Implementation started (plan approved by the owner).
- 2026-11-11 AC-7 reworded with the owner: the doctor's pass is shown by the runner reaching the queue (exit 3) with no FIX lines, since a passing doctor prints nothing in JSON mode.
- 2026-11-11 Verified (round 1 converged) and closed; FR-CFG-01, FR-CFG-02, FR-RUN-01b, FR-RUN-03 and NFR-COST-01 merged into docs/capabilities/. AC-2 retention and AC-12 billing re-checked by the scheduled task on 2026-11-11 (owner's choice).
- 2026-11-11 Deferred evidence re-checked by the scheduled task: AC-2 (exactly the 3 newest images remain) and AC-12 (billable time only during executions) pass.
