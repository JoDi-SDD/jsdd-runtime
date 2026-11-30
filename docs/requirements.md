# Requirements

> The product-level list of what the product must do. Specs in `specs/` make these rows testable and link back by ID; progress comes from `jsdd coverage`, never from a status column here.

**Format.** `jsdd coverage` reads every table row whose first cell is an ID like `FR-AUTH-01` or `NFR-SEC-01`. Functional rows have four cells (ID, requirement, source, priority); the priority is `M` Must, `S` Should, `C` Could, or `W` Won't. NFR rows may leave out source and priority. IDs never change once a spec cites them: reword a row in place, or add a new one (`FR-AUTH-01b`) for a split.

## 1. Functional requirements

### 1.1 Triggering and run lifecycle

| ID | Requirement | Source | Pri |
|---|---|---|---|
| FR-RUN-01 | A push to the configured branch starts a run within a minute, through a GitHub webhook (DEC-03). | Cost revision 2026-11-10 (was: scheduler only) | M |
| FR-RUN-01b | A scheduled sweep also starts a run every 6 hours, so specs are picked up when a webhook was missed or a run was busy. | IDEA (v0: lightweight app + cron). Revised 2026-11-13 (was: every hour), DEC-47 | M |
| FR-RUN-02 | A run clones the configured repository and branch into a fresh workspace. | IDEA (Shape 1) | M |
| FR-RUN-03 | A run that finds nothing to build exits within a minute without changing the repository. | IDEA (v0: minimize cost) | M |
| FR-RUN-04 | A run drives at most one spec. | IDEA (v0: drives one through the flow) | M |
| FR-RUN-05 | A run does not start while another run of the same runtime is still going (DEC-10, DEC-22). | Cost revision 2026-11-10 | M |

### 1.2 Work selection and claiming

| ID | Requirement | Source | Pri |
|---|---|---|---|
| FR-PICK-01 | A run takes the first spec the kit's autopilot queue lists (`jsdd auto queue`, through `jsdd auto run`), in the kit's order, and adds no readiness, dependency, or filtering rules of its own (DEC-14, DEC-26). | IDEA (v0: scans for unclaimed specs); revised 2026-11-10 | M |
| FR-PICK-02 | The spec a run works is claimed by the kit's skills inside the run, with remote claims recorded in git, and its run branch keeps later runs off it until a human merges or deletes it (DEC-15, DEC-21, DEC-23). | IDEA (v0: open "how a spec is claimed"); init interview; revised 2026-11-10 | M |
| FR-PICK-03 | A run picks up backlog items that have no spec yet and writes their spec. | IDEA (core idea) | W |

### 1.3 Driving the jsdd flow

| ID | Requirement | Source | Pri |
|---|---|---|---|
| FR-FLOW-01 | A run takes the spec through plan, implement, and verify in one headless `/jsdd:auto` session that the kit's runner (`jsdd auto run`) starts in autopilot mode, with no human prompts (DEC-13, DEC-27). | IDEA (v0: autonomous from draft onwards); revised 2026-11-10 | M |
| FR-FLOW-02 | After the run, its outcome is read from the runner's exit code and the kit's `run-result.json` on the run branch, never from the model's text (DEC-18). | IDEA (Shape 4); revised 2026-11-10 | M |
| FR-FLOW-03 | When a run fails or parks, the spec and its branch are left on the remote as they are for a human; the runner pushes the branch however the session ended (DEC-18). | init interview; revised 2026-11-10 | S |

### 1.4 Output

| ID | Requirement | Source | Pri |
|---|---|---|---|
| FR-OUT-01 | A run pushes the spec's work to a branch of its own on the remote. | IDEA (v0: open "what the run outputs") | M |
| FR-OUT-02 | A run opens a pull request for that branch; a human reviews and merges it. | IDEA (v0: open "what the run outputs") | M |

### 1.5 Configuration and secrets

| ID | Requirement | Source | Pri |
|---|---|---|---|
| FR-CFG-01 | Each runtime is configured with exactly one repository: URL, branch, and credentials. | IDEA (v0: per-runtime repo config) | M |
| FR-CFG-02 | The Claude setup token and the git credentials reach the run as injected secrets at start, never stored in the image or the repository. | IDEA (Shape 2); split 2026-11-10 (spec 006) | M |
| FR-CFG-02b | The webhook secret reaches the receiver as an injected secret, never stored in the image or the repository. | IDEA (Shape 2); split from FR-CFG-02 2026-11-10 (spec 006) | M |
| FR-CFG-03 | The receiver ignores any webhook call that does not carry a valid GitHub signature for the configured secret, and starts no run for it. | Cost revision 2026-11-10 | M |
| FR-CFG-04 | Every non-secret, deployment-specific setting (GCP project, billing account, region, state bucket, repository and branch, model and caps, bot identity, budget amounts and currency) lives in one configuration file, local to the deployment and not committed; code keeps no deployment-specific value or default, and a missing setting stops the tool by name. | Owner 2026-11-27 (target-agnostic runtime) | M |
| FR-CFG-05 | The target's toolchain (extra image packages) and its test database sidecar are set in the configuration file; with neither set, the image carries no target toolchain and the job runs no sidecar. | Owner 2026-11-27 (target-agnostic runtime) | M |

## 2. Non-functional requirements

### 2.1 Cost

| ID | Requirement |
|---|---|
| NFR-COST-01 | Cloud infrastructure costs at most €20 per month (GCP only; Claude usage is capped per run, DEC-20). Idle components scale to zero; no GKE cluster, no always-on database (a per-run test database is fine, DEC-40). A Cloud Run spend cap below the limit pauses Cloud Run for the rest of the month once passed (DEC-05). |
| NFR-COST-02 | The GCP project has a €20 monthly budget that alerts at 50%, 90%, and 100%. |

### 2.2 Observability

| ID | Requirement | Source | Pri |
|---|---|---|---|
| NFR-OBS-01 | Each run's entrypoint and runner output, the `claude -p` session stream, the kit's event log, and the remote claims after the run are kept in Cloud Logging, with secret values masked (DEC-29, DEC-34). | IDEA (open: observability); revised 2026-11-10; claims and masking added 2026-11-11 (spec 010) | S |

## 3. Open questions

See [docs/decisions.md](decisions.md) "Still open" and [BACKLOG.md](../BACKLOG.md) "Spikes".
