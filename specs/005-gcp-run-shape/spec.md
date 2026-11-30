---
id: 005
title: "GCP run shape"
type: spike
status: done
phase: 0
depends_on: []
refs: ["BACKLOG: Spikes / GCP run shape", "PLAN: Phase 0 / GCP run shape", "ND-01", "ND-04", "ND-06", "DEC-05", "DEC-20", "DEC-22", "DEC-30"]
updated: 2026-11-10
---

# 005 · GCP run shape

<!--
A spike answers questions and settles decisions; it does not ship production code. Run it with /jsdd:spike 005:
the spike-researcher agent prepares a briefing and questions, you answer and add information over as many sessions
as it takes, and everything learned is recorded here. Prototypes are throwaway and live under specs/005-*/prototype/.
Progress counts the checkboxes in Goal questions, Questions for you, and Deliverables.
-->

## Inbox

<!-- Drop notes, links, constraints, or decisions here at any time, in any form. The next /jsdd:spike session moves them into the Log and Findings and clears this section. -->

## Why

<!-- The decision this spike unblocks, and the BACKLOG.md MVP items it settles. -->

The runtime needs a concrete shape on GCP before the "Deployed empty job" and "Webhook-triggered run" MVP items can be built. ND-01 proposes a Cloud Run service as a scale-to-zero receiver, a Cloud Run Job for each run, and Cloud Scheduler for the hourly sweep; ND-04 proposes Secret Manager values exposed as env vars; ND-06 proposes a repository push webhook signed with a shared secret. This spike checks that shape against the €20/month infrastructure budget (DEC-05), the one-run-at-a-time check (DEC-22), and the timeout margin the runner needs (DEC-30), and sets the run cap values that DEC-20 left open. Settles **ND-01**, **ND-04** and **ND-06**.

## Goal questions

<!-- What the spike must answer, from BACKLOG.md. Ticked once Findings answers it completely. -->

- [x] **G1** Can a Cloud Run Job run a full plan → implement → verify within its task timeout, and what CPU and memory does it need? What does a typical month cost against the €20 budget (DEC-05)?
- [x] **G2** How does a GitHub push webhook reach a scale-to-zero receiver (Cloud Run service), how does the receiver check the signature, and how does it start a job execution only when none is running (DEC-22)?
- [x] **G3** How do the Claude setup token, the CRM repo's git token, and the webhook secret reach the job and the receiver without being in the image or the repo?
- [x] **G4** What is the minimum IAM (which service account may start the job), and how are the €20 budget and its alerts set up?
- [x] **G5** What values do the run caps take (`wall_time_hours`, `--max-budget-usd`, `--max-turns`; DEC-20), and what task timeout leaves a safe margin above `wall_time_hours` (DEC-30)? When a Cloud Run Job hits its timeout, does the container get a stop signal first, and how long before it is killed?
- [x] **G6** How does the run get the test bed's database and toolchain on Cloud Run (DEC-32)? Options include a PostgreSQL sidecar container in the job, or a small Cloud SQL instance, compared on cost against the €20 budget. The image carries Java 25 for sample-crm: is that one image per test bed until packaging? (Added from spike 004.)

## Briefing

<!-- Prepared by the spike-researcher agent: what the repository and current docs already say, with sources. -->

### G1 · Run fits a Cloud Run Job; size and monthly cost

- Known: one short-lived job per run, scale to zero, no GKE or database, €20/month for GCP only (DEC-03, DEC-05, P3); 0 retries (DEC-28); one run at a time (DEC-10).
- Known: kit `wall_time_hours` defaults to 4, range 1–24 (spike 001, Briefing G3).
- Known: the image needs bash, git, jq, python3, `gh`, Claude Code and jsdd, and runs as a non-root user (spike 001 Findings; DEC-16, DEC-19).
- Suggested, not decided: ND-01 option (a) at about €0–3/month.
- Fact: task timeout can be up to 168 h, so a 4 h wall time doubled to 8 h fits easily.
- Estimate (researcher's arithmetic, Tier 1 list prices): a 1.5 h run on 2 vCPU / 4 GiB ≈ $0.20. 20 runs + ~730 empty hourly sweeps (1-minute minimum each) ≈ $1.5/month after the free tier. At 8 vCPU / 32 GiB the same 20 runs ≈ $18. Machine size is the cost lever.
- Unknown: real run length, peak memory, what the CRM repo's tests need. The container disk is in memory, so the clone and dependencies count toward the memory limit.

### G2 · Webhook → receiver → one job execution

- Known: a push to the configured branch reaches a receiver that sleeps when idle and starts a run within a minute (DEC-03, FR-RUN-01). The receiver rejects unsigned calls (FR-CFG-03), keeps no state, never touches the repo (constitution, Architecture checklist).
- Known: receiver and sweep both check for a running execution before starting one (DEC-22).
- Suggested: repository webhook with a shared secret (ND-06); later the receiver becomes a one-instance dispatcher (ND-07).
- Fact: GitHub can't authenticate to Google, so the receiver must be public; Cloud Run recommends `--no-invoker-iam-check`. The signature check is the only gate.
- Fact: the receiver reads the job's `latestCreatedExecution.completionStatus`; if `EXECUTION_RUNNING` or `EXECUTION_PENDING` it does nothing, otherwise it calls `jobs:run` without waiting.
- **Gap:** the documented Cloud Scheduler setup POSTs straight to `jobs/JOB:run`, skipping the receiver's check. To honour DEC-22 the sweep must go through the receiver, or the check must also live in the entrypoint.
- **Gap:** max instances "can be exceeded for a brief period", so a cap of 1 doesn't fully stop two near-simultaneous webhooks both starting a run. Remote claims still stop both taking the same spec (exit 6).
- Unknown: whether a cold start plus two API calls fits GitHub's 10 s reply limit (probably; not measured).

### G3 · Secrets

- Known: the Claude setup token (`CLAUDE_CODE_OAUTH_TOKEN`), the CRM fine-grained PAT (DEC-25) and the webhook secret are injected, never in image or repo (FR-CFG-02).
- Suggested: Secret Manager values as env vars on the job and the receiver (ND-04).
- Fact: an env-var secret is resolved once at container start, and a container whose secret can't be read doesn't start; a mounted secret is re-read on every file read. Google recommends pinning env-var secrets to a version.
- Fact: three secrets at the expected read volume stay inside the free tier (6 versions, 10,000 reads/month); estimate ~750 job starts × 2 secrets plus receiver starts.
- Known risk: under `bypassPermissions` the Claude session can read these env vars (spike 001 Q5).

### G4 · Minimum IAM and the €20 budget

- Known: €20 budget on the project, alerts at 50/90/100%; alerts only (DEC-05, NFR-COST-02).
- Fact: one service account per part:
  - Job: only `roles/secretmanager.secretAccessor` on its two secrets.
  - Receiver: `secretAccessor` on the webhook secret + `roles/run.jobsExecutor` on the job (run and cancel). Reading execution status needs `run.jobs.get` / `run.executions.list`, which come with `roles/run.viewer`.
  - `roles/run.jobsExecutorWithOverrides` only once the receiver passes a SPEC_ID (ND-07). `roles/run.developer` is broader than needed.
- Fact: Cloud Billing spend caps for Cloud Run: one project, one service, monthly; pause all Cloud Run jobs and services once estimated cost passes 100%, delete nothing, lift next month. GA per release notes (2026-10-13); enforcement not instant.
- Unknown: whether a GCP project and billing account exist, and the billing currency.

### G5 · Run caps, task timeout, stop signal

- Known: three caps — kit `wall_time_hours`, `--max-budget-usd`, `--max-turns` as a high backstop (DEC-20). Task timeout ≥ 2× `wall_time_hours` (DEC-30). The kit has no stop-signal handling yet, so a killed container loses unpushed work and leaves its claim (DEC-30, kit request).
- Fact: on timeout or cancel Cloud Run sends SIGTERM, then SIGKILL ~10 s later. Claude Code exits 143 on SIGTERM (spike 001).
- Fact: with a subscription setup token, `--max-budget-usd` caps Claude Code's own list-price estimate, not a bill; it can overshoot by one response plus running subagents.
- Unknown: actual values. No published per-run figure; the only one is ~$13 per active developer-day for enterprise users.

### Researched

- Cloud Run Jobs task timeout: default 10 min, max 168 h (12 h GPU); per attempt when retries are on ([task timeout](https://docs.cloud.google.com/run/docs/configuring/task-timeout), 2026-11-10).
- Timeout/cancel → SIGTERM, ~10 s, SIGKILL. Filesystem is in memory with no size limit; heavy writes can crash the container ([container contract](https://docs.cloud.google.com/run/docs/container-contract), 2026-11-10).
- Jobs: 1–8 vCPU. Memory per CPU: 1 vCPU 0.5–4 GiB, 2 vCPU 0.5–8 GiB, 4 vCPU 2–16 GiB, 8 vCPU 4–32 GiB ([CPU](https://docs.cloud.google.com/run/docs/configuring/jobs/cpu), [memory](https://docs.cloud.google.com/run/docs/configuring/jobs/memory-limits), 2026-11-10).
- Retries: default 3, range 0–10; 0 = runs once ([max retries](https://docs.cloud.google.com/run/docs/configuring/max-retries), 2026-11-10).
- Jobs pricing Tier 1: $0.000018/vCPU-s, $0.000002/GiB-s, whole run billed, 1-minute minimum. Free tier per billing account: 240,000 vCPU-s and 450,000 GiB-s/month. Tier 2 CPU $0.0000216. From search snippets of the [pricing page](https://cloud.google.com/run/pricing) (doesn't render when fetched); confirm in the console calculator. Unclear whether the free tier counts outside us-central1.
- Tier 1 Europe: europe-north1, europe-north2, europe-southwest1, europe-west1, europe-west4, europe-west8, europe-west9. Frankfurt, London, Zurich, Warsaw, Berlin, Turin are Tier 2 ([locations](https://docs.cloud.google.com/run/docs/locations), 2026-11-10).
- Job has `latestCreatedExecution.completionStatus` and `executionCount`; Execution has `runningCount` and `completionTime` (unset while running). Listing executions needs `run.executions.list`, no filter parameter ([Job](https://docs.cloud.google.com/run/docs/reference/rest/v2/projects.locations.jobs), [Execution](https://docs.cloud.google.com/run/docs/reference/rest/v2/projects.locations.jobs.executions), 2026-11-10).
- Start: `POST .../jobs/JOB:run`, optional `overrides` (`containerOverrides` args/env, `taskCount`, `timeout`) ([execute jobs](https://docs.cloud.google.com/run/docs/execute/jobs), 2026-11-10).
- Jobs get `CLOUD_RUN_JOB`, `CLOUD_RUN_EXECUTION`, `CLOUD_RUN_TASK_ATTEMPT` env vars (container contract).
- IAM: `run.invoker` = run jobs and invoke services; `run.jobsExecutor` = run and cancel; `run.jobsExecutorWithOverrides` adds `runWithOverrides`; `run.viewer` = executions get/list; `run.developer` = all of these ([IAM roles](https://docs.cloud.google.com/run/docs/reference/iam/roles), 2026-11-10).
- Public service: `--no-invoker-iam-check` preferred over granting `allUsers` invoker; works under domain-restricted-sharing ([public access](https://docs.cloud.google.com/run/docs/authenticating/public), 2026-11-10).
- Service max instances default 100; limit "can be exceeded for a brief period" ([max instances](https://docs.cloud.google.com/run/docs/configuring/max-instances), 2026-11-10).
- Cloud Scheduler POSTs to `jobs:run` with an OAuth service account ([jobs on schedule](https://docs.cloud.google.com/run/docs/execute/jobs-on-schedule)). 3 free jobs per billing account, then $0.10/job/31 days; runs free ([pricing](https://cloud.google.com/scheduler/pricing), 2026-11-10).
- Secret Manager: env var resolved at start vs mounted file re-read on every read; job SA needs `secretAccessor`; regional secrets unsupported ([job secrets](https://docs.cloud.google.com/run/docs/configuring/jobs/secrets)). Free: 6 active versions, 10,000 reads/month; then ~$0.06/version-month, $0.03/10,000 reads ([pricing](https://cloud.google.com/secret-manager/pricing), 2026-11-10).
- Artifact Registry 0.5 GiB free, then ~$0.10/GiB-month; Cloud Build 2,500 free build-minutes/month; Cloud Logging 50 GiB free per project ([free features](https://docs.cloud.google.com/free/docs/free-cloud-features), 2026-11-10).
- Budgets only alert; defaults 50/90/100% of actual or forecast spend, emailed to billing admins/users; can notify Pub/Sub, used by the "disable billing" recipe, which warns resources "might be irretrievably deleted" ([budgets](https://docs.cloud.google.com/billing/docs/how-to/budgets), [disable billing](https://docs.cloud.google.com/billing/docs/how-to/disable-billing-with-notifications), 2026-11-10).
- Spend cap budgets: one project, one service (Cloud Run eligible), monthly; pause services (5xx) and jobs above 100%, delete nothing, lift next month, alert 50/80/100% ([spend caps](https://docs.cloud.google.com/billing/docs/how-to/budgets-spend-caps), 2026-11-10).
- GitHub `X-Hub-Signature-256` = `sha256=` + HMAC-SHA256 hex of the raw body with the secret; compare in constant time ([validating deliveries](https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries), 2026-11-10).
- GitHub needs a 2XX within 10 s or the delivery fails; failed deliveries are **not** retried automatically, only redelivered by hand ([best practices](https://docs.github.com/en/webhooks/using-webhooks/best-practices-for-using-webhooks), [failed deliveries](https://docs.github.com/en/webhooks/using-webhooks/handling-failed-webhook-deliveries), 2026-11-10). The hourly sweep is the safety net.
- `--max-budget-usd` checks Claude Code's client-side list-price estimate, counts subagents, can be passed by one response (behaviour since v2.1.217). `--max-turns` has no default; a turn is one model response with tool calls, plus one for the final reply ([CLI reference](https://code.claude.com/docs/en/cli-reference), [agent loop](https://code.claude.com/docs/en/agent-sdk/agent-loop), 2026-11-10).
- For subscribers the cost figure "isn't relevant for billing purposes"; enterprise average ~$13 per active developer-day, under $30 for 90% ([costs](https://code.claude.com/docs/en/costs), 2026-11-10).

### G6 · Test bed's PostgreSQL and toolchain (added after spike 004)

- Known: sample-crm is Java 25 / Spring Boot 4.1.1; `./mvnw verify` needs Testcontainers (no Docker socket on Cloud Run) or a PostgreSQL at `DB_URL`. Locally it passed in 48 s with `postgres:18-alpine` next to it (spike 004 Log; DEC-32). In spike 004 the owner answered "PostgreSQL runs as a second container reached through `DB_URL`, as the CRM's CI does". The prototype image (`debian:bookworm-slim` + `temurin-25-jdk`) is ~0.9 GB uncompressed.
- Known: an always-on Cloud SQL instance breaks DEC-05 ("no GKE or database") and P3 (idle scales to zero). Cloud SQL would also add `roles/cloudsql.client` to DEC-38.
- Options (researcher's arithmetic, Tier 1 prices, ~20 runs × 1.5 h + hourly sweeps):
  - (a) Postgres inside the run image, started by the entrypoint only when there is work: no extra machine, ≈ $2–3/month; image +60–100 MB; Postgres version tied to the image.
  - (b) Sidecar `postgres:18-alpine` with its own ~1 vCPU / 1 GiB: ≈ +$2–3/month, total ≈ $5–6; DB image set in Terraform; started on every empty sweep too; one lifecycle unknown (below).
  - (c) Cloud SQL db-f1-micro (Enterprise, shared core): ≈ $9.4/month always on (≈ $12–13 total); stopped, ≈ $2+ for storage and IP, minutes to start, broader IAM; one database shared across runs (leftover rows, migrations, ND-07 collisions); breaks DEC-05 and P3.
  - (d) Embedded (zonky, H2) means changing sample-crm's tests; not a runtime-only change.
- Unknown (docs silent, needs a try): does a job task end when the main container exits while the Postgres sidecar still runs? If not, every run sits to the 8 h timeout and fails. Also whether `dependsOn` + startup probe is enforced for jobs, and how CPU/memory sum across containers.
- Machine recheck: the JVM takes 25% of the container limit by default, so Maven + Surefire ≤ ~4 GiB at 8 GiB; plus Claude Code ~0.5–1 GiB, Postgres ~0.2–0.5 GiB, files (clone, `~/.m2`, `target/`, PG data, all in RAM) ~0.5–1.5 GiB ≈ 5–7 GiB. Plausibly fits 8 GiB with little room; measure.
- One image per test bed costs cents on GCP: a compressed JDK image ~300–450 MB (2–3 versions pass the 0.5 GiB Artifact Registry free tier; ~$0.10/GiB-month after), builds take minutes of the 2,500 free. A keep-last-N cleanup policy holds it down.

### Researched (G6)

- Sidecars on Cloud Run jobs are GA (2025-04-02): up to 10 containers per instance, shared network namespace (localhost), shared in-memory volumes ([create jobs](https://docs.cloud.google.com/run/docs/create-jobs), [release notes](https://docs.cloud.google.com/run/docs/release-notes), 2026-11-10).
- Containers without dependencies start first and together; ordered start needs startup health checks; the gcloud example is still `gcloud beta` ([containers for jobs](https://docs.cloud.google.com/run/docs/configuring/jobs/containers), 2026-11-10).
- Known issues: "`dependsOn` … for multi-container Cloud Run instances is non-functional" (unclear whether it covers jobs); built-in Cloud SQL connections aren't supported for multi-container jobs; job tasks "might be spuriously marked as retried", Google recommends `--max-retries` ≥ 3 until fixed ([known issues](https://docs.cloud.google.com/run/docs/issues), 2026-11-10).
- Job startup probes: TCP/HTTP/gRPC; `failureThreshold × periodSeconds` ≤ 600 s ([job health checks](https://docs.cloud.google.com/run/docs/configuring/jobs/healthchecks), 2026-11-10).
- Container contract: per-container CPU/memory limits (default 1 vCPU / 512 MiB each); SIGTERM goes to all containers; jobs "run until the container instance exits"; nothing on sidecars outliving main; no privileged/setuid, but a container may start as root and `su` ([container contract](https://docs.cloud.google.com/run/docs/container-contract), 2026-11-10).
- Job in-memory volumes: default size half the total memory; writes count against the writing container ([in-memory volumes](https://docs.cloud.google.com/run/docs/configuring/jobs/in-memory-volume-mounts), 2026-11-10).
- Terraform `google_cloud_run_v2_job` supports per-container `depends_on`, `startup_probe.tcp_socket`, and `empty_dir` with `medium = "MEMORY"` ([provider docs](https://raw.githubusercontent.com/hashicorp/terraform-provider-google/main/website/docs/r/cloud_run_v2_job.html.markdown), 2026-11-10).
- Cloud Run can pull public Docker Hub images directly; Google recommends an Artifact Registry remote repository ([deploying](https://docs.cloud.google.com/run/docs/deploying), 2026-11-10).
- Cloud SQL: shared-core is Enterprise only, outside the SLA; POSTGRES_18 available; gcloud defaults to Enterprise Plus for PG ≥ 16 ([instance settings](https://docs.cloud.google.com/sql/docs/postgres/instance-settings)). db-f1-micro ≈ $7.67/month, SSD $0.17/GiB-month (third-party, [bytebase](https://www.bytebase.com/dbcost/cloudsql-pricing/)); stopped instances still pay storage and IP ([start/stop](https://docs.cloud.google.com/sql/docs/mysql/start-stop-restart-instance)). Java needs the Cloud SQL Java Connector or Auth Proxy; SA needs `roles/cloudsql.client` ([connect from Cloud Run](https://docs.cloud.google.com/sql/docs/postgres/connect-run)), all 2026-11-10.
- PGDG apt publishes `postgresql-18` for bookworm amd64/arm64 ([postgresql.org](https://www.postgresql.org/download/linux/debian/), 2026-11-10).
- JVM is container-aware, `MaxRAMPercentage` 25% by default; whether JDK 25 changed it is unconfirmed — check in the image.

## Questions for you

<!-- Prepared by the agent, highest impact first; each says which goal questions it serves, why it matters, the options, and a suggested answer. Ticked when answered or skipped. -->

- [x] **Q1** (G1) What does the CRM test bed need to build and run its tests: language/runtime, a database or other service, a browser? Cloud Run containers can't start other containers, so Postgres or browser tests change the image, memory, and maybe the service. Suggested: none (only you know).
- [x] **Q2** (G5) Which Claude plan does the setup token belong to (Pro, Max 5x, Max 20x, Team)? Runs draw on the plan's 5-hour and weekly limits, which bounds `--max-budget-usd` and runs per day. Suggested: none.
- [x] **Q3** (G2, G4) Where does the hourly sweep's "is a run already going?" check happen: Scheduler calls the receiver (OIDC token, same check) / the entrypoint checks and exits 0 (job also needs `run.viewer`) / both. Suggested: sweep goes through the receiver, where DEC-22 and the checklist put the check and ND-07's dispatcher grows from.
- [x] **Q4** (G5, G1) `wall_time_hours`: 2 / 4 (kit default) / 6. Suggested: 4 h with an 8 h task timeout until measured runs exist; a run hitting the limit costs under $2.
- [x] **Q5** (G5) `--max-budget-usd` per run (Claude Code's list-price estimate): $5 / $15 / $30. Suggested: $15, near the published ~$13/day average; tune after a measured run.
- [x] **Q6** (G5) `--max-turns` backstop: 300 / 500 / 1000. Suggested: 500, later ~3× the turns of a measured run.
- [x] **Q7** (G1) Machine size per run: 2 vCPU / 4 GiB, 2 vCPU / 8 GiB, 4 vCPU / 16 GiB. Suggested: 2 vCPU / 8 GiB (disk lives in RAM; still a few euros a month).
- [x] **Q8** (G4) Past €20, only email (DEC-05 today) or also a Cloud Run spend cap that pauses jobs and the receiver until next month? Suggested: alerts + spend cap at about €18.
- [x] **Q9** (G1) Region: europe-west1 Belgium / europe-west4 Netherlands / europe-north1 Finland / other. Suggested: europe-west1 (Tier 1, every service needed).
- [x] **Q10** (G4) Existing GCP project and billing account? Personal account or company org? Sets budget email recipients, currency, and whether org policies block a public receiver. Suggested: a new project just for sdd-runtime.
- [x] **Q11** (G2, G3, G4) Set up GCP with a checked-in `gcloud` script or Terraform? Suggested: `gcloud` script; Terraform later for packaging.
- [x] **Q12** (G1) Where is the image built: local `docker build` + push / Cloud Build / GitHub Actions? Suggested: Cloud Build from the gcloud script (no local Docker, free at this volume).
- [x] **Q13** (G4, G1) Your existing personal project: what else runs in it, does it already have a budget, and which currency is its billing account in? The €20 budget (DEC-05) and a Cloud Run spend cap (Q8) cover the whole project, so other workloads would share them. Suggested: keep the project only if nothing else meaningful runs in it.
- [x] **Q14** (G4) Terraform keeps a "state" file recording what it created. Where does it live: a Cloud Storage bucket in the same project (cents a month, works from any machine) / a local file on your Mac (gitignored, lost with the laptop)? Suggested: a Cloud Storage bucket with versioning.
- [x] **Q15** (G3) Secrets as env vars on the job and receiver, each pinned to a numbered version (ND-04's suggestion; Google's recommendation), or mounted as files? Env vars are read once at start, so rotating a secret means a new version plus a redeploy. Suggested: env vars, pinned versions.

- [x] **Q16** (G6) Where does the test database run: inside the run image (entrypoint starts it) / sidecar container / Cloud SQL? Suggested: sidecar if the lifecycle probe shows the job ends cleanly when main exits, else inside the image.
- [x] **Q17** (G6) If the sidecar keeps the job waiting after main exits: a "done"-file workaround in the sidecar, or switch to Postgres in the image? Suggested: switch (less code, DEC-07).
- [x] **Q18** (G6, G1) Job size with Postgres: keep 8 GiB total / main 2 vCPU 8 GiB + sidecar slice / 4 vCPU 16 GiB? Suggested: main 8 GiB plus a small Postgres slice if sidecar; retune after the measured run.
- [x] **Q19** (G6) Accept for v0 that the run image is built for sample-crm (Java 25 baked in), general approach left to packaging? Suggested: accept.
- [x] **Q20** (G6, G1) Pre-fill sample-crm's Maven cache (`~/.m2`) in the image, or download fresh each run? Suggested: fresh until measured.
- [x] **Q21** (G6) Throwaway test-DB user/password: plain job env (Terraform) or Secret Manager? Suggested: plain env; only the run can reach it.
- [x] **Q22** (G6) Java memory options: runtime sets `JAVA_TOOL_OPTIONS` / the CRM repo sets them / leave defaults? Suggested: defaults until the measured run, then fix in the repo.
- [x] **Q23** (G1, side issue) Google's known bug can mark a successful job task as "retried"; it recommends ≥ 3 retries. Keep DEC-28's 0 retries? Suggested: keep 0 (a false failure costs a look; a re-run costs a Claude session).

## Log

<!-- Append-only, oldest first: "- YYYY-MM-DD · <source> · <what was answered, added, or found>". -->

- 2026-11-10 · research · spike-researcher briefing: Cloud Run Jobs fit (timeout up to 168 h, SIGTERM then SIGKILL after ~10 s); cost ≈ $1.5/month at 2 vCPU / 4 GiB for 20 runs + hourly sweeps; two gaps for DEC-22 (Scheduler bypasses the receiver's check; max instances can briefly exceed 1); GitHub doesn't retry failed deliveries; Cloud Run spend caps exist (GA 2026-10-13). 12 questions drafted.
- 2026-11-10 · answer to Q1 · the CRM test bed needs only its language runtime to build and test (no database server, no browser).
- 2026-11-10 · answer to Q2 · the setup token belongs to a Claude Max 5x plan.
- 2026-11-10 · answer to Q3 · the hourly sweep goes through the receiver (Scheduler calls the receiver, which runs the same running-execution check as for webhooks).
- 2026-11-10 · answer to Q10 · use an existing personal GCP project (personal Google account, not a company org). Raises Q13: what else shares that project's budget.
- 2026-11-10 · answer to Q4 · `wall_time_hours` = 4 (kit default), so the task timeout is 8 h (DEC-30, ≥ 2×); revisit after measured runs.
- 2026-11-10 · answer to Q5 · `--max-budget-usd` = 15 per run, tuned after the first measured run.
- 2026-11-10 · answer to Q7 · job machine 2 vCPU / 8 GiB.
- 2026-11-10 · answer to Q8 · budget alerts at 50/90/100% of €20 plus a Cloud Run spend cap at about €18 that pauses jobs and the receiver for the rest of the month.
- 2026-11-10 · answer to Q6 · `--max-turns` = 500, to reset at about 3× a measured run's turns.
- 2026-11-10 · answer to Q9 · region europe-west1 (Belgium), Tier 1.
- 2026-11-10 · answer to Q11 · GCP resources are created with Terraform (not a gcloud script). Raises Q14: where Terraform state lives.
- 2026-11-10 · answer to Q12 · the image is built with Cloud Build.
- 2026-11-10 · answer to Q13 · nothing that costs money runs in the existing personal project, so the €20 budget and the Cloud Run spend cap cover only sdd-runtime.
- 2026-11-10 · answer to Q14 · Terraform state lives in a versioned Cloud Storage bucket in the same project.
- 2026-11-10 · answer to Q15 · secrets reach the job and the receiver as env vars from Secret Manager, each pinned to a numbered version.
- 2026-11-10 · user · agreed the drafted recommendation and decisions as written.
- 2026-11-10 · merge of main (spike 004) · **conflict with the Q1 answer**: spike 004 found that sample-crm is Java 25 / Spring Boot 4.1.1 and its `./mvnw verify` needs a PostgreSQL at `DB_URL` (Cloud Run has no Docker socket for Testcontainers); DEC-32 bakes Temurin 25 into the image. Main also added G6 to this spike. Spike 004's decisions took DEC-31 to DEC-34, so this spike's became DEC-35 to DEC-39.
- 2026-11-10 · user · spike 004's finding holds over the Q1 answer; reopen this spike to answer G6 and recheck the machine size before PR #3 merges.
- 2026-11-10 · research · G6 briefing: sidecars on Cloud Run jobs are GA (up to 10 containers, shared localhost), but docs don't say whether a job ends when main exits while a sidecar runs; options cost ≈ $2–3 (Postgres in image), ≈ $5–6 (sidecar), ≈ $12–13 (Cloud SQL always on, breaks DEC-05/P3) per month; 8 GiB estimated 5–7 GiB peak; Google's spurious-retry known issue touches DEC-28. Q16–Q23 drafted.
- 2026-11-10 · answer to Q16 · the test database is a `postgres:18-alpine` sidecar container in the job; if the lifecycle probe shows the job doesn't end when the main container exits, fall back to Postgres inside the run image. Each run gets a fresh database.
- 2026-11-10 · answer to Q17 (via Q16) · if the sidecar keeps the job waiting, switch to Postgres in the image; no "done"-file workaround.
- 2026-11-10 · answer to Q18 · the main container keeps 2 vCPU / 8 GiB; a sidecar Postgres gets its own small slice (about 1 vCPU / 1 GiB); retune after the measured run.
- 2026-11-10 · answer to Q19 · accepted for v0: the run image is built for sample-crm (Java 25 baked in); a general approach is left to packaging.
- 2026-11-10 · answer to Q23 · keep DEC-28's 0 retries despite Google's spurious-retry known issue; a rare false "failed" costs a look, a re-run costs a Claude session.
- 2026-11-10 · answer to Q20 · Maven downloads (`~/.m2`) are fetched fresh each run; revisit if the measured run shows they are slow.
- 2026-11-10 · answer to Q21 · the throwaway test-database user and password are plain job settings in Terraform, not Secret Manager; only the run can reach that database.
- 2026-11-10 · answer to Q22 · leave Java's memory defaults; if the measured run shows memory trouble, the CRM repo sets them (`.mvn/jvm.config` or Surefire `argLine`), not the runtime.
- 2026-11-10 · user · agreed the revised recommendation; written as DEC-40 with DEC-28, DEC-32 and DEC-35 revised.

## Findings

<!-- Per goal question. Label each point as a decision (by the user), a fact (with source), or an assumption (to confirm). -->

### G1

- ~~**Decision** (Q1): the CRM test bed needs only its language runtime~~ — superseded: per spike 004 (DEC-32) it needs Java 25 and a PostgreSQL at `DB_URL`; no browser. How PostgreSQL runs is G6; the machine size is rechecked there.
- **Fact**: task timeout goes up to 168 h; jobs allow 1–8 vCPU and up to 32 GiB; the disk lives in memory (Briefing, Researched).
- **Decision** (Q7, revised by Q18): the main container gets 2 vCPU / 8 GiB, plus about 1 vCPU / 1 GiB for the PostgreSQL sidecar (G6).
- **Fact** (researcher's arithmetic, Tier 1 prices): 20 runs of ~1.5 h at 2 vCPU / 8 GiB plus ~730 one-minute empty sweeps come to a few dollars a month after the free tier, well under €20. Worst case, a run that hits the 8 h timeout costs about $0.65 of machine time.
- **Decision** (Q9): everything runs in europe-west1 (Belgium), a Tier 1 region.
- **Decision** (Q12): the image is built with Cloud Build (free tier 2,500 build-minutes/month) and stored in Artifact Registry in europe-west1 (0.5 GiB free).
- **Assumption**: 8 GiB covers the in-memory clone, dependencies and test run of a language-runtime-only repo; to confirm with a measured run.

### G2

- **Decision** (Q3): the hourly sweep calls the receiver (Cloud Scheduler with a Google-signed OIDC token), not `jobs:run` directly, so the one-run-at-a-time check (DEC-22) lives only in the receiver.
- **Fact**: the receiver is a public Cloud Run service (`--no-invoker-iam-check`, since GitHub can't authenticate to Google); it accepts a call only with a valid `X-Hub-Signature-256` (GitHub) or a Google-signed OIDC token from the sweep's service account, checked for audience and email (Researched; Q3).
- **Fact**: to decide, the receiver reads the job's `latestCreatedExecution.completionStatus`; `EXECUTION_RUNNING` or `EXECUTION_PENDING` → reply 2XX and start nothing; otherwise call `jobs:run` without waiting and reply 2XX (Researched).
- **Fact**: max instances 1 and concurrency 1 on the receiver narrow the race, but the limit "can be exceeded for a brief period"; two near-simultaneous calls could start two executions. Remote claims (DEC-21) still keep them off the same spec: the loser exits 6. Accepted for v0; the race check in Follow-ups sizes it.
- **Fact**: GitHub signs with `X-Hub-Signature-256` (HMAC-SHA256), expects a 2XX within 10 s, and never retries failed deliveries; the sweep covers missed ones (Researched).

### G3

- **Decision** (Q15): the Claude setup token and the CRM fine-grained PAT are Secret Manager secrets exposed as env vars on the job; the webhook secret is one on the receiver. Each is pinned to a numbered version; rotating = add a version, update the pin in Terraform, apply.
- **Fact**: an env-var secret resolves when the container starts, and a container whose secret can't be read doesn't start; three secrets stay inside Secret Manager's free tier (Researched).
- **Fact**: nothing secret is in the image (built by Cloud Build from the repo) or the repo; Terraform references secrets by name and version only, and secret values are added outside Terraform so they never land in state.
- **Fact** (known risk, spike 001 Q5): under bypass-permissions mode the Claude session can read these env vars; accepted for v0.

### G4

- **Decision** (Q8): €20 budget alerting at 50/90/100%, plus a Cloud Run spend cap at about €18 that pauses the jobs and the receiver for the rest of the month (nothing deleted). Changes DEC-05's "alerts only".
- **Decision** (Q11): all GCP resources (job, receiver, scheduler, secrets, service accounts, IAM, budget) are defined in Terraform in this repo.
- **Decision** (Q10, Q13): an existing personal GCP project on a personal Google account (no company org policies); nothing else in it costs money, so the budget and cap cover only sdd-runtime.
- **Decision** (Q14): Terraform state in a versioned Cloud Storage bucket in that project.
- **Fact** (minimum IAM, Researched): three service accounts —
  - job SA: `roles/secretmanager.secretAccessor` on the Claude token and PAT secrets only;
  - receiver SA: `secretAccessor` on the webhook secret, `roles/run.jobsExecutor` on the job (start), `roles/run.viewer` on the job (read execution status). `run.jobsExecutorWithOverrides` only once it passes a SPEC_ID (ND-07);
  - sweep SA: no role; Cloud Scheduler uses it to sign an OIDC token that the receiver checks.
  Cloud Build's service account needs write access to the Artifact Registry repository. Terraform runs as the owner's own account.
- **Fact**: the budget is set on the billing account, scoped to the project, in the billing account's currency; alerts email billing admins and users. The Cloud Run spend cap is a separate budget scoped to the project and the Cloud Run service (Researched).
- **Assumption**: the billing account is in euros; if not, both amounts are set to the €20 / €18 equivalent.

### G5

- **Decision** (Q2): the setup token is on Claude Max 5x; runs draw on its 5-hour and weekly limits alongside the owner's own use.
- **Decision** (Q4): `wall_time_hours` = 4; task timeout 8 h (DEC-30).
- **Decision** (Q5): `--max-budget-usd` = 15 per run.
- **Decision** (Q6): `--max-turns` = 500.
- **Fact**: on timeout Cloud Run sends SIGTERM, then SIGKILL ~10 s later (Researched); the SIGTERM probe in Follow-ups confirms it.

### G6

- **Fact** (spike 004, DEC-32): sample-crm needs Java 25 (baked into the image) and a PostgreSQL at `DB_URL`; no Docker for Testcontainers on Cloud Run.
- **Decision** (Q16, Q17): PostgreSQL runs as a `postgres:18-alpine` sidecar in the job, with a TCP 5432 startup probe; the main container reaches it at `localhost:5432`. Fallback, if the lifecycle probe shows the task doesn't end when the main container exits: PostgreSQL inside the run image, started by the entrypoint. No Cloud SQL, so DEC-05 and P3 stand. A fresh database each run.
- **Decision** (Q18): main container 2 vCPU / 8 GiB; sidecar about 1 vCPU / 1 GiB (≈ +$2–3/month, total ≈ $5–6). Retune after the measured run.
- **Decision** (Q19): one run image per test bed for v0 (sample-crm: Temurin 25); cost on GCP is cents; a keep-last-3 cleanup policy on Artifact Registry.
- **Decision** (Q23): DEC-28's 0 retries stand despite Google's spurious-retry known issue.
- **Decision** (Q20): no pre-filled Maven cache; downloads are fresh each run.
- **Decision** (Q21): the test database's user and password are plain job env in Terraform (they guard nothing outside the run).
- **Decision** (Q22): the runtime sets no Java memory options; the repo owns them if needed.
- **Assumption**: sidecar lifecycle behaves (task completes when main exits); to confirm with the probe in Follow-ups.

## Recommendation and decisions

<!-- Drafted when every goal question is answered, and agreed with the user. -->

| Decision | Choice | Alternatives considered | Why |
| --- | --- | --- | --- |
| GCP services (ND-01) | Cloud Run service as receiver (scale to zero, max 1 instance, concurrency 1) + Cloud Run Job per run (main container 2 vCPU / 8 GiB plus the test-database sidecar, 0 retries) + Cloud Scheduler hourly sweep that calls the receiver; all in europe-west1 | Always-on e2-small VM; Cloud Build triggered by a GitHub App | A few dollars a month at 20 runs, nothing to patch; Tier 1 region; the CRM tests need only a language runtime, so one container fits (Q1, Q7, Q9) |
| Secrets (ND-04) | Secret Manager values as env vars, pinned to numbered versions: Claude setup token and CRM PAT on the job, webhook secret on the receiver. Values are added outside Terraform | Mounted as files; entrypoint reads Secret Manager itself | Google's recommendation; a missing secret stops the container from starting; inside the free tier (Q15) |
| GitHub events (ND-06) | Repository push webhook signed with a shared secret; the receiver is public (`--no-invoker-iam-check`) and accepts only a valid `X-Hub-Signature-256` or the sweep's Google-signed OIDC token | GitHub App | GitHub can't authenticate to Google; an App comes with packaging. GitHub never retries failed deliveries, so the sweep is the safety net |
| Minimum IAM | Job SA: `secretAccessor` on its two secrets. Receiver SA: `secretAccessor` on the webhook secret, `run.jobsExecutor` + `run.viewer` on the job. Sweep SA: no role, signs the OIDC token | `run.developer` on one shared SA | Least privilege; `jobsExecutorWithOverrides` only when ND-07 passes a SPEC_ID |
| Infrastructure as code | Terraform in this repo, state in a versioned Cloud Storage bucket in the project; image built by Cloud Build into Artifact Registry | gcloud script; local state; local Docker or GitHub Actions builds | Owner's choice (Q11, Q12, Q14); state survives a lost laptop; no local Docker |
| DEC-05 revision | €20 budget alerting at 50/90/100% plus a Cloud Run spend cap at about €18 that pauses jobs and the receiver for the rest of the month | Alerts only | Alerts never stop a runaway; the cap deletes nothing and nothing else runs in the project (Q8, Q13) |
| DEC-20 values | `wall_time_hours` 4, `--max-budget-usd` 15, `--max-turns` 500; retune after the first measured run | 2 h / 6 h; $5 / $30; 300 / 1000 | Kit default wall time; budget near the ~$13/day average for a Max 5x plan; turns as a high backstop (Q2, Q4–Q6) |
| DEC-22 revision | The running-execution check lives only in the receiver; the sweep goes through it. A brief max-instances overshoot is accepted; remote claims keep two runs off one spec | Check in the entrypoint too; Scheduler calling `jobs:run` directly | One place for the rule, which grows into ND-07's dispatcher (Q3) |
| Test database (G6) | `postgres:18-alpine` sidecar in the job (about 1 vCPU / 1 GiB, TCP 5432 startup probe), reached at `localhost:5432` through `DB_URL`; fresh database each run; user and password as plain job env. Fallback if the task doesn't end when the main container exits: PostgreSQL inside the run image. Maven cache fetched fresh; Java memory left to the repo. One run image per test bed for v0 | Cloud SQL (≈ €9–10/month always on, shared across runs, breaks DEC-05 and P3); Postgres in the image first; embedded DBs | Matches spike 004 and the CRM's CI; ≈ $5–6/month in total; nothing idle; DB image is config, not image (Q16–Q22) |
| DEC-30 values | Task timeout 8 h (2× wall time). On timeout Cloud Run sends SIGTERM, then SIGKILL ~10 s later | 12 h | Meets DEC-30's ≥ 2×; worst-case machine cost ≈ $0.65 |

## Deliverables

- [x] Every goal question answered, and the recommendation agreed with the user
- [x] BACKLOG.md items settled by this spike updated

## Follow-ups

<!-- New specs, BACKLOG items, experiments, or open questions this spike created. -->

Where they went (agreed with the user at verify, 2026-11-10): the checks are folded into PLAN.md items — SIGTERM probe and empty-sweep timing into "Deployed empty job" (whose sweep starts the job directly until the receiver exists), receiver cold-start latency and the race check into "Webhook-triggered run", the measured run and cap retune into "Run one spec with the kit's runner". The kit stop-signal request was already in BACKLOG.md "Next".

- Measured real run on Cloud Run (after the Headless jsdd run spike): wall time, peak memory, `total_cost_usd`, `num_turns`; retune DEC-20 values and machine size.
- Kit request (already raised, DEC-30): stop-signal handling in `jsdd auto run` so a SIGTERM pushes work and releases the claim within 10 s.

G6 checks went into PLAN.md "Deployed empty job" (sidecar lifecycle probe, measured CRM verify, image size and cleanup policy), agreed with the user 2026-11-10; the in-image Postgres probe runs only if the lifecycle probe fails, and the Cloud SQL price check is dropped (Cloud SQL rejected).

Things to try (from research, G6):

- Sidecar lifecycle probe (~45 min): job with main `sleep 30; exit 0` (then `exit 1`) and a `postgres:18-alpine` sidecar with a TCP 5432 startup probe and `depends_on`; does the task complete when main exits, with which status and how fast, and can main reach `localhost:5432` at once? Settles Q16/Q17.
- In-image Postgres probe (~1 h): PGDG `postgresql-18` in the prototype image; as `runner`, `initdb` into `/tmp/pg` and `pg_ctl start` on Cloud Run; time it.
- Measured CRM verify on Cloud Run (~1 h): clone sample-crm, `./mvnw -B verify` against the chosen Postgres at 2 vCPU / 8 GiB; record wall time, peak memory, `du -sh ~/.m2 work`, the JVM's `MaxRAMPercentage`. Settles Q18/Q20.
- Image size check (~10 min) after the first Cloud Build, and a keep-last-3 cleanup policy.
- Cloud SQL price check in the console calculator, only if Q16 leans to Cloud SQL.

Things to try (from research):

- SIGTERM probe: a job with a 2-minute task timeout running a shell `trap` that logs on SIGTERM, then sleeps. Confirms the gap before SIGKILL and whether Claude Code's 143 exit has time to push. ~30 min.
- Deploy the empty job and time an empty sweep end to end (cold start, clone, exit). Confirms the 1-minute billing assumption. ~1 h.
- Receiver latency: stub receiver that checks the signature, reads the job, calls `jobs:run`; trigger with GitHub's ping/Redeliver and check the cold-start reply is well under 10 s. ~1–2 h.
- Race check: two signed deliveries at the same moment; count executions started. ~30 min.
- Measured real run (after the Headless jsdd run spike) at 2 vCPU / 8 GiB: wall time, peak memory, `total_cost_usd`, `num_turns`; set G5's caps from these. ~half a day.

## Changelog

- 2026-11-10 Created.
- 2026-11-10 Briefing and questions prepared; in progress.
- 2026-11-10 Recommendation agreed; DEC-35–DEC-39 written, DEC-05/20/22/30 revised, ND-01/04/06 ticked in BACKLOG.
- 2026-11-10 Verified and closed; follow-ups folded into PLAN.md items.
- 2026-11-10 Reopened: spike 004 contradicted Q1 and added G6 (test-bed database); decisions renumbered to DEC-35–DEC-39.
- 2026-11-10 G6 answered (Q16–Q23); recommendation redrafted for agreement.
- 2026-11-10 Revised recommendation agreed; DEC-40 written, DEC-28/32/35 revised. Verified and closed again; G6 checks folded into PLAN.md.
