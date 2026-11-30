# 009 · Plan: Sweep behind the receiver

## Approach

A small Python service, the receiver, goes in front of the job. It runs on Cloud Run as a public service (`sdd-receiver`) with one route, `POST /sweep`. Each call goes through three steps:

1. **Check the caller.** The receiver verifies the Google-signed ID token in `Authorization: Bearer …` for its own audience and the sweep's account.
2. **Check for a run.** It lists the job's newest executions. If any of them has not completed, it skips and replies 200.
3. **Start a run.** Otherwise it starts the job with `jobs/sdd-run:run` and replies 200.

Every call ends with one JSON log line. The hourly schedule keeps its name and account (`sdd-scheduler`, now the sweep's account). It now sends an OIDC token to the receiver instead of an OAuth call to the job, and loses its role on the job.

The receiver's decision and token logic is plain Python, tested under `pytest` with a fake Run API and a fake token verifier, test first. The receiver gets its own image (`receiver/`), built in Cloud Build by the same script as the run image and deployed through its own tag file. Everything on GCP is Terraform with a reviewed saved plan, as in 008. Rejections on the deployed receiver are probed with two temporary Scheduler jobs behind `-var probes=true`.

## Constitution check

| Article | How the plan complies |
| --- | --- |
| P1 State lives in git | The receiver keeps no state. It reads the job's executions from the Cloud Run API on every call, and stores nothing |
| P2 The kit decides | The receiver starts the job with no overrides and no spec ID. Which spec runs is still the kit's call (DEC-14, DEC-26). The overlap check is environment work that DEC-22 gives the runtime |
| P3 Cheap | The receiver scales to zero (min 0, max 1, request-based billing). About 720 calls a month, each well under a second at 1 vCPU / 512 MiB, is a few hundred vCPU-seconds, inside the free tier. Two temporary probe Scheduler jobs bring the count to 3, the free allowance per billing account, and are removed after T8 |
| 1 Happy path first | Sweep path only. No webhook, no dispatcher, no claim report (spec Out) |
| 2 Tests prove ACs | AC-1 and the token part of AC-4 are `pytest` tests. The deployed ACs are scripts over `gcloud … --format=json` and Cloud Logging. The two-hour schedule and idle billing are recorded checks |
| 3 Small increments | 10 tasks, commits `[009] Tn` |
| 4 Specs are living | Spec AC-1 is phrased as "latest execution". The design checks the newest few executions, which also catches an older one still running (Decision 1). That is a superset of the spec's behavior, so no spec change |
| 5 Decisions written down | DEC-44 records the receiver's shape, which the webhook spec builds on. DEC-43's interim direct start ends here |
| 6 Verify current docs | Checked 2026-11-11 (below): Cloud Run Admin API v2 `jobs.get`, `jobs.run` and `executions.list`; IAM roles for Cloud Run; google-auth 2.62.2 `id_token.verify_oauth2_token`; Flask 3.1.3; gunicorn 27.0.0; `python:3.14-slim`; Cloud Run structured logging; `google_cloud_run_v2_service` (`template.scaling`, `max_instance_request_concurrency`, `invoker_iam_disabled`, `deletion_protection`); deterministic `run.app` URLs; Scheduler `oidc_token`; hashicorp/google 8.11 |
| Architecture: nothing runs all the time | The receiver has min 0 instances and request-based billing (`cpu_idle = true`) |
| Architecture: the receiver only receives | It checks the caller, checks that no run is going, and starts the job. It has no repository access and no secret (the sweep path needs none) |

### Docs checked (2026-11-11)

- **Cloud Run Admin API v2**
  - `GET …/jobs/J/executions`: "sorted by creation time, descending", with `pageSize` and no filter. An execution's `completionTime` is set once it has succeeded, failed, or been cancelled.
  - `POST …/jobs/J:run` with `{}` returns a long-running Operation whose metadata is the new Execution.
- **IAM roles**
  - `roles/run.jobsExecutor` = `run.jobs.run` + `run.executions.cancel` only.
  - `roles/run.viewer` has `run.jobs.get` and `run.executions.list`/`get`; its lowest grantable resource is the job.
- **google-auth 2.62.2**: `id_token.verify_oauth2_token(token, request, audience)` checks the signature, `exp`, `iat`, `aud`, and `iss`. The app must check `email` and `email_verified` itself.
- **Scheduler**
  - `oidc_token` sends `Authorization: Bearer <id token>`.
  - Without an `audience`, the token's audience is the full target URL, so the plan sets it explicitly.
  - Only 2xx counts as success.
- **Cloud Run**
  - The service URL `https://SERVICE-PROJECT_NUMBER.REGION.run.app` is deterministic when the label fits in 63 characters.
  - A one-line JSON on stdout with `severity` and `message` becomes a structured log entry.
- **Terraform (hashicorp/google ~> 8.10)**
  - `google_cloud_run_v2_service` has `invoker_iam_disabled` (top level), `template.scaling { min_instance_count, max_instance_count }`, `template.max_instance_request_concurrency`, `ingress`, and `deletion_protection` (default true).
  - The org constraint `run.managed.requireInvokerIam` can block `invoker_iam_disabled`; it is not enforced by default.

## Design

### Files

```
receiver/app.py               Flask app: POST /sweep → verify caller → busy check → start; JSON log line per call
receiver/requirements.txt     Flask==3.1.3, gunicorn==27.0.0, google-auth[requests]==2.62.2 (exact, as pytest is)
receiver/Dockerfile           python:3.14.10-slim, non-root, gunicorn --workers 1 --threads 1 --timeout 0 app:app
receiver/cloudbuild.yaml      docker build and push of the receiver image (same shape as image/cloudbuild.yaml)
requirements-dev.txt          + -r receiver/requirements.txt
tests/test_receiver.py        AC-1 decision table, AC-4 token checks, R7 log lines (Flask test client, fakes)
scripts/cloud-build.sh        takes a target: run (default, as today) or receiver; writes infra/<target>-image tfvars
infra/receiver-image.auto.tfvars  receiver_image_tag = "<git sha>", written by the script
infra/receiver.tf             SA sdd-receiver; google_cloud_run_v2_service "sdd-receiver"; jobsExecutor + viewer on sdd-run
infra/job.tf                  scheduler: oidc_token to the receiver; the sdd-scheduler jobsExecutor binding removed
infra/variables.tf            + receiver_image_tag, receiver_probes (default false)
infra/probes.tf               + two Scheduler probe jobs for AC-4 (receiver_probes=true only; 008's probes stay behind probes)
scripts/check-job.sh          AC-4 of 008 updated: the job's IAM is now the receiver's two roles
scripts/check-receiver.sh     AC-5 config, AC-6 config, AC-7 IAM; terraform plan has no changes
scripts/check-sweep.sh        AC-2 (started) and AC-3 (skipped), fired by hand
scripts/check-reject.sh       AC-4 on the deployed receiver
```

### The receiver (`receiver/app.py`)

Configuration comes from env, set by Terraform:

- `JOB`: `projects/sdd-runtime/locations/europe-west1/jobs/sdd-run`
- `AUDIENCE`: the receiver's own URL
- `SWEEP_SA`: `sdd-scheduler@sdd-runtime.iam.gserviceaccount.com`

The code is split so the tests can replace the outside world:

```python
class RunApi:                         # REST via google.auth.transport.requests.AuthorizedSession
    def executions(self) -> list[dict]   # GET v2/{JOB}/executions?pageSize=10
    def run(self) -> str                 # POST v2/{JOB}:run {} → operation.metadata.name (falls back to operation name)

def check_caller(header, verify) -> dict | None   # None = reject; verify defaults to id_token.verify_oauth2_token
def busy(executions) -> dict | None               # first execution with no completionTime
def sweep(api, verify, header) -> (status, body)  # the route's logic; logs one line
```

- **Configuration** is read when a request arrives, not at import, so the image boots without it in tests.
- **Caller check (R4):**
  - The header must be `Bearer <token>`.
  - `verify(token, Request(), audience=AUDIENCE)` must not raise. `ValueError` and other `GoogleAuthError`s count as a failure.
  - A `TransportError` (Google's certs can't be fetched) is not a rejection: it replies 502 and logs `decision=error` at `ERROR`, starting nothing. An outage then doesn't look like an attack.
  - The claims must have `claims.get("email") == SWEEP_SA` and `claims.get("email_verified") is True`.
  - A missing or invalid token replies 401, a valid token from another account 403. Both are "rejected".
  - The token itself is never logged. A rejection logs the reason and, when the token verified, the token's `email`.
- **Busy check (R1, R2):**
  - The newest 10 executions are listed. If any has no `completionTime`, the call skips: reply 200 with `{"decision":"skipped","execution":<name>}`.
  - A pending execution has no completion time either, so it counts as busy.
  - With no executions, or all of them completed, the receiver calls `:run` and replies 200 with `{"decision":"started","execution":<name>}`.
- **API errors:** an error from the Run API replies 502 and logs `decision=error` at `ERROR`. The schedule then records a failed attempt, which is the visible signal (no retries, as today).
- **Unexpected failures (changed in A1):** a reply from the Run API that isn't JSON counts as an API error (502, `error`). Any other exception (credentials that can't be built, a missing env key, an execution without a name) becomes Flask's 500, which the catch-all handler logs as `decision=error` at `ERROR` with the exception's type and text (for example `KeyError: 'JOB'`, the token scrubbed), not as `rejected`, and replies 500. Flask's own traceback to stderr (`log_exception`) is switched off, so a request still writes exactly one line and no unscrubbed text reaches the log.
- **Other routes and methods:** any request that isn't `POST /sweep` gets 404 or 405 and a `decision=rejected` line, so every request leaves exactly one line.
- **Log line (R7):** one `print(json.dumps({...}))` per request, carrying `severity`, `message`, `decision`, `execution` and `reason`.
  - `started` and `skipped` log at `INFO`, `rejected` at `WARNING`, `error` at `ERROR`.
  - `PYTHONUNBUFFERED=1` is set in the image.
- **Concurrency (R5):** gunicorn runs 1 worker and 1 thread, and Cloud Run sends one request at a time to one instance at most.

### Infrastructure

```mermaid
flowchart LR
  sched[Scheduler sdd-run-hourly<br/>SA sdd-scheduler, no roles] -->|POST /sweep<br/>OIDC aud = receiver URL| rcv[Cloud Run service sdd-receiver<br/>public, 0..1 instances, concurrency 1<br/>SA sdd-receiver]
  rcv -->|executions.list| job[Cloud Run job sdd-run]
  rcv -->|jobs.run| job
  rcv -->|JSON log line| log[(Cloud Logging)]
```

- **`google_cloud_run_v2_service "receiver"`:**
  - Service settings: name `sdd-receiver`, `location = europe-west1`, `ingress = INGRESS_TRAFFIC_ALL`, `invoker_iam_disabled = true`, `deletion_protection = false`.
  - Template settings: `service_account = sdd-receiver`, `scaling { min_instance_count = 0, max_instance_count = 1 }`, `max_instance_request_concurrency = 1`, `timeout = "60s"`.
  - The container: image `…/sdd-runtime/receiver:${var.receiver_image_tag}`; limits 1 CPU / 512Mi with `cpu_idle = true`; env `JOB`, `AUDIENCE`, `SWEEP_SA`.
- **Receiver URL:** `local.receiver_url = "https://sdd-receiver-${data.google_project.this.number}.europe-west1.run.app"`.
  - It feeds both `AUDIENCE` on the service and the Scheduler job's audience and target, so neither depends on the service's own output (no cycle).
  - `scripts/check-receiver.sh` checks that it is in the service's `urls`.
- **IAM on the job:** `google_cloud_run_v2_job_iam_member` grants `roles/run.jobsExecutor` and `roles/run.viewer` on `sdd-run` to `sdd-receiver`.
- **Schedule:** `google_cloud_scheduler_job "hourly"` keeps its name, schedule, deadline and account.
  - `http_target.uri = "${local.receiver_url}/sweep"`.
  - `oidc_token { service_account_email = sdd-scheduler, audience = local.receiver_url }` replaces `oauth_token`.
  - `depends_on` the service.
  - `google_cloud_run_v2_job_iam_member "scheduler"` is deleted.
- **Probes (`receiver_probes = true`), for AC-4:** two Scheduler jobs that T8 fires by hand with `gcloud scheduler jobs run`. They get a yearly schedule (`0 0 1 1 *`) rather than `paused`, so forcing a run doesn't depend on how Scheduler treats paused jobs. A separate variable keeps 008's three probe jobs out of the apply.
  - `sdd-probe-wrong-audience`: signed by `sdd-scheduler`, audience `https://example.invalid`.
  - `sdd-probe-wrong-account`: signed by `sdd-run-job`, the correct audience.
  - Terraform's identity (the owner) can act as both accounts.
  - No new role is needed for either.

### Build and deploy

`scripts/cloud-build.sh [run|receiver]`:

- **`run` (the default):** works exactly as today.
- **`receiver`:** submits `receiver/` with `receiver/cloudbuild.yaml`, tags the image `…/sdd-runtime/receiver:<sha>`, and writes `infra/receiver-image.auto.tfvars`.
- **Retention:** the registry's keep-last-3 policy counts versions per package, so `run` and `receiver` each keep their own 3.
- **Deploy:** an apply goes through `scripts/tf.sh plan -out=tfplan`, a review, then `scripts/tf.sh apply tfplan`.

## Requirement coverage

| Requirement | Covered by |
| --- | --- |
| R1 | `busy()` and `sweep()` in `receiver/app.py`: a running or pending execution, so skip with 200 |
| R2 | `sweep()`: no busy execution, so one `:run` |
| R3 | `infra/job.tf` Scheduler: hourly, `oidc_token` from `sdd-scheduler` to `/sweep`; the direct `jobs/…:run` target and the job binding removed |
| R4 | `check_caller()`: verified signature, audience, issuer, expiry, plus `email == SWEEP_SA` and `email_verified` |
| R5 | `infra/receiver.tf`: europe-west1, scaling 0..1, concurrency 1, `cpu_idle`; gunicorn 1×1; no repository URL, token or secret in its config |
| R6 | `infra/receiver.tf` and `infra/job.tf` IAM; `sdd-scheduler` left with no role |
| R7 | The JSON log line in `sweep()`, plus the 404/405 handler and the `error` path |

## Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| 1 | Busy = any of the newest 10 executions has no `completionTime` | `jobs.get` and `latestCreatedExecution.completionStatus` in {RUNNING, PENDING} | The executions list is documented as newest first. It also catches an older execution still running after a brief overshoot (DEC-22), and doesn't rely on a summary field whose freshness after `:run` is undocumented. Both need `roles/run.viewer` |
| 2 | Receiver stack: Flask + gunicorn (1 worker, 1 thread) on `python:3.14-slim`, google-auth for tokens, plain REST to the Run API | stdlib `http.server`; the `google-cloud-run` client; Cloud Run functions | Flask is Cloud Run's documented Python pattern and testable with its test client. REST keeps the image to three packages. One thread matches concurrency 1. DEC-04 already fixes Python |
| 3 | The audience is the receiver's deterministic `run.app` URL, computed from the project number | Reference the service's `uri` (the receiver needs its own audience in env, so that is a cycle); a made-up audience string | Documented and predictable for a short name. The same value is the URL Scheduler calls, as Google's examples show |
| 4 | Reuse `sdd-scheduler` as the sweep's account (DEC-38 "Sweep SA") and remove its role | A new `sdd-sweep` account | No account churn. Its only remaining power is to be the identity the receiver trusts |
| 5 | The receiver gets its own image and tag file, built by the same script | One image with both programs; build from source with `gcloud run deploy --source` | Keeps the run image unchanged. The tag-file deploy of DEC-43 stays the one way images reach GCP |
| 8 | Exact pins: Flask 3.1.3, gunicorn 27.0.0, google-auth 2.62.2, `python:3.14.10-slim` | `~=` ranges and the floating `3.14-slim` tag | The project pins exactly elsewhere (`pytest==9.2.0`); a rebuild from the same commit gets the same versions |
| 6 | Skips reply 200; rejections 401/403; Run API errors 502 | Skip with 409 or 429 | Scheduler counts only 2xx as success (spec S2). Errors should show as failed attempts |
| 7 | AC-4's deployed rejections come from two probe Scheduler jobs behind their own `receiver_probes` variable | Mint tokens with `gcloud auth print-identity-token --impersonate-service-account` | Impersonation needs `serviceAccountTokenCreator`, a new IAM grant. Scheduler already mints tokens for accounts Terraform can act as |

DEC-44 in `docs/decisions.md` records Decisions 1 to 5, since the webhook spec adds its path to this receiver.

## Test strategy

| Acceptance criterion | Verified by (unit, integration, e2e, manual) |
| --- | --- |
| AC-1 | Unit: `.venv/bin/pytest tests/test_receiver.py -k decision`. A fake `RunApi` returns a newest-first list for each case: none; one pending (no completion time); running; succeeded; failed; cancelled; plus an older one running under a newer completed one. The test asserts `run()` call counts (1 for none, succeeded, failed and cancelled; 0 otherwise) and status 200 every time (T1) |
| AC-2 | `scripts/check-sweep.sh started`: no execution running; fire `sdd-run-hourly` by hand. Exactly one new execution appears, created by `sdd-receiver`, and it ends succeeded. The receiver's log line names it with `decision=started` (T7) |
| AC-3 | `scripts/check-sweep.sh skipped`: `gcloud run jobs execute sdd-run --async` by hand, then fire the schedule at once. No new execution; the Scheduler attempt is logged as succeeded; the log line has `decision=skipped` and the hand-started execution's name. The script also confirms the hand-started execution still had no `completionTime` when the log line was written, so a slow dispatch shows as a clear failure and not a confusing `started` (T7) |
| AC-4 | Unit: `pytest -k token` covers no header, not Bearer, a verify that raises, a wrong email, and `email_verified` false. Deployed: `scripts/check-reject.sh`, run in T8, sends `curl` with no token and with a garbage token, then fires the two probe Scheduler jobs. It expects no new execution, and `decision=rejected` log lines with 401/403 |
| AC-5 | `scripts/check-receiver.sh`: Scheduler config (`0 * * * *`, URI `…/sweep`, OIDC from `sdd-scheduler`, the audience). Then manual over two hours: two receiver log lines at :00 UTC, each started or skipped (T11) |
| AC-6 | `scripts/check-receiver.sh`: region, min 0, max 1, concurrency 1, `cpu_idle`. Manual: Cloud Monitoring `run.googleapis.com/container/billable_instance_time` for `sdd-receiver` between two hourly calls shows no time but the instance's shutdown (a few seconds, matching the gunicorn shutdown log lines) from :05 to :59 (T11) |
| AC-7 | `scripts/check-receiver.sh`: the job's IAM is exactly jobsExecutor + viewer for `sdd-receiver`; `sdd-scheduler` and `sdd-receiver` have no project roles; the receiver's service IAM grants no one invoker. Also the updated `scripts/check-job.sh` (T6) |

## Risks and unknowns

- **Org policy on public services.** `constraints/run.managed.requireInvokerIam` could refuse `invoker_iam_disabled`. It is not enforced by default, and the project is in organization 922034197058. A refusal at apply goes back to the owner; DEC-37 depends on a public receiver.
- **`Authorization` header pass-through.** No doc says Cloud Run leaves `Authorization` alone on a public service, only that it rewrites `X-Serverless-Authorization`. T7 shows it works, because a started run needs a verified token. If it doesn't, the plan stops for the owner.
- **Job-level `run.viewer` reaching executions.** The receiver reads `jobs/sdd-run/executions` with a role granted on the job. If that returns 403, the fallback is the same role at project level, recorded as a Deviation.
- **Execution name from `:run`.** The Operation's metadata should be the Execution (API proto), but the REST page only says "Operation". If the name is missing, the log names the operation and T7's check matches on time instead.
- **gunicorn 27.0.0 is one day old.** If it misbehaves, pin the last 26.x (recorded as a Deviation).
- **Scheduler change in place.** Switching `oauth_token` to `oidc_token` should update in place. If the provider replaces the job instead, the hourly start pauses for one apply only.
- **`invoker_iam_disabled` with the GA provider.** The registry example uses `google-beta`; T5 runs `terraform validate` with hashicorp/google first. If the GA provider refuses it, the receiver gets `google-beta` for that one resource, recorded as a Deviation.
- **008's scripts.** `scripts/check-empty-run.sh` fires the schedule, so it now goes through the receiver and still works. `scripts/check-job.sh`'s IAM line changes in T6.
- **A check-then-start race** stays open when two callers arrive at once (DEC-22 accepts it). The schedule is the only caller here, so it can't happen in this spec.

## Deviations

| Change | Why |
| --- | --- |
| gunicorn runs with `--no-control-socket` (T7) | gunicorn 27.0.0 opens a control socket under the user's home by default; the receiver's user has none, so it logged `Control server error: [Errno 13] Permission denied: '/home/receiver'` at boot. The receiver doesn't use the control interface |
| Tasks reordered after T8: the README update is now T9, the delivery measurement T10, and the two-hour watch T11 (was T9) | The watch waits for two scheduled hours; the docs and the measurement don't depend on it |
| The receiver runs in the gen2 execution environment (T7) | In T7's re-run, one of six decision lines never reached Cloud Logging (a correct skip at 12:04:25 UTC with HTTP 200, no stdout entry 4 minutes later); the others arrived within milliseconds. The owner chose to fix and measure: gen2 plus the gunicorn fix, then T10 counts lines over 10 sweeps. If loss repeats, it goes back to the owner (Logging API writes, or R7 as best effort) |
| AC-6 reworded (T11): billable time between calls allows the instance's startup and shutdown | T11 measured 2.1 s billed at 13:16–13:17 UTC with no request, matching the idle instance's shutdown at 13:15:10; Cloud Run bills startup and shutdown. The owner agreed to reword the AC rather than chase zero (about 1,500 vCPU-s a month, inside the free tier) |
| A1/G2: gunicorn serves the factory `app:create_app()`, not `app:app`; `check_caller(header, verify, audience, sweep_sa)` returns `(status, reason, email)` and runs in the route, and `sweep(api)` only decides | The factory reads config per request and lets tests pass fakes for the Run API and the token check; keeping the caller check out of `sweep()` leaves the decision testable on its own. Behavior is as designed (verify round 1) |

## Amendments

### A1 · Verify round 1 (2026-11-11)

Source: verify-report.md round 1, approved by the owner, 2026-11-11.

| Gap | Action | Became |
| --- | --- | --- |
| G1 | Fix the code: unexpected failures are logged as `error` with their text, not `rejected` (option a) | T12, T13 |
| G2 | Record a Deviation | Deviations row A1/G2 |

#### Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| A1-1 | G1: fix the code (option a) | (b) move to BACKLOG.md and close with R7 partial | R7 promises a "failed" line with the error; a failure logged as a rejection hides an outage among callers turned away. Chosen by the owner |
| A1-2 | Catch unexpected exceptions at the app's edge: the catch-all handler logs any 5xx as `error` with the original exception's type and text, and `RunApi._call` maps a non-JSON reply to `ApiError`. The reply to such a failure is 500, where option (a) as written implied 502 | A bare `except Exception` in `sweep()` | The edge also covers failures outside `sweep()`, such as building `RunApi()` (credentials) or a missing env key, with one rule. Either code is a failed attempt for the schedule |
| A1-3 | Switch off Flask's `log_exception` traceback | Keep the traceback next to the JSON line | R7 promises one line per request, and the traceback could carry unscrubbed text; the JSON line already names the error |

#### Constitution check

| Article | How the amendment complies |
| --- | --- |
| 2 Tests prove ACs | T12 writes `test_log_unexpected_error` first and sees it fail; T13 re-runs the deployed checks |
| 3 Small increments | 2 tasks, commits `[009] T12`, `[009] T13`; the redeploy goes through Terraform with a reviewed saved plan, as T5 to T8 did |
| 6 Verify current docs | Flask 3.1 "Handling Application Errors": an unhandled exception reaches a handler registered for `HTTPException` as `InternalServerError`, with the cause in `e.original_exception` |

#### Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| R7 (the error line; no AC names it) | `test_log_unexpected_error` in `tests/test_receiver.py`: a fake whose `executions()` raises `ValueError`, and a `RunApi` whose session replies with non-JSON; each gives exactly one stdout line, `decision=error`, `ERROR`, with the error's type and text and never the token, and nothing on stderr |
| AC-5, AC-6, AC-7 | Re-checked on the redeployed receiver by T13: `scripts/check-receiver.sh` (schedule, shape with the new image tag, IAM, no Terraform changes). A `scripts/check-sweep.sh started` smoke run follows; it is not the task's check |

#### Risks

- The redeploy changes the image only; if the apply plan shows anything else, stop and show the owner.
