# 012 · Plan: Webhook-triggered run

## Approach

Add a second route, `POST /webhook`, to the receiver that spec 009 built. The route has four steps:

1. **Check the signature.** It computes HMAC-SHA256 of the raw body with the webhook secret and compares it, in constant time, with `X-Hub-Signature-256`.
2. **Filter the delivery.** Only a `push` event whose `ref` is `refs/heads/<BRANCH>` and that isn't a branch deletion goes on. Anything else is `ignored` with a 200 reply.
3. **Run the overlap check.** It calls the same `sweep()` the hourly path uses, so the overlap check stays in one place (DEC-22).
4. **Log one line.** It writes one JSON line, like the sweep, with the event, ref and delivery ID added.

The webhook secret is a new Secret Manager secret, `github-webhook-secret`. A script creates it outside Terraform, so its value never reaches the state (DEC-36). Terraform pins it into the receiver's environment and grants only `sdd-receiver` access to it (DEC-38). A second script registers the CRM's push webhook with the owner's `gh` login, reading the secret straight from Secret Manager.

The signature check and the routing are plain Python, tested first under `pytest` with the same fakes as spec 009. The deployed behavior is checked by one script, `scripts/check-webhook.sh`, with a mode per AC. It signs its own deliveries with the secret and, for AC-3 and AC-4, pushes an empty commit to the CRM's main branch.

## Constitution check

| Article | How the plan complies |
| --- | --- |
| P1 State lives in git | The receiver still keeps no state. Each delivery is decided from its own body and the job's executions |
| P2 The kit decides | The receiver starts the job with no overrides and no spec ID; a push only says "something may be ready", and the kit's queue decides what runs (DEC-14, DEC-26) |
| P3 Cheap | No new always-on resource. The receiver still scales to zero; the secret has one version and one accessor, within Secret Manager's free tier |
| 1 Happy path first | One route, one secret, one webhook. Rotation stays a documented manual step; parallel runs stay in ND-07 |
| 2 Tests prove ACs | AC-1 and AC-2 are `pytest`; AC-3 to AC-9 are modes of `scripts/check-webhook.sh` against the deployed receiver |
| 3 Small increments | 12 tasks, one commit each |
| 5 Decisions written down | DEC-46 records the webhook path's shape; DEC-44's "the webhook path is added to the same service" now points to it |
| 6 Verify current docs | GitHub's [validating deliveries](https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries) (header, `sha256=` hex, raw body, constant-time compare, test vector), [troubleshooting](https://docs.github.com/en/webhooks/testing-and-troubleshooting-webhooks/troubleshooting-webhooks) (10 s timeout, 2xx is success), and [repository webhooks REST](https://docs.github.com/en/rest/repos/webhooks) (create, list, ping, deliveries), read 2026-11-11. Python's `hmac` (stdlib, 3.14). Tools the scripts use, as installed on the owner's machine (recorded in T5): `gh` 2.93.0 (`gh api --input -`), Google Cloud SDK 592.0.0 (`secrets create --data-file=-`, `secrets versions access`), `jq` 1.7.1, OpenSSL 4.1.0 (`rand -hex` only), `curl` 8.7.1. No new package; Flask 3.1.3 and google-auth 2.62.2 stay as pinned |
| Checklist: nothing runs all the time | Unchanged: 0..1 instances, CPU only during requests |
| Checklist: the receiver only receives | It checks the signature, checks for a run, and starts one. It never reads or writes the repository: the delivery body comes from GitHub, not from a clone |

## Design

### Files

```
receiver/app.py                 + POST /webhook: signature → filter → sweep(); "ignored" decision; lazy RunApi
tests/test_webhook.py           AC-1 signature cases (incl. GitHub's test vector), AC-2 routing table and log lines
infra/receiver.tf               + data "github-webhook-secret"; secretAccessor for sdd-receiver; env BRANCH, WEBHOOK_SECRET
infra/job.tf                    REPO_BRANCH from a shared local.repo_branch (the receiver's BRANCH uses the same value)
scripts/webhook-secret.sh       creates github-webhook-secret version 1 from 32 random bytes (hex), never printing it
scripts/github-webhook.sh       creates or updates the CRM's push webhook to <receiver>/webhook with the secret; pings it
scripts/check-receiver.sh       the env list is now AUDIENCE, BRANCH, JOB, SWEEP_SA, WEBHOOK_SECRET (009's AC-6)
scripts/check-webhook.sh        deployed checks, one mode per AC: secret, reject, hook, started, skipped, race, cold
README.md                       "The receiver" section: the webhook path, the secret, rotating it, reading deliveries
docs/decisions.md               DEC-46 (new); DEC-44 points to it
```

### The webhook route (`receiver/app.py`)

New configuration from env, read per request like the rest:

- `BRANCH`: `main`.
- `WEBHOOK_SECRET`: from Secret Manager. A trailing `\r` or `\n` is stripped, as the run does for its tokens (008).

The route:

```python
def signature_ok(secret: bytes, body: bytes, header: str | None) -> bool
    # header must be "sha256=<64 hex>"; hmac.compare_digest(expected, given)

def route(event: str | None, payload: dict | None, branch: str) -> tuple[bool, str]
    # (True, ref) only for event == "push", payload["ref"] == f"refs/heads/{branch}", not payload.get("deleted")
    # else (False, reason), e.g. "ping", "push to refs/heads/autopilot/…", "branch deleted", "issues"
```

1. **Signature (R4).** The body is `request.get_data()`, the raw bytes, read before any JSON parsing.
   - A missing header, a header that isn't `sha256=` followed by 64 hex characters, or a mismatch replies 401 and logs `rejected`.
   - The line carries the reason ("no signature", "malformed signature", "signature mismatch") and the `X-GitHub-Delivery` ID when there is one.
   - Neither the secret nor the expected digest is ever logged or returned.
   - An empty or missing `WEBHOOK_SECRET` is a configuration error. It replies 500 and logs `error`, and it never accepts a call.
2. **Filter (R3).** The body is parsed only after the signature passes. A body that isn't a JSON object is `ignored`.
   - `ignored` replies 200 with `{"decision":"ignored"}`. `SEVERITY` gains `"ignored": "INFO"`.
   - It logs at `INFO` with `event`, `ref` (when there is one) and `delivery`.
3. **Overlap check (R1, R2).** It calls the existing `sweep(api)`, so the started, skipped and error lines and replies are exactly the sweep's.
   - Those lines also gain `event`, `ref` and `delivery`.
   - `sweep()` gets an optional `**fields` argument it passes to `log()`.
4. **Lazy API.** `RunApi` is built only when the route reaches the overlap check.
   - Ignored and rejected deliveries never fetch credentials.
   - This keeps them fast on a cold start (R7), and it is how AC-7 is measured.

Spec 009's `/sweep` route and its token check are unchanged. The catch-all 404/405 handler and the error handler stay as they are, so every request still writes exactly one line (R8).

### Infrastructure

```mermaid
flowchart LR
  gh[GitHub sample-crm<br/>push webhook] -->|POST /webhook<br/>X-Hub-Signature-256| rcv[sdd-receiver<br/>0..1 instances, concurrency 1]
  sched[sdd-run-hourly] -->|POST /sweep, OIDC| rcv
  sm[(Secret Manager<br/>github-webhook-secret v1)] -.->|env WEBHOOK_SECRET at start| rcv
  rcv -->|executions.list / jobs.run| job[sdd-run]
```

- **Secret.**
  - `scripts/webhook-secret.sh` runs `openssl rand -hex 32 | tr -d '\n' | gcloud secrets create github-webhook-secret --replication-policy=automatic --data-file=-`.
  - It refuses to run if the secret already exists, so rotating is a deliberate `gcloud secrets versions add` (README).
  - Terraform reads it with `data "google_secret_manager_secret" "webhook"`.
  - `google_secret_manager_secret_iam_member "receiver_webhook"` grants `roles/secretmanager.secretAccessor` to `sdd-receiver`.
  - The service gets `depends_on = [google_secret_manager_secret_iam_member.receiver_webhook]`. Cloud Run checks secret access when it creates the revision, which is why `infra/job.tf` has the same `depends_on` for the job's secrets.
- **Receiver env.**
  - `env { name = "WEBHOOK_SECRET" value_source { secret_key_ref { secret = …secret_id, version = "1" } } }`, the same shape as the job's tokens.
  - `env { name = "BRANCH" value = local.repo_branch }`.
  - `local.repo_branch = "main"` moves to `job.tf`'s locals, and the job's `REPO_BRANCH` uses it too, so the two cannot drift.
- **Webhook.** `scripts/github-webhook.sh` lists the CRM's hooks.
  - If none points at `<receiver>/webhook`, it creates one: `name=web`, `events=["push"]`, `active=true`, `config.content_type=json`, `config.insecure_ssl="0"`, and the secret.
  - If one exists, it PATCHes the config with the secret (GitHub drops a secret not resent on update).
  - The JSON goes to `gh api --input -` on stdin, built with `jq` from the secret read by `gcloud secrets versions access 1`, so the value never appears in argv or output.
  - It then pings the hook.
  - The owner's `gh` login has the `repo` scope, which covers repository hooks.
- **Deploy.** The flow is the 009 one: commit, `scripts/cloud-build.sh receiver`, commit the tag file, `scripts/tf.sh plan -out=tfplan`, review, then `scripts/tf.sh apply tfplan`. The service's spec changes, so Cloud Run rolls out a new revision.

### The deployed checks (`scripts/check-webhook.sh <mode>`)

The script signs its own deliveries for `reject`, `race` and `cold`:

- It reads the secret once into a shell variable (`gcloud secrets versions access 1`) and never prints it.
- It never puts it in argv either, since argv is visible in `ps`. It signs with a short `python3 -c` (`hmac`) that reads the key from an exported env variable and the body from a file. It searches with `grep -F -f <(printf '%s' "$secret")`.
- It sends bodies with `curl --data-binary @file`, so the signed bytes are the sent bytes.

Shared rules for every mode that reads the receiver's decision:

- **Match by delivery.** The script matches the receiver's line by `jsonPayload.delivery`: the `X-GitHub-Delivery` ID it sent, or, for a real push, the ID GitHub recorded for that push in the hook's deliveries. It never takes "the first line since", because ignored run-branch pushes and pings now write lines too.
- **Stay clear of the sweep.** It refuses to start within 3 minutes either side of :00 UTC, when the hourly sweep can start an execution or write a line.

| Mode | What it does | AC |
| --- | --- | --- |
| `secret` | The service's `WEBHOOK_SECRET` is a `secretKeyRef` at version `1` and not a plain value. The secret's IAM policy is exactly `secretAccessor: sdd-receiver`, and no other service account holds a role on it. At project level, no service account holds `roles/owner` or any `roles/secretmanager.*` (`roles/editor` lacks `secretmanager.versions.access`). The value (read once) is absent from `git grep` of HEAD, from `terraform state pull`, and from the service's plain env. The image is built only from `receiver/` at a commit, so `git grep` of that commit covers it | AC-6 |
| `reject` | It posts to `/webhook` with no signature and with a signature made with another secret. Each gets 401 and a `rejected` line with that reason, and no execution starts | AC-5 |
| `hook` | `gh api repos/JoDi-27/sample-crm/hooks`: exactly one hook, active, events `["push"]`, URL `<receiver>/webhook`, `content_type` json, a secret set, and `last_response.code == 200` (the ping) | AC-9 |
| `started` | It waits for a quiet job, then pushes an empty commit (`webhook check <time>`) to the CRM's main from a scratch clone. Then it checks: the hook's delivery for that push has `status_code` 200; exactly one new execution starts, with a `createTime` within 60 s of the push; and the receiver's `started` line names it. The run itself ends in success on the empty queue | AC-3 |
| `skipped` | It starts an execution by hand (`gcloud run jobs execute --async`) and pushes an empty commit as soon as that returns. The hand-started run exits within about a minute on the empty queue, so if it has a `completionTime` before the delivery's timestamp, the script fails with that message rather than a confusing `started`, as 009's `check-sweep.sh skipped` does. Then it checks: the delivery got 200; the receiver's `skipped` line names the hand-started execution; that execution was still going at the line's time; and no other execution appeared | AC-4 |
| `race` | It waits for a quiet job and warms the receiver with one ignored delivery, so neither racing request waits on a cold start. It then sends two signed push deliveries for `refs/heads/main` at once (two backgrounded `curl`s) and records both HTTP codes. It passes when one new execution appears, with one `started` line, and the other delivery got either a `skipped` line or a 429 from Cloud Run's queue (which writes no line and starts nothing). If two executions appear, it checks AC-8's second branch itself: both end, and the CRM has no new `autopilot/*` branch, pull request or `refs/sdd-claims/*` ref since the start. It then passes and prints "overshoot" | AC-8 |
| `cold [other\|main]` | It fails unless the receiver's last log line is at least 20 minutes old (scaled to zero). It then sends one signed push and reports `curl`'s `time_total`, failing above 5 s. `other` pushes `refs/heads/check-cold` (ignored, no run). `main` pushes `refs/heads/main` on a quiet job, which builds credentials, lists executions and starts a run on the empty queue: the slowest path, and the one GitHub's 10 s limit is about. It is run three times, at least 20 minutes apart: `other`, `other`, `main` | AC-7 |

`started` and `skipped` push to the CRM's real main branch. The empty commit changes no file, and the kit's queue on the test bed stays empty, so each run exits within a minute (FR-RUN-03).

## Requirement coverage

| Requirement | Covered by |
| --- | --- |
| R1 | `/webhook` → `route()` accepts a push to `refs/heads/BRANCH` → `sweep()` starts one execution; GitHub's webhook delivers within seconds |
| R2 | `sweep()`'s busy check, shared with `/sweep`: skip with 200 |
| R3 | `route()`: ping, other events, other refs, tags and deletions are `ignored` with 200 |
| R4 | `signature_ok()` on the raw body with `hmac.compare_digest`; 401 and a `rejected` line; the secret and the digest never logged |
| R5 | `infra/receiver.tf`: `secret_key_ref` version 1, accessor only `sdd-receiver`; the secret created outside Terraform by `scripts/webhook-secret.sh` |
| R6 | Concurrency 1 and at most one instance serialize deliveries; the second sees the first's execution in the busy check. Remote claims keep any overshoot off a spec (DEC-21, DEC-22) |
| R7 | Lazy `RunApi`, no new imports on the path; measured by `check-webhook.sh cold` |
| R8 | One JSON line per request: `started`, `skipped`, `ignored`, `rejected` or `error`, with `event`, `ref` and `delivery` |
| R9 | `scripts/github-webhook.sh`; checked by `check-webhook.sh hook` |

## Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| 1 | The webhook path is a second route, `POST /webhook`, on `sdd-receiver`, reusing `sweep()` | A separate service; one route that tells the caller apart by header | DEC-44 planned it this way. One service keeps one overlap check (DEC-22), and separate routes keep the two auth checks from mixing |
| 2 | Ignored deliveries (ping, other refs, tags, deletions, other events) reply 200 | 202 or 204; 4xx for other events | GitHub counts only 2xx as success. A run-branch push is normal traffic and shouldn't show as a failed delivery |
| 3 | The secret is created outside Terraform by a script, and Terraform only reads it and pins version 1 | `google_secret_manager_secret_version` with `random_password` | DEC-36: secret values never reach the state, which the run's two tokens already follow |
| 4 | The CRM's webhook is registered by a script using the owner's `gh` login | Terraform's `integrations/github` provider; the GitHub UI by hand | The provider would store the secret in the state (DEC-36). A script is repeatable and checkable, unlike the UI. `gh` already has the `repo` scope |
| 5 | The receiver gets `BRANCH` from the same local as the job's `REPO_BRANCH` | A second literal `"main"` | One value, so the filter can't drift from what the run clones |
| 6 | The deployed checks sign their own deliveries with the real secret, read by the owner's `gcloud` | Only real pushes; GitHub's redelivery API | Races and cold starts need control over timing that real pushes don't give. AC-3 and AC-4 still use real pushes, so the GitHub side is proven too |
| 7 | `RunApi` is built lazily, only for deliveries that reach the overlap check | Build it on every request, as today | Ignored and rejected calls don't need credentials. A cold ignored delivery then measures the receiver's own start, which R7 bounds |

Decisions 1 to 5 go into `docs/decisions.md` as **DEC-46** (webhook path), since a rotation, ND-07's dispatcher, or a second repository would build on them.

## Test strategy

| Acceptance criterion | Verified by (unit, integration, e2e, manual) |
| --- | --- |
| AC-1 | Unit: `.venv/bin/pytest tests/test_webhook.py -k signature`. Cases: GitHub's documented test vector (`It's a Secret to Everybody`, `Hello, World!`, `sha256=757107ea…3e17`) for `signature_ok()`; and, through the Flask client, a valid signature, no header, `sha1=…`, `sha256=` with non-hex, one for another secret, and one for a changed body. Only the valid one gets past (a fake API with no running execution sees one `run()`); the others reply 401 with zero `run()` calls. The test also asserts that no reply body and no captured log line contains the secret or the expected hex digest (T1, T2) |
| AC-2 | Unit: `.venv/bin/pytest tests/test_webhook.py -k route`. A table: push to main with none, pending and running executions; push to `refs/heads/autopilot/012-x`; push to `refs/tags/v1`; push to main with `deleted: true`; `ping`; `issues`; a body that isn't JSON. It asserts `run()` counts (1 only for the first), status 200 for all, the decision, and one log line each with `event`, `ref` and `delivery` (T2) |
| AC-3 | `scripts/check-webhook.sh started` (T8) |
| AC-4 | `scripts/check-webhook.sh skipped` (T9) |
| AC-5 | `scripts/check-webhook.sh reject` (T6) |
| AC-6 | `scripts/check-webhook.sh secret` (T5); `scripts/check-receiver.sh` also checks the env names and that `terraform plan` shows no changes (T4) |
| AC-7 | `scripts/check-webhook.sh cold other` twice and `cold main` once, at least 20 minutes apart, each under 5 s (T11) |
| AC-8 | `scripts/check-webhook.sh race` (T10) |
| AC-9 | `scripts/check-webhook.sh hook` (T7) |

## Risks and unknowns

- **Cold start over 5 s.** Spec 009 did not time a cold reply. Python 3.14-slim with Flask, gunicorn and a lazy google-auth should start in about 2 to 3 s on gen2. If `cold` measures more, the fallback is `startup_cpu_boost = true` on the service (a few CPU-seconds per start), recorded as a Deviation. If that is still not enough, the plan stops for the owner (min instances 1 would break P3).
- **The new execution showing up in the list right after `:run`.** The race check relies on the second delivery seeing the first's execution. `:run` returns once the Execution exists (its name is in the operation metadata, 009 Risks), so the list should include it. If `race` sees two executions, DEC-22's accepted overshoot applies: remote claims keep them off one spec, and AC-8's second branch is checked from their logs.
- **429 from Cloud Run's request queue.** With one instance handling one request at a time, a second request waits only briefly and can get a 429 from Cloud Run itself, which the app never sees. A real GitHub delivery would then count as failed. GitHub doesn't retry it, but the run the first delivery started, or the next sweep, picks the work up. `race` accepts a 429 that started nothing.
- **`skipped` timing.** The hand-started run lasts about a minute. A delivery slower than that makes the check fail with a clear message; rerun it.
- **Brief overshoot past one instance.** Cloud Run can briefly exceed `max_instance_count` during a rollout. DEC-22 already accepts this, for the same reason.
- **Empty commits on the CRM's main.** `started` and `skipped` add two empty commits to the test bed's history. They change no file and add no spec. The owner approving this plan approves those pushes.
- **`gh` scope for hooks.** The REST page names `repo` for the hook config endpoints, and the owner's login has `repo`. If creation is refused, the owner adds `admin:repo_hook` with `gh auth refresh -s admin:repo_hook`.
- **A failed delivery is not retried** (DEC-37). The hourly sweep is the safety net, as before.
- **009's check scripts.** `check-receiver.sh` asserts the exact env name list, so T4 updates it. `check-sweep.sh` (first line since) and `check-reject.sh` (count of `rejected` lines) can now see webhook traffic too, such as a run-branch push or a stray unsigned call. T5 makes both filter on `jsonPayload.event` being absent, since only webhook lines carry it.

## Deviations

| Task | Change | Why |
| --- | --- | --- |
| T11 | `cold` counts idle time from the last request (a line with `decision`), not from the last log line, and also requires the instance's shutdown line to be the newest line | Cloud Run shuts an idle instance down about 15 minutes after its last request and logs that, so "last line 20 minutes old" waited 35 minutes, and the hourly sweep reset it before it was reached. AC-7's "no request for at least 20 minutes" is what the script now checks, plus proof the instance is gone |

## Amendments

### A1 · Verify round 1 (2026-11-11)

Source: verify-report.md round 1, approved by the owner, 2026-11-11.

| Gap | Action | Became |
| --- | --- | --- |
| G1 | Fix the check: `secret` mode reads the project's ancestors' IAM policies and fails on custom roles | T13 |
| G2 | Fix the check: `hook` mode requires the newest ping delivery to be 200 | T14 |
| G3 | Fix the code: truncate the caller's `X-GitHub-Event` and `X-GitHub-Delivery` to 100 characters on log lines | T15 (code and test), T16 (deploy) |
| G4 | Fix the script: `check-sweep.sh` ignores every line that carries `delivery` too | T17 |

#### Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| A1-1 | G1: (a) `gcloud projects get-ancestors-iam-policy`, flagging any service account with `roles/owner`, a `roles/secretmanager.*` role, or a custom role (`projects/…/roles/…`, `organizations/…/roles/…`) at any level. The check fails closed: an error, or a result missing the project or organization entry, fails it | (b) a Deviation | Chosen by the owner. One call covers the project and its organization (922034197058; no folder today). `roles/editor` and the predefined service agent roles lack `secretmanager.versions.access` |
| A1-2 | G2: (a) the newest `ping` in the hook's last 100 deliveries must have `status_code` 200; with none in the page, the check fails and says to run `scripts/github-webhook.sh` | (b) change AC-9 | Chosen by the owner. The check stays read-only; re-pinging is the registration script's job |
| A1-3 | G3: (a) a `clip()` helper caps both header values at 100 characters on every webhook line | (b) a Deviation; (c) BACKLOG | Chosen by the owner. GitHub's event names and delivery GUIDs are far shorter |

#### Constitution check

| Article | How the amendment complies |
| --- | --- |
| 2 Tests prove ACs | G3 gets a unit test in `tests/test_webhook.py`; G1 and G2 tighten the deployed checks of AC-6 and AC-9 |
| Checklist: the receiver only receives | Unchanged; G3 only shortens what it logs |

#### Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| AC-6 | `scripts/check-webhook.sh secret`, now over the ancestors' policies and custom roles (T13) |
| AC-9 | `scripts/check-webhook.sh hook`, now on the newest ping (T14) |
| AC-1 | `.venv/bin/pytest tests/test_webhook.py`, plus `test_long_headers_are_clipped` on the `rejected` and missing-secret `error` lines (T15); deployed by T16, checked by `scripts/check-receiver.sh` |

