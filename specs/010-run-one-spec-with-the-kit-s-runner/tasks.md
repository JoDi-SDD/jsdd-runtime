# 010 · Tasks: Run one spec with the kit's runner

## Tasks

- [x] **T1** Capture the runner's output and print the four sections → AC-2, AC-3, AC-4
  - files: `image/entrypoint.sh`, `tests/stub/claude`, `tests/stub-jsdd/jsdd`, `tests/conftest.py`, `tests/test_entrypoint.py`
  - check: `PLATFORM=linux/arm64 .venv/bin/pytest tests/test_entrypoint.py`
  - Test first: add the stub's `noisy` mode (stream lines, an event line appended to `$JSDD_EVENTS`, a stderr line, exit `$STUB_EXIT`, default 0) and `STUB_JSDD_SILENT=1` to the stub runner; add `test_sections_printed_in_order` (`noisy` with `STUB_EXIT=0` and `STUB_EXIT=1`: `runner result`, `session stream`, `event log`, `claims` headers in that order, each with its content, exit status per DEC-28) and `test_missing_items_are_named` (nothing-to-do run: the stream says missing, exit 0; the silent stub runner: runner result says missing, exit code unchanged; claims failing because the fixture's origin is gone after the run: claims says missing, exit code unchanged). Make `runner_json` read the `runner result` section, and keep `test_exit_map`, the flag, profile, and nothing-to-do tests green.
  - Then the entrypoint: set `JSDD_SESSION_ID` (`uuidgen`) and `JSDD_EVENTS=/home/runner/run-out/events.ndjson` before the runner; runner stdout and stderr to `/home/runner/run-out/`; the runner's JSON printed compacted to one line (`jq -c`); the stream at `.git/jsdd-runs/<id>/session.ndjson` with `session.err` beside it; `timeout 5 jsdd claims` from the clone; `==== sdd-runtime: <name> ====` headers; `(missing: <why>)` lines; printing under `set +e` with the exit status fixed beforehand.

- [x] **T2** Mask both tokens in everything the sections print → AC-5
  - files: `image/entrypoint.sh`, `tests/stub/claude`, `tests/test_entrypoint.py`
  - check: `PLATFORM=linux/arm64 .venv/bin/pytest tests/test_entrypoint.py -k "mask or section or missing or exit"`
  - Test first: `test_tokens_are_masked_in_every_section`: the `noisy` stub prints `$CLAUDE_CODE_OAUTH_TOKEN` and `$GH_TOKEN` in its stream, its stderr, and its event line; neither sentinel appears in stdout or stderr, and `***` does. Then a `mask` function (`python3`, reads its whole input, byte replace of the two stripped values) that every section goes through.

- [x] **T3** On a stop signal, stop only the Claude session and wait for the runner → AC-6
  - files: `image/entrypoint.sh`, `tests/stub/claude`, `tests/stub/gh`, `tests/test_entrypoint.py`, `docs/decisions.md`, `BACKLOG.md`
  - check: `PLATFORM=linux/arm64 .venv/bin/pytest tests/test_entrypoint.py -k stop`
  - Test first: the stub's `work-sleep` mode (check out `autopilot/001-notes`, commit a file, sleep until signalled); the `gh` stub appends each call to `/fixtures/gh-calls`. Replace `test_signal_stop_ends_the_run_within_the_grace_period` with `test_stop_pushes_the_branch_as_failed`: `docker stop -t 10` once the stub sleeps; then `origin.git` has `autopilot/001-notes` with the stub's commit and a `run-result.json` whose last run is `failed`, stdout has all four section headers and the runner's JSON says `failed`, `gh-calls` has no `pr create`, the container exited 1 in under 10 s.
  - Then the trap: walk the runner's descendants (`pgrep -P`, recursively; under `--json` the session is a grandchild) and signal the one with `-p /jsdd:auto` in its command line; if none, signal the runner's whole subtree deepest first, then look once more for a session. The wait loop stays. Add DEC-45 (stop path, and that the stop test is rerun on every jsdd pin bump) to `docs/decisions.md`, and point DEC-30's "no stop-signal handling yet" to it; in BACKLOG's stop-signal kit request, replace "PLAN.md Phase 1 … decides" with the decision and DEC-45.

- [x] **T4** Pin "the runtime never picks or claims" with a static test → AC-1
  - files: `tests/test_entrypoint.py`
  - check: `PLATFORM=linux/arm64 .venv/bin/pytest tests/test_entrypoint.py -k "no_queue or flags or spec_id or profile"`
  - `test_entrypoint_makes_no_queue_or_claim_calls`: `image/entrypoint.sh` has exactly one `jsdd auto run`, with nothing between `run` and `--json`, no `--loop`, and no `jsdd auto queue`, `jsdd next`, `jsdd claim `, `jsdd release`, or `jsdd status`.

- [x] **T5** Docs: revise DEC-29, and the README's run-logs part
  - files: `docs/decisions.md`, `README.md`, `scripts/check-run-docs.sh`
  - check: `scripts/check-run-docs.sh`
  - The script checks that both the README and DEC-29's row name the four sections (`sdd-runtime: runner result` and the others) and masking.
  - DEC-29: the four sections in order, the headers, masking, missing lines (spec 010). README: how to find each section of an execution in Cloud Logging, what a stopped run leaves (failed branch, claim for a human, DEC-24), and the exit codes after a stop.

- [x] **T6** Build and deploy the new run image; the empty run still passes → AC-3
  - files: `infra/image.auto.tfvars`, `scripts/check-empty-run.sh`
  - check: `scripts/check-empty-run.sh`
  - Commit, `scripts/cloud-build.sh`, review the saved plan (only the job's image changes) and apply with `scripts/tf.sh`. Adapt `scripts/check-empty-run.sh` to read the runner's JSON from the `runner result` section, and to require the four headers in the execution's logs. The CRM's queue must still be empty at this point.

- [x] **T7** The measured real run on GCP → AC-7
  - files: `scripts/check-real-run.sh`
  - check: manual: the owner has readied one small spec on sample-crm and cleared its old run branch and claims; the job ran it; `scripts/check-real-run.sh <execution>` passed (succeeded, `outcome: done`, PR URL, all four sections in Cloud Logging) and its wall time, peak memory, `cost_usd`, and `turns` are recorded here
  - Write `scripts/check-real-run.sh` first: wait for the execution to end; read start, end, and status; peak memory from Cloud Monitoring's Cloud Run job memory metric for the execution (confirm the metric name in the current Cloud Monitoring metrics list; it is a sampled utilization ratio, so record the method and treat the peak as approximate); `outcome`, `pr`, `.data.result.claude.cost_usd`, `.data.result.claude.turns` from the one-line JSON in the `runner result` section in Cloud Logging. Ask the owner to ready the spec, then fire the schedule by hand (`gcloud scheduler jobs run sdd-run-hourly --location=europe-west1`) or wait for the hour.
  - checked: Claude ran scripts/check-real-run.sh on execution sdd-run-mlnkh: spec 002 done, PR JoDi-27/sample-crm#9, 250 s, ~0.77 GiB peak, $0.61, 2 turns (2026-11-11)

- [x] **T8** Retune the caps and machine size with the owner → AC-8
  - files: `infra/job.tf`, `scripts/check-job.sh`, `docs/decisions.md`
  - check: manual: the owner approved new values for `MAX_BUDGET_USD`, `MAX_TURNS`, CPU, and memory (or approved keeping them) from T7's numbers; they are deployed, `scripts/check-job.sh` passes with them, and DEC-20 and DEC-35 record them with their measured basis
  - Propose values with the reasoning (headroom over the measured run, the €20 budget, Cloud Run's CPU-to-memory limits), ask, then change `infra/job.tf` and `scripts/check-job.sh`, plan, apply.
  - checked: Owner approved budget 15 -> 5, turns/CPU/memory kept; applied, check-job.sh passes, DEC-20 and DEC-35 updated (2026-11-11)

### A1 · Follow-up from verify round 1

- [x] **T9** Assert that a missing event log is named → AC-4 (A1/G1)
  - files: `tests/test_entrypoint.py`
  - check: `PLATFORM=linux/arm64 .venv/bin/pytest tests/test_entrypoint.py -k "missing and event"`
  - Add a parametrize case to `test_missing_items_are_named`: `({"STUB_JSDD_SILENT": "1"}, "event log", 5, 5)` (the silent stub runner writes no event log). Today the check collects no test and fails; with the case it passes.

- [x] **T10** Fix the stale stop-signal comment in the entrypoint → AC-6 (A1/G2)
  - files: `image/entrypoint.sh`
  - check: `grep -q "the trap below stops only the Claude session" image/entrypoint.sh`
  - Lines 57-59 say tini signals the script, "which passes the stop signal on to the runner". Reword: tini signals this script, and the trap below stops only the Claude session (DEC-45). Keep the phrase "the trap below stops only the Claude session" on one comment line, so the check finds it. A comment only: no image rebuild, and `PLATFORM=linux/arm64 .venv/bin/pytest tests/test_entrypoint.py -k "stop or no_queue"` stays green.

- [x] **T11** Date DEC-30's revision → (A1/G4)
  - files: `docs/decisions.md`
  - check: `grep -q "revised by spec 010 (2026-11-11)" docs/decisions.md`
  - In DEC-30's basis add "revised by spec 010 (2026-11-11)" for the DEC-45 pointer, and set its date column to 2026-11-11 (the check covers only the basis text: check the date by eye).

## Evidence

| Acceptance criterion | Result | Evidence (test, command output, manual check) |
| --- | --- | --- |
| AC-1 | pass | `PLATFORM=linux/arm64 .venv/bin/pytest tests` on 2026-11-11 (verify round 2): 87 passed; `test_runner_gets_the_configured_flags`, `test_runner_is_called_with_no_spec_id`, `test_runner_runs_under_the_cloud_profile`, `test_entrypoint_makes_no_queue_or_claim_calls` |
| AC-2 | pass | `PLATFORM=linux/arm64 .venv/bin/pytest tests` on 2026-11-11 (verify round 2): 87 passed; `test_exit_map` [0-0, 1-1, 2-2, 3-0, 4-0, 5-5, 6-6, 7-7] |
| AC-3 | pass | `PLATFORM=linux/arm64 .venv/bin/pytest tests` on 2026-11-11 (verify round 2): 87 passed; `test_sections_printed_in_order` [STUB_EXIT 0 and 1], `test_runner_result_is_one_line_of_json`; on GCP the empty run sdd-run-wpc2v and the real run sdd-run-mlnkh hold all four sections |
| AC-4 | pass | `PLATFORM=linux/arm64 .venv/bin/pytest tests` on 2026-11-11 (verify round 2): 87 passed; `test_missing_session_stream_on_nothing_to_do`, `test_missing_items_are_named` [silent runner: runner result, silent runner: event log (T9), claims fail, claims hang] |
| AC-5 | pass | `PLATFORM=linux/arm64 .venv/bin/pytest tests` on 2026-11-11 (verify round 2): 87 passed; `test_tokens_are_masked_in_every_section` |
| AC-6 | pass | `PLATFORM=linux/arm64 .venv/bin/pytest tests` on 2026-11-11 (verify round 2): 87 passed; `test_stop_pushes_the_branch_as_failed` (exit 1 within the 10 s grace, outcome failed, branch with the stub commit pushed, no `pr create`) |
| AC-7 | pass | Execution `sdd-run-mlnkh` (2026-11-11, fired by `gcloud scheduler jobs run sdd-run-hourly`): spec 002, outcome `done`, exit 0, branch pushed, PR JoDi-27/sample-crm#9 (12 files, +219/−8). Wall time 250 s (4 m 10 s); peak memory of the run container about 0.77 GiB, peak tmpfs about 0.2 GiB (per-minute p99, approximate); cost_usd 0.61; turns 2 (as the runner reports them). `specs/002-contact-list-page-offset/run-result.json` on the PR branch: last run `outcome: done`. `scripts/check-real-run.sh sdd-run-mlnkh` passes; the claims section shows 002 T1 done. |
| AC-8 | pass | The owner approved on 2026-11-11: `MAX_BUDGET_USD` 15 → 5; `MAX_TURNS` 500, CPU 2 vCPU and memory 8 GiB kept. Applied with `scripts/tf.sh apply` (1 changed); `scripts/check-job.sh` passes with the new value; DEC-20 and DEC-35 record the values and their measured basis from T7. |
