---
id: 007
title: "Cost guards"
type: feature
status: done
phase: 0
depends_on: []
refs: ["PLAN: Phase 0 / Foundations / Deployed empty job (€20 budget with alerts, €18 Cloud Run spend cap, Terraform)", "PLAN: Phase 0 / Exit criteria / the €20 budget with alerts is set", "DEC-05", "DEC-39", "NFR-COST-01", "NFR-COST-02"]
updated: 2026-11-10
---

# 007 · Cost guards

## Problem

The runtime will spend real money on GCP as soon as the first job is deployed (spec 008). The cost limit is €20 a month for cloud infrastructure (DEC-05, P3), but nothing in the `sdd-runtime` project watches or stops spending today. A budget only sends alerts; it never stops a runaway job. A Cloud Run spend cap pauses Cloud Run jobs and services for the rest of the month once its amount is passed, and deletes nothing.

This spec puts both guards in place before anything spends money, and with them the infrastructure-as-code setup the rest of Phase 0 builds on: Terraform in this repository, with its state in a versioned bucket in the project (DEC-39). It is the first half of the PLAN.md Phase 0 foundation "Deployed empty job" and delivers the exit criterion "the €20 budget with alerts is set". It covers NFR-COST-02 (the budget and its alerts) and the stopping half of NFR-COST-01 (spend past the limit is cut off). The job itself, and the scale-to-zero half of NFR-COST-01, are spec 008.

## Scope

**In:**

- Terraform in this repository for the `sdd-runtime` GCP project, with its state in a versioned Cloud Storage bucket in that project, and the documented commands to set it up from a fresh laptop and apply it (DEC-39).
- A €20 monthly budget on the project that alerts at 50%, 90%, and 100% (DEC-05).
- A Cloud Run spend cap of about €18 a month on the project that pauses Cloud Run jobs and services once passed, deletes nothing, and lifts the next month (DEC-05).
- The APIs these need, enabled through Terraform.

**Out:**

- Artifact Registry, Cloud Build, secrets, IAM for the job, the job, and the hourly sweep: spec 008.
- The webhook receiver: Phase 1 "Webhook-triggered run".
- Stopping Claude usage: capped per run by DEC-20, not by GCP.
- Alerts to anything other than the billing account's default email recipients (Slack, Pub/Sub): BACKLOG "Next" if wanted.

## User scenarios

### S1 · Set up from scratch

The owner wants to stand up the project's infrastructure code from their laptop, so that every later piece of GCP infrastructure is created and changed from this repository.

1. The owner follows the documented setup: sign in, create the state bucket, initialise Terraform.
2. The owner applies Terraform; it reports what it created.
3. Applying again changes nothing.

### S2 · Spending passes a threshold

The owner wants to hear when the month's spend reaches half, most, and all of €20, so that they can act before the limit is hit.

1. Spend in the project passes 50%, 90%, or 100% of €20.
2. The billing account's recipients get an email for that threshold.

### S3 · A runaway

The owner wants Cloud Run to stop costing money once it passes about €18 in a month, even when nobody reads the alerts, so that the month stays under €20.

1. Cloud Run spend in the project passes the cap.
2. Cloud Run jobs and services in the project are paused until the next month; nothing is deleted.

## Requirements

- **R1** The project's GCP infrastructure shall be described as Terraform in this repository, with its state kept in a versioned Cloud Storage bucket in the project (DEC-39). Two exceptions are created by documented, re-runnable scripts in this repository: the state bucket itself, which must exist before Terraform starts, and the Cloud Run spend cap, which Terraform cannot create yet (DEC-42).
- **R2** The repository shall document how to set up and apply the infrastructure from a fresh checkout: the tools and their versions, signing in, creating the state bucket, and applying.
- **R3** When Terraform is applied a second time with no change in the repository, it shall report no changes.
- **R4** (NFR-COST-02) The project shall have a monthly budget of €20, scoped to the project, that emails the billing account's recipients when actual spend passes 50%, 90%, and 100%.
- **R5** (NFR-COST-01) The project shall have a monthly Cloud Run spend cap of about €18 that pauses the project's Cloud Run jobs and services once passed, deletes nothing, and lifts at the start of the next month.
- **R6** If the billing account's currency is not euros, then the budget and the spend cap shall be set to the equivalent of €20 and €18 in that currency, and the amounts shall be recorded.
- **R7** The repository and the Terraform state bucket's configuration shall hold no secret value.

## Acceptance criteria

- **AC-1** Given a clean checkout and the documented setup, when the owner runs the documented commands, then Terraform initialises with its state in the project's versioned bucket and applies without errors. Manual check, recorded with the apply output summary. (R1, R2)
- **AC-2** Given an applied project, when Terraform is planned again with no change, then it reports no changes. (R3)
- **AC-3** Given the applied project, when its billing budgets are listed, then one budget of €20 (or its recorded equivalent) is scoped to the project with thresholds at 50%, 90%, and 100% of actual spend. Recorded with the listing. (R4, R6)
- **AC-4** Given the applied project, when its spend caps are listed, then a Cloud Run spend cap of about €18 (or its recorded equivalent) is set on the project with the pause action. Recorded with the listing or a console screenshot. (R5, R6)
- **AC-5** Given the state bucket, when its settings are read, then object versioning is on. (R1)
- **AC-6** Given the repository and the Terraform state, when they are searched for token or key values, then none is found. (R7)

## Capability changes

| Row | Change | Requirements |
| --- | --- | --- |
| NFR-COST-01 | adds | R5 |
| NFR-COST-02 | adds | R4 |

## Open questions

- Q: Split "Deployed empty job" into specs? A: Two: this spec (Terraform setup and cost guards) first, so the guards exist before anything spends money, then 008 (the job). The few-days rule is not a reason to split; the deadline is tonight. (owner, 2026-11-10)
- Q: Which project and billing account? A: The existing personal project `sdd-runtime` (spike 005, Q10 and Q13: nothing else in it costs money) and its billing account. (owner, 2026-11-10)
- Can Terraform create a Cloud Run spend cap, or only the console? If only the console, AC-4 is a recorded manual step and the plan says so. (Researched in /jsdd:plan; Article 6.)

## Changelog

- 2026-11-10 Created, with the owner's answers on the split.
- 2026-11-10 Approved by the owner (via /jsdd:plan).
- 2026-11-10 Plan review: R1 names the two script-managed exceptions (state bucket, spend cap; DEC-42); NFR-COST-01 reworded to include the spend cap.
- 2026-11-10 Planned: plan.md and tasks.md (5 tasks), reviewed by sdd-reviewer.
- 2026-11-10 Implementation started (plan approved by the owner via /jsdd:implement).
- 2026-11-10 Verification round 1 found gaps; fixes approved, see verify-report.md.
- 2026-11-10 Amendment A1 planned from verification round 1 (T6, one Deviation).
- 2026-11-10 Amendment A1 implementation started (approved by the owner).
- 2026-11-10 Verified (round 2 converged) and closed; NFR-COST-01 and NFR-COST-02 merged into docs/capabilities/nfr-cost.md.
