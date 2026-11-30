# Backlog

Open questions, spikes, and work after the MVP. The roadmap is in [PLAN.md](PLAN.md); decisions already made live in [docs/decisions.md](docs/decisions.md).

## MVP: open decisions

One line per open decision: its `ND-nn`, a one-line summary, and a suggested default. The full row (options, leaning, source) lives in `docs/decisions.md` "Still open". When a spike or spec settles it, the row moves to "Decided" there as `DEC-nn`, and the item here is ticked with a link to the spike or spec.

- [x] **ND-01 GCP services for the receiver, the run, and the sweep.** Settled as DEC-35 by [spike 005](specs/005-gcp-run-shape/spec.md).
- [x] **ND-02 How the conductor tells a step succeeded.** Settled as DEC-18 by [spike 001](specs/001-kit-autopilot-as-the-runtime-s-flow/spec.md).
- [x] **ND-03 How Claude Code and jsdd get into the image.** Settled as DEC-31 by [spike 004](specs/004-headless-jsdd-run/spec.md); image contents DEC-32, model pin DEC-33, leftover-claim reports DEC-34.
- [x] **ND-04 How secrets reach the run and the receiver.** Settled as DEC-36 by [spike 005](specs/005-gcp-run-shape/spec.md).
- [x] **ND-06 How GitHub events reach the receiver.** Settled as DEC-37 by [spike 005](specs/005-gcp-run-shape/spec.md).
- [ ] **ND-07 Parallel runs.** Suggested: the receiver becomes a dispatcher that fills up to N slots from the kit's queue (`jsdd auto queue --json`), in the kit's order (DEC-26), one `jsdd auto run <ID>` execution per spec, as at most one instance handling one request; N = 1 for the MVP.
- [x] **ND-05 The kit's autonomous-mode and claim interfaces.** Autopilot settled as DEC-13 by [spike 001](specs/001-kit-autopilot-as-the-runtime-s-flow/spec.md); remote claims settled as DEC-21 by [spike 002](specs/002-kit-claim-modes-for-the-runtime/spec.md).

## Spikes

Run each with `/jsdd:spike <topic>`. The skill creates the spike spec from the entry here, one goal question per bullet.

### Headless jsdd run

Done: [spike 004](specs/004-headless-jsdd-run/spec.md) settled ND-03 as DEC-31, with DEC-32 to DEC-34.

Settles ND-03. Depends on nothing. Run it first: jsdd 0.7.11 tests `jsdd auto run` only with a stub `claude`, so no real headless run has proved the chain yet. Try it in a local Docker container against a toy repo (or the CRM test bed) before anything is deployed on GCP.

- What must the image contain (Claude Code and jsdd at pinned versions, jq, git, `gh`, a non-root user) so that `jsdd` is on PATH before any Claude session, and does the session load the same plugin version the image baked in?
- Does `SDD_PROFILE=cloud jsdd auto run --json -- --permission-mode bypassPermissions`, authenticated with a setup token on a fresh clone, pass `jsdd auto doctor --unattended` and take a one-task spec to a pull request: plugin loaded, the Stop hook keeping the run going under `-p`, `run-result.json` committed, exit 0?
- Does a park on purpose (a `check: manual:` criterion) come back as exit 4, a draft PR, and `outcome: parked` in `run-result.json`?
- When the session is killed mid-run, what does the runner leave behind (branch pushed, claim refs), and when the whole container is killed? This sizes DEC-30 and the kit request for stop-signal handling.
- Does the doctor's probe push of `refs/sdd-claims/doctor-*` send a GitHub push webhook (it would start a run on every check)?

### GCP run shape

Settled ND-01 (DEC-35), ND-04 (DEC-36) and ND-06 (DEC-37), with DEC-38 and DEC-39, the test database as DEC-40, and values for DEC-05, DEC-20, DEC-22 and DEC-30. Spec: [005](specs/005-gcp-run-shape/spec.md).

- Can a Cloud Run Job run a full plan → implement → verify within its task timeout, and what CPU and memory does it need? What does a typical month cost against the €20 budget (DEC-05)?
- How does a GitHub push webhook reach a scale-to-zero receiver (Cloud Run service), how does the receiver check the signature, and how does it start a job execution only when none is running (DEC-22)?
- How do the Claude setup token, the CRM repo's git token, and the webhook secret reach the job and the receiver without being in the image or the repo?
- What is the minimum IAM (which service account may start the job), and how are the €20 budget and its alerts set up?
- What values do the run caps take (`wall_time_hours`, `--max-budget-usd`, `--max-turns`; DEC-20), and what task timeout leaves a safe margin above `wall_time_hours` (DEC-30)? When a Cloud Run Job hits its timeout, does the container get a stop signal first, and how long before it is killed?
- How does the run get the test bed's database and toolchain on Cloud Run (DEC-32)? Options include a PostgreSQL sidecar container in the job, or a small Cloud SQL instance, compared on cost against the €20 budget. The image carries Java 25 for sample-crm: is that one image per test bed until packaging? (From spike 004.)

### Kit autopilot as the runtime's flow

Settled ND-05 (autonomous-mode half, DEC-13) and ND-02 (DEC-18). Spec: [001](specs/001-kit-autopilot-as-the-runtime-s-flow/spec.md).

- Does autopilot match DEC-06, and what tells the runtime a draft spec is ready to run?
- One `/jsdd:auto <ID>` per run, or the conductor driving each `/jsdd:*` step in autopilot mode?
- What must the caller provide for a headless autopilot run (mode, permissions, git and `gh` auth, plugin version)?
- How does the conductor read a run's outcome (done, parked, budget spent, failed)?
- Does autopilot's pull request step satisfy FR-OUT and DEC-11? Yes: spec 011 (a ready PR when done, a draft PR on a park or a spent wall-time budget, none on a failure; a human merges).

### Kit claim modes for the runtime

Settled ND-05 (claims, DEC-21). Spec: [002](specs/002-kit-claim-modes-for-the-runtime/spec.md).

- Local or remote claims for a job-per-run on a fresh clone, and does remote fit P1 and FR-PICK-02?
- How long does a claim live (through the PR, after a crashed run)?
- What must be configured on the runtime's clone, on humans' clones, and on the git token?
- How does the conductor find and claim the next spec, and does `/jsdd:auto` handle claims itself?
- Given DEC-10, what do claims protect against in v0?

## Next: after the MVP

- [x] Re-check spec 008's deferred evidence on 2026-11-11: Artifact Registry keeps only the last 3 `run` images after 4 builds (AC-2), and the billing report shows no Cloud Run cost for an idle hour (AC-12). If either fails, reopen 008 with /jsdd:verify. Done 2026-11-11: both pass (evidence in 008's tasks.md); the billing report itself is the item below.
- On 2026-11-12, open Billing > Reports (project sdd-runtime, service Cloud Run, group by SKU, daily) and confirm 2026-11-11 shows only small CPU and memory charges for the hourly executions. If anything bills outside executions, reopen 008 with /jsdd:verify.

- Pick up backlog items that have no spec and write their spec (FR-PICK-03).
- Package for other jsdd users: config template, setup docs, one-command deploy. Configuration file and target toolchain: specs 013 and 014; the one-command deploy stays here.
- From spec 014 (the target's toolchain and test database, DEC-49):
  - More than one sidecar, or services other than one database container.
  - Database engines whose image does not take `POSTGRES_DB`, `POSTGRES_USER` and `POSTGRES_PASSWORD`.
  - Stop on an unknown top-level key in `config/runtime.yaml`: today a misspelled section name (`databse:`) silently means none.
  - `scripts/check-no-idle-database.sh` counts running executions of `sdd-run` only, so a running probe job (`sdd-probe-build`, `sdd-probe-sidecar`, which carry a database container) reads as idle. Count every job's running executions in the region (verify round 1, G3).
  - Names under `database.env` are not checked against the run's own settings: `REPO_URL` there replaces the configured repository, and `GH_TOKEN` there gives the container two entries of that name. Refuse the nine DEC-41 names; needs its own requirement (verify round 1, G5).
- Retries and failure recovery.
- Parallel runs: raise N in the dispatcher (ND-07), one job execution per spec, never two runs on one spec; which specs and in what order stays the kit's call (DEC-26). Watch the Claude subscription's usage limits, which parallel sessions share, and conflicts in the files every verify edits (`PLAN.md`, `BACKLOG.md`, `docs/capabilities/`).
- Per-run and per-spec cost and usage reporting; transcript storage.
- Report claims older than the task timeout (DEC-34). DEC-34 put this report in the sweep, but the sweep now goes through the receiver, which never reads the repository (DEC-22, spec 009). Decide where it lives: the entrypoint's `jsdd claims` print after every run, or a separate check.
- When a run finishes and more ready specs remain, start the next run straight away instead of waiting for the next sweep (every 6 hours, DEC-47).
- Kit requests (jodi-sdd). Shipped in 0.7.11 and no longer needed: machine-readable output (`--json`), an autopilot-only queue, leaving out specs with an open run branch, and a committed `claims: remote`. Still open:
  - `jsdd release <ID> --all --force`, to clear a spec's claim refs in one command (DEC-24; the kit's roadmap lists it as open).
  - A supported way to install the `jsdd` CLI for a caller outside a Claude session. Today the plugin puts it on PATH only for Claude's Bash tool; DEC-31 works around this by putting the seed's `bin/` on PATH.
  - A timeout or stop-signal handling in `jsdd auto run` that records the result, commits, and pushes before the container dies (DEC-30). Spike 004 measured it: on `docker stop` or `docker kill`, nothing is pushed and the claim stays. Runtime side, settled by spec 010 as DEC-45: the entrypoint signals only the Claude session and waits, so the runner records `failed` and pushes the branch within the grace period; the kit request still stands for runs the grace period cuts off.
  - From spike 004:
    - Release the claims when a run fails.
    - Push the run branch after each task, not only at the PR step.
    - Give a spec held by another claim its own exit code instead of `noop` 0.
    - Count turns across Stop-hook segments in `result.claude.turns`.
    - Don't report `pushed: true, branch: main` on a `noop`.
    - Build the machine-checked tasks before parking at a manual check.
    - Make `jsdd --version` work outside a repo.
    - Have the doctor check the plugin version and the test toolchain.
    - Fix the walkthrough, which shows `modes: [manual, autonomous]` where the cloud profile needs `autopilot`.
  - From spec 006 (AC-12): release the task claim when a run ends `done`. A successful `jsdd auto run` (spec 004 on the CRM, PR #8) left `refs/sdd-claims/004-T1` on the remote, although claims should end with the run (spike 002).
  - An option for `jsdd auto run` to stream the session and events to stdout as the run goes (DEC-29, NFR-OBS-01).
