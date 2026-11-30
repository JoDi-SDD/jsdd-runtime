# 010 · Plan: Run one spec with the kit's runner

## Approach

Three changes to `image/entrypoint.sh`, then one real run on GCP.

1. **Capture, then print.** The runner's stdout (its `jsdd.auto-run/1` JSON) and stderr go to files instead of straight to the container's output. When the runner has exited, the entrypoint prints four named sections, in order: the runner's result (JSON plus its messages), the Claude session stream (plus the session's stderr), the kit's event log, and `jsdd claims`. Every printed byte passes through one masking filter that replaces the two token values with `***`.
2. **Stop the session, not the runner.** On SIGTERM or SIGINT, the entrypoint finds the Claude session among the runner's descendants and sends the signal only to it. The runner then does what spike 004 saw it do when only the session dies: it records `failed`, commits, and pushes the run branch. If no session is running yet (doctor, fetch, queue), the runner's whole subtree is signalled, since there is nothing to push.
3. **Measure.** After the image with 1 and 2 is deployed, the owner readies one small spec on sample-crm, the job takes it to a pull request, and a script reads the execution's wall time, peak memory, cost, and turns. New caps and machine size are proposed and applied once the owner approves them.

The runner call itself (flags, profile, no spec ID, exit mapping) is spec 006's and 008's and does not change; this spec only pins it with tests (R1 to R4).

## Constitution check

| Article | How the plan complies |
| --- | --- |
| P1 State lives in git | Nothing new is stored; logs go to Cloud Logging, results stay on the run branch. The stop path exists so the branch reaches the remote |
| P2 The kit decides | The entrypoint adds no picking, filtering, or claiming; `jsdd claims` is a read-only listing. A static test forbids queue, claim, and status calls in the entrypoint (AC-1). Stopping the session instead of the runner uses the runner's own reconcile; no runtime code writes results or pushes |
| P3 Cheap | No new resource. The measured run costs one execution (≈ $0.10–0.30 of machine time) plus the Claude session under the $15 cap. A retune may raise or lower the machine size; it stays within DEC-05 |
| 1 Happy path first | Masking is a plain string replace, no log shipping, no streaming during the run (DEC-29 stays "print after exit") |
| 2 Tests prove ACs | AC-1 to AC-6 are `pytest` tests in the image against stubs; AC-7 and AC-8 are recorded manual checks on GCP |
| 3 Small increments | Eight tasks, each one commit |
| 4 Specs are living | DEC-29 revised, DEC-45 added; BACKLOG's stop-signal line updated |
| 5 Decisions written down | Decisions table below; DEC-45 for the stop path, DEC-29 revised |
| 6 Verify current docs | jsdd 0.7.11 runner read from the kit source (`auto_run`: session is a direct child, `-p "/jsdd:auto <ID>"`, stream to `.git/jsdd-runs/<session>/session.ndjson`, events to `events.ndjson`, `logs.session` and `logs.events` in the JSON; `jsdd claims` fetches remote claims). Cloud Run job metrics for peak memory are checked against the current Cloud Monitoring metrics list in T6 |

## Design

### Entrypoint flow (changed parts)

```mermaid
sequenceDiagram
  participant E as entrypoint
  participant R as jsdd auto run
  participant C as claude -p
  E->>R: start (stdout → run.json, stderr → run.err)
  R->>C: session (stream → session.ndjson)
  Note over E: SIGTERM from Cloud Run
  E->>C: SIGTERM (only the session)
  C-->>R: exits 143
  R->>R: run result --write (failed), commit, push
  R-->>E: exits 1
  E->>E: print sections through mask, exit per DEC-28
```

- **Files.** A per-run directory outside the clone, `/home/runner/run-out/` (`run.json`, `run.err`). The entrypoint sets `JSDD_SESSION_ID` (a fresh `uuidgen`) and `JSDD_EVENTS` itself before starting the runner, which honours both, so the paths are known whatever the runner's JSON says, even on exit 2, 3, or 7 where its `.data` is null: the stream is `.git/jsdd-runs/<id>/session.ndjson` in the clone, the session's stderr `session.err` beside it, and the event log `/home/runner/run-out/events.ndjson`. (The envelope keeps them at `.data.logs.session` and `.data.logs.events`; cost and turns are at `.data.result.claude.cost_usd` and `.data.result.claude.turns`.)
- **Sections.** Each starts with one line `==== sdd-runtime: <name> ====`, names: `runner result`, `session stream`, `event log`, `claims`. The runner's JSON envelope is printed compacted to one line (`jq -c`), so it is one Cloud Logging entry; its stderr follows. A missing or unreadable item prints `(missing: <why>)` under its header (R6). On exit 3 or a doctor failure there is no session: the stream section says missing, which is expected; the event log usually exists.
- **Errors while printing.** The printing runs with `set +e`: every section tolerates a failing command, and the exit status is the one fixed before printing (R6). `jsdd claims` is bounded with `timeout 5`; a failure or timeout prints `(missing: …)`.
- **Masking.** `mask` is a short `python3` filter (python3 is in the image): it reads its whole input as bytes (no chunks, so a token cannot straddle a boundary) and replaces the stripped values of `CLAUDE_CODE_OAUTH_TOKEN` and `GH_TOKEN` with `***`. Every section goes through it; the entrypoint's own few lines name settings only. Python, not `sed`, so a token's characters are never read as a pattern.
- **Claims.** `jsdd claims` from the clone, under the same `SDD_PROFILE=cloud`, so it reads remote claims (it fetches `refs/sdd-claims/*` if its last fetch is older than the kit's reuse window).
- **Stop.** Under `--json` the kit runs `auto_run` inside a `$(...)` subshell (`json_wrap`), so the Claude session is a grandchild of the runner process, not a child. The trap walks all descendants of the runner (`pgrep -P`, recursively) and signals the one whose command line has `-p /jsdd:auto`. If there is none yet (doctor, fetch, queue), it signals the runner's whole subtree, deepest first, so the subshell cannot go on to start a session; then it looks once more for a session that started meanwhile and signals it too. The existing wait loop already waits again after a trapped signal until the runner process has exited. A second signal repeats the search; SIGKILL ends everything as before. Stopping only `claude` leaves its tool children (a `./mvnw`, a `git`) to die with the container.
- **Exit.** Unchanged (DEC-28). On the stop path the runner exits 1 (`failed`), so the execution ends as failed: a stopped run needs a human (DEC-24).

### Tests (in the image, `tests/test_entrypoint.py`)

- `tests/stub/claude` gains two modes: `noisy` (prints stream lines with both token values, appends an event line with both values to `$JSDD_EVENTS`, writes to stderr, exits `$STUB_EXIT`, default 0) and `work-sleep` (creates `autopilot/001-notes`, commits a file, then sleeps until signalled).
- `tests/stub-jsdd/jsdd` gains `STUB_JSDD_SILENT=1`: it prints nothing, for the "no runner JSON" case.
- `runner_json(out)` reads the `runner result` section instead of the whole stdout; the existing tests that parse stdout move to it.
- The stop test changes from "exit 143 within 10 s" to AC-6: `docker stop -t 10` during `work-sleep`; then the fixture's `origin.git` has `autopilot/001-notes` with the stub's commit and a `run-result.json` whose last run is `failed`; all four section headers are printed, and the runner's JSON says `failed` (it is printed at all only if the runner was not signalled); the container exits in under 10 s with code 1. "No PR" rests on the runner's code (only the session's skill opens one); the `gh` stub's call log is a weak extra check.
- This test pins Decision 2 against the kit's process tree and prompt text: rerun it on every jsdd pin bump.
- A static test reads `image/entrypoint.sh` and fails unless there is exactly one `jsdd auto run`, and fails on `--loop`, `jsdd auto queue`, `jsdd next`, `jsdd claim ` (with a space), `jsdd release`, `jsdd status`, or a spec ID argument to `auto run`.

### Measured run (GCP)

- The owner readies one small spec on sample-crm (spec 003 Health check is the suggestion), and clears any old run branch and claim refs for it (DEC-24).
- `scripts/check-real-run.sh <execution>` waits for an execution to end and prints: status, start, end, wall time; peak memory from Cloud Monitoring's Cloud Run job memory metric for that execution; and, from the execution's `runner result` section in Cloud Logging, `outcome`, `pr`, `result.claude.cost_usd`, and `result.claude.turns`. It fails unless the execution succeeded, the outcome is `done`, a PR URL is present, and all four sections are in the logs.
- Retune: the measured numbers and proposed values go into the owner's review; on approval, `infra/job.tf` (`MAX_BUDGET_USD`, `MAX_TURNS`, CPU, memory) and DEC-20 and DEC-35 change together, with `scripts/check-job.sh` updated to the new shape.

## Requirement coverage

| Requirement | Covered by |
| --- | --- |
| R1 | Runner call unchanged (spec 006); pinned by the existing flag, profile, and no-ID tests |
| R2 | Entrypoint has no queue, claim, or status calls; static test |
| R3 | One runner start per entrypoint run, no loop flag; flag test and static test |
| R4 | DEC-28 mapping unchanged; `test_exit_map` |
| R5 | Capture, then the four sections |
| R6 | Missing-item lines |
| R7 | `mask` on every section |
| R8 | Trap signals the session only, then waits |
| R9 | Runner's reconcile after the session dies; proven by the stop test |
| R10 | Measured run, `scripts/check-real-run.sh`, retune with the owner |

## Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| 1 | On a stop signal, signal only the Claude session and wait for the runner (DEC-45, new) | `tini -g` (whole group: the runner dies, nothing pushed); leave as is (the runner dies, nothing pushed) | Spike 004: when only the session dies, the runner records `failed`, commits, and pushes; owner's choice 2026-11-11 |
| 2 | Find the session among all the runner's descendants by `-p /jsdd:auto` in its command line; with no session yet, signal the runner's whole subtree | Only direct children (never matches: under `--json` the session is a grandchild, via `json_wrap`'s subshell); `pgrep -f` across the container; signalling every descendant always | The tree walk is exact and stays inside this run; signalling everything would kill the subshell that reconciles and pushes. Ties the runtime to the kit's process tree and prompt text, so the stop test is rerun on every jsdd pin bump. Changing how the kit starts the session is kit work (P2) |
| 3 | Capture the runner's stdout and stderr to files and print them after it exits | Stream stderr live through the mask | One code path for masking and order; the runner prints little before the end, and DEC-29 already prints after exit |
| 4 | Mask with a `python3` byte replace | `sed` with escaped values; bash `${line//"$t"/***}` per line | No pattern escaping; fast on a stream of many MB; python3 is already in the image |
| 5 | Revise DEC-29: the four sections, with masking | Keep DEC-29 as it is and add a new row | It is the same decision, made more precise |
| 6 | Measure peak memory from Cloud Monitoring's job memory metric | A probe in the entrypoint that samples `/proc/meminfo` | No runtime code for a one-off measure; the metric covers the whole container. It is a sampled utilization ratio, so the peak is approximate: the method is recorded with the figure |
| 7 | The entrypoint sets `JSDD_SESSION_ID` and `JSDD_EVENTS` | Read the log paths only from the runner's JSON | The JSON has no `.data` on exits 2, 3, 7 or an early stop, which are the failures an owner most needs to read; the runner honours both variables |

## Test strategy

| Acceptance criterion | Verified by (unit, integration, e2e, manual) |
| --- | --- |
| AC-1 | `pytest`: existing flag, profile, and no-ID tests, plus `test_entrypoint_makes_no_queue_or_claim_calls` (static) |
| AC-2 | `pytest`: `test_exit_map` (0, 1, 3, 4, 5, 6, 7 among its cases) |
| AC-3 | `pytest`: `test_sections_printed_in_order` with the `noisy` stub, `STUB_EXIT=0` and `STUB_EXIT=1` |
| AC-4 | `pytest`: `test_missing_items_are_named` (nothing-to-do run: no session stream; a silent stub runner: no runner JSON; claims failing: origin removed after the run), exit status unchanged in each |
| AC-5 | `pytest`: `test_tokens_are_masked_in_every_section` with the `noisy` stub |
| AC-6 | `pytest`: `test_stop_pushes_the_branch_as_failed` (`docker stop -t 10` during `work-sleep`) |
| AC-7 | Manual: `scripts/check-real-run.sh <execution>` output recorded in Evidence |
| AC-8 | Manual: the owner's approval and the new values in `infra/job.tf`, DEC-20, DEC-35; `scripts/check-job.sh` passes |

## Risks and unknowns

- **The grace period is about 10 s** (DEC-30, spec 008 AC-9). The runner's reconcile (result, commit, push, `gh pr list`) plus the printing must fit. Sections print most important first; the local test holds it to 10 s, but GitHub is slower than a local bare repo. If a real stop misses it, the branch is lost as today; the kit request stays open.
- **Large session streams.** A long run's stream can be tens of MB, and Cloud Logging splits or truncates single lines above 256 KB. Accepted for the interim DEC-29; transcript storage is in BACKLOG "Next".
- **The test bed's queue.** The measured run needs the owner's ready spec; until then T6 waits.
- **The run may not end in `done`.** A park or a failure is still a measured run; AC-7 then fails, and the owner decides whether to retry with another spec or record it.
- **Tool children after a stop.** Stopping only `claude` leaves a running `./mvnw` or `git` behind; it may hold `.git/index.lock` while the runner commits, so the commit or push can fail. The stop test shows the plain case; a real stop is best effort.
- **Coupling to the kit's internals.** The stop path depends on the runner's process tree and the prompt text (Decision 2); a jsdd pin bump reruns the stop test.
- **No output while a run goes.** Sections print only after the runner exits; a run killed by SIGKILL prints nothing, as today.

## Deviations

| Task | Change | Why |
| --- | --- | --- |
| T3 | Every function the trap calls ends with an explicit `return 0` | In a trap handler a bare `return` gives the status from before the trap (the interrupted `wait`, 143), which `set -e` turned into an exit of the entrypoint |
| T6 | `scripts/check-empty-run.sh` and the README read the runner result from `jsonPayload`, not `textPayload` | Cloud Run stores a stdout line that is valid JSON as a structured entry; the one-line runner JSON (and the stream and event lines) land there |
| T7 | `scripts/check-real-run.sh` matches the section headers with a here-string, not `echo \| grep -q` | On the real run's long log, `grep -q` stopped at the first match and `echo` died of SIGPIPE, which `pipefail` read as a missing header |
| A1/G3: T1 | The claims-failure and claims-hang cases of AC-4 come from a stub `jsdd claims` (`STUB_JSDD_CLAIMS=fail\|hang`), not a removed origin; the nothing-to-do case is its own test, `test_missing_session_stream_on_nothing_to_do`, and `test_runner_result_is_one_line_of_json` was added | The stub also covers the 5 s timeout, and a removed origin would test git, not the entrypoint (owner's choice, verify round 1) |

## Amendments

### A1 · Verify round 1 (2026-11-11)

Source: verify-report.md round 1, approved by JoDi27, 2026-11-11.

| Gap | Action | Became |
| --- | --- | --- |
| G1 | Fix the test: assert a missing event log is named | T9 |
| G2 | Fix the stale stop-signal comment in the entrypoint | T10 |
| G3 | Record a Deviation (option a) | Deviations row A1/G3 |
| G4 | Fix the docs: DEC-30's date and revision note | T11 |

#### Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| A1-1 | G3: record a Deviation, keep the stub `jsdd claims` tests | (b) rewrite the case to remove the origin after the run | The stub also covers the claims timeout, and a removed origin tests git rather than the entrypoint; chosen by JoDi27 |
| A1-2 | T10 changes a comment only; the deployed image stays 987da685cf0f | Rebuild and redeploy | No behavior changes, and a rebuild takes about 10 minutes for nothing |

#### Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| AC-4 | `pytest`: `test_missing_items_are_named`, with a new case, a silent stub runner, that asserts the `event log` section says missing (T9) |

#### Risks

- None beyond A1-2: the image source gets a comment change that the deployed image 987da685cf0f does not carry until the next rebuild.
