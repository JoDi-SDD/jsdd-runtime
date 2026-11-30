# 006 · Plan: Repository layout and image

## Approach

Promote spike 004's prototype (`specs/004-headless-jsdd-run/prototype/`) into a real image under `image/`, with one change the spike agreed (DEC-31): the plugin seed becomes root-owned. Replace the prototype's multi-mode script with a single-purpose entrypoint: check settings, set the git identity and credentials, clone, then `exec` the kit's runner, so its exit code and stop signals pass straight through. `scripts/build-image.sh` builds the image for `linux/amd64` with local Docker. `pytest` tests under `tests/` build the image once per session, and run containers from it with a stub `claude` mounted in (`JSDD_CLAUDE`) against a throwaway bare git repository on a mounted volume. That takes no tokens and no network after the build. One manual run with real tokens against the CRM test bed closes the Phase 0 exit criterion.

## Constitution check

| Article | How the plan complies |
| --- | --- |
| P1 State lives in git | The entrypoint keeps nothing outside the clone; the workspace dies with the container. |
| P2 The kit decides | The entrypoint calls `jsdd auto run` with no spec ID and adds no picking, filtering, or claiming. Exit codes pass through unchanged; mapping them is Phase 1 (DEC-28). |
| P3 Cheap | No cloud resources; local Docker only. The image tests use a stub `claude`, so they spend no tokens. AC-12 costs about $1 of Claude usage, once. |
| 1 Happy path first | Exit mapping, log printing, the claims report, and Cloud Build stay out (spec Scope). |
| 2 Tests prove ACs | AC-1 to AC-11 are `pytest` tests; AC-12 is a recorded manual check. |
| 3 Small increments | 9 tasks, each one commit, `[006] Tn …`. |
| 5 Decisions written down | Decisions table below; the run container's settings contract is DEC-41, since the deployed job (Terraform) and Phase 1 must use the same names. |
| 6 Verify current docs | Versions checked 2026-11-10: Claude Code 2.1.322 (npm `latest`; `stable` is 2.1.311), jsdd v0.7.11 (latest tag, commit `9f6a06e`), pytest 9.2.0 (PyPI), Docker Engine 29.9.2 (local). The seed-directory route and `install.sh <version>` were checked against the Claude Code docs by spike 004 the same day. The runner's doctor and `JSDD_CLAUDE` behavior were read in `bin/jsdd` at v0.7.11. |
| Architecture: nothing runs all the time | The container runs once and exits. |

## Design

### Repository layout

```
image/
  Dockerfile          the run image (from the spike 004 prototype; seed root-owned)
  entrypoint.sh       check settings → identity and credentials → clone → exec jsdd auto run
scripts/
  build-image.sh      docker build --platform ${PLATFORM:-linux/amd64} -t ${IMAGE:-sdd-runtime:dev} image/
  check-clean.sh      clone HEAD to a temp dir, set up its venv, build, run pytest (AC-11)
tests/
  conftest.py         builds the image once per session; helpers to run containers and make fixture repos
  stub/claude         stub Claude Code: records its arguments, sleeps or fails on request
  stub/gh             stub GitHub CLI: `auth status` passes offline
  test_image.py       AC-1 to AC-4
  test_secrets.py     AC-6
  test_entrypoint.py  AC-5, AC-7 to AC-10
pyproject.toml        pytest settings (testpaths, markers)
requirements-dev.txt  pytest==9.2.0
README.md             setup, build, test, and a local run (the AC-12 recipe)
```

`.gitignore` gains `.venv/`. The spike 004 prototype stays where it is, as the spike's record.

### Image (`image/Dockerfile`)

As the prototype: `debian:bookworm-slim`; apt packages ca-certificates, curl, git, jq, python3, bash, procps, uuid-runtime, tini, gnupg, `gh` (cli.github.com) and `temurin-25-jdk` (Adoptium); user `runner` (uid 1000). Claude Code installs as `runner` through `install.sh ${CLAUDE_CODE_VERSION}`, with `DISABLE_AUTOUPDATER=1`. The jsdd seed installs as `runner` with `CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed` (marketplace `JoDi-27/jodi-sdd#v${JSDD_VERSION}`, then `plugin install jsdd@jodi-sdd`). That keeps the proven install path and its user-scope `enabledPlugins`. A following `USER root` step runs `chown -R root:root /opt/claude-seed && chmod -R go-w /opt/claude-seed`, which makes the seed read-only to `runner` (DEC-31). Run-time env: `CLAUDE_CODE_PLUGIN_SEED_DIR=/opt/claude-seed`, `CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1`, `DISABLE_AUTOUPDATER=1`, and PATH with the seed's real `jsdd/${JSDD_VERSION}/bin` first. `entrypoint.sh` is copied root-owned with mode 0755. `ENTRYPOINT ["tini", "--", "/usr/local/bin/entrypoint.sh"]`, `USER runner`, `WORKDIR /home/runner`.

The pins are `ARG CLAUDE_CODE_VERSION=2.1.322` and `ARG JSDD_VERSION=0.7.11` at the top of the Dockerfile. That's the one place they live; the tests read them from there.

### Entrypoint (`image/entrypoint.sh`)

The settings, as DEC-41:

| Variable | Meaning |
| --- | --- |
| `REPO_URL` | Clone URL of the configured repository (HTTPS for GitHub; any git URL works, which the tests use) |
| `REPO_BRANCH` | Branch to clone |
| `CLAUDE_CODE_OAUTH_TOKEN` | Claude setup token (secret) |
| `GH_TOKEN` | Git token: the fine-grained PAT of DEC-25 (secret); `gh` reads it directly |
| `CLAUDE_MODEL` | `--model` for the session (DEC-33) |
| `MAX_BUDGET_USD` | `--max-budget-usd` (DEC-20) |
| `MAX_TURNS` | `--max-turns` (DEC-20) |

The flow:

```mermaid
flowchart LR
  A[start] --> B{all 7 set?}
  B -- no --> X["print missing names<br/>exit 78"]
  B -- yes --> C["git config --global:<br/>bot identity,<br/>credential helper for github.com"]
  C --> D["git clone --branch REPO_BRANCH<br/>REPO_URL ~/work"]
  D -- fails --> Y[exit git's code]
  D --> E["cd ~/work; exec env SDD_PROFILE=cloud<br/>jsdd auto run --json --<br/>--permission-mode bypassPermissions<br/>--model … --max-budget-usd … --max-turns …"]
  E --> F[exit = runner's exit]
```

- `set -euo pipefail`, no `set -x`. A missing setting prints `missing setting: <NAME>` to stderr (names only) and exits 78 (`EX_CONFIG`). That keeps it apart from the runner's own codes (2 = doctor failed, 3 = nothing to do).
- Git identity: `sdd-runtime-bot <sdd-runtime-bot@users.noreply.github.com>` (spike 004, Q7).
- Git credentials: a `credential.https://github.com.helper` that prints `username=x-access-token` and `password=$GH_TOKEN` read from the environment when called. The token is never written to disk, and no `gh` call or network is needed to set it up.
- The workspace is `/home/runner/work`, which must not exist yet (a fresh workspace).
- The runner is started with `exec`, so tini's child is the runner itself. SIGTERM reaches it, and its exit code is the container's. Phase 1 replaces `exec` with a call that maps codes and prints logs (DEC-28, DEC-29).

### Tests

- `conftest.py`: a session fixture runs `scripts/build-image.sh` (Docker's cache makes repeat runs fast) and yields the tag. A `run(...)` helper wraps `docker run`, with env, mounts, an optional entrypoint override, and `keep=True` to skip `--rm` so a test can `docker export` the stopped container's filesystem (AC-6, AC-10) before removing it.
- **Fixture repository**: made by a helper container from the same image (so its `jsdd` is the pinned one), on a host temp directory mounted at `/fixtures`.
  - `jsdd init`, plus `specs/jsdd.yml` with `version: 1`, `modes: [manual, autopilot]` and `claims: remote`.
  - Optionally one queued spec: a `feature` spec with no open clarification marker (wording changed in A1, so `jsdd` doesn't count it as an open question; nothing in the fixture changed), since autopilot skips other types and specs with open questions. Every stub-driven test (AC-5, AC-6, AC-7, AC-8, AC-9 fail case) needs it, because the runner calls `claude` only when the queue is non-empty. The repo is a bare clone at `/fixtures/origin.git` on branch `main`.
  - The entrypoint clones it with `REPO_URL=file:///fixtures/origin.git`. For the runner's unattended doctor to pass offline:
    - `JSDD_CLAUDE` points to the stub `claude`.
    - The tokens are fake values.
    - The entrypoint sets the bot identity.
    - Pushing and deleting a claim ref works on the local bare repo.
    - The stub `gh` comes first on PATH. In autopilot, `pr.open` is `auto`, so the doctor runs `gh auth status`, and a fake `GH_TOKEN` fails it, which exits the runner 2 before the queue is read.
- **Stub `gh`** (`tests/stub/gh`, mounted read-only at `/stub`, with `PATH=/stub:<image PATH>`): `auth status` exits 0; `pr list` prints nothing; anything else exits 0 silently.
- **Stub `claude`** (`tests/stub/claude`, same mount, `JSDD_CLAUDE=/stub/claude`):
  - It writes its arguments, one per line, to `/fixtures/claude-args`.
  - `STUB_MODE=ok` prints a minimal `stream-json` result event and exits 0.
  - `fail` exits 1. `sleep` sleeps 300 s.
- **What the stub records:** besides its arguments, it writes `/fixtures/claude-env` with the following, read from its working directory (inside the clone):
  - `pwd`
  - `git rev-parse HEAD`
  - `git config user.name` and `git config user.email`
  - `$SDD_PROFILE`
  - its parent's command line (`ps -o args= -p $PPID`), which is the `jsdd` process the entrypoint exec'd

  Tests read these after the container exits, so AC-7 and AC-8 run the unmodified entrypoint. The stub writes `/fixtures/claude-args` first, so a test can wait for it (AC-5).

## Requirement coverage

| Requirement | Covered by |
| --- | --- |
| R1 | Dockerfile `ARG` pins, `install.sh <version>`, `DISABLE_AUTOUPDATER=1`, seed install |
| R2 | Seed's real `bin/` first on PATH; `CLAUDE_CODE_PLUGIN_SEED_DIR`; user-scope `enabledPlugins` from the build-time install |
| R3 | Dockerfile apt layer (DEC-32 tools, `gh`, Temurin 25) |
| R4 | `USER runner`; seed `chown root` + `chmod go-w` |
| R5 | `tini` as PID 1; entrypoint `exec`s the runner |
| R6 | No `ENV`/`ARG` holds a token; credential helper reads `GH_TOKEN` at call time; `.gitignore`; test_secrets |
| R7 | Entrypoint clone to `~/work` (must not exist), bot identity |
| R8 | Entrypoint `exec env SDD_PROFILE=cloud jsdd auto run --json -- …`, no spec ID |
| R9 | `exec` |
| R10 | Entrypoint settings check, exit 78, names only |
| R11 | `scripts/build-image.sh`, `pyproject.toml`, README |

## Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| 1 | The run container's settings are the seven env variables above; a missing one exits 78 before cloning (**DEC-41**) | `REPO=owner/name` as in the prototype; one JSON config variable | A full URL lets the tests clone a local bare repo and keeps GitHub out of the entrypoint. Separate variables map one to one onto Cloud Run env and Secret Manager pins (DEC-36). The deployed job and Phase 1 must use the same names, recorded as DEC-41. |
| 2 | Git credentials through a `credential.helper` that reads `GH_TOKEN` when git asks | `gh auth setup-git` (the prototype); token inside the clone URL | `gh auth setup-git` needs `gh` to see a logged-in host. The helper is pure git, works offline in the tests, and never writes the token to disk or into `.git/config`'s remote URL. `gh` itself (the doctor's check, `gh pr create` in `/jsdd:auto`) reads `GH_TOKEN` from the environment, so no `gh` login is needed either. |
| 3 | `exec` the runner | Run it as a child and wait | Signals and the exit code pass through with no code. Phase 1 needs post-processing and replaces this with a trap-and-wait, by design. |
| 4 | Install Claude Code and the seed as `runner`, then `chown` the seed to root | Build the seed as root and write `enabledPlugins` into `runner`'s settings by hand | Keeps the install path spike 004 proved, including the `enabledPlugins` the build-time install writes. Ownership is the only change, and AC-12 confirms the session still loads it. |
| 5 | Build for `linux/amd64` only, and run the tests on it (Rosetta on Apple Silicon) | Multi-arch; native arm64 for local tests | Cloud Run runs amd64, so the tests check the image that ships. Spike 004 built amd64 in about 1.5 min. `PLATFORM=linux/arm64` stays possible for a quick local run. |
| 6 | Fixture repos are made by a container from the image under test | Host `jsdd` (0.7.5 on this Mac); hand-written spec files | Uses the pinned 0.7.11 kit, so the fixture matches what the runner reads; nothing to install on the host. |
| 7 | Missing settings exit 78 | 2, 1 | 2 and 3 already mean something from the runner. A distinct code tells a config error from a run failure in the job's history. |
| 8 | Keep the base image as the `bookworm-slim` tag, with apt packages unpinned | Pin by digest and apt versions | DEC-19 pins only what can flip the runner's behavior (Claude Code, jsdd). A digest pin adds upkeep before there is a pipeline to bump it. Listed as a risk. |
| 9 | Entrypoint tests put a stub `gh` first on PATH | Set `pr.open: park` in the fixture's `specs/jsdd.yml`, which skips the `gh` check | Keeps the fixture's config equal to the test bed's (`modes: [manual, autopilot]`, `claims: remote`), so the doctor runs the same checks as in a real run; only the network call is faked. |

## Test strategy

| Acceptance criterion | Verified by (unit, integration, e2e, manual) |
| --- | --- |
| AC-1 | Integration, `test_image.py`: `claude --version` matches the Dockerfile `ARG`; the seed's `jsdd/<JSDD_VERSION>/.claude-plugin/plugin.json` reports `version` equal to `JSDD_VERSION` (jsdd 0.7.11 has no `--version` outside a repo); `DISABLE_AUTOUPDATER=1` is in the image env |
| AC-2 | Integration, `test_image.py`: as `runner`, `command -v jsdd` equals `readlink -f` of itself and sits under `/opt/claude-seed/cache/jodi-sdd/jsdd/<ver>/bin`; `touch` in the seed fails |
| AC-3 | Integration, `test_image.py`: git, jq, gh, python3, ps, uuidgen, tini, java (reports 25) each run |
| AC-4 | Integration, `test_image.py`: `id -u` is not 0 and the user is `runner` |
| AC-5 | Integration, `test_entrypoint.py`: queued spec, stub in `sleep` mode; wait until `/fixtures/claude-args` exists (the runner is in the session, not the clone), then `docker stop -t 10`; exit code 143 within 10 s |
| AC-6 | Integration, `test_secrets.py`: (a) the image's `Env` and build history name no token variable with a value; (b) a full entrypoint run with sentinel token values, a queued spec and stub `ok`, kept after exit, then `docker export` of the stopped container: no file holds a sentinel, `~/.gitconfig` and `~/work/.git/config` included; (c) `git grep -E` for real token shapes (`sk-ant-[A-Za-z0-9_-]{20,}`, `gh[pousr]_[A-Za-z0-9]{30,}`, `github_pat_[A-Za-z0-9_]{20,}`) finds nothing in the repository |
| AC-7 | Integration, `test_entrypoint.py`: queued spec, stub `ok`; stub records `git rev-parse HEAD` and the identity from inside the clone; they match the fixture's branch head and the bot identity |
| AC-8 | Integration, `test_entrypoint.py`: queued spec, stub `ok`; recorded args include `-p /jsdd:auto <ID>` (the runner's pick, not the entrypoint's), `--permission-mode bypassPermissions`, `--model`, `--max-budget-usd`, `--max-turns` with the configured values; the stub's recorded parent command line is exactly `… jsdd auto run --json -- --permission-mode bypassPermissions --model <m> --max-budget-usd <b> --max-turns <t>`, with no spec ID; the stub's recorded `SDD_PROFILE` is `cloud` |
| AC-9 | Integration, `test_entrypoint.py`: empty queue → container exit 3; queued spec and stub `fail` → container exit equals the runner JSON's `exit` (1) |
| AC-10 | Integration, `test_entrypoint.py`: parametrised over the seven settings; exit 78, stderr names the setting, no sentinel token value in the output; the kept container's `docker export` has no `home/runner/work` |
| AC-11 | Integration: `scripts/check-clean.sh` clones the committed `HEAD` into a temp directory, creates its venv, installs `requirements-dev.txt`, runs `scripts/build-image.sh`, then `pytest` |
| AC-12 | Manual, recorded in Evidence: README recipe against the CRM test bed with a PostgreSQL container on the same Docker network; PR link, `run-result.json` outcome, cost, and the `system/init` plugin line |

## Risks and unknowns

- **Root-owned seed:** spike 004 ran with a `runner`-owned seed. Claude Code may try to write in the seed at session start, for example a lock or a cache refresh. The docs say the seed is read-only, but only AC-12 proves it with a real session. If it fails, the fallback is Decision 4's alternative, or a writable copy-on-start, recorded as a Deviation.
- **amd64 under Rosetta:** the tests run the amd64 image on an Apple Silicon Mac. A tool that misbehaves under emulation would fail locally but not on Cloud Run. Workaround: `PLATFORM=linux/arm64` for a local run, noted in the README.
- **AC-12 is outward-facing:** it needs a one-task spec queued on the CRM test bed and opens a real PR there, at about $1 of Claude usage. The implementer asks the owner before pushing to the CRM repo or starting the run.
- **Unpinned base and apt packages** (Decision 8): a rebuild can pick up a newer git, gh, or JDK. Accepted for now; revisit when Cloud Build exists.
- **Exit 3 shows as a failed job until Phase 1:** this entrypoint passes the runner's codes through. When "Deployed empty job" deploys it before Phase 1 adds DEC-28's mapping, an hourly sweep with an empty queue (exit 3) or a park (exit 4) shows as a failed execution. Expected; that spec should say so.
- **Test time:** the first build downloads about 900 MB. Later runs use Docker's cache. Each entrypoint test starts a container; the whole suite should stay under a few minutes.

## Deviations

| Task | Change | Why |
| --- | --- | --- |
| T4 | The runner call (`exec env SDD_PROFILE=cloud jsdd auto run …`) landed in T4, not T5; T5 adds the AC-8 and AC-9 tests against it | AC-7's test observes the clone through the stub `claude`, which only runs once the runner is called |
| T4 | The fixture writes `specs/jsdd.yml` after `jsdd new feature`, not before | With `claims: remote`, `jsdd new` claims on `origin`, which the fixture's source repo doesn't have (the kit's own test does the same) |
| T8 | `scripts/check-clean.sh` copies the files git tracks or would track (`git ls-files --cached --others --exclude-standard`) into a temp dir, rather than cloning `HEAD`; the repository scan in `test_secrets.py` uses `git grep --no-index --exclude-standard` so it works in that copy | Same clean-checkout guarantee (nothing ignored or machine-local comes along), and it checks the work before it is committed |
| A1/G2 | The entrypoint exits 1 when `/home/runner/work` already exists; no Decision named a code | A fresh container never has the workspace, so it can't happen on Cloud Run; chosen by the owner in verify round 1 |
| A1/G6 | `pyproject.toml` has `addopts = "-ra"` and no markers; `.gitignore` also ignores `__pycache__/` and `.pytest_cache/`; the README's local run reads the tokens from Secret Manager into a temporary env file (spike 004, Q12) and sets the CRM's `DB_USERNAME` and `DB_PASSWORD` | No marker was needed; the ignores keep test output out of git; the README follows the spike's decided secrets route |
| A2/G7 | AC-6(b) scans only the files the run added or changed (`docker diff`), not every file in the exported container; the test asserts `~/.gitconfig` and `~/work/.git/config` are among them | The image is built without tokens, so only files the run wrote can hold one; scanning the whole ~900 MB filesystem adds time and proves nothing more. Approved by the owner in verify round 2 |
| T1–T3 | Task lines in `tasks.md` were joined back to one line each, and two task titles lost a stray "check:" | `jsdd done` reads the check from the task's first line, after the first "check:" on it |

## Amendments

### A1 · Verify round 1 (2026-11-10)

Source: verify-report.md round 1, approved by the owner, 2026-11-10.

| Gap | Action | Became |
| --- | --- | --- |
| G1 | Fix the code: AC-7's test clones a second fixture branch and asserts branch, head, and `pwd`; the stub reads `HEAD` from its working directory | T10 |
| G2 | Record a Deviation (chosen: b, keep exit 1) | Deviations row A1/G2 |
| G3 | Fix the code (chosen: a): `check-clean.sh` copies with `tar --null -T -`; `test_secrets.py` uses `removeprefix`; README note on the recipe's low caps | T11 |
| G4 | Move to BACKLOG.md and Phase 1 (chosen: a) | PLAN.md Phase 1 "Run one spec with the kit's runner": decide trap-and-wait vs `tini -g`; BACKLOG.md "Kit requests" stop-signal item points to it |
| G5 | Move to BACKLOG.md | BACKLOG.md "Kit requests": release the task claim when a run ends `done` |
| G6 | Record a Deviation | Deviations row A1/G6 |

#### Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| A1-1 | G2: keep exit 1 for an existing workspace | (a) exit 78 and add it to DEC-41 | The owner's choice: it can't happen in a fresh container |
| A1-2 | G3: fix the three small issues | (b) Deviation only | The owner's choice; each is a one-line change |
| A1-3 | G4: decide the stop-signal handling in Phase 1 | (b) `tini -g` now | The owner's choice; Phase 1 replaces `exec` with a trap-and-wait anyway, and the kit request for SIGTERM handling decides what the runner can do |
| A1-4 | G1: the fixture's second branch is `run-base`, one commit ahead of `main` | A branch behind `main` | Ahead means its head differs from `main`'s, and its spec queue is the same, so the stub still runs |

#### Constitution check

| Article | How the amendment complies |
| --- | --- |
| 2 Tests prove ACs | T10 makes AC-7's test fail if `REPO_BRANCH` were ignored |
| 3 Small increments | Two tasks, one commit each |
| 4 Specs are living | The deviations and the BACKLOG and PLAN items record what changed and where it went |

#### Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| AC-7 | `test_entrypoint.py` clone tests, now with `REPO_BRANCH=run-base`: recorded `work_branch` is `run-base`, `work_head` is its head (not `main`'s), `pwd` is `/home/runner/work` |
| AC-6, AC-11 | `scripts/check-clean.sh` after T11: full suite from a clean copy |

#### Risks

- None new.

### A2 · Verify round 2 (2026-11-10)

Source: verify-report.md round 2, approved by the owner, 2026-11-10.

| Gap | Action | Became |
| --- | --- | --- |
| G7 | Record a Deviation: AC-6(b) scans only the files the run wrote | Deviations row A2/G7 |

Test strategy unchanged; no new risks.
