# 008 · Plan: Deployed empty job

## Approach

This spec extends the Terraform root from spec 007 (`infra/`) with five pieces:

- **Image build:** an Artifact Registry repository that keeps the last 3 images, and a dedicated Cloud Build service account with its own source bucket.
- **Service accounts:** one for the job and one for the schedule.
- **Secret access:** the job's account may read the two existing secrets, pinned to version 1.
- **The job:** `sdd-run`, with a `run` container (the spec 006 image) and a `db` sidecar (`postgres:18-alpine`).
- **The schedule:** an hourly Cloud Scheduler job that starts `sdd-run` directly.

A new script builds the image in Cloud Build. It tags the image with the git commit and writes that tag into `infra/image.auto.tfvars`, so a later apply deploys exactly that build. The entrypoint gains DEC-28's exit mapping, tested first under `pytest` with a stub `jsdd`. Each probe runs as its own job in `infra/probes.tf`. Those jobs exist only while `-var probes=true` is applied, and are removed afterwards. Every apply goes through a reviewed saved plan (007 A1/G2).

The CRM test bed already has `specs/jsdd.yml` with `modes: [manual, autopilot]` and `claims: remote` on main (checked 2026-11-10), so R1 needs only a check.

## Constitution check

| Article | How the plan complies |
| --- | --- |
| P1 State lives in git | The job keeps no state. Each run clones fresh and gets a fresh database; claims stay refs on the remote (DEC-21) |
| P2 The kit decides | The entrypoint still calls `jsdd auto run` with no spec choice. Mapping exit codes is environment work that DEC-28 assigns to the runtime, not workflow logic |
| P3 Cheap | The job and the schedule scale to zero; nothing runs between executions. Estimate: 720 hourly empty runs a month at about 60 s × 3 vCPU / 9 GiB is about 130k vCPU-s and 390k GiB-s, inside the Cloud Run free tier (240k vCPU-s, 450k GiB-s), if that tier applies to europe-west1. It grows with the empty run's real time, which T5 measures. The 007 guards cover runaways. Cloud Build, Artifact Registry (about 3 × 0.4 GB) and Scheduler (one job) stay within free tiers or cents |
| 1 Happy path first | No receiver, no overlap check, no log printing (Phase 1). The DEC-40 fallback is built only if the probe fails |
| 2 Tests prove ACs | AC-6 is a `pytest` test. The GCP ACs are command checks: `jq` over `gcloud … --format=json`. The probes and the billing check are recorded manual checks |
| 3 Small increments | 9 tasks, commits `[008] Tn` |
| 4 Specs are living | R8 is conditional in the spec itself; T7 builds it only if AC-10 shows it is needed |
| 5 Decisions written down | DEC-43 covers the interim direct start, the build service account, and the tag-file deploy |
| 6 Verify current docs | Checked 2026-11-10: `google_cloud_run_v2_job` (`containers.depends_on`, `startup_probe`, `max_retries`, `deletion_protection`), `google_cloud_scheduler_job` (v2 `jobs/…:run` URI), Artifact Registry cleanup policies, `gcloud builds submit`, the Cloud Run container contract |
| Architecture: nothing runs all the time | Job and Scheduler only; no service, no minimum instances |
| Architecture: the receiver only receives | No receiver in this spec |

## Design

### Files

```
image/entrypoint.sh            exit mapping (DEC-28), runner started in the background with SIGTERM forwarded
tests/stub-jsdd/jsdd           stub runner: exits with $STUB_JSDD_EXIT; its own directory, mounted first on PATH only by the exit_map tests (tests/stub/ is on every runner test's PATH)
tests/test_entrypoint.py       AC-6 test: 0..7 → mapped codes; 78 still for a missing setting
infra/apis.tf                  run, cloudscheduler, cloudbuild, artifactregistry, iam, secretmanager, storage (disable_on_destroy = false)
infra/registry.tf              AR repo "sdd-runtime" (DOCKER, europe-west1): delete-all plus keep-last-3, dry run off
infra/build.tf                 SA sdd-build; bucket sdd-runtime-build-src (europe-west1, 7-day lifecycle);
                               build SA: objectViewer on that bucket, artifactregistry.writer on the repo, logging.logWriter
infra/job.tf                   SAs sdd-run-job and sdd-scheduler; data sources for the two secrets plus secretAccessor members;
                               google_cloud_run_v2_job "sdd-run"; google_cloud_scheduler_job "sdd-run-hourly";
                               run.jobsExecutor on the job for sdd-scheduler
infra/probes.tf                count = var.probes ? 1 : 0: sdd-probe-sigterm, sdd-probe-sidecar, sdd-probe-mvnw
infra/variables.tf             + image_tag, probes (default false)
infra/image.auto.tfvars        image_tag = "<git sha>", written by scripts/cloud-build.sh
image/cloudbuild.yaml          docker build and push; options.logging CLOUD_LOGGING_ONLY
scripts/cloud-build.sh         builds HEAD in Cloud Build as sdd-build, writes image.auto.tfvars, prints time and size
scripts/check-job.sh           AC-3, AC-4, AC-5 checks over gcloud JSON; Terraform has no changes
scripts/check-empty-run.sh     AC-7: fires the schedule by hand, waits for the execution, checks status, time, logs, CRM head
scripts/run-probes.sh          AC-9, AC-10, AC-11: executes the probe jobs, prints timings and peak memory from their logs
```

### The job `sdd-run`

- `location = europe-west1`, `deletion_protection = false`, `max_retries = 0`, `timeout = "28800s"`, `task_count = 1`, `service_account = sdd-run-job`.
- **`run` container:**
  - image: `europe-west1-docker.pkg.dev/sdd-runtime/sdd-runtime/run:${var.image_tag}`;
  - resources: 2 vCPU, 8 Gi; `depends_on = ["db"]`.
  - Env, per DEC-41:
    - `REPO_URL=https://github.com/JoDi-27/sample-crm.git`, `REPO_BRANCH=main`;
    - `CLAUDE_MODEL=claude-sonnet-5-5`, `MAX_BUDGET_USD=15`, `MAX_TURNS=500`;
    - `DB_URL=jdbc:postgresql://localhost:5432/samplecrm`, `DB_USERNAME=samplecrm`, `DB_PASSWORD=samplecrm` (DEC-40: plain test values);
    - `CLAUDE_CODE_OAUTH_TOKEN` from secret `claude-oauth-token` version `"1"`;
    - `GH_TOKEN` from secret `github-token` version `"1"`.
- **`db` container:**
  - image: `postgres:18-alpine`; resources: 1 vCPU, 1 Gi;
  - env: `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, all `samplecrm`;
  - `startup_probe { tcp_socket { port = 5432 } period_seconds = 2, timeout_seconds = 1, failure_threshold = 30 }`.
- `depends_on` the two secret IAM members, since Cloud Run checks secret access when the job is created.
- The secrets themselves already exist (spike 004). Terraform reads them with `data "google_secret_manager_secret"` and never holds a value (DEC-36).

### Schedule

- `google_cloud_scheduler_job "sdd-run-hourly"`: `region = europe-west1`, `schedule = "0 * * * *"`, `time_zone = "Etc/UTC"`, `retry_config { retry_count = 0 }`.
- Target: a POST to `https://run.googleapis.com/v2/projects/sdd-runtime/locations/europe-west1/jobs/sdd-run:run`, authenticated with `oauth_token { service_account_email = sdd-scheduler }`.
- `sdd-scheduler` gets `roles/run.jobsExecutor` on that job only. That role has run and cancel, and no service invoke.

### Exit mapping (R10)

```bash
SDD_PROFILE=cloud jsdd auto run --json -- … &
child=$!
trap 'kill -TERM "$child" 2>/dev/null' TERM INT
rc=0; wait "$child" || rc=$?          # `|| rc=$?`: under set -e a bare non-zero wait would abort the script
# wait returns early (143) when the trap fires: wait again for the child's own code
while kill -0 "$child" 2>/dev/null; do rc=0; wait "$child" || rc=$?; done
case "$rc" in 0|3|4) exit 0 ;; *) exit "$rc" ;; esac
```

The entrypoint can no longer `exec` the runner, because it must read the runner's exit code. So it forwards SIGTERM to the runner itself. A stop then still ends the container with 143, and spec 006's AC-5 test keeps passing. What happens to the Claude session on SIGTERM (trap-and-wait or `tini -g`) is still Phase 1's decision, and is unchanged here.

### Build and deploy flow

```mermaid
flowchart LR
  sh[scripts/cloud-build.sh] -->|gcloud builds submit image/ --config cloudbuild.yaml<br/>--service-account sdd-build| cb[Cloud Build]
  cb --> ar[(AR sdd-runtime/run:SHA<br/>keep last 3)]
  sh --> tfv[infra/image.auto.tfvars]
  tfv --> tf[terraform plan -out / apply]
  tf --> job[Cloud Run job sdd-run<br/>run 2 vCPU/8 GiB + db sidecar]
  sched[Scheduler hourly<br/>SA sdd-scheduler] -->|jobs/sdd-run:run| job
  job -->|secrets v1| sm[(Secret Manager)]
  job -->|clone, doctor, jsdd auto run| gh[(sample-crm)]
```

`scripts/cloud-build.sh` refuses a dirty tree, so every image tag is a commit. It submits `image/` with `--gcs-source-staging-dir=gs://sdd-runtime-build-src/source` and `--region=europe-west1`. It prints the build time, writes the tag file, and prints the compressed size from `gcloud artifacts docker images list … --include-tags --format=json`.

### Probes (`-var probes=true`)

- **`sdd-probe-sigterm` (AC-9):** a `busybox` container, timeout `120s`, 0 retries. Its command is `sh -c` with a TERM trap that logs `SIGTERM <epoch>`, plus a loop that logs `tick <epoch>` every second. The gap is the last tick minus the SIGTERM time.
- **`sdd-probe-sidecar` (AC-10):** the same `db` sidecar. The main `busybox` container waits for 5432, logs `main-exit <epoch>`, and exits 0; timeout `600s`. Comparing the execution's completion time with `main-exit` shows whether the task ends with a sidecar still running.
- **`sdd-probe-mvnw` (AC-11):**
  - container: the run image with command `bash -c`, 2 vCPU / 8 Gi, the `db` sidecar, `GH_TOKEN` from its secret, `DB_URL`, `DB_USERNAME` and `DB_PASSWORD` as on `sdd-run`, and service account `sdd-run-job`;
  - what it does: clones sample-crm with the same credential helper as the entrypoint, runs `./mvnw -B verify`, and logs the wall time, the exit code, and `memory.peak` from `/sys/fs/cgroup`;
  - fallback: if `memory.peak` is missing, a 1-second sampler of `memory.current` records the maximum.

Every probe job sets `deletion_protection = false`, so an apply without `probes=true` can delete it.

`scripts/run-probes.sh` runs `gcloud run jobs execute <probe> --wait` for each probe and reads the timings from Cloud Logging. Afterwards the probes are removed with an apply without `probes=true`.

## Requirement coverage

| Requirement | Covered by |
| --- | --- |
| R1 | Already true on CRM main; checked in T1 |
| R2 | `infra/registry.tf`, `infra/build.tf`, `image/cloudbuild.yaml`, `scripts/cloud-build.sh` |
| R3 | `infra/job.tf` secret refs pinned to version `"1"`, IAM members; no value in Terraform (data sources only) |
| R4 | `infra/job.tf`: `secretAccessor` on the two secrets for `sdd-run-job`; `run.jobsExecutor` on the job for `sdd-scheduler`. `infra/build.tf`: the build SA's roles (DEC-38) |
| R5 | `infra/job.tf` run container env (DEC-41) |
| R6 | `infra/job.tf`: region, resources, `max_retries = 0`, `timeout = 28800s`; job plus scheduler only |
| R7 | `infra/job.tf` `db` sidecar with startup probe and `depends_on` |
| R8 | T7, only if AC-10 shows the task doesn't end: `postgresql` in `image/Dockerfile`, started by the entrypoint when `START_POSTGRES=1`; the sidecar removed |
| R9 | `google_cloud_scheduler_job` `0 * * * *` |
| R10 | `image/entrypoint.sh` exit mapping |
| R11 | Deployed job plus empty queue; measured by `scripts/check-empty-run.sh` |
| R12 | The runner's own unattended doctor under `SDD_PROFILE=cloud`; checked in the execution's logs |
| R13 | Cloud Run sends container stdout and stderr to Cloud Logging; `scripts/check-empty-run.sh` reads them |

## Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| 1 | Until the receiver exists, the schedule starts the job directly as `sdd-scheduler`, with `roles/run.jobsExecutor` on that job only. Cloud Build runs as its own `sdd-build` SA, with a Terraform-managed staging bucket. Images are tagged by commit, and the tag reaches Terraform through `infra/image.auto.tfvars` (DEC-43) | `roles/run.invoker` (carries service-invoke permissions too); the default compute SA for builds (the project is in an organization, so that SA may have no roles at all); `latest` tag or digest pinned by hand | Least privilege per DEC-38. An explicit build identity works whatever the org's defaults are. A committed tag file keeps `terraform plan` at no changes (R3 of 007) and makes deploys traceable to commits |
| 2 | Exit mapping in the entrypoint, with the runner in the background and SIGTERM forwarded | Keep `exec` and map elsewhere (nothing else is there); `tini -g` | The entrypoint must see the code to map it. Forwarding keeps the 143-on-stop behavior that spec 006 tests. The Phase 1 decision on the session stays open |
| 3 | Probes as Terraform jobs behind `var.probes` | One-off `gcloud run jobs deploy`; overrides on `sdd-run` | `gcloud run jobs execute` can't override the command, and the entrypoint ignores args. Terraform reuses the sidecar block, and `probes=false` removes the jobs cleanly |
| 4 | `postgres:18-alpine` pulled from Docker Hub | Mirror it into Artifact Registry | One image, pulled once per execution, at hourly volume. Mirroring goes to BACKLOG if pulls are rate-limited |
| 5 | Leave the job's `launch_stage` unset; set `"BETA"` only if the API rejects `depends_on` | Always set BETA | The docs show the beta command and annotation for container dependencies, but the API assumes GA when unset. One apply settles it (recorded as a Deviation if needed) |

## Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| AC-1 | `gh api repos/JoDi-27/sample-crm/contents/specs/jsdd.yml` decoded and grepped for `autopilot` and `claims: remote` (T1) |
| AC-2 | `scripts/cloud-build.sh`: the image is in the repo, and its time and compressed size are recorded. The cleanup policy is read with `gcloud artifacts repositories describe`. The "4 builds leaves 3" check needs the policy's background run (up to a day), so it is a recorded manual check after 4 builds (T3, T9) |
| AC-3 | `scripts/check-job.sh`: both secret env vars use `secretKeyRef` with version `1` and no plain env holds a token; `scripts/check-infra-secrets.sh` on the state; `tests/test_secrets.py -k repository` (T4) |
| AC-4 | `scripts/check-job.sh`: the job's and the scheduler's IAM bindings, and project-level bindings for the three SAs, are exactly as R4 says (T4) |
| AC-5 | `scripts/check-job.sh`: the job's JSON (image, region, limits, retries, timeout, env names and values, `db` container) plus `terraform plan -detailed-exitcode` exits 0 (T4) |
| AC-6 | `.venv/bin/pytest tests/test_entrypoint.py -k exit_map`: a stub `jsdd` exits 0..7; the container exits 0,1,2,0,0,5,6,7. The full `test_entrypoint.py` still passes, including signal and settings (T2) |
| AC-7 | `scripts/check-empty-run.sh` (T5) |
| AC-8 | `gcloud scheduler jobs describe` (schedule `0 * * * *`, state ENABLED), then two or more `sdd-run` executions started at :00 UTC in a 2-hour window, from `gcloud run jobs executions list --format=json` (T8) |
| AC-9 | Manual: `scripts/run-probes.sh sigterm` and its log timings (T6) |
| AC-10 | Manual: `scripts/run-probes.sh sidecar`, comparing the completion time with `main-exit` (T6); T7 if it fails |
| AC-11 | Manual: `scripts/run-probes.sh mvnw`: exit 0, wall time, and peak memory against 8 GiB (T6) |
| AC-12 | Manual: Cloud Billing report for Cloud Run, filtered to the project, over a calendar hour with no execution. Billing data can lag by up to a day (T9) |

## Risks and unknowns

- **60-second target (AC-7):** cold start, the image pull (about 900 MB; it may be cached), the clone, the doctor's push probe, and the queue may not fit in 60 s. If the measured time is over, the result goes back to the owner: change R11's number, or look into the image size.
- **The CRM queue must be empty:** if a spec is queued when the schedule fires, the run is a real Claude run of up to $15 (owner's choice). T5 checks the queue in the image first, since the local `jsdd` is 0.7.5 and has no `auto`.
- **Combined resource limits:** whether 2+1 vCPU and 8+1 GiB across two containers is accepted, and how it is billed, isn't documented. Settled at apply; if rejected, the run container gets 7 GiB, recorded as a Deviation.
- **Container dependencies may need BETA:** see Decision 5.
- **Waits that may run past tonight:** the "keep 3" cleanup and the billing data for AC-12 can each take up to a day. The owner chose (2026-11-10) to close tonight on what is visible: the policy configuration, and the absence of always-on resources. BACKLOG "Next" holds the re-check for the next day.
- **Organization policies:** the project is in organization 922034197058. A policy could block Docker Hub images, public-access settings, or service-account roles. Any refusal at apply goes back to the owner.
- **Image tag deleted by cleanup:** if 4 builds happen without a redeploy, the deployed tag can fall out of the newest 3 and executions fail to pull. The build script always ends by telling you to apply.
- **Parallel runs:** an hourly start during a long real run starts a second run. Remote claims keep it off the same spec (spec Out).
- **Lock file platforms:** `infra/.terraform.lock.hcl` has darwin hashes only. That's fine while Terraform runs only on the owner's Mac.

## Deviations

| Change | Why |
| --- | --- |
| `image/cloudbuild.yaml` sets `DOCKER_BUILDKIT=1` on the docker step (T3) | The first build failed: Cloud Build's docker builder runs the legacy builder, which rejects the Dockerfile's `COPY --chmod` |
| The first `gcloud builds submit` got PERMISSION_DENIED right after the APIs were enabled; the same call worked a minute later (T3) | API and IAM propagation; no change to the design |
| `google_cloud_scheduler_job` has no `retry_config` block (T4) | `retry_count = 0` is the API default and isn't stored, so the explicit block gave a diff on every plan (R3 of 007). The behavior (no retries) is the same |
| The entrypoint strips trailing newlines and carriage returns from `CLAUDE_CODE_OAUTH_TOKEN` and `GH_TOKEN`, with a test (T5) | The first deployed run failed at the doctor ("gh is not signed in"): both secrets were stored with a trailing newline, which Cloud Run injects as is. Locally `$(…)` had hidden it. Fixing it in the entrypoint covers every future secret version too |
| `scripts/check-empty-run.sh` proves R12 from the runner's result, not from doctor log lines (T5) | With `--json`, the runner prints nothing for a passing doctor; a failing one ends the run with exit 2 and FIX lines (seen on the first deployed run). So `nothing_to_do` (exit 3) shows the unattended doctor, including its claim-ref push probe, passed |
| The mvnw probe measures memory with a 1-second sampler of `/proc/meminfo` (MemTotal − MemAvailable) and the summed process RSS, not cgroup `memory.peak`/`memory.current` (T6) | The first run showed Cloud Run exposes no cgroup memory files, and Cloud Monitoring had no data points for a run this short. The `/proc/meminfo` figure covers the whole instance, sidecar included, so it is an upper bound for the run container |
| The schedule sets `attempt_deadline = "180s"` and the OAuth scope `cloud-platform` explicitly (T4) | `:run` returns as soon as the execution starts, so 180 s is ample; the scope is the documented one for calling the Cloud Run API, written out rather than left to the default |
| T8's check counts only successful executions created after the deploy (2026-11-10T23:59Z) in the first two minutes of an hour (T8) | The planned check had no time bound, and hand-fired runs carry the same creator (`sdd-scheduler`), so it could count a hand fire |
| The 3rd and 4th image builds (ca56f1be6851, a096cdf0467e) were made for the retention check only; their tag-file writes were reverted, so the job stays on 0f276ebe4f01 (T9) | Four builds are needed to see "keep the last 3"; redeploying them was not needed, and the deployed tag stays among the 3 newest |

## Amendments
