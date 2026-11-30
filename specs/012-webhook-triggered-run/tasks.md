# 012 · Tasks: Webhook-triggered run

## Tasks

- [x] **T1** Test and build the signature check → AC-1
  - files: `tests/test_webhook.py`, `receiver/app.py`
  - check: `.venv/bin/pytest tests/test_webhook.py -k signature`
  - Test first: GitHub's test vector for `signature_ok()`, then the route cases from the plan (valid, none, `sha1=`, non-hex, other secret, changed body), with no secret or digest in replies and log lines. Then `signature_ok()` and the `/webhook` route's signature step (401 and `rejected`; a missing `WEBHOOK_SECRET` gives 500 and `error`).

- [x] **T2** Test and build the delivery filter and the overlap check on the webhook path → AC-1, AC-2
  - files: `tests/test_webhook.py`, `receiver/app.py`
  - check: `.venv/bin/pytest`
  - Test first: the routing table from the plan's AC-2 row. Then `route()`, the `ignored` decision, `sweep(api, **fields)` with `event`, `ref` and `delivery`, and a lazy `RunApi`. The whole suite stays green, 009's receiver tests included.

- [x] **T3** Create the webhook secret outside Terraform → AC-6
  - files: `scripts/webhook-secret.sh`
  - check: `gcloud secrets versions describe 1 --secret=github-webhook-secret --project=sdd-runtime`
  - The script refuses to run if the secret exists and never prints the value. Run it once.

- [x] **T4** Give the receiver the secret and the branch, and deploy it → AC-6
  - files: `infra/receiver.tf`, `infra/job.tf`, `scripts/check-receiver.sh`, `infra/receiver-image.auto.tfvars`
  - check: `scripts/check-receiver.sh`
  - Add the data source, the `secretAccessor` binding (with the service's `depends_on` on it), and the `BRANCH` and `WEBHOOK_SECRET` env, with `local.repo_branch` shared with the job. Update the env name list in `check-receiver.sh`. Commit, run `scripts/cloud-build.sh receiver`, commit the tag file, then `scripts/tf.sh plan -out=tfplan`, review, and `scripts/tf.sh apply tfplan`.

- [x] **T5** Check where the secret lives on the deployed project → AC-6
  - files: `scripts/check-webhook.sh`, `scripts/check-sweep.sh`, `scripts/check-reject.sh`, `specs/012-webhook-triggered-run/plan.md`
  - check: `scripts/check-webhook.sh secret`
  - Write the script's common parts (URL, signing with the key off argv, matching lines by delivery ID, the :00 guard, executions) and the `secret` mode. Make 009's two scripts ignore lines that carry `event`. Record the versions of `gh`, `gcloud`, `jq`, `openssl` and `curl` in the plan's constitution row 6.

- [x] **T6** Check that the deployed receiver rejects unsigned and wrongly signed calls → AC-5
  - files: `scripts/check-webhook.sh`
  - check: `scripts/check-webhook.sh reject`

- [x] **T7** Register the CRM's push webhook and check it → AC-9
  - files: `scripts/github-webhook.sh`, `scripts/check-webhook.sh`
  - check: `scripts/check-webhook.sh hook`
  - Evidence quotes the new line with the newest ping's ID, time and status 200.
  - Run `scripts/github-webhook.sh` once. It creates the hook (or updates its secret) and pings it.

- [x] **T8** Check that a push to main starts one run within a minute → AC-3
  - files: `scripts/check-webhook.sh`
  - check: `scripts/check-webhook.sh started`
  - Pushes one empty commit to the CRM's main.

- [x] **T9** Check that a push while a run is going starts nothing → AC-4
  - files: `scripts/check-webhook.sh`
  - check: `scripts/check-webhook.sh skipped`
  - Starts one execution by hand and pushes one empty commit to the CRM's main.

- [x] **T10** Check that two simultaneous deliveries start at most one run → AC-8
  - files: `scripts/check-webhook.sh`
  - check: `scripts/check-webhook.sh race`

- [x] **T11** Measure the cold-start reply → AC-7
  - files: `scripts/check-webhook.sh`
  - check: manual: `scripts/check-webhook.sh cold other` passes twice and `cold main` once, at least 20 minutes apart (the script refuses a warm receiver), each reply under 5 s; the three times recorded in Evidence
  - If a run measures over 5 s, set `startup_cpu_boost = true` on the service, record a Deviation, and measure again.
  - checked: Claude ran scripts/check-webhook.sh cold other (19:28 UTC, 2.38 s), cold other (19:48, 2.25 s), cold main (20:20, 3.90 s, started sdd-run-h5sr8), each after 20+ min without a request and the instance shut down; all HTTP 200 under 5 s (2026-11-11)

- [x] **T12** Record the webhook path in the decisions and the README
  - files: `docs/decisions.md`, `README.md`, `scripts/check-webhook-docs.sh`
  - check: `scripts/check-webhook-docs.sh`
  - The script checks the DEC-46 row, DEC-44's pointer to it, and the README's webhook section with the rotation steps.
  - DEC-46 from the plan's Decisions 1 to 5; DEC-44 points to it. The README's receiver section covers the webhook path, creating and rotating the secret (new version, new pin, apply, then `scripts/github-webhook.sh`), and reading recent deliveries.

### A1 · Follow-up from verify round 1

- [x] **T13** Check inherited and custom-role access to the webhook secret → AC-6 (A1/G1)
  - files: `scripts/check-webhook.sh`
  - check: `scripts/check-webhook.sh secret`
  - Fails closed: an error from `get-ancestors-iam-policy`, or a result without both the `project` and the `organization` entry, fails the check. Evidence quotes the new ancestors `ok` line.

- [x] **T14** Check the webhook's newest ping, not its last delivery → AC-9 (A1/G2)
  - files: `scripts/check-webhook.sh`
  - check: `scripts/check-webhook.sh hook`

- [x] **T15** Clip the caller's event and delivery headers on log lines → AC-1 (A1/G3)
  - files: `receiver/app.py`, `tests/test_webhook.py`
  - check: `.venv/bin/pytest tests/test_webhook.py`
  - Test first: `test_long_headers_are_clipped` covers the `rejected` line and the missing-secret `error` line, the two an unsigned caller reaches.

- [x] **T16** Deploy the clipping receiver → AC-1 (A1/G3)
  - files: `infra/receiver-image.auto.tfvars`
  - check: `scripts/check-receiver.sh`
  - Commit T15, `scripts/cloud-build.sh receiver`, commit the tag file (it must be a commit that contains `clip()`), then plan, review and apply as in T4.

- [x] **T17** Make check-sweep.sh ignore every webhook-path line → (A1/G4)
  - files: `scripts/check-sweep.sh`
  - check: `grep -q 'NOT jsonPayload.delivery:\*' scripts/check-sweep.sh`

## Evidence

| Acceptance criterion | Result | Evidence (test, command output, manual check) |
| --- | --- | --- |
| AC-1 | pass | Round 2: `.venv/bin/pytest tests/test_webhook.py`: 22 passed, including GitHub's test vector, the signature cases, and `test_long_headers_are_clipped` (rejected and missing-secret lines, headers cut to 100 characters, no run; A1/G3). Full suite: 124 passed (21:4x UTC) |
| AC-2 | pass | `.venv/bin/pytest tests/test_webhook.py -k route`: main with none/pending/running, run branch, tag, deletion, ping, issues, non-JSON; one `run()` only for main-none, 200 for all, one line each with `event`, `ref`, `delivery`. Full suite 122 passed (T2) |
| AC-3 | pass | `scripts/check-webhook.sh started` (T8, 18:30 UTC): pushed 2643fb1 to sample-crm main; delivery ee6ea696… HTTP 200 in 1.68 s; receiver `started` sdd-run-bgp8n, created 5 s after the push, by sdd-receiver, succeeded |
| AC-4 | pass | `scripts/check-webhook.sh skipped` (T9, 18:31 UTC): sdd-run-z564v started by hand; pushed df59855; delivery 14007150… HTTP 200; receiver `skipped` naming sdd-run-z564v at 18:31:15.8, which completed at 18:31:43.8; no other execution |
| AC-5 | pass | `scripts/check-webhook.sh reject` (T6 18:28, rerun 21:07): no signature 401 `rejected` "no signature"; wrong secret 401 `rejected` "signature mismatch"; no execution started |
| AC-6 | pass | Round 2, `scripts/check-webhook.sh secret` (T13, rerun 21:40 UTC): WEBHOOK_SECRET is a secretKeyRef to version 1; secret IAM only sdd-receiver secretAccessor; "ancestors IAM (project sdd-runtime, organization 922034197058): no service account holds roles/owner, a secretmanager role, or a custom role: ok" (fails closed if a level is missing); value absent from `git grep HEAD`, `terraform state pull`, and the service config |
| AC-7 | pass | `scripts/check-webhook.sh cold` (T11, manual, each after 20+ min without a request and the instance shut down): other 19:28 UTC 2.38 s; other 19:48 2.25 s; main 20:20 3.90 s (started sdd-run-h5sr8); all HTTP 200 under 5 s |
| AC-8 | pass | `scripts/check-webhook.sh race` (T10, 18:32 UTC): after a warm-up, two signed pushes to main at once, both HTTP 200; delivery b `started` sdd-run-c59sj at 18:32:06.46, delivery a `skipped` naming it at 18:32:06.56; exactly one new execution |
| AC-9 | pass | Round 2, `scripts/check-webhook.sh hook` (T14, rerun 21:40 UTC): one hook (710482574), active, push only, …/webhook, json, secret set; "newest ping: delivery 3853491403474608000 at 2026-11-11T18:29:27.611Z, HTTP 200: ok" |
