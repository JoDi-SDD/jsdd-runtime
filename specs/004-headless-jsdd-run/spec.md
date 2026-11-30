---
id: 004
title: "Headless jsdd run"
type: spike
status: done
phase: 0
depends_on: []
refs: ["BACKLOG: Spikes / Headless jsdd run", "PLAN: Phase 0 / Headless jsdd run", "ND-03", "DEC-13", "DEC-18", "DEC-19", "DEC-21", "DEC-27", "DEC-30"]
updated: 2026-11-10
---

# 004 · Headless jsdd run

<!--
A spike answers questions and settles decisions; it does not ship production code. Run it with /jsdd:spike 004:
the spike-researcher agent prepares a briefing and questions, you answer and add information over as many sessions
as it takes, and everything learned is recorded here. Prototypes are throwaway and live under specs/004-*/prototype/.
Progress counts the checkboxes in Goal questions, Questions for you, and Deliverables.
-->

## Inbox

<!-- Drop notes, links, constraints, or decisions here at any time, in any form. The next /jsdd:spike session moves them into the Log and Findings and clears this section. -->

## Why

<!-- The decision this spike unblocks, and the BACKLOG.md MVP items it settles. -->

The runtime's whole run is one call: `SDD_PROFILE=cloud jsdd auto run` (jsdd 0.7.11; DEC-13, DEC-27). The kit tests that runner only with a stub `claude`, so no real headless run has yet proved the chain from a fresh clone to a pull request. This spike proves it in a local Docker container against a toy repo (or the CRM test bed) before anything is deployed on GCP, and settles **ND-03** (how Claude Code and the jsdd plugin get into the image). Its findings on killed runs also size DEC-30 and the kit request for stop-signal handling, and its webhook finding feeds ND-06.

## Goal questions

<!-- What the spike must answer, from BACKLOG.md. Ticked once Findings answers it completely. -->

- [x] **G1** What must the image contain (Claude Code and jsdd at pinned versions, jq, git, `gh`, a non-root user) so that `jsdd` is on PATH before any Claude session, and does the session load the same plugin version the image baked in?
- [x] **G2** Does `SDD_PROFILE=cloud jsdd auto run --json -- --permission-mode bypassPermissions`, authenticated with a setup token on a fresh clone, pass `jsdd auto doctor --unattended` and take a one-task spec to a pull request: plugin loaded, the Stop hook keeping the run going under `-p`, `run-result.json` committed, exit 0?
- [x] **G3** Does a park on purpose (a `check: manual:` criterion) come back as exit 4, a draft PR, and `outcome: parked` in `run-result.json`?
- [x] **G4** When the session is killed mid-run, what does the runner leave behind (branch pushed, claim refs), and when the whole container is killed? This sizes DEC-30 and the kit request for stop-signal handling.
- [x] **G5** Does the doctor's probe push of `refs/sdd-claims/doctor-*` send a GitHub push webhook (it would start a run on every check)?

## Briefing

<!-- Prepared by the spike-researcher agent: what the repository and current docs already say, with sources. -->

Prepared 2026-11-10 by spike-researcher. Kit facts come from jsdd v0.7.11 on GitHub (tag `9f6a06e`); this Mac's plugin cache holds only 0.7.4 and 0.7.5.

### G1 · Image contents and which plugin copy the session loads

- Known: pin jsdd ≥ 0.7.11 and Claude Code ≥ 2.1.302 (DEC-19); non-root user with `bypassPermissions` (DEC-16); the image needs bash, git, jq, python3 and `gh` (spike 001, G3).
- Known: `bin/jsdd` finds its templates via `PLUGIN_DIR="$(cd "$(dirname "$0")/.." && pwd)"`, so a symlink on PATH breaks it. Put the real `bin/` on PATH, or use an `exec /real/path/bin/jsdd "$@"` wrapper (kit `bin/jsdd` v0.7.11).
- Known: `jsdd auto doctor` checks only that `claude` exists, not that the plugin is installed, enabled, or the same version as the CLI (kit `bin/jsdd` v0.7.11).
- Unknown: whether a real `-p` session in the container loads the baked copy with no `plugin_errors`, and whether the Bash tool's `jsdd` is the same file the runner ran.

### G2 · Happy path on a fresh clone

- Known, in run order (kit `docs/machine-output.md`, `bin/jsdd` v0.7.11):
  - fetch origin and claims;
  - unattended doctor (any FIX exits 2);
  - pick the spec;
  - `claude -p "/jsdd:auto <ID>" --session-id $JSDD_SESSION_ID --output-format stream-json --verbose <flags> </dev/null`;
  - write and commit `[<ID>] Run result`;
  - `git push -u origin HEAD` (never `--force`, never main).

  Logs go to `.git/jsdd-runs/<session>/session.ndjson` and `events.ndjson`.
- Known: the unattended doctor needs:
  - `claude` on PATH;
  - `CLAUDE_CODE_OAUTH_TOKEN` or `ANTHROPIC_API_KEY`;
  - `JSDD_SESSION_ID`;
  - jq;
  - a git identity;
  - remote claims plus a probe that can push and delete a ref;
  - `origin` and `gh auth status` (unless `pr.open` parks);
  - a permission mode matching `bypassPermissions*` or `auto *`.
- Known: the Stop hook (`hooks/stop-autopilot.sh`) blocks only when `jsdd run stop-check` prints `block:`. It reads the session ID from the hook input (the runner's `--session-id`), and it allows the stop if `specs/constitution.md` is missing.
- Unknown: whether any of this works with a real `claude`. The kit tests it only against a stub.

### G3 · Park on purpose

- Known: a park gives exit 4 and `outcome: parked`, with `gate` and `reason` in `run-result.json` (schema `jsdd.run-result/1`). `/jsdd:auto` opens a draft PR on park (spike 001, G5), and the job maps exit 4 to 0 (DEC-28).
- Unknown: whether a `check: manual:` criterion really parks at verify and opens a draft PR in a headless run.

### G4 · Killed session, killed container

- Known: `jsdd auto run` has no `trap` and no timeout (DEC-30). If only `claude` dies, the runner should record `failed`, commit, push the branch, and exit 1.
- Known: on SIGTERM, `claude -p` exits 143, kills running Bash commands, and runs only `SessionEnd` hooks, not Stop hooks ([headless docs](https://code.claude.com/docs/en/headless)). jsdd has no SessionEnd hook, so claims stay on the remote until a human clears them (DEC-24).
- Known: `docker stop` sends SIGTERM to PID 1, then SIGKILL after 10 s ([docker stop](https://docs.docker.com/reference/cli/docker/container/stop/)). `.git/jsdd-runs/` logs die with the container (DEC-29).
- Unknown: when `/jsdd:auto` first pushes the run branch. If that happens only at the PR step, a killed container loses every commit and leaves only claim refs behind.
- Unknown: how a shell runner running as PID 1 reacts to SIGTERM, with and without `--init` or tini.

### G5 · Does the doctor's probe trigger a webhook?

- Known: the probe pushes `refs/sdd-claims/doctor-<pid>-<random>` and deletes it at once, both with `push --no-verify`. Every claim, release, and done marker also pushes under `refs/sdd-claims/*`, so the question covers more than the doctor.
- Known: DEC-03 starts runs only on a push to the configured branch, so the receiver must filter on `ref == refs/heads/<branch>` whatever G5 finds. G5 decides how noisy the receiver is, not whether runs start by mistake.
- Unknown: whether GitHub sends push events for refs outside `refs/heads` and `refs/tags`. No doc says either way ([webhook events](https://docs.github.com/en/webhooks/webhook-events-and-payloads)), so it needs a test.

### Researched (facts settled, checked 2026-11-10)

- jsdd v0.7.11 is the newest release, and main matches it ([CHANGELOG](https://github.com/JoDi-27/jodi-sdd/blob/main/CHANGELOG.md)). The latest Claude Code on npm is 2.1.322 ([npm](https://registry.npmjs.org/@anthropic-ai/claude-code/latest)).
- Pin Claude Code with `curl -fsSL https://claude.ai/install.sh | bash -s <version>` (installs to `~/.local/bin/claude`) or with `npm i -g @anthropic-ai/claude-code@X.Y.Z`, and set `DISABLE_AUTOUPDATER=1` ([setup](https://code.claude.com/docs/en/setup), [devcontainer](https://code.claude.com/docs/en/devcontainer)).
- A plugin's `bin/` is on PATH only for the Bash tool, and `CLAUDE_PLUGIN_ROOT` is not set there ([plugins reference](https://code.claude.com/docs/en/plugins-reference)).
- Plugins load at session start from `installed_plugins.json` and `cache/<mkt>/<plugin>/<version>/`, without the network. jsdd's `plugin.json` sets a version, so the copy lives at `.../jsdd/0.7.11/` ([plugin loading](https://code.claude.com/docs/en/plugins/loading.md)).
- Under `-p`, the repo's `enabledPlugins` is applied, but its `extraKnownMarketplaces` is ignored unless the folder was trusted interactively. So the marketplace and the plugin must already be in the image; otherwise the plugin is "not cached" and does not load ([org plugins](https://code.claude.com/docs/en/plugins/org.md)). This rules out ND-03 option (b) as written.
- The documented container route:
  - build with `CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed claude plugin marketplace add …` and `… plugin install …`;
  - run with `CLAUDE_CODE_PLUGIN_SEED_DIR=/opt/claude-seed`.

  The seed is read-only, auto-update is forced off for it, and `enabledPlugins` must still be set somewhere ([org plugins, "Seed containers and CI"](https://code.claude.com/docs/en/plugins/org.md)).
- `claude plugin marketplace add owner/repo#ref` pins the marketplace to a tag, for example `JoDi-27/jodi-sdd#v0.7.11` ([plugin CLI](https://code.claude.com/docs/en/plugins/cli-reference.md)).
- `CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1` makes `-p` wait only for plugins that are not cached ([plugin loading](https://code.claude.com/docs/en/plugins/loading.md)).
- `--plugin-dir` and `CLAUDE_CODE_PLUGIN_DIRS` load a plugin in place as `<name>@inline`, which silently overrides a marketplace plugin of the same name (same source).
- `system/init` in `stream-json` lists `plugins[]` (name and path) and `plugin_errors[]`, which shows which copy loaded ([headless](https://code.claude.com/docs/en/headless)).
- `claude setup-token`:
  - makes a one-year OAuth token for `CLAUDE_CODE_OAUTH_TOKEN`;
  - needs a Pro, Max, Ultra, Team, or Enterprise plan;
  - can only make model requests;
  - is not read under `--bare`;
  - loses to `ANTHROPIC_API_KEY` when both are set ([authentication](https://code.claude.com/docs/en/authentication)).
- `--bare` skips plugins and hooks, and the docs say it "will become the default for `-p` in a future release": another reason to keep Claude Code pinned ([headless](https://code.claude.com/docs/en/headless)).
- `bypassPermissions` refuses to run as root ([devcontainer](https://code.claude.com/docs/en/devcontainer)).

## Questions for you

<!-- Prepared by the agent, highest impact first; each says which goal questions it serves, why it matters, the options, and a suggested answer. Ticked when answered or skipped. -->

- [x] **Q1** Which repository do the spike runs work against? (G2–G5) Kill tests and parks leave stale claims and branches behind, and G5 needs a webhook on that repo. Options: a new throwaway repo, or the CRM test bed. *Suggested:* a new private toy repo, which keeps the CRM clean. (answered: CRM test bed)
- [x] **Q2** Is Docker installed and running on this Mac, and which one (Docker Desktop, OrbStack, Colima)? (all) *Suggested:* Docker Desktop if nothing is installed. (answered by research: Docker Desktop, engine 29.9.2, running)
- [x] **Q3** How does the jsdd plugin get into the image (ND-03)? (G1) Options:
  - (a) a user-scope marketplace install at build time, with the cache `bin/` on PATH;
  - (b) a read-only seed directory (`CLAUDE_CODE_PLUGIN_SEED_DIR`), with its `bin/` on PATH;
  - (c) a git clone of the tag loaded with `CLAUDE_CODE_PLUGIN_DIRS`;
  - (d) installed from the project's `.claude/settings.json` at session start, which does not work under `-p`.

  *Suggested:* (b): it is the documented container route, it cannot auto-update, and it keeps the `jsdd@jodi-sdd` id. (answered: (b) seed directory)
- [x] **Q4** Which Claude account does the setup token for spike runs come from? (G2) Options: your own subscription (`claude setup-token`), a separate account, or an API key. *Suggested:* your own subscription, as the runtime will use (FR-CFG-02). (answered: own subscription via `claude setup-token`)
- [x] **Q5** What per-run caps does the spike use? (G2–G4) *Suggested:* `--max-budget-usd 3 --max-turns 200`. (answered: `--max-budget-usd 3 --max-turns 200`)
- [x] **Q6** Which git token does the toy repo use? (G2, G5) It needs Contents write and Pull requests write (DEC-25). *Suggested:* a new fine-grained PAT for the toy repo only. (answered: the PAT is already in GCP Secret Manager)
- [x] **Q7** Which git identity do spike runs commit with? (G2) *Suggested:* a bot name and email in `git config`. Author handling (DEC-17) belongs to Phase 1. (answered: bot identity)
- [x] **Q8** Where does the spike's Dockerfile live? (G1) Options: throwaway under `specs/004-*/prototype/`, or the real image at the repo root now. *Suggested:* the prototype folder. (answered: prototype folder)
- [x] **Q9** For G5, where may the toy repo's webhook deliver? (G5) Options: a URL that doesn't listen (failed deliveries are still listed), smee.io, or webhook.site. *Suggested:* a URL that doesn't listen. (answered: a URL that doesn't listen)
- [x] **Q10** If G4 shows a killed container loses every commit of a run, does anything change before the MVP? (G4) Options: record it and keep DEC-07, or ask the kit to push after each task first. *Suggested:* record it and keep DEC-07. (answered: record it and keep DEC-07)
- [x] **Q11** Does the local image target arm64 (your Mac) or amd64 (Cloud Run)? (G1) *Suggested:* arm64 for the spike, plus one amd64 build to check that it builds. (answered: arm64, plus one amd64 build)
- [x] **Q12** Should the local container take both `github-token` and `claude-oauth-token` from Secret Manager at `docker run` time? (G2) (answered: yes, both)

## Log

<!-- Append-only, oldest first: "- YYYY-MM-DD · <source> · <what was answered, added, or found>". -->

- 2026-11-10 · research · Briefing prepared:
  - Under `-p`, a repo's `extraKnownMarketplaces` is ignored, so the plugin must be baked into the image.
  - The documented container route is a plugin seed directory.
  - `system/init` shows which plugin copy loaded.
  - The kit's doctor does not check the plugin version.
  - No doc settles G5.
- 2026-11-10 · research · Docker Desktop is installed on this Mac and its engine is running (server 29.9.2), so Q2 needs no answer from the user.
- 2026-11-10 · answers to Q1, Q3, Q4, Q5:
  - Q1: spike runs go against the CRM test bed, not a new toy repo.
  - Q3: the plugin goes into the image as a read-only seed directory (`CLAUDE_CODE_PLUGIN_SEED_DIR`).
  - Q4: the token comes from the user's own subscription, through `claude setup-token`.
  - Q5: each run is capped at `--max-budget-usd 3 --max-turns 200`.
- 2026-11-10 · answers to Q6, Q8, Q9, Q11:
  - Q6: the git token is "already in the gcp secret manager".
  - Q8: the Dockerfile and entrypoint go under `specs/004-headless-jsdd-run/prototype/`.
  - Q9: the G5 webhook delivers to a URL that doesn't listen.
  - Q11: build arm64 locally, plus one amd64 build to check that it builds.
- 2026-11-10 · answers to Q12, Q7, Q10:
  - Q12 (new): the container takes both `github-token` (the DEC-25 CRM PAT) and `claude-oauth-token` (a setup token from the user's subscription) from Secret Manager at `docker run` time, through a temporary env file outside the repo.
  - Q7: spike runs commit with a bot identity.
  - Q10: if a killed container loses a run's commits, record it and keep DEC-07.
- 2026-11-10 · experiment · Built the image `specs/004-headless-jsdd-run/prototype/Dockerfile` for arm64 (902 MB) and amd64 (877 MB, about 1.5 min under emulation). It holds Claude Code 2.1.322, jsdd 0.7.11 (commit `9f6a06e`) in `/opt/claude-seed`, git 2.39.5, jq 1.6, gh 2.103.3, python3 3.11.2, and the user `runner` (uid 1000).
- 2026-11-10 · experiment · Version check: a `claude -p` session in the container loaded `jsdd@jodi-sdd` 0.7.11 from `/opt/claude-seed/cache/jodi-sdd/jsdd/0.7.11`, with `plugin_errors: null`. Its Bash tool's `command -v jsdd` was the same path the shell sees. The result was the same with and without a project `.claude/settings.json`.
- 2026-11-10 · experiment · Three side findings:
  - The build-time `claude plugin install` writes `~/.claude/settings.json` with `enabledPlugins` and the marketplace pinned to `ref: v0.7.11`.
  - The two `plugin_install` events each session emits leave the user registry empty and add only a built-in store entry, so jsdd itself is not reinstalled.
  - `jsdd --version` fails outside a repo with "no specs/ folder".
- 2026-11-10 · note from the user · The test bed is "my sample crm repo, I'm the owner and its public": `JoDi-27/sample-crm`, default branch `main`.
- 2026-11-10 · research · A fresh clone of `JoDi-27/sample-crm` (main `0916dbf`) shows three things:
  - It still runs the old install.sh kit: `specs/_kit/sdd`, `.claude/skills/sdd-*`, and `.claude/agents/spike-researcher.md`. It has no `specs/jsdd.yml` and no `.claude/settings.json`.
  - It is Java 25 and Spring Boot 4.1.1, and its tests (`./mvnw verify`) need a running Docker for Testcontainers, or a PostgreSQL given through `DB_URL`.
  - Old branches remain: `autonomous/005-company-search`, `autonomous/006-deal-stages`, `autonomous-test`, and others.
- 2026-11-10 · experiment · `SDD_PROFILE=cloud jsdd auto doctor --unattended --json` on a fresh clone in the container:
  - **With secrets:** exit 2. It passes `claude` on PATH, `claude_auth`, `session_id`, jq, `git_identity`, and `claims_remote` (the probe pushed and deleted its ref; `git ls-remote` shows no leftover `refs/sdd-claims/*`). It reports three FIX items:
    - `config`: no `specs/jsdd.yml`.
    - `mode`: `autopilot` not listed under `modes`.
    - `permissions`: mode `default`. The doctor run alone does not see the runner's `--permission-mode` flag.
  - **Without a valid git token:** exit 2, with `claims_remote` FIX "Invalid username or token".
  - The doctor did not flag the old kit copy or a missing JDK.
- 2026-11-10 · note from the user · The user had already moved the CRM to the plugin. Main `c6d38e5` merges PR #5 (`[meta] Initialise SDD kit`): `specs/_kit` and `.claude/skills/sdd-*` are removed, and `.claude/settings.json` allows `Bash(jsdd *)`. `specs/jsdd.yml` is still missing.
- 2026-11-10 · answer · Toolchain: Java 25 goes in the image, and PostgreSQL runs as a second container reached through `DB_URL`, as the CRM's CI does.
- 2026-11-10 · experiment · Added `temurin-25-jdk` (from the Adoptium apt repo) to the image, which now has openjdk 25.0.5. With `postgres:18-alpine` on the Docker network `sdd-spike` and `DB_URL=jdbc:postgresql://sdd-pg:5432/samplecrm`, a fresh CRM clone's `./mvnw -B verify` in the container exits 0 in 48 s.
- 2026-11-10 · research · In kit 0.7.11:
  - `autopilot` is its own mode, next to `autonomous`, and must be listed under `modes:`.
  - Autopilot takes only feature specs that a person wrote and that have no open questions, and it ignores the charter's phases, types and groups (`queue_rows` in `bin/jsdd`).
  - The kit's own walkthrough example shows `modes: [manual, autonomous]`, which the cloud profile's `SDD_MODE=autopilot` would not allow.
- 2026-11-10 · experiment · Drafted the CRM setup as commit `[002] Add spec 002 and allow autopilot with remote claims` on a local branch, not pushed:
  - `specs/jsdd.yml` with `modes: [manual, autopilot]` and `claims: remote`;
  - row FR-LIST-01 in `docs/requirements.md`;
  - feature spec 002 "Contact list page offset" (one requirement, two criteria, no open questions), for the BACKLOG paging bug.

  `jsdd mode --check` passes, and `SDD_PROFILE=cloud jsdd auto queue` takes 002 ("review spec, plan, implement, verify").
- 2026-11-10 · answer · The user approved pushing the setup commit to CRM main, now `85ef35f`.
- 2026-11-10 · experiment · Added the G5 webhook (id 709914600) to the CRM: push events to `https://sdd-spike-004.invalid/hook`, a host that never resolves, with a random secret. Ran the doctor once more; its probe ref was pushed and deleted, and the webhook got no push delivery.
- 2026-11-10 · experiment · **G2 run.** Command: `docker run --network sdd-spike --env-file <secrets> -e REPO=JoDi-27/sample-crm -e DB_URL=… sdd-spike:arm64 run`, which runs `SDD_PROFILE=cloud jsdd auto run --json -- --permission-mode bypassPermissions --max-budget-usd 3 --max-turns 200`.
  - **Outcome:** container exit 0, runner exit 0, `outcome: done`, `pushed: true`. It ran from 15:35:40 to 15:39:04 UTC (about 3.5 min) and cost $0.71.
  - **PR:** https://github.com/JoDi-27/sample-crm/pull/6, not a draft, with 4 commits: `[002] Plan`, `[002] T1 Fix contact list page offset`, `[002] Close and run report`, `[002] Run result`. It includes `run-result.json`, `run-report.md`, `verify-report.md`, `checks.lock`, and the fix (`offset = (page - 1) * size`) with two new tests. CI `build` passed twice.
  - **Session:** the session loaded `jsdd@jodi-sdd` 0.7.11 from the seed with `plugin_errors: null`, `permissionMode: bypassPermissions`, model `claude-sonnet-5-5` (no `--model` passed).
  - **Stop hook:** it blocked three times ("not finished (spec approved / planned / in-progress)"), and the session carried on each time. That gave three `result` events of 13, 25, and 2 turns.
  - **Leftovers:** remote ref `refs/sdd-claims/002-T1` remains, with `state=done`. It is the kit's done marker, not a leftover claim; the spec claim was released.
- 2026-11-10 · experiment · Four side findings from the G2 run:
  - `session.err` reports "Ignoring 1 permissions.allow entry from .claude/settings.json: this workspace has not been trusted". This does no harm under `bypassPermissions`.
  - The run's `result.claude.turns` shows 2, which is only the last segment after the final Stop-hook block; `cost_usd` (0.71) looks cumulative.
  - "Stop hook error occurred" notices are Claude Code's label for a blocking Stop hook, not failures.
  - The run branch was first pushed at 15:38:49, at the PR step, about 3 min into a 3.5 min run.
- 2026-11-10 · experiment · **G5 result.** The webhook got exactly two push deliveries, both for `refs/heads/autopilot/002-contact-list-page-offset`: `created: true` at 15:38:49 (the PR step's push) and `after: c10cde7` at 15:39:04 (the runner's `run-result.json` push). Every `refs/sdd-claims/*` push after the webhook existed got no delivery: the doctor probe push and delete, the T1 claim (15:36:35), its done marker (15:37:27), and the spec release (15:38:30).
- 2026-11-10 · answer · The user approved pushing two more CRM specs to main: 003 "Health check" (a park test, whose AC-2 is `check: manual:`) and 004 "Company name filter" (the kill target), now at `0934d8a`. The entrypoint now passes `SPEC_ID` to `jsdd auto run <ID>`.
- 2026-11-10 · experiment · **G3 run** (`SPEC_ID=003`, 15:56:04–15:57:25 UTC, $0.30):
  - **Outcome:** container exit 4, runner `outcome: parked`, `pushed: true`, gate `task.manual_check`, reason "AC-2 (T3): the owner must read the README health check section once T1 and T2 are built, confirm it is clear, and record it".
  - **PR:** draft PR https://github.com/JoDi-27/sample-crm/pull/7, with commits `[003] Plan and run report` and `[003] Run result`.
  - **Leftovers:** the spec claim was released, and no `refs/sdd-claims/003*` remain.
  - **Events:** claim, freeze, release, park. The plan has T1 (`/health` and a test), T2 (a README section, grep check), and T3 (`check: manual:`). The run parked right after the plan was frozen, with 0 of 3 tasks ticked, so it did not build T1 and T2 first.
- 2026-11-10 · experiment · **G4 kill matrix** (`prototype/kill-matrix.sh`, spec 004). Each run was killed about 10–15 s after the first task claim (`claim T1`). Remote leftovers were read with `git ls-remote`, then deleted.

  | Kill | Container exit | Runner | Branch on remote | Claims left |
  | --- | --- | --- | --- | --- |
  | `pkill -TERM` the `claude -p` session | 1 | exit 1, `outcome: failed`, `pushed: true`, no PR; the session ended with 143 | yes | `004-T1` |
  | `pkill -KILL` the session | 1 | exit 1, `outcome: failed`, `pushed: true`, no PR; the session ended with 137 | yes | `004`, `004-T1` |
  | `docker stop -t 10`, tini as PID 1 | 143, within 10 s | died with the container: no JSON, no `run-result.json` | no | `004-T1` |
  | `docker stop -t 10`, bash entrypoint as PID 1 (no tini) | 137 after the 10 s grace | PID 1 ignored SIGTERM, then SIGKILL; nothing written | no | `004-T1` |
  | `docker kill` | 137 | nothing written | no | `004-T1` |

  The first matrix attempt's cleanup failed (a script bug, since fixed), and that left `004-T1` claimed by the dead TERM run. The next run, `SPEC_ID=004`, then started a session anyway. The session saw "another session already holds a claim", changed nothing, and the runner exited **0 with `outcome: noop`** ($0.05). That JSON also reported `pushed: true, branch: main`, but nothing was pushed: CRM main stayed at `0934d8a`. All spec-004 refs were cleared after the matrix.
- 2026-11-10 · answer · The user agreed to all five draft decisions and chose `claude-sonnet-5-5` as the pinned model. They are written as DEC-31 (ND-03), DEC-32 (image), DEC-33 (model), and DEC-34 (leftover claims), and DEC-03 is confirmed.
- 2026-11-10 · experiment · The jsdd commit-message hook on this Mac read a heredoc line in a Bash command as a commit message and blocked the command. Write such scripts to a file instead.
- 2026-11-10 · research · On this Mac, `gcloud` is logged in to project `sdd-runtime`. Secret Manager there holds two secrets, `github-token` and `claude-oauth-token`; their values were not read.

## Findings

<!-- Per goal question. Label each point as a decision (by the user), a fact (with source), or an assumption (to confirm). -->

### G1

- **fact** (experiment, 2026-11-10): the image must also carry the test bed's toolchain. For sample-crm that is Java 25 (`temurin-25-jdk`). Its database comes from a PostgreSQL container given through `DB_URL`, not from Testcontainers, because Cloud Run has no Docker socket. With both in place, `./mvnw -B verify` passes in the container in 48 s. A per-repo toolchain means the image is specific to one test bed until packaging solves it (follow-up).

- **decision** (Q8): the spike's Dockerfile and entrypoint live under `specs/004-headless-jsdd-run/prototype/` and are throwaway.
- **decision** (Q11): build the image for arm64 (this Mac is arm64), plus one amd64 build to check that it builds.

- **decision** (Q3): bake the jsdd plugin into a read-only seed directory at build time (`CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed claude plugin marketplace add JoDi-27/jodi-sdd#v0.7.11` + `plugin install jsdd@jodi-sdd`), run with `CLAUDE_CODE_PLUGIN_SEED_DIR=/opt/claude-seed`, and put the seed's `jsdd/0.7.11/bin` on PATH. Still to prove by the version check: the session loads that copy.

- **fact** (experiment, 2026-11-10): the image `prototype/Dockerfile` works. It contains:
  - `debian:bookworm-slim`;
  - ca-certificates, curl, git, jq, python3, bash, procps, uuid-runtime, tini, and `gh` from cli.github.com;
  - a non-root user `runner`;
  - Claude Code pinned through `install.sh <version>`, with `DISABLE_AUTOUPDATER=1`;
  - the jsdd seed from `CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed claude plugin marketplace add JoDi-27/jodi-sdd#v0.7.11 && claude plugin install jsdd@jodi-sdd`;
  - at run time, `CLAUDE_CODE_PLUGIN_SEED_DIR=/opt/claude-seed`, with `/opt/claude-seed/cache/jodi-sdd/jsdd/0.7.11/bin` on PATH.

  It builds for arm64 and amd64 (about 0.9 GB each). `jsdd` is on PATH for the entrypoint before any Claude session.
- **fact** (experiment, 2026-11-10): the session loads the same copy the image baked in. `system/init` lists `jsdd@jodi-sdd` 0.7.11 at the seed path with `plugin_errors: null`, and the Bash tool's `jsdd` is the same file. The repo does not need to enable the plugin, because the build-time install already writes user-scope `enabledPlugins` (and the CRM's committed `.claude/settings.json` does no harm).
- **fact** (experiment): each session emits two `plugin_install` events, but they leave the user registry empty and only add a built-in plugin's store entry. jsdd is not reinstalled, so ignore those events when checking the version.
- **decision** (DEC-31, agreed 2026-11-10): build the seed as root and make it root-owned. In the prototype, `runner` owns it, so a session could write to it. The docs call the seed read-only, but only file ownership makes it so.
- **fact** (experiment): `jsdd --version` exits 1 outside a repo with "no specs/ folder". Check the version in the image with `installed_plugins.json` or the seed path instead (kit request candidate: `--version` should work anywhere).
- **fact** (Docker Desktop on this Mac, 2026-11-10): Docker Desktop is installed, and the engine is running at server version 29.9.2.
- **fact** ([org plugins](https://code.claude.com/docs/en/plugins/org.md)): under `-p`, a repo's `extraKnownMarketplaces` is ignored, so the plugin must be in the image before the session starts. ND-03 option (b), "installed by `.claude/settings.json`", does not work headless.

### G2

- **fact** (experiment, 2026-11-10): **yes.** On a fresh clone of the CRM, the call `SDD_PROFILE=cloud jsdd auto run --json -- --permission-mode bypassPermissions --max-budget-usd 3 --max-turns 200`, authenticated with the setup token from Secret Manager:
  - passed the unattended doctor;
  - took the one-task spec 002 to a pull request (PR #6), with CI green;
  - loaded the plugin (0.7.11 from the seed);
  - kept running under `-p` thanks to the Stop hook (three blocks);
  - committed `run-result.json` (`outcome: done`, tasks 1/1, `commits: 3`);
  - exited 0.

  It took about 3.5 min and cost $0.71.
- **fact** (experiment): the session ran on `claude-sonnet-5-5`, because no `--model` was passed, so the runtime inherits whatever default model Claude Code picks. Pinning `--model` in the run's flags belongs with DEC-19 (follow-up).
- **fact** (experiment): the runner's `result.claude.turns` reports only the last session segment after the Stop hook's final block (2 of about 40 turns). Use the event log to count turns, not that field (kit request candidate).
- **fact** (experiment): the workspace is not trusted under `-p`, so the repo's `permissions.allow` is ignored. This is harmless with `bypassPermissions`, which DEC-27 requires anyway.
- **fact** (experiment): the kit keeps a done marker per task (`refs/sdd-claims/002-T1`, `state=done`) on the remote after a run. It is meant to stay, so DEC-24's cleanup must not treat it as a stale claim.

- **fact** (experiment, 2026-11-10): the unattended doctor runs in the container and exits 2 with clear FIX items. Secrets, git identity, and remote claims all pass with the Secret Manager tokens, so `github-token` can push and delete `refs/sdd-claims/*` on the CRM. Until the CRM has a `specs/jsdd.yml` listing `autopilot`, the runner stops at the doctor.
- **fact** (CRM clone, 2026-11-10): the CRM is not ready for a headless run. It uses the old install.sh kit (`specs/_kit`, `.claude/skills/sdd-*`) and has no plugin setup, so it must move to the plugin first; `/jsdd:init` does that move.
- **fact** (CRM `CLAUDE.md`): the CRM builds and tests with Java 25 and `./mvnw verify`, and the tests need Docker (Testcontainers) or a PostgreSQL at `DB_URL`. The image has no JDK, so a run there could not pass its checks. This adds to G1: the image must also carry the test bed's toolchain, and the run needs a database.
- **fact** (experiment): the doctor checks neither of these, so a missing toolchain would show up only as failing checks inside the session.

- **decision** (Q12): the run gets `GH_TOKEN` from Secret Manager `github-token` (the DEC-25 PAT) and `CLAUDE_CODE_OAUTH_TOKEN` from `claude-oauth-token`. Both are read at `docker run` time into a temporary env file outside the repo, the same secrets the job will use.
- **decision** (Q7): the entrypoint sets a bot git identity, for example `sdd-runtime-bot <sdd-runtime-bot@users.noreply.github.com>`. Per-spec authorship (DEC-17) stays in Phase 1.

- **fact** (`gcloud secrets list`, 2026-11-10): Secret Manager in project `sdd-runtime` holds `github-token` and `claude-oauth-token`. Locally they can go into the container's env file at run time with `gcloud secrets versions access latest --secret=<name>`, so no value is written to disk in the repo.

- **decision** (Q1): spike runs go against the CRM test bed. It needs `specs/jsdd.yml` with `autopilot` and `claims: remote`, a committed `.claude/settings.json` enabling `jsdd@jodi-sdd`, and a one-task draft spec.
- **decision** (Q4): auth is `CLAUDE_CODE_OAUTH_TOKEN` from the user's own subscription (`claude setup-token`), passed only at `docker run` time.
- **decision** (Q5): every spike run uses `--max-budget-usd 3 --max-turns 200`.

### G3

- **fact** (experiment, 2026-11-10): **yes.** A spec with a `check: manual:` criterion comes back as runner exit 4, a draft PR (#7), and `outcome: parked` in `run-result.json`, with `gate: task.manual_check` and a reason that names the criterion and what the owner must do. The claim is released.
- **fact** (experiment): the park happens at the plan, not at verify. As soon as the frozen plan holds a manual-check task, the run parks before building anything (0 of 3 tasks), even though T1 and T2 had machine checks. The draft PR then holds only the plan. Building the automatable tasks first and parking at the manual one would save a person a round trip (kit request candidate). For the runtime, exit 4 is cheap ($0.30) and maps to job success (DEC-28).

### G4

- **fact** (experiment, 2026-11-10): **when only the session dies** (TERM or KILL to `claude -p`), the runner survives. It records `outcome: failed` in `run-result.json`, commits it, pushes the run branch with the commits made so far, and exits 1, with no PR. It does **not** release claims: the task claim (`refs/sdd-claims/004-T1`), and after a KILL also the spec claim (`refs/sdd-claims/004`), stay on the remote.
- **fact** (experiment): **when the whole container dies** (`docker stop` or `docker kill`), the runner dies with it. There is no JSON and no `run-result.json`, the run branch is never pushed (all of its commits are lost, as the G2 timing predicted), and the task claim stays on the remote.
  - With tini as PID 1, SIGTERM reaches the runner and ends it within the grace period (exit 143). The runner has no `trap`, so it does nothing useful with the signal.
  - Without tini, the bash entrypoint as PID 1 ignores SIGTERM, and Docker sends SIGKILL after the grace period (exit 137).
  - Either way the outcome is the same, but tini avoids waiting out the grace period and should stay.
- **fact** (experiment): **a leftover claim blocks the spec without any error.** The next `jsdd auto run 004` started a Claude session ($0.05), which found the claim, changed nothing, and the runner exited **0, `outcome: noop`**. It did not exit 6 (claim lost). To the job this looks like success, so a killed run turns into a spec that silently never runs again until a person clears its claims (DEC-24). The runtime must surface leftover claims, for example by having the sweep or the job alert on `jsdd claims` entries older than the task timeout (follow-up).
- **decision** (Q10): record this and keep DEC-07, with no recovery in v0. DEC-30's timeout margin covers the common case. The kit requests sized here: the runner should trap SIGTERM to push and release before it dies, release claims on `failed`, push the branch after each task, and report a claimed spec as its own exit code rather than `noop` 0.

- **fact** (G2 run, 2026-11-10): `/jsdd:auto` first pushes the run branch at the PR step, about 3 min into a 3.5 min run, not after each task. Until then every commit exists only in the container, so a container killed before the PR step loses them all. The kill experiments still have to show what the runner does when only the session dies.

- **decision** (Q10): if a killed container loses a run's commits, record it and keep DEC-07 (no recovery in v0). DEC-30's timeout margin covers the common case, and a human clears what is left (DEC-24).

### G5

- **fact** (experiment, 2026-11-10): **no.** GitHub sends no push webhook for refs under `refs/sdd-claims/*`, whether it is the doctor's probe push and delete or the run's claim, done-marker, and release pushes. In the same run the webhook did get both pushes to `refs/heads/autopilot/002-…`, so the check of branch pushes worked. A doctor check never starts a run. The receiver still has to filter on `ref == refs/heads/<branch>` (DEC-03), because run branches do send push events.

- **decision** (Q9): the test adds a push webhook to the CRM repo that delivers to a URL that doesn't listen, then reads the `ref` of each delivery in Recent Deliveries.

## Recommendation and decisions

<!-- Drafted when every goal question is answered, and agreed with the user. -->

Agreed with the user 2026-11-10. Written to `docs/decisions.md` as DEC-31 to DEC-34, and DEC-03 is confirmed.

| Decision | Choice | Alternatives considered | Why |
| --- | --- | --- | --- |
| ND-03 · How Claude Code and jsdd get into the image | Bake both in at build time. Claude Code goes in through `install.sh <version>` with `DISABLE_AUTOUPDATER=1`. jsdd goes into a root-owned seed directory: `CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed claude plugin marketplace add JoDi-27/jodi-sdd#v<ver>` plus `plugin install jsdd@jodi-sdd`, run with `CLAUDE_CODE_PLUGIN_SEED_DIR=/opt/claude-seed`. The seed's `jsdd/<ver>/bin` goes on PATH, as the real directory and never a symlink | A user-scope install (writable, so it could update); a git clone loaded with `CLAUDE_CODE_PLUGIN_DIRS` (loads as `jsdd@inline`, a different id); installing from the repo's `.claude/settings.json` at session start | `-p` ignores a repo's marketplaces, so installing at session start cannot work (G1). A real session loaded the baked 0.7.11 with no errors, and its Bash tool's `jsdd` was the same file the runner ran (G1, G2). The seed is the documented container route and cannot auto-update |
| Image contents | `debian:bookworm-slim` with git, jq, `gh`, python3, procps, uuid-runtime, and tini as PID 1 (`ENTRYPOINT ["tini","--",…]`), plus a non-root user `runner`. The image also carries the test bed's toolchain: Temurin 25 for sample-crm. The run gets its database from a PostgreSQL next to it through `DB_URL`, not Testcontainers | Docker socket for Testcontainers (Cloud Run has none); no tini (PID 1 ignores SIGTERM, so every stop waits out the grace period) | The full chain passed in this shape (G2, G3), with the CRM's `./mvnw verify` taking 48 s. The toolchain is per test bed, so the image is specific to sample-crm until packaging. The GCP run shape spike decides how PostgreSQL runs next to the job |
| Pin the model | Add `--model claude-sonnet-5-5` to the runner's flags, pinned in the job config next to the caps, and change it on purpose (extends DEC-19 and DEC-27) | Leave it to Claude Code's default | The G2 run used the default, `claude-sonnet-5-5`, without anyone choosing it. A silent model change alters cost and behavior just as a tool upgrade does |
| Leftover claims | Keep DEC-07 and DEC-24 (a human clears them), and make leftovers visible: the job prints `jsdd claims` after every run, and the sweep reports any claim older than the task timeout | Automatic release by the runtime (it is recovery, which v0 rules out); relying on the kit's future SIGTERM handling | A killed run leaves its claim, and the next run on that spec then exits **0, `noop`**, which looks like success (G4). Without a report, a spec stops silently |
| Webhook filter (confirms DEC-03) | No change: the receiver starts runs only for `ref == refs/heads/<configured branch>` | Filtering out `refs/sdd-claims/*` | GitHub sends no push webhooks for `refs/sdd-claims/*`, including the doctor's probe, claims, done markers, and releases. Run branches do send them, so the branch filter is still needed (G5) |

## Deliverables

- [x] Every goal question answered, and the recommendation agreed with the user
- [x] BACKLOG.md items settled by this spike updated

## Follow-ups

<!-- New specs, BACKLOG items, experiments, or open questions this spike created. -->

Experiments to run (from research), in a local container. The draft Dockerfile, for option (b):

- `debian:bookworm-slim`;
- apt packages: ca-certificates, curl, git, jq, python3, bash, procps, uuid-runtime, tini, and `gh`;
- a non-root `runner` user;
- Claude Code through `install.sh` at a pinned version, with `DISABLE_AUTOUPDATER=1`;
- the seed built with `CLAUDE_CODE_PLUGIN_CACHE_DIR=/opt/claude-seed claude plugin marketplace add JoDi-27/jodi-sdd#v0.7.11 && … plugin install jsdd@jodi-sdd`;
- at run time, `CLAUDE_CODE_PLUGIN_SEED_DIR=/opt/claude-seed`, with the seed's `jsdd/0.7.11/bin` on PATH;
- `ENTRYPOINT ["tini","--",entrypoint.sh]`.

The entrypoint:

1. runs `gh auth setup-git`;
2. sets the bot git identity;
3. clones `$REPO`;
4. runs `SDD_PROFILE=cloud jsdd auto run --json -- --permission-mode bypassPermissions --max-budget-usd 3 --max-turns 200`;
5. prints the logs.

Secrets go in only at run time, with `--env-file spike.env`, which is never committed.

- [x] **Version check (G1).** Done 2026-11-10; passed (see Log). Run `claude -p "run: command -v jsdd" --output-format stream-json --verbose`, then jq `system/init` `.plugins` and `.plugin_errors`. It passes if the path is the seed's 0.7.11, matches the shell's `jsdd`, and there are no `plugin_install` events.
- [x] **Doctor on a fresh clone (G2).** Done 2026-11-10: exit 2, with three FIX items on CRM config (see Log). Run `JSDD_SESSION_ID=$(uuidgen) SDD_PROFILE=cloud jsdd auto doctor --unattended --json` once with secrets and once without; without them it should exit 2.
- [x] **Happy path (G2).** Done 2026-11-10: passed, PR #6 (see Log). Set up the toy repo with:
  - `jsdd init`;
  - `specs/jsdd.yml` with `modes: [manual, autopilot]` and `claims: remote`;
  - `.claude/settings.json` enabling `jsdd@jodi-sdd`;
  - one draft one-task spec.

  Expect exit 0, `pushed: true` and a PR URL, `run-result.json` on `autopilot/<ID>-*`, Stop-hook blocks in `session.ndjson`, and the session id equal to `JSDD_SESSION_ID`.
- [x] **Park (G3).** Done 2026-11-10: exit 4, draft PR #7, parked at `task.manual_check` (see Log). Give a second spec a `check: manual:` criterion. Expect exit 4, a draft PR, and `outcome: parked` with `gate` set.
- [x] **Kill matrix (G4).** Done 2026-11-10 (see Log). Kill mid-implement in four ways:
  - `pkill -TERM` claude;
  - `pkill -KILL` claude;
  - `docker stop`, with and without tini;
  - `docker kill`.

  Record the exit code, the remote branch, the leftover `refs/sdd-claims/*`, and whether `run-result.json` was pushed. Clean up with the DEC-24 one-liner.
- [x] **Webhook probe (G5).** Done 2026-11-10: no deliveries for claim refs (see Log). The webhook (id 709914600) stays until the spike closes. Add a push webhook to a URL that doesn't listen, run the doctor, then check Recent Deliveries for a `refs/sdd-claims/doctor-` ref. Check the G2 run's claim pushes the same way.

- [x] Runtime image per test bed: the image must carry each repo's toolchain (Java 25 for sample-crm) and the run needs a database (a PostgreSQL sidecar on Cloud Run). Feed this into the GCP run shape spike, and into packaging (one image per stack, or a devcontainer-style image per repo). Done: added as a goal question to the GCP run shape spike in BACKLOG.md (DEC-32).
- [x] Pin the model: pass `--model` in the run's flags (DEC-19/DEC-27). The G2 run used Claude Code's default, `claude-sonnet-5-5`. Done: DEC-33.
- [x] Kit requests from G2:
  - `result.claude.turns` counts only the last segment after a Stop-hook block.
  - The branch is first pushed at the PR step.
  - `jsdd --version` needs a `specs/` folder. Done: added to BACKLOG.md "Kit requests".
- [x] Kit request from G3: a plan with a manual-check task parks before any task is built. Build the machine-checked tasks first, then park. Done: added to BACKLOG.md "Kit requests".
- [x] Kit requests from G4, for the kit's BACKLOG and the DEC-30 kit request:
  - the runner traps SIGTERM to commit, push, and release;
  - it releases its claims when a run fails;
  - `/jsdd:auto` pushes the branch after each task;
  - a spec held by another claim gets its own exit code instead of `noop` 0;
  - a `noop` result does not report `pushed: true, branch: main`. Done: added to BACKLOG.md "Kit requests".
- [x] Runtime: alert on leftover claims (sweep or job), since a killed run's claim silently blocks its spec (DEC-24, DEC-30). Done: DEC-34 (the entrypoint prints `jsdd claims`, and the sweep reports old claims).
- [x] Remove the G5 webhook (id 709914600) from sample-crm when the spike closes. Done 2026-11-10 at the user's request; the repo has no webhooks now.
- [x] Kit docs: the walkthrough shows `modes: [manual, autonomous]`, but the cloud profile needs `autopilot` listed. The doctor flags neither a missing test toolchain nor an old kit copy (`specs/_kit`). Candidate kit requests. Done: added to BACKLOG.md "Kit requests".

## Changelog

- 2026-11-10 Created.
- 2026-11-10 Briefing and questions prepared; status in-progress.
- 2026-11-10 Q1–Q12 answered; the goal questions now wait on the experiments in Follow-ups.
- 2026-11-10 Experiments done and G1–G5 answered; recommendation agreed and written as DEC-31 to DEC-34; ND-03 settled.
- 2026-11-10 Verified and closed: every goal question answered, decisions in docs/decisions.md, BACKLOG and PLAN updated, follow-ups placed.
