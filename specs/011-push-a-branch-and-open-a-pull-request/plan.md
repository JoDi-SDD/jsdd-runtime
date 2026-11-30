# 011 · Plan: Push a branch and open a pull request

## Approach

The kit already does most of what FR-OUT asks. The runner pushes the run branch however the session ends. The `/jsdd:auto` session opens a ready pull request when the spec is done and a draft one when it parks. A failed run gets no pull request (DEC-18). So the runtime adds no new run behavior. This spec proves that behavior and fills the two gaps around it:

1. **Prove every outcome.** Locally, under `pytest`, a stub session acts out done, parked, budget spent, and failed. The test checks what lands on the bare remote: the branch, the commits, the result, and the identity. A stub `gh` checks that nothing merges, approves, or closes a pull request. On GCP, a new script, `scripts/check-pr-output.sh`, reads a real pull request: draft or ready, base branch, commit identity, result on the branch, and not merged. It is run on spec 010's PR #9 (done) and on one new real run that the owner sets up to park.
2. **Identity.** The entrypoint already sets `sdd-runtime-bot` as the git user, so the bot is author and committer, and `gh` opens pull requests as the owner of `GH_TOKEN`. That is now DEC-17 (revised by the spec). This spec only removes the stale comment and pins the behavior with tests.
3. **Freeing a spec.** `scripts/free-spec.sh <owner/name> <ID> [--yes]` runs on the human's machine. It lists the spec's run branches and claim refs on the remote and refuses if a run branch has an open pull request. Only with `--yes` does it delete them, in one atomic push. It is documented in the README, and DEC-24 names it.

## Constitution check

| Article | How the plan complies |
| --- | --- |
| P1 State lives in git | Freeing a spec deletes refs on the remote; nothing is kept elsewhere. The checks read only the remote and GitHub. |
| P2 The kit decides | No run-time code is added: the entrypoint gains no `gh` call, and pull requests stay the kit's. `free-spec.sh` is a human's tool, run outside a run, and it implements DEC-24, which the kit leaves to a human. It deletes claim refs directly, because `jsdd release --force` needs a clone and does not delete run branches. |
| P3 Cheap | One extra real run on GCP that parks early, estimated under $1 (spec 010's full run cost $0.61). No new infrastructure. |
| 1 Happy path first | No automatic release, recovery, or pull request handling. A run branch with an open pull request is refused, not handled. |
| 2 Tests prove ACs | Every AC is a `pytest` test or a script run, except AC-2's real run, which is a manual check by the owner's choice. |
| 3 Small increments | Five tasks, one commit each. |
| 4 Specs are living | DEC-17 was revised with the spec. DEC-24 gets the command's name in T3. |
| 5 Decisions written down | Decisions table below. DEC-17 is already revised. DEC-24 gets the script. The BACKLOG question about the autopilot pull request step is answered. |
| 6 Verify current docs | `gh pr list --head/--state/--json`, `gh api repos/{o}/{r}/pulls/{n}/commits`, `gh pr view --json isDraft,baseRefName,author,state,headRefName`, `git ls-remote`, and `git push --atomic` with `:ref` deletes are checked against current `gh` and git docs in T2 and T4. Only the host's `gh` matters: gh version 2.93.0 (2026-05-27); git as on the host. |

## Design

### What a run leaves, by outcome (kit behavior, jsdd 0.7.11 in the image)

| Outcome | Runner exit | Execution | Branch on the remote | Pull request |
| --- | --- | --- | --- | --- |
| done | 0 | succeeds | `autopilot/<ID>-<slug>`, all commits plus `run-result.json` `done` | ready, against `REPO_BRANCH` (opened by the session) |
| parked | 4 | succeeds | same, `parked`, the spec's `parked:` line | draft, saying what waits (opened by the session) |
| budget (the kit's wall-time budget spent) | 5 | fails | same, `budget` | draft, as for a park (opened by the session; R9) |
| failed: crash, the session's dollar or turn cap, stopped | 1 | fails | same, `failed` | none (DEC-18, R4) |

Source: `/jsdd:auto` step 4 ("Reached when the spec is `done`, parked, or the budget ran out"; `--draft` when not done; "Autopilot never merges") and the runner's `result_write` (outcome from `status: done`, then `parked:`, then the wall-time budget, then whether work was committed). These were read in 0.7.12; T1 confirms them on the image's 0.7.11.

The run's commits use the global git identity that the entrypoint sets (`sdd-runtime-bot`, `sdd-runtime-bot@users.noreply.github.com`). The kit's own `[ID] Run result` commit uses it too. `gh` acts as the owner of `GH_TOKEN` (JoDi-27 for the test bed). Claude Code adds a `Co-Authored-By: Claude …` trailer to the session's commits (seen on PR #9). It is expected and does not break R6, which is about the author and committer fields.

### Entrypoint

The behavior does not change. Replace the comment "per-spec authorship is Phase 1, DEC-17" with "a bot is author and committer (DEC-17)".

### Stub session modes (`tests/stub/claude`)

There are four new modes. Each first commits a file on `autopilot/001-notes`, as `work-sleep` does:

- `work-done`: sets `status: done` in `specs/001-notes/spec.md`, commits it, prints a success result, and exits 0.
- `work-park`: runs `jsdd park 001 task.manual_check "stub: a person checks"` (a gate that parks in autopilot), commits what it wrote, prints a success result, and exits 0.
- `work-budget`: makes the kit's wall-time budget spent. It backdates `since=` in the local run claim `$(git rev-parse --git-common-dir)/sdd-claims/run-001/owner` by five hours, taking the claim with `jsdd run start 001` first if the runner has not, then exits 0. The runner's `result_write` then records `budget`, and the runner exits 5.
- `work-fail`: exits 1.

The runner then records the outcome from disk, commits `run-result.json`, and pushes. The stub `gh` logs every call (spec 010). The stub never opens a pull request, so the local test proves the branch, the outcome, the identity, and that the runner and the entrypoint never merge, approve, or close. The runner's only pull request call is `gh pr list`. Opening and never merging pull requests is the session's job (`/jsdd:auto` step 4: "Autopilot never merges"). It is proven on GCP, by AC-1 and AC-2.

### `scripts/free-spec.sh`

```
scripts/free-spec.sh <owner/name> <ID> [--yes]
```

- The remote is `https://github.com/<owner/name>.git`, or `$FREE_SPEC_REMOTE` (tests point it at a local bare repo). `<ID>` must be three digits.
- The refs it frees, from `git ls-remote`:
  - `refs/heads/autopilot/<ID>-*` and `refs/heads/autonomous/<ID>-*`, the run branches;
  - `refs/sdd-claims/<ID>`, the spec claim;
  - `refs/sdd-claims/<ID>-T*`, the task claims.

  It also matches `refs/sdd-claims/run-<ID>`, only as a defensive match. The kit keeps the run claim in the clone's `.git` (local), so it dies with the container and is never on the remote. The script matches exact names and prefixes with the dash, so `011` never matches `0110`. It never touches any other ref, and in particular not `refs/sdd-claims/id-<ID>`, the ID reservation `jsdd new` makes, which must stay.
- For each run branch, `gh pr list --repo <owner/name> --head <branch> --state open --json number --jq length`. If the count is not zero, the script prints the branch and "close its pull request first", deletes nothing, and exits 1. If `gh` itself fails, the script fails closed the same way, exiting 1. If `git ls-remote` fails (a bad remote, no access), the script exits 1 and deletes nothing.
- It prints the refs it found, one per line. Without `--yes` it says "dry run: nothing deleted" and exits 0. With `--yes` it runs `git push --atomic <remote> :<ref> …`, so either every ref is deleted or none is, then prints "freed <ID>". If nothing is found, it prints so and exits 0.
- It runs on the human's machine: it must work with macOS's bash 3.2, so no `mapfile`, associative arrays, or `${var,,}`.

### `scripts/check-pr-output.sh`

```
scripts/check-pr-output.sh <owner/name> <PR> <done|parked> [<base>] [<author>]
```

The base defaults to `main` (the test bed's `REPO_BRANCH`). The author defaults to the owner part of `<owner/name>`. The script reads `gh pr view --json isDraft,baseRefName,author,state,headRefName,mergedAt` and `gh api repos/<owner/name>/pulls/<PR>/commits`. It fails unless all of these hold:

- the base is `<base>`;
- the pull request is draft exactly when the outcome is `parked`;
- the pull request is open and not merged;
- its author is `<author>`;
- every commit's author and committer name and email are the bot's (`Co-Authored-By` trailers are allowed);
- the pull request has no `APPROVED` review (`gh api …/pulls/<PR>/reviews`);
- `run-result.json` under the spec folder on the head branch, read with `gh api` contents, has a last run whose outcome is the expected one.

The spec folder is the single entry of `specs/` on the head branch (`gh api …/contents/specs?ref=<branch>`) whose name starts with the `<ID>-` from the branch name. The branch's slug and the folder's slug need not match.

### `scripts/check-real-run.sh`

The script takes an optional second argument, the expected outcome (default `done`). For `parked`, it also expects success (DEC-28) and a pull request URL.

## Requirement coverage

| Requirement | Covered by |
| --- | --- |
| R1 | Kit behavior. Local: `test_run_leaves_its_branch` (all three outcomes). Real: `check-pr-output.sh` on #9 and on the parked run. |
| R2 | Kit behavior. `check-pr-output.sh … done` on #9. |
| R3 | Kit behavior. `check-real-run.sh <exec> parked` and `check-pr-output.sh … parked` on the owner's parked run. |
| R4 | Kit behavior. `test_run_leaves_its_branch[failed]` (no `pr create`), and 010's `test_stop_pushes_the_branch_as_failed`. |
| R9 | Kit behavior (`/jsdd:auto` step 4). `test_run_leaves_its_branch[budget]` (outcome `budget`, exit 5, no merge calls). The draft pull request is the same kit step AC-2 proves for a park. |
| R5 | Kit behavior (`/jsdd:auto` step 4: "Autopilot never merges"). Locally, for the runner and the entrypoint only: `test_run_leaves_its_branch` (no `pr merge`, `pr review`, or `pr close` in `gh-calls`) and `test_entrypoint_calls_no_gh`. On real pull requests: the "open, not merged, not approved" checks in `check-pr-output.sh`. |
| R6 | The entrypoint's git config (unchanged). `test_run_leaves_its_branch` checks author and committer. `check-pr-output.sh` checks the commits and the pull request's author. |
| R7 | `scripts/free-spec.sh`, the README section, and DEC-24. |
| R8 | The open pull request check in `free-spec.sh`. |

## Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| 1 | `free-spec.sh` deletes refs on the remote with `git ls-remote` and one `git push --atomic` | `jsdd release --force` from a clone; deleting the refs one by one | Release needs a clone with the kit and frees only claims, not run branches. An atomic push never leaves a branch without its claim, or the reverse. |
| 2 | It runs on the human's machine, not in the image, and is tested on the host with `/bin/bash` | A container command | A human frees a spec from their own clone with their own `gh` login (DEC-24). Testing it with macOS's `/bin/bash` (3.2.57) catches bash 3.2 problems, even when a newer bash is first on `PATH`. |
| 3 | It fails closed when `gh` cannot tell whether a pull request is open | Treat a `gh` failure as "no pull request" | R8 exists so an open review is never lost. Not knowing must not delete. |
| 4 | Local tests act out the outcomes with a stub session; the real pull request paths are proven on GCP | Only real runs; only stubs | The stub covers the branch, the identity, and "never merges" for free on every change. Opening a real draft or ready pull request needs the kit and GitHub (owner's choice). |
| 5 | The pull request's expected author defaults to the repo owner | Read it from `gh api user` | The person who runs the check may not own the job's token. The repo owner is the token owner for the test bed. A fifth argument overrides it. |

DEC-17 was revised by the spec. DEC-24 gets the script's name in T3. No new DEC row.

## Test strategy

| Acceptance criterion | Verified by (unit, integration, e2e, manual) |
| --- | --- |
| AC-1 | `scripts/check-pr-output.sh JoDi-27/sample-crm 9 done` (T4), run while #9 is still open |
| AC-2 | Manual (T5): the owner readies a spec that will park; the deployed job runs it; `scripts/check-real-run.sh <exec> parked` and `scripts/check-pr-output.sh JoDi-27/sample-crm <PR> parked` pass |
| AC-3 | `tests/test_entrypoint.py::test_run_leaves_its_branch[failed]` (T1); 010's `test_stop_pushes_the_branch_as_failed` |
| AC-4 | `test_run_leaves_its_branch[done,parked,budget,failed]` (`gh-calls` has no `pr merge`, `pr review`, or `pr close`) and `test_entrypoint_calls_no_gh` (T1) |
| AC-5 | `test_run_leaves_its_branch` (author and committer on every commit past `main`) (T1); `check-pr-output.sh` on #9 (T4) and on the parked run (T5) |
| AC-6 | `tests/test_free_spec.py` dry run and `--yes` cases (T2); `scripts/check-out-docs.sh` for the README (T3) |
| AC-7 | `tests/test_free_spec.py::test_open_pr_refuses` and `test_gh_failure_refuses` (T2) |
| AC-8 | `tests/test_entrypoint.py::test_run_leaves_its_branch[budget]` (T1) |

## Risks and unknowns

- **The stub and the kit version.** In 0.7.12, `result_write` needs only `status: done`, `parked:`, or a spent wall-time budget, so the stub modes reach every outcome. The image pins 0.7.11, which is not in the local cache: T1 confirms the same on it. If the budget mode cannot backdate the run claim on 0.7.11, T1 records a Deviation, and AC-8 rests on the kit's source.
- **Getting a real run to park.** Autopilot never takes a spec with open questions (the queue skips it), so a spec with an open clarification marker does not work. Instead, use a tiny sample-crm spec whose only acceptance criterion is a person's check. `task.manual_check` parks in autopilot, after plan and implement, so the run does some work first and costs a little more. Confirm that the spec is queued with `jsdd auto queue` or `jsdd auto dry-run` on a clone.
- **PR #9 must stay open until T4's check.** The check cannot tell a human's merge from a run's, because both use the owner's account. Merge #9 only after T4.
- **Pinned versions.** The local stub test pins the kit's jsdd 0.7.11 behavior, as 010's stop test does. Rerun on every jsdd pin bump.

## Deviations

| Deviation | Why |
| --- | --- |
| A1/G2: T5 used sample-crm's existing spec 003 (an automated AC-1 and a manual AC-2), freed with `scripts/free-spec.sh` after closing PR #7, not a new spec whose only AC is a person's check. It parked at `task.manual_check` right after the plan, not after implementation (execution `sdd-run-m96kc`, $0.33). | Spec 003 was written for spike 004's park test and was already in the queue once freed; the plan step parks as soon as an AC cannot be checked by a command. The evidence proves AC-2 all the same; only the plan's prediction of when it parks differed. Owner's choice, verify round 1. |
| A1/G3: T1's first step (confirm 0.7.11 matches 0.7.12) is recorded here: the image's `jsdd` was diffed against 0.7.12, and `result_write` and `run_hours_left` are identical; the `[parked]` and `[budget]` tests pass on the image. | The plan's Risks named the kit version as an unknown; the check was done in T1 but not written down. Owner's choice, verify round 1. |

## Amendments

### A1 · Verify round 1 (2026-11-11)

Source: verify-report.md round 1, approved by JoDi27 (2026-11-11).

| Gap | Action | Became |
| --- | --- | --- |
| G1 | Fill the Evidence table | Done during verify round 1 (verify fills Evidence); nothing to plan |
| G2 | Record a Deviation (option a) | Deviations row A1/G2 |
| G3 | Record a Deviation | Deviations row A1/G3 |
| G4 | Fix the docs: DEC-18's date and its "revised by spec 011" note | T6 |

No new decisions, Constitution articles, or risks: a docs fix and two Deviations.

#### Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| none | T6 is a docs fix to DEC-18; no AC changes. Its check: DEC-18's row ends with the date 2026-11-11 and names spec 011 |
