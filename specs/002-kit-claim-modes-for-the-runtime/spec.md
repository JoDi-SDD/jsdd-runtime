---
id: 002
title: "Kit claim modes for the runtime"
type: spike
status: done
phase: 0
depends_on: []
refs: ["BACKLOG: Spikes / Kit claim modes for the runtime", "ND-05", "DEC-09", "DEC-10", "P1"]
updated: 2026-11-09
---

# 002 · Kit claim modes for the runtime

<!--
A spike answers questions and settles decisions; it does not ship production code. Run it with /jsdd:spike 002:
the spike-researcher agent prepares a briefing and questions, you answer and add information over as many sessions
as it takes, and everything learned is recorded here. Prototypes are throwaway and live under specs/002-*/prototype/.
Progress counts the checkboxes in Goal questions, Questions for you, and Deliverables.
-->

## Inbox

<!-- Drop notes, links, constraints, or decisions here at any time, in any form. The next /jsdd:spike session moves them into the Log and Findings and clears this section. -->

## Why

<!-- The decision this spike unblocks, and the BACKLOG.md MVP items it settles. -->

The jsdd kit has two claim modes: **local** (the default; claims are `mkdir` locks in `.git/sdd-claims`, shared across worktrees on one machine, never committed) and **remote** (jodi-sdd v0.7.8, `git config jsdd.claims remote`; each claim is a ref under `refs/sdd-claims/` on the remote, taken with a push the remote accepts only once). DEC-09 says the runtime claims specs through the kit's mechanism, and FR-PICK-02 says that claim is recorded in git so later runs do not pick the same spec.

Each run starts from a fresh clone in a throwaway container, so a local claim disappears with the container. This spike checks whether remote claims are the fit, what the runtime and the humans working on the repo must configure, and how claims behave across runs, crashes, and the PR lifecycle. Settles the claim half of **ND-05**.

## Goal questions

<!-- What the spike must answer, from BACKLOG.md. Ticked once Findings answers it completely. -->

- [x] **G1** Which claim mode fits a job-per-run on a fresh clone (DEC-03, P1)? Confirm local claims cannot survive between runs, and that remote claims (refs on the remote, not files in the repo) satisfy P1 "state lives in git" and FR-PICK-02.
- [x] **G2** How long does a claim live? After a run opens its PR, does the spec stay claimed until merge, or does the spec's status and branch keep later runs off it (FR-PICK-01: "specs in draft that no run has claimed")? What happens to a claim when a run dies mid-way (DEC-07, stale claims)?
- [x] **G3** What must be configured, and where: `jsdd.claims remote` in the runtime's clone, the same setting on every human's clone so they see the runtime's claims, and the git token's permission to push and delete `refs/sdd-claims/*` on the test-bed host (GitHub custom refs, rulesets)?
- [x] **G4** How does the conductor find the next unclaimed spec and claim it: `jsdd next`, `jsdd claims`, `jsdd claim <ID>` exit codes and output, and who owns the claim in a headless `claude -p` session (`CLAUDE_CODE_SESSION_ID`)? Does `/jsdd:auto` take and release the claims itself?
- [x] **G5** Given DEC-10 (one run at a time per repository), what do claims protect against in v0 (overlapping scheduler ticks, a human working the same spec), and is that enough reason to depend on remote mode now?

## Briefing

<!-- Prepared by the spike-researcher agent: what the repository and current docs already say, with sources. -->

### G1 · Which claim mode fits

- Fact: local claims are `mkdir` folders in the git common dir (`.git/sdd-claims`), never committed, so they vanish with the container (kit `bin/jsdd` l.17-34, 259-277; README FAQ).
- Fact: remote mode stores each claim as `refs/sdd-claims/<name>` on `origin`, an empty-tree commit whose message holds `owner=`, `user=`, `host=`, `since=`, `at=`, `state=`. Writes are `--force-with-lease` pushes, so the remote picks the winner (`bin/jsdd` l.269-276, 403-458; CHANGELOG 0.7.8).
- Fact: P1 lists claims as "files, branches, or PRs in the repo". Custom refs are none of those; intent principle 1 is looser ("read from and written to the repo").
- Unknown: whether the owner counts `refs/sdd-claims/*` as state in git under P1, or wants P1 amended.

### G2 · Claim lifetime

- Fact: no kit claim lasts the whole flow. `/jsdd:plan` claims the spec and releases it when planned (plan SKILL l.57). `/jsdd:implement` claims one task at a time; `jsdd done` turns it into a `state=done` marker that stays. `/jsdd:verify` claims the spec, then `release` and `claims --prune`. `/jsdd:auto` releases leftovers at the end (auto SKILL step 5).
- Fact: the autopilot run marker `run-<ID>` always lives in the **local** claims folder, even in remote mode (`bin/jsdd` ~l.1478), so other clones never see an active run.
- Fact: `next` and the auto preflight read `status` and `parked` from the checkout. A fresh clone of `main` still sees a spec with an open PR, or a parked one, as `draft` and unparked: those edits live only on `autopilot/<ID>-<slug>`.
- **Gap:** once a run has opened its PR, nothing on `main` and no claim keeps a later run off the spec; `jsdd claim <ID>` succeeds (done markers are ignored, `bin/jsdd` l.542-578).
- Fact: claims never expire; after `SDD_STALE_HOURS` (default 8) they are only labelled stale. Cleared by `release --force` or prune.
- Fact: remote-mode prune reads `origin/main`: drops claims on `done`/`dropped` specs, done markers for tasks ticked there, and `id-*` reservations; keeps every claim on a spec still `draft` on main, including abandoned active ones (`bin/jsdd` l.887-925; scenario 07).

### G3 · Configuration

- Fact: mode = `$SDD_CLAIMS`, else `git config jsdd.claims`, else `local`; remote = `jsdd.claimsRemote` (default `origin`); main = `$SDD_MAIN_BRANCH` (default `main`). Nothing committed sets the claim mode, so each clone opts in separately.
- Fact: humans whose clones stay local neither see the runtime's claims nor publish their own.
- Fact: the kit fetches the refs itself (`fetch --prune +refs/sdd-claims/*:…` plus main) before every write; reads reuse a fetch under 30 s. A fresh clone's first read fetches.
- Fact: `user=` comes from `git config user.name`, `host=` from `hostname -s` (a throwaway container name).
- Fact: kit ROADMAP §9 says GitHub accepts `refs/sdd-claims/*`; other hosts untested.
- Unknown: the CRM token type and scopes, the repo's plan, and rulesets.

### G4 · Finding and claiming

- Fact: `jsdd next` prints text, exit 0, no machine format. It skips parked specs and unmet dependencies, still lists claimed specs (hint "claimed by …"), and lists `in-progress`, `planned`, `approved` and `draft`.
- Fact: `jsdd claim <ID>` exits 0 ("claimed" / "already claimed by you"); exits 1 when another session holds the spec or one of its tasks, or the remote is unreachable.
- Fact: `release <ID> --force` releases another owner's claim, leased on the sha just fetched, so a later run can clear a dead container's claim.
- Fact: the owner is `$CLAUDE_CODE_SESSION_ID`, else `user@host` (`bin/jsdd` l.35). Each `claude -p` session is a different owner; a conductor claiming outside Claude owns it as `root@<container>`, and plan's own `jsdd claim` would then refuse.
- Fact: `/jsdd:auto` takes no claim of its own; sub-skills take and release theirs.

### G5 · What claims protect in v0

- Fact: DEC-10 one run at a time; DEC-07 no recovery; DEC-06 humans write specs and merge.
- Fact: because plan releases its spec claim, an overlapping second run on a fresh `main` can claim and plan the same draft spec after run 1's plan step. Claims only protect phase windows.
- Unknown: whether scheduler ticks can overlap, and whether humans work specs on the CRM repo at the same time.

### Researched

- Kit behaviour above from jodi-sdd v0.7.8 source (`bin/jsdd`, skills, hooks, `tests/scenarios/07-remote-claims.sh`), checked 2026-11-09.
- Git: pushes outside `refs/heads`/`refs/tags` have no type or fast-forward restriction ([git-push](https://manpath.be/f36/1/git-push)).
- GitHub REST "Create a reference" accepts any ref starting with `refs` with at least two slashes, suggesting custom namespaces are allowed ([docs](https://docs.github.com/en/rest/git/refs?apiVersion=2022-11-28)). No official statement found for `git push` to custom refs: test it.
- GitHub rulesets target branches or tags; push rulesets restrict files, sizes, extensions only (an empty-tree claim has no files), Team/Enterprise private repos only ([about rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/about-rulesets)).
- Fine-grained PAT needs Contents read/write to push (community guides, [GitHub blog](https://github.blog/security/application-security/introducing-fine-grained-personal-access-tokens-for-github/)).
- `CLAUDE_CODE_SESSION_ID` reached the Bash tool env around v2.1.132, undocumented in the env-var reference; `--fork-session` reportedly leaks the parent's ID; `claude -p --session-id <uuid>` sets it ([#56879](https://github.com/anthropics/claude-code/issues/56879), [#44607](https://claudeissues.com/issue/44607-no-way-to-access-session-id-from-within-a-running-session)).


## Questions for you

<!-- Prepared by the agent, highest impact first; each says which goal questions it serves, why it matters, the options, and a suggested answer. Ticked when answered or skipped. -->

- [x] **Q1** (G2, G4, G5) **Once a run has opened its PR, what keeps later runs off that spec?** Kit claims are released by the end of the run, and `main` still shows the spec as `draft`, so the next tick picks it again. *Options:* conductor skips specs with a remote `autopilot/<ID>-*` branch or open PR / ask the kit for a whole-spec claim held by `/jsdd:auto` until merge (prune already drops it once `done` on main) / both. *Suggested:* the kit-held claim (DEC-09), with the branch check as tonight's fallback.
- [x] **Q2** (G3, G5) **Does anyone besides the runtime work specs on the CRM test bed?** If not, the only conflict is run vs run, and remote mode matters only if Q1 relies on claims. *Options:* runtime only / you too / others too.
- [x] **Q3** (G5) **What stops a second run starting while one is still going?** Cloud Scheduler starts executions regardless; claims cover only phase windows. *Options:* interval longer than `wall_time_hours` (default 4) / conductor exits if another execution runs / claims are enough. *Suggested:* interval longer than the wall-time budget (no code, DEC-07).
- [x] **Q4** (G1) **Should P1 count `refs/sdd-claims/*` as state in git?** P1 lists only files, branches, PRs; these refs are invisible in the GitHub UI. *Options:* amend P1 / keep P1 and avoid remote claims. *Suggested:* amend P1.
- [x] **Q5** (G4) **Should the conductor take any claim itself, or leave claiming to the skills?** A claim taken outside `claude -p` is owned by `root@<container>`, and plan's `jsdd claim` would then refuse. *Options:* skills only / conductor claims and passes a fixed `--session-id` / kit adds a run-level owner variable (`JSDD_SESSION_ID`, ROADMAP §10). *Suggested:* skills only (P2, no kit change).
- [x] **Q6** (G2) **A run finds a claim left by a dead container: what then?** Claims never expire. *Options:* log and skip, leave it for a human / conductor force-releases claims older than N hours. *Suggested:* leave it for a human (DEC-07).
- [x] **Q7** (G3) **What kind of token is the CRM git token, and does the repo have rulesets or a Team plan?** Decides whether pushes and deletes of `refs/sdd-claims/*` work. *Options:* fine-grained Contents write / classic `repo` / GitHub App token. *Suggested:* fine-grained, Contents read/write, one repo.
- [x] **Q8** (G3) **How do humans' clones get remote mode?** `jsdd.claims` is per-clone `.git/config`. *Options:* each person runs `git config jsdd.claims remote` / ask the kit for a committed setting in `specs/jsdd.yml`. *Suggested:* committed setting; the runtime uses `SDD_CLAIMS=remote` as a job env var.
- [x] **Q9** (G2) **Is re-running a spec after its PR was closed unmerged in scope for v0?** Old `state=done` task markers stay, so a new run would treat those tasks as finished. *Options:* out of scope / a human `release --force`s each task first. *Suggested:* out of scope (DEC-07).
- [x] **Q10** (G2, G3) **In remote mode, a closed-PR run leaves its `state=done` task refs (`refs/sdd-claims/<ID>-T*`) on the remote, so deleting the branch (Q9) isn't enough to free the spec.** Prune keeps those refs while the spec is still `draft` on main (`bin/jsdd` prune_claims, others_tasks), and a re-run would treat those tasks as done. *Options:* the human also runs `jsdd release <ID> T<n> --force` for each task (documented runbook step) / the human deletes `refs/sdd-claims/<ID>-*` with one `git push origin --delete` / ask the kit for `jsdd release <ID> --all --force`. *Suggested:* a documented one-liner deleting `refs/sdd-claims/<ID>-*`, plus a kit follow-up for `--all`.


## Log

<!-- Append-only, oldest first: "- YYYY-MM-DD · <source> · <what was answered, added, or found>". -->

- 2026-11-09 · research · Prepared by spike-researcher from jodi-sdd v0.7.8 source and current docs; briefing and questions written.
- 2026-11-09 · research · Context from spike 001 (done): DEC-13 one `/jsdd:auto` session per run, so the sub-skills' claims share one owner; DEC-15 (interim) the conductor skips specs with a remote `autopilot/<ID>-*` branch; DEC-18 a failed run still pushes its branch.
- 2026-11-09 · answer to Q1 · The branch check is enough long-term: the run branch `autopilot/<ID>-*` is the marker that keeps later runs off a spec; merging or deleting it frees the spec. No kit change.
- 2026-11-09 · answer to Q2 · Runtime only: nobody else works specs on the CRM test bed (the user writes and merges specs).
- 2026-11-09 · answer to Q3 · Schedule interval longer than `wall_time_hours`, so runs never overlap. No code (DEC-07).
- 2026-11-09 · answer to Q6 · A claim left by a dead container: log it, skip the spec, leave it to a human. No recovery in v0.
- 2026-11-09 · answer to G1 (mode) · Remote claims now: the job sets `SDD_CLAIMS=remote`, ready for parallel runs later, rather than staying on local mode with the branch as the only record.
- 2026-11-09 · answer to Q5 · Skills only: the conductor takes no kit claim; it filters ready specs (DEC-14, DEC-15) and starts `/jsdd:auto`.
- 2026-11-09 · answer to Q9 · A human deletes the `autopilot/<ID>-*` branch of a closed-unmerged PR to make the spec buildable again.
- 2026-11-09 · research · Checked kit `bin/jsdd` prune_claims and others_tasks: in remote mode a closed-PR run's `state=done` task refs stay on the remote while the spec is `draft` on main, so deleting the branch alone doesn't free the spec. Added Q10.
- 2026-11-09 · answer to Q4 · Amend P1 to count refs on the remote (kit claims) as state in git.
- 2026-11-09 · answer to Q7 · The CRM git token is a fine-grained PAT.
- 2026-11-09 · answer to Q10 · Document a one-liner that deletes `refs/sdd-claims/<ID>-*` on the remote, and ask the kit for `jsdd release <ID> --all --force`. → BACKLOG "Next": Kit requests (jodi-sdd).
- 2026-11-09 · answer to Q8 · Ask the kit for a committed `claims: remote` setting in `specs/jsdd.yml`; until then, `git config jsdd.claims remote` once per clone.
- 2026-11-09 · user · Agreed the recommendation: DEC-21 to DEC-25, DEC-15 made permanent, P1 amended.


## Findings

<!-- Per goal question. Label each point as a decision (by the user), a fact (with source), or an assumption (to confirm). -->

### G1

- **Decision** (G1 mode): remote claims now. The job sets `SDD_CLAIMS=remote` (env var, no clone config needed), so the runtime is ready for parallel runs and other clones later.
- **Fact**: local claims are folders in `.git/sdd-claims` and die with the container (Briefing G1).
- **Fact**: remote claims are refs `refs/sdd-claims/*`, not files, branches or PRs; P1 as written doesn't list them.
- **Decision** (Q4): amend P1 to count refs on the remote (kit claims) as state in git, with an amendments row. A fresh clone recovers them through the kit's own fetch.

### G2

- **Decision** (Q1): the run branch `autopilot/<ID>-*` on the remote is what keeps later runs off a spec, from the first push until a human merges or deletes it. This makes DEC-15 permanent rather than interim.
- **Fact**: kit claims last only for a phase (plan, one task, verify) and are released by the end of the run (Briefing G2).
- **Decision** (Q6): a claim left by a dead container is logged and the spec skipped; a human clears it. No force-release in v0.
- **Fact**: in remote mode a dead container's claims stay on the remote until a human runs `jsdd release <ID> [Tn] --force` (Q6 applies).
- **Decision** (Q9): a human deletes the `autopilot/<ID>-*` branch of a closed-unmerged PR to free the spec.
- **Fact**: in remote mode that run's `state=done` task refs also stay (prune keeps them while the spec is `draft` on main), and a re-run would treat those tasks as done (Q10).

### G3

- **Decision** (G1 mode): the job sets `SDD_CLAIMS=remote` as an env var; the remote is `origin` and the main branch `main` (kit defaults), so no clone config is needed in the runtime.
- **Decision** (Q8): ask the kit for a committed `claims: remote` key in `specs/jsdd.yml` so every clone agrees; until then, `git config jsdd.claims remote` once per human clone.
- **Decision** (Q7): the CRM token is a fine-grained PAT. It needs Contents read/write (push and delete branches and `refs/sdd-claims/*`) and Pull requests write (`gh pr create`).
- **Assumption**: GitHub accepts `git push` and delete of `refs/sdd-claims/*` with that token (REST docs allow custom refs; no official statement for push; kit ROADMAP §9 says GitHub accepts them). Confirmed by the probe push in Follow-ups.
- **Decision** (Q10): to free a spec after a closed-unmerged PR, a human deletes the branch and the spec's claim refs with one documented command, e.g. `git push origin --delete $(git ls-remote origin 'refs/sdd-claims/<ID>*' | cut -f2)`; kit follow-up for `jsdd release <ID> --all --force`.

### G4

- **Decision** (Q5): the conductor takes no kit claim. It filters ready specs (`draft` on main, no markers, no `autopilot/<ID>-*` branch) and starts one `/jsdd:auto` session; plan, implement and verify inside it take and release their own claims under one owner (`CLAUDE_CODE_SESSION_ID`).
- **Fact**: `jsdd next` has no machine format and lists claimed specs too, so the conductor does its own filtering rather than parsing `next` (Briefing G4).
- **Assumption**: a remote claim held by another session on a ready spec (Q6: a dead container) makes `/jsdd:auto`'s plan step fail its `jsdd claim`; the conductor should check `jsdd claims` first and skip such specs.

### G5

- **Decision** (Q2): only the runtime works specs on the CRM test bed; the user writes and merges them.
- **Decision** (Q3): the schedule interval is longer than `wall_time_hours`, so two runs never overlap (DEC-10 holds without code).
- **Fact** (from Q1-Q3): with one run at a time, no humans building, and the branch check (Q1), claims protect nothing across runs in v0. Within a run, the kit's claims still coordinate the sub-skills of the one `/jsdd:auto` session. The user chose remote claims anyway (DEC-21), so the runtime is ready for parallel runs and other clones later.

## Recommendation and decisions

<!-- Drafted when every goal question is answered, and agreed with the user. -->

| Decision | Choice | Alternatives considered | Why |
| --- | --- | --- | --- |
| Claim mode (DEC-21, ND-05) | Remote claims: the job sets `SDD_CLAIMS=remote` (remote `origin`, main `main`) | Local mode, branch as the only record | Ready for parallel runs and other clones later; needs jsdd ≥ 0.7.8 (DEC-19) |
| What keeps later runs off a spec (DEC-15, now permanent) | The remote `autopilot/<ID>-*` branch, from first push until a human merges or deletes it | Kit claim held to merge | Kit claims last one phase; the branch already exists, needs no kit change, and is git state under P1 |
| Overlapping runs (DEC-22) | Schedule interval longer than `wall_time_hours` | Conductor check; claims alone | DEC-10 holds with no code (DEC-07) |
| Who claims (DEC-23) | Only the skills inside `/jsdd:auto`; the conductor filters ready specs (draft on main, no markers, no run branch, no claim held in `jsdd claims`) | Conductor claims with a fixed `--session-id` | Fits P2; a claim outside the session would block plan's own claim |
| Dead claims and closed PRs (DEC-24) | A human clears them: delete the branch and `refs/sdd-claims/<ID>*` with one documented command | Auto force-release when stale | No recovery in v0 (DEC-07) |
| P1 (constitution amendment) | Count refs on the remote (kit claims) as state in git | Treat claims as transient | A fresh clone recovers them through the kit's own fetch |
| Git token (DEC-25) | Fine-grained PAT on the CRM repo: Contents read/write and Pull requests write | Classic PAT; GitHub App | It's what the token is; scoped to one repo |
| Human clones | `git config jsdd.claims remote` once per clone until the kit has a committed setting | Not needed | Every clone sees the same claims |

## Deliverables

- [x] Every goal question answered, and the recommendation agreed with the user
- [x] BACKLOG.md items settled by this spike updated

## Follow-ups

<!-- New specs, BACKLOG items, experiments, or open questions this spike created. -->

Agreed follow-ups, and where each went (agreed with the user at verify):

- Kit (jodi-sdd): a committed `claims: remote` key in `specs/jsdd.yml`, and `jsdd release <ID> --all --force`.
- Probe push: confirm GitHub accepts push and delete of `refs/sdd-claims/*` with the fine-grained PAT (first item under Things to try). → PLAN Phase 0 "Deployed empty job".
- Conductor filter: skip specs with a claim held by another session (`jsdd claims`), and reword FR-PICK-02 to "claims through the kit's skills inside the run; the run branch keeps later runs off it". → PLAN Phase 1 "Pick and claim one draft spec".
- Runbook: how a human frees a spec after a closed-unmerged PR (delete the branch and `refs/sdd-claims/<ID>*`). → PLAN Phase 1 "Push a branch and open a pull request".

Things to try (from the researcher; run before or during the interview):

- Push the claim shape to the CRM repo with the runtime token: empty-tree commit to `refs/sdd-claims/probe`, a second leased push that should be refused, then a delete. Settles Q7 and GitHub acceptance (~10 min).
- Two fresh clones made the way the runtime will clone (incl. `--depth 1` / `--single-branch`), `SDD_CLAIMS=remote`: claim in A, refused in B, `release --force` from B (~20 min).
- `claude -p` with a Bash step `env | grep CLAUDE_CODE_SESSION_ID`, with and without `--session-id`, on the image's Claude Code version (~10 min).
- Reproduce the G2 gap: `/jsdd:plan` a draft in clone A and push its branch; in fresh clone B run `jsdd next` and `jsdd claim <ID>`. Expected: draft, unclaimed, claimable (~30 min).


## Changelog

- 2026-11-09 Created.
- 2026-11-09 Prepared: briefing and questions from spike-researcher; status in-progress.
- 2026-11-09 Resolved: recommendation agreed; DEC-21 to DEC-25 written, DEC-15 updated, P1 amended.
- 2026-11-09 Verified and closed: follow-ups placed in PLAN.md and BACKLOG.md; status done.
