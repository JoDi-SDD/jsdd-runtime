# Plan

Phased plan toward the first version described in [docs/intent.md](docs/intent.md). Open questions and spikes live in [BACKLOG.md](BACKLOG.md); settled choices live in [docs/decisions.md](docs/decisions.md).

Each checklist item is delivered through one or more specs in `specs/` (see [specs/README.md](specs/README.md)); `specs/STATUS.md` shows progress. A spec's `refs` quote the item it delivers and the requirement IDs from [docs/requirements.md](docs/requirements.md) it covers.

Items end with the requirements they cover after a `·`: a group such as `FR-AUTH` means every requirement in it, and a full ID means only that one. `jsdd coverage --phase 1 --priority M --missing` lists the Phase 1 Musts that still need a spec.

| Phase | Goal | Status |
| --- | --- | --- |
| 0. Spikes and foundations | Settle the unknowns that can change the design, and stand up an empty but deployed skeleton | Done: spikes, image (006), cost guards (007), deployed job (008); AC-2/AC-12 re-checked 2026-11-11 |
| 1. MVP | The first version | Done: "Configured scheduled run" (008, 009), "Run one spec with the kit's runner" (010), "Push a branch and open a pull request" (011), and "Webhook-triggered run" (012) |
| 2+. Later | Work through `BACKLOG.md` "Next", in priority order | Not started |

## Phase 0: Spikes and foundations

The run is the kit's headless runner under its cloud profile, `SDD_PROFILE=cloud jsdd auto run` (jsdd 0.8.0; DEC-13, DEC-27). The runtime's job is the environment around that one call: the image, the clone, the secrets, the triggers, and the logs.

### Spikes

Each is a spike spec run with `/jsdd:spike`; their goal questions are in `BACKLOG.md` "Spikes".

- [x] **Headless jsdd run** (do first: the kit tests its runner only with a stub `claude`) · ND-03 · [spike 004](specs/004-headless-jsdd-run/spec.md): settled as DEC-31 to DEC-34
- [x] **Kit autopilot as the runtime's flow** · ND-05 (autonomous half, DEC-13), ND-02 (DEC-18)
- [x] **Kit claim modes for the runtime** · ND-05 (claims, DEC-21)
- [x] **GCP run shape** · ND-01 (DEC-35), ND-04 (DEC-36), ND-06 (DEC-37)

### Foundations

Each item becomes a feature spec (`/jsdd:specify`), split if it takes more than a few days.

- [x] Repository layout and image ([spec 006](specs/006-repository-layout-and-image/spec.md)): the container image with Claude Code and jsdd baked in at pinned versions and the plugin's `bin/` on PATH (DEC-19, ND-03), a non-root user (DEC-16), the shell entrypoint, and `pytest` tests that run the entrypoint against a stub `claude` (`JSDD_CLAUDE`; DEC-04). · DEC-04, FR-RUN-02, FR-CFG-02
- [x] Deployed empty job ([spec 007](specs/007-cost-guards/spec.md), [spec 008](specs/008-deployed-empty-job/spec.md)): a scale-to-zero job on GCP with 0 retries (DEC-28), started by an hourly scheduled sweep, that starts, clones the CRM test-bed repo, and exits, with a €20 monthly budget and alerts on the project (DEC-05). The CRM test bed gets jsdd init and a committed `specs/jsdd.yml` with `modes: [manual, autopilot]` and `claims: remote` (DEC-21, DEC-27). `jsdd auto doctor --unattended` passes in the job; its probe confirms the fine-grained PAT can push and delete `refs/sdd-claims/*` (DEC-25). Shape per DEC-35 to DEC-39 (europe-west1, Terraform, Cloud Build); the €18 Cloud Run spend cap is set too. Until the receiver exists, the sweep starts the job directly (an hourly start can overlap a long real run; remote claims keep them off one spec); 'Webhook-triggered run' moves it behind the receiver (DEC-22). The job has the PostgreSQL sidecar of DEC-40. Checks: a SIGTERM probe (a 2-minute timeout job that logs on SIGTERM) confirms the gap before SIGKILL (DEC-30); an empty sweep is timed end to end; a sidecar lifecycle probe confirms the task ends when the main container exits (else PostgreSQL moves into the image, DEC-40); sample-crm's `./mvnw -B verify` runs against the sidecar at 2 vCPU / 8 GiB with wall time and peak memory recorded; the image's compressed size is checked and Artifact Registry keeps the last 3 versions. · NFR-COST

### Exit criteria

- All Phase 0 spikes are done and ND-01, ND-03, ND-04, and ND-06 are settled as DEC rows.
- A real `jsdd auto run` has taken a one-task spec on a toy repo to a pull request in a local container.
- The empty job is deployed on GCP: the sweep starts it, it clones the CRM test-bed repo and exits, and the €20 budget with alerts is set.

## Phase 1: MVP

- [x] **Configured scheduled run.** Secrets and the one-repo config reach the run; it clones the repo, and exits in seconds when there is nothing to build (runner exit 3, mapped to 0 by DEC-28); the sweep does not start a run while one is going (DEC-22). · FR-CFG-01, FR-CFG-02, FR-RUN-01b, FR-RUN-02, FR-RUN-03, FR-RUN-05
- [x] **Run one spec with the kit's runner.** The entrypoint runs `SDD_PROFILE=cloud jsdd auto run --json -- --permission-mode bypassPermissions --max-budget-usd <cap> --max-turns <cap>` (DEC-27, DEC-20), maps its exit code (DEC-28), and prints the session stream and event log to stdout (DEC-29). The task timeout is well above `wall_time_hours` (DEC-30). No picking, filtering, or claiming in runtime code (DEC-14, DEC-23, DEC-26). Measure a real run on GCP (wall time, peak memory, `total_cost_usd`, `num_turns`) and retune DEC-20's caps and DEC-35's machine size from it. On SIGTERM, today tini signals only the exec'd `jsdd`, and the Claude session dies with the container: decided: trap-and-wait, the session only (DEC-45). Done by spec 010: spec 002 to a PR in 250 s for $0.61; budget cap 15 → 5. · FR-PICK-01, FR-PICK-02, FR-RUN-04, FR-FLOW-01, FR-FLOW-02, FR-FLOW-03, NFR-OBS-01
- [x] **Push a branch and open a pull request.** `/jsdd:auto` pushes and opens the PR; the runner pushes a failed run's branch with no PR (DEC-18). Confirm that a draft PR on park counts as the output. Settle DEC-17's git author: the spec author needs the spec ID before the run (`jsdd auto queue --json`, then `jsdd auto run <ID>`), or drop it for a bot identity. Document how a human frees a spec after a closed-unmerged PR or a killed run: delete the branch and `refs/sdd-claims/<ID>*` (DEC-24, DEC-30). Done by spec 011: draft PR on park (and on a spent wall-time budget) counts; DEC-17 revised to a bot identity; `scripts/free-spec.sh` frees a spec. · FR-OUT
- [x] **Webhook-triggered run.** A scale-to-zero receiver on GCP takes GitHub push webhooks for the configured branch, rejects unsigned calls, and starts a run unless one is going (DEC-03, DEC-22, DEC-37). The hourly sweep moves behind the receiver (OIDC). Checks: a cold-start reply well under GitHub's 10 s limit, and two simultaneous signed deliveries start at most one run that does work. Done by spec 012 (the sweep moved behind the receiver in 009): a push to main starts a run 5 s later; cold replies 2.2 to 3.9 s; two simultaneous deliveries started one run (DEC-46). · FR-RUN-01, FR-CFG-02b, FR-CFG-03, FR-RUN-05
