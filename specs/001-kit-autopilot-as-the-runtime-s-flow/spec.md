---
id: 001
title: "Kit autopilot as the runtime's flow"
type: spike
status: done
phase: 0
depends_on: []
refs: ["BACKLOG: Spikes / Kit autopilot as the runtime's flow", "ND-05", "ND-02", "DEC-06", "DEC-08"]
updated: 2026-11-09
---

# 001 · Kit autopilot as the runtime's flow

<!--
A spike answers questions and settles decisions; it does not ship production code. Run it with /jsdd:spike 001:
the spike-researcher agent prepares a briefing and questions, you answer and add information over as many sessions
as it takes, and everything learned is recorded here. Prototypes are throwaway and live under specs/001-*/prototype/.
Progress counts the checkboxes in Goal questions, Questions for you, and Deliverables.
-->

## Inbox

<!-- Drop notes, links, constraints, or decisions here at any time, in any form. The next /jsdd:spike session moves them into the Log and Findings and clears this section. -->

## Why

<!-- The decision this spike unblocks, and the BACKLOG.md MVP items it settles. -->

The jsdd kit now ships an **autopilot** runtime mode (jodi-sdd v0.7.7): `SDD_MODE=autopilot` plus `/jsdd:auto <ID>` runs one authored feature spec through plan → implement → verify and opens a pull request, parking whatever only a person can decide. DEC-08 says autonomous mode lives in the kit and this runtime only invokes it, so before Phase 1 is specified we need to know whether autopilot is that mode, and what the conductor has to provide around it.

Settles the autonomous-mode half of **ND-05**, and constrains **ND-02** (how the conductor tells a step succeeded). It may reshape **FR-FLOW-01/02** (the conductor drives each step and checks it on disk) and **FR-OUT-01/02** (push and PR), since `/jsdd:auto` already does both inside one session.

## Goal questions

<!-- What the spike must answer, from BACKLOG.md. Ticked once Findings answers it completely. -->

- [x] **G1** Does autopilot match DEC-06 ("autonomous from draft onwards"): can a human-written `draft` spec go to a PR with no approvals, and what signal tells the runtime a draft is finished and ready, given autopilot treats "starting the run" as the spec approval?
- [x] **G2** One `claude -p "/jsdd:auto <ID>"` per run, or the conductor calling `/jsdd:plan`, `/jsdd:implement`, `/jsdd:verify` itself in autopilot mode? Which split of work between conductor and kit fits P2 and FR-FLOW-01/02?
- [x] **G3** What must the caller provide for a headless autopilot run: `SDD_MODE`, `specs/jsdd.yml` `modes:`, permission mode for `claude -p`, git identity, `gh` auth, plugin version (the project currently pins 0.7.4; autopilot needs ≥ 0.7.7)?
- [x] **G4** How does the conductor read the outcome of a run (done / parked / budget spent / failed) for ND-02 and FR-FLOW-03: `claude -p` JSON output, `jsdd run status`, spec frontmatter, `run-report.md`, the PR?
- [x] **G5** Does autopilot's PR step satisfy FR-OUT-01/02 (one branch and one PR per spec, human merges), and do its branch naming, draft-PR-on-park, and "never merge" rules fit DEC-11?

## Briefing

<!-- Prepared by the spike-researcher agent: what the repository and current docs already say, with sources. -->

### G1 · Draft-to-PR with no approvals, and the readiness signal

- Fact: `/jsdd:auto` preflight accepts `type: feature` specs in `draft|approved|planned|in-progress`; refuses spikes, baselines, clarification markers, `parked:`, unfinished `depends_on`, and a `draft` whose verify-report Decision is `approved` (kit skills/auto §1).
- Fact: autopilot records the spec approval as a person's: "Approved (by <`git config user.name`>, by starting /jsdd:auto)" (skills/plan Autopilot rules, l.19). In the runtime that name is the bot's git identity.
- Fact: the `spec.clarify` gate is `ask` in autopilot, so it can't be reached in a run. The kit's only readiness test is "no NEEDS CLARIFICATION markers" (bin/jsdd GATES).
- Fact: `park` and `done` are written only on the run branch. On main the spec stays `draft` and unparked until a person merges, so a fresh clone of main offers it again (bin/jsdd cmd_park). Same gap as spike 002 G2.
- Fact: the kit has an `approved` status a person can set; the auto loop starts from "`draft` or `approved`, no plan.md". Nobody has decided to use it as a signal.
- Unknown: what tells the runtime a draft is finished rather than half-written.

### G2 · One `/jsdd:auto` per run, or the conductor drives each step

- Fact: P2 and FR-FLOW-01/02 describe plan, implement and verify as separate `claude -p` steps with a disk check after each.
- Fact: `/jsdd:auto` runs the whole loop plus close, push and PR in one session; the Stop hook (`hooks/stop-autopilot.sh`) keeps it going while it makes progress.
- Fact: `/jsdd:plan`, `/jsdd:implement`, `/jsdd:verify` also work alone in autopilot mode (plan's approval rule says "or by running this command").
- Fact: separate steps lose everything tied to `jsdd run start`: the run marker belongs to one session (`$CLAUDE_CODE_SESSION_ID`), so there is no protected-files hook, wall-time budget, run-report.md, branch creation or PR step across separate sessions (bin/jsdd cmd_run, my_runs; hooks/protect-run-files.sh).
- Fact: the kit's headless runner is **not built**. ROADMAP §12 M2 (`jsdd auto` headless via `claude -p` from cron) is future work, and "Runner: in-session Stop-hook loop, headless `claude -p`, or both" is an open kit decision.
- Unknown: which split the owner wants, and whether FR-FLOW-01/02 can become "one autopilot step, checked on disk afterwards".

### G3 · What a headless autopilot run needs

- Fact: autopilot needs consent, so it can't be `default:` in `specs/jsdd.yml`. The target repo commits `version: 1` and `modes: [manual, autopilot]`; the process sets `SDD_MODE=autopilot`. Anything invalid falls back **silently** to manual, where every gate asks (bin/jsdd MODE_TABLE, resolve_mode).
- Fact: hooks need `jq` (no-ops without it); the commit-message hook needs python3; without `specs/constitution.md` hooks are no-ops. Image needs bash, git, jq, python3, `gh`; the target repo must be jsdd-initialised.
- Fact: the PR step needs `git remote get-url origin` and `gh auth status` to pass, else the run ends with a local branch an ephemeral container throws away. PR base is `$SDD_MAIN_BRANCH` or `main`.
- Fact: this project's `.claude/settings.json` enables `jsdd@jodi-sdd` with no version pin; 0.7.4 is just the locally installed copy. Autopilot needs ≥ 0.7.7, remote claims ≥ 0.7.8.
- Fact: default budgets `wall_time_hours` 4 (1-24), `attempts_per_task` 3.
- Unknown: permission mode, git/`gh` identity and token, whether the CRM test bed is jsdd-initialised.

### G4 · Reading the outcome

- Fact: ND-02 leans to JSON result for cost and errors, disk state as truth.
- Fact: after a run the outcome is on the run branch: frontmatter `status: done` or `parked: "<gate>: <reason>"`, and run-report.md's `**Outcome:**` line (ready / parked at <gate> / wall-time budget spent).
- Fact: `jsdd run status <ID>` is useless afterwards: `run end` deletes the local marker ("no run on ID").
- Unknown: how to tell "failed" from "stopped early" (Stop hook no-progress release, permission denial, token or API error).

### G5 · PR step vs FR-OUT and DEC-11

- Fact: run branch `autopilot/<ID>-<slug>` (created only when on main); `git push -u origin HEAD`, never `--force`; `gh pr create`, `--draft` when not done; a re-run uses `gh pr edit`; never merges (`merge` gate is `park`).
- Fact: "run `/jsdd:auto <ID>` again to continue on the same branch" assumes a checkout already on that branch. A fresh clone of main would make a new branch or collide with the existing one.
- Unknown: whether a draft PR on park counts as FR-OUT's output, and how a later run finds the existing branch.

### Researched

- `claude -p` runs project `.claude/settings.json` hooks and loads plugins with no trust dialog. `--bare` skips plugins and hooks and is slated to become the `-p` default, so pin Claude Code and don't use `--bare` ([headless](https://code.claude.com/docs/en/headless), 2026-11-09).
- From v2.1.302, `-p` with no permission mode denies anything needing approval. Modes: `acceptEdits`, `auto` (classifier), `dontAsk` (allowlist only), `bypassPermissions` / `--dangerously-skip-permissions` ([permission modes](https://code.claude.com/docs/en/permission-modes)).
- `bypassPermissions` refuses to start as root; docs say run as a non-root container user. `auto`/`bypassPermissions` in project settings don't take effect; pass the flag.
- `--permission-prompts none` (≥ v2.1.259) denies anything that would prompt, removes AskUserQuestion, and lists denials in `permission_denials`.
- Stop hooks get `stop_hook_active`; `decision: "block"` continues. After 8 consecutive blocks the turn ends anyway (`CLAUDE_CODE_STOP_HOOK_BLOCK_CAP`), count resets on each tool call. Nothing excludes Stop hooks from `-p` ([hooks](https://code.claude.com/docs/en/hooks)).
- `--output-format json`: `result`, `session_id`, `total_cost_usd`, usage; subtypes `success`, `error_max_turns`, `error_max_budget_usd`, `error_during_execution`, `is_error`; non-zero exit on failure, 143 on SIGTERM ([stop reasons](https://platform.claude.com/docs/en/agent-sdk/stop-reasons)).
- `--max-turns`, `--max-budget-usd` are print-mode only with no default; budget includes subagents and can overshoot ([CLI reference](https://code.claude.com/docs/en/cli-reference)).
- `CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1` makes `-p` wait for marketplace plugins before turn 1; otherwise they may be missing on the first turn ([env vars](https://code.claude.com/docs/en/env-vars)).
- `CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`) authenticates `-p`; ignored if set in project settings.
- `CLAUDE_CODE_SESSION_ID` in Bash subprocesses since ~v2.1.132, per issue reports only ([#18629](https://claudeissues.com/issue/18629-feature-expose-claude-session-id-to-bash-commands-and-claudes-context), [#56879](https://claudeissues.com/issue/56879-docs-environment-variables-claude-code-session-id-not-documented-in-env-vars-ref)). The kit depends on it: without it ownership falls back to `user@host` and the Stop and protected-files hooks see no run.


## Questions for you

<!-- Prepared by the agent, highest impact first; each says which goal questions it serves, why it matters, the options, and a suggested answer. Ticked when answered or skipped. -->

- [x] **Q1** (G2) **How does the runtime work with the kit, given the kit's headless runner (ROADMAP M2) doesn't exist?** *Options:* the conductor is that runner for now / ship headless `jsdd auto` in the kit first / both, conductor moves into the kit later. *Suggested:* conductor is a thin `claude -p "/jsdd:auto <ID>"` wrapper for now; it can move into the kit later without changing behaviour.
- [x] **Q2** (G2, G4, G5) **One `claude -p "/jsdd:auto <ID>"` per run, or separate plan, implement, verify calls?** Separate calls lose the run marker, protected-files hook, wall-time budget, run report and PR step; one call means rewording FR-FLOW-01/02. *Options:* single `/jsdd:auto` + disk check after / per-step, conductor does push and PR / per-step after a kit change so a run spans sessions. *Suggested:* single `/jsdd:auto`, FR-FLOW-02 reworded to "check the outcome on disk after the run".
- [x] **Q3** (G1) **What tells the runtime a draft spec is finished and ready?** No person starts the run, so a half-written draft would be built. *Options:* any `draft` on the configured branch with no NEEDS CLARIFICATION markers (merging to main is the approval) / author sets `status: approved` / a new frontmatter flag the kit owns. *Suggested:* draft on the configured branch with no markers; WIP drafts stay on feature branches.
- [x] **Q4** (G1, G5) **What stops a later run picking a spec that already has a run branch or PR?** Settle with spike 002 Q1. *Options:* remote claim held until merge / conductor checks for `autopilot/<ID>-*` branch or PR / commit park state to main. *Suggested:* decide with spike 002; branch/PR check as fallback.
- [x] **Q5** (G3) **Which permission mode does the job run in?** Any prompt stalls or denies the run; the target repo's test and build commands aren't known in advance. *Options:* `bypassPermissions` as a non-root container user / `auto` + `--permission-prompts none` / `dontAsk` with an allowlist (Edit, Write, `git *`, `gh *`, `jsdd *`, the test command). *Suggested:* `bypassPermissions` as non-root, since the container is ephemeral and single-repo; cost: git and Claude tokens are reachable from the session.
- [x] **Q6** (G1, G3) **What git identity does the runtime commit and approve as?** The kit writes "Approved (by <git user.name>, by starting /jsdd:auto)", crediting the bot with the one decision recorded as a person's. *Options:* bot identity (e.g. `sdd-runtime`), accept the wording / ask the kit to word it "approved by merging the spec" when headless / commit as the spec author. *Suggested:* bot identity now, kit follow-up for the wording.
- [x] **Q7** (G4, G5) **When a run ends neither done nor parked (crash, denial, no progress), does the conductor still push the branch?** FR-FLOW-03 says leave it for a human, but an unpushed branch dies with the container. *Options:* push + draft PR saying "failed" / push branch, no PR / push nothing, rely on logs. *Suggested:* push the branch, no PR.
- [x] **Q8** (G3) **Pin the jsdd plugin and Claude Code versions?** settings.json pins no plugin version; `-p` defaults are changing (bare mode, permissions). *Options:* pin both in the image / latest of both / pin Claude Code only. *Suggested:* pin both, upgrade on purpose.
- [x] **Q9** (G3, G4) **What caps does a run have?** Must match DEC-05 and the Cloud Run task timeout (GCP run shape spike). *Options:* kit `wall_time_hours` only / plus `--max-budget-usd` / plus `--max-turns`. *Suggested:* `wall_time_hours` + `--max-budget-usd`, no `--max-turns` (it would cut runs the Stop hook keeps going).
- [x] **Q10** (G3) **Is the CRM test bed jsdd-initialised, and can it commit `specs/jsdd.yml` with `modes: [manual, autopilot]`?** Without `specs/constitution.md` hooks are no-ops; without `modes:` the mode silently falls back to manual. *Suggested:* set it up as part of the "deployed empty job" foundation.
- [x] **Q11** (G1, G3) **"Spec author" identity: as author only, or as committer too?** Q6 chose the spec author. Git records an author and a committer separately. *Options:* author = spec author, committer = a bot identity (history shows the runtime made the commits, approval line credits the person) / both set to the spec author. *Suggested:* author = spec author, committer = bot, so `git log` still tells runtime commits apart. The spec author is read from the last commit that changed `spec.md` on main.


## Log

<!-- Append-only, oldest first: "- YYYY-MM-DD · <source> · <what was answered, added, or found>". -->

- 2026-11-09 · research · Prepared by spike-researcher from jodi-sdd v0.7.8 source and current docs; briefing and questions written.
- 2026-11-09 · answer to Q1 · "the idea is that the app picks up specs that are ready to be planned with auto, if that is the conductor then yes": the runtime's app (conductor) is the runner. It finds specs ready for autopilot and starts `/jsdd:auto` on them.
- 2026-11-09 · answer to Q2 · Single `claude -p "/jsdd:auto <ID>"` per run, checked on disk afterwards. FR-FLOW-01/02 to be reworded.
- 2026-11-09 · answer to Q3 · Ready = a `draft` spec on the configured branch (main) with no clarification markers. Merging the spec to main is the approval; work-in-progress drafts stay on feature branches.
- 2026-11-09 · answer to Q5 · Permission mode `bypassPermissions`, with Claude Code run as a non-root user in the container.
- 2026-11-09 · answer to Q4 · For now the conductor skips any spec with a remote `autopilot/<ID>-*` branch. The long-term mechanism (a kit claim held until merge) is decided in spike 002.
- 2026-11-09 · answer to Q6 · Runs commit as the spec author (not a bot identity).
- 2026-11-09 · answer to Q7 · A run that ends neither done nor parked still pushes its branch, with no PR.
- 2026-11-09 · answer to Q8 · Pin both the jsdd plugin version and the Claude Code version in the image; upgrade on purpose.
- 2026-11-09 · follow-up · Q6 leaves open whether the spec author is the git author only or the committer too; added Q11.
- 2026-11-09 · answer to Q11 · Author = spec author, committer = a bot identity.
- 2026-11-09 · answer to Q9 · All three caps: kit `wall_time_hours`, `claude -p --max-budget-usd`, and `--max-turns`.
- 2026-11-09 · answer to Q10 · The CRM test bed is not set up yet; jsdd init and `specs/jsdd.yml` (`modes: [manual, autopilot]`) are done as part of the Phase 0 "deployed empty job" foundation.
- 2026-11-09 · user · Agreed the recommendation, including settling ND-02 here and splitting ND-05 (autopilot half decided; claims half stays open for spike 002).


## Findings

<!-- Per goal question. Label each point as a decision (by the user), a fact (with source), or an assumption (to confirm). -->

### G1

- **Decision** (Q3): a spec is ready when it is `draft` on the configured branch with no clarification markers. Merging the spec to main is the approval; drafts still being written stay on feature branches.
- **Fact**: the `/jsdd:auto` preflight already checks exactly this (feature type, draft or later, no markers, not parked, dependencies done; kit skills/auto §1), so the conductor's filter and the kit agree.
- **Fact**: autopilot can take a draft to a PR with no approvals (DEC-06 fits).
- **Decision** (Q4): the conductor skips any spec that already has a remote `autopilot/<ID>-*` branch. Spike 002 decides the long-term mechanism (a kit claim held until merge).
- **Decision** (Q6): runs commit as the spec author, so the kit's "Approved (by <git user.name>, by starting /jsdd:auto)" credits the person who wrote and merged the spec. Author-vs-committer detail in Q11.
- **Decision** (Q11): git author = the spec author; git committer = a bot identity, so `git log` still shows which commits the runtime made.
- **Assumption**: the spec author is the author of the last commit that changed `spec.md` on main.

### G2

- **Decision** (Q1): the runtime's conductor is the headless runner the kit doesn't have yet (kit ROADMAP §12 M2). It picks specs that are ready for autopilot and starts the run.
- **Decision** (Q2): one `claude -p "/jsdd:auto <ID>"` per run, with the outcome checked on disk afterwards. This keeps the kit's run guardrails: run marker, wall-time budget, protected-files hook, run report, branch and PR step.
- **Consequence**: FR-FLOW-01 becomes "takes the claimed spec through `/jsdd:auto` via one `claude -p` session", and FR-FLOW-02 becomes "after the run, the conductor checks its outcome on disk". P2 still holds: the conductor chooses the spec and checks the result; the kit runs the flow.

### G3

- **Decision** (Q5): `bypassPermissions` (`--permission-mode bypassPermissions`), with Claude Code run as a non-root user in the image. The flag must be passed on the command line; it doesn't take effect from project settings (permission-modes docs).
- **Fact**: the image also needs bash, git, jq, python3 and `gh`. The caller sets `SDD_MODE=autopilot`, `CLAUDE_CODE_OAUTH_TOKEN` and `CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1`. The target repo commits `specs/jsdd.yml` with `modes: [manual, autopilot]` (see Briefing G3).
- **Decision** (Q8): pin the jsdd plugin version and the Claude Code version in the image; upgrade on purpose. Minimums: jsdd ≥ 0.7.7 for autopilot (≥ 0.7.8 if spike 002 picks remote claims); Claude Code ≥ 2.1.302 for the documented `-p` permission behaviour.
- **Decision** (Q6): git identity is the spec author (see G1, Q11).
- **Decision** (Q9): three caps per run: kit `wall_time_hours` (in `specs/jsdd.yml`), `--max-budget-usd`, and `--max-turns`. Values are set with the GCP run shape spike (Cloud Run task timeout, DEC-05).
- **Fact**: `--max-turns` ends the session with `error_max_turns` even while the kit's Stop hook would keep going, so it must be set high enough to act as a backstop, not the normal stop (Researched).
- **Decision** (Q10): the CRM test bed is not jsdd-initialised yet; jsdd init and `specs/jsdd.yml` with `modes: [manual, autopilot]` are done in the Phase 0 "deployed empty job" foundation.

### G4

- **Decision** (Q7): when a run ends neither done nor parked, the conductor still pushes the branch, with no PR (satisfies FR-FLOW-03 in an ephemeral container).
- **Fact**: the outcome is read from the run branch: `status: done`, or `parked: "<gate>: <reason>"`, plus run-report.md's `**Outcome:**` line. The `claude -p --output-format json` result adds `subtype` / `is_error`, `permission_denials` and `total_cost_usd`; exit is non-zero on failure (Briefing G4, Researched).
- **Decision** (agreed in the recommendation, DEC-18): done = `status: done` on the branch; parked = a `parked:` line; anything else (including a non-success JSON subtype or non-zero exit) = failed → push branch, no PR.
- **Fact**: a run hitting `--max-budget-usd` or `--max-turns` returns `error_max_budget_usd` / `error_max_turns`; one hitting the kit's wall-time budget ends parked-like with Outcome "wall-time budget spent" and a draft PR. Under Q7 the first two count as failed: push branch, no PR.

### G5

- **Fact**: `/jsdd:auto` opens one PR from `autopilot/<ID>-<slug>`, a draft PR when parked, and never merges (`merge` gate is `park`), which meets FR-OUT-01/02 and DEC-11.
- **Decision** (Q4, Q7): a later run skips a spec with an existing `autopilot/<ID>-*` branch, so continuing a parked run on its branch stays a human step for v0. A failed run pushes its branch with no PR.
- **Assumption**: a draft PR on park counts as the run's output for FR-OUT (the reviewer sees what waits). Confirm when resolving.

## Recommendation and decisions

<!-- Drafted when every goal question is answered, and agreed with the user. -->

| Decision | Choice | Alternatives considered | Why |
| --- | --- | --- | --- |
| Who runs autopilot headless (DEC-13) | The runtime's conductor picks ready specs and starts `/jsdd:auto` | Ship headless `jsdd auto` in the kit first | Kit ROADMAP M2 runner isn't built; a thin wrapper can move into the kit later |
| Call shape (DEC-13) | One `claude -p "/jsdd:auto <ID>"` per run, outcome checked on disk afterwards | Separate plan / implement / verify calls | Only one session keeps the run marker, wall-time budget, protected-files hook, run report and PR step |
| Ready signal (DEC-14) | `draft` spec on main with no clarification markers; merging the spec is the approval | `status: approved`; a new kit flag | `/jsdd:auto` preflight already checks exactly this; WIP drafts stay on feature branches |
| Don't pick a spec twice (DEC-15) | Skip any spec with a remote `autopilot/<ID>-*` branch (interim) | Kit claim held until merge; commit state to main | Park and done state live only on the run branch; spike 002 decides the long-term mechanism |
| Permission mode (DEC-16) | `--permission-mode bypassPermissions`, Claude Code as a non-root user | `auto` + `--permission-prompts none`; `dontAsk` + allowlist | Ephemeral single-repo container; any prompt stalls the run |
| Git identity (DEC-17) | Author = spec author, committer = bot identity | Bot only; spec author for both | Approval line credits the person; `git log` still shows runtime commits |
| Reading the outcome (DEC-18, ND-02) | Disk on the run branch is the truth (`status: done` / `parked:` / run report `Outcome`); JSON result for errors and cost; anything else = failed, push branch with no PR | Exit code only | Matches ND-02's leaning; an unpushed branch dies with the container (FR-FLOW-03) |
| Versions (DEC-19) | Pin jsdd (≥ 0.7.7; ≥ 0.7.8 for remote claims) and Claude Code (≥ 2.1.302) in the image | Latest of both; pin CLI only | A silent change could flip a gate or turn off the hooks |
| Run caps (DEC-20) | `wall_time_hours` + `--max-budget-usd` + `--max-turns` (high backstop); values set in the GCP run shape spike | Fewer caps | Cost goal (DEC-05); a low turn cap would cut runs the Stop hook keeps going |
| Test bed setup | jsdd init + `specs/jsdd.yml` (`modes: [manual, autopilot]`) in the Phase 0 "deployed empty job" item | — | Without them hooks are no-ops and the mode silently falls back to manual |

## Deliverables

- [x] Every goal question answered, and the recommendation agreed with the user
- [x] BACKLOG.md items settled by this spike updated

## Follow-ups

<!-- New specs, BACKLOG items, experiments, or open questions this spike created. -->

Agreed follow-ups, and where each went (agreed with the user at verify):

- Reword FR-FLOW-01 to "takes the claimed spec through `/jsdd:auto` in one `claude -p` session" and FR-FLOW-02 to "after the run, the conductor checks its outcome on disk" (DEC-13). → PLAN Phase 1 "Drive plan → implement → verify".
- Add "has no remote `autopilot/<ID>-*` branch" to FR-PICK-01 (DEC-15), until spike 002 settles claim lifetime. → PLAN Phase 1 "Pick and claim one draft spec".
- Phase 0 "deployed empty job": jsdd init the CRM test bed and commit `specs/jsdd.yml` with `modes: [manual, autopilot]`. → already in PLAN Phase 0 "Deployed empty job".
- Run the headless smoke test below during the foundations work. → BACKLOG spike "Headless jsdd run".
- Confirm the assumption that a draft PR on park counts as the run's output for FR-OUT. → PLAN Phase 1 "Push a branch and open a pull request".
- Set cap values (DEC-20) in the GCP run shape spike. → BACKLOG spike "GCP run shape".
- Confirm the assumption that the spec author is the author of the last commit that changed `spec.md` on main (DEC-17). → PLAN Phase 1 "Push a branch and open a pull request".

Things to try (from the researcher; run before or during the interview):

- **Headless smoke run:** `SDD_MODE=autopilot claude -p "/jsdd:auto <ID>" --output-format json` with the chosen permission mode, as a non-root user in a throwaway container, fresh clone of a jsdd-initialised toy repo with a one-task spec, `CLAUDE_CODE_OAUTH_TOKEN` and `CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1`. Checks: plugin loads (`system/init.plugins`), `CLAUDE_CODE_SESSION_ID` set in Bash, Stop hook blocks and continues under `-p`, PR or draft PR comes out (~half a day).
- **Park on purpose:** give the spec a `check: manual:` AC; confirm draft PR, `parked:` only on the branch, JSON `subtype` and exit code (~1 h).
- **Second-run collision:** run the job twice against main while the first PR is open; see what the second run picks and which branch it makes (~1 h).
- **Protected-files hook under `-p`:** have the run try to edit `specs/constitution.md`; confirm the hook blocks it (~15 min).


## Changelog

- 2026-11-09 Created.
- 2026-11-09 Prepared: briefing and questions from spike-researcher; status in-progress.
- 2026-11-09 Resolved: recommendation agreed; DEC-13 to DEC-20 written to docs/decisions.md.
- 2026-11-09 Verified and closed: follow-ups placed in PLAN.md and BACKLOG.md; status done.
