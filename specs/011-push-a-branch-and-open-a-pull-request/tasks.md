# 011 · Tasks: Push a branch and open a pull request

## Tasks

- [x] **T1** Prove what each outcome leaves on the remote, with a stub session → AC-3, AC-4, AC-5, AC-8
  - files: `tests/stub/claude`, `tests/test_entrypoint.py`, `image/entrypoint.sh` (comment only)
  - check: `PLATFORM=linux/arm64 .venv/bin/pytest tests/test_entrypoint.py -k "leaves_its_branch or calls_no_gh"`
  - First, confirm in the image's jsdd 0.7.11 that `result_write` and the run claim work as the plan's Design says for 0.7.12. If they differ, see the plan's Risks.
  - Test first: stub modes `work-done`, `work-park`, `work-budget`, and `work-fail` (plan, Design). `test_run_leaves_its_branch[done|parked|budget|failed]`: `origin.git` has `autopilot/001-notes` with the stub's commit; the last run in its `run-result.json` has the expected outcome; every commit on the branch past `main` has author and committer `sdd-runtime-bot <sdd-runtime-bot@users.noreply.github.com>`; `gh-calls` has no `pr merge`, `pr review`, or `pr close`, and for `failed` no `pr create`; the exit status follows DEC-28 (0, 0, 5, 1).
  - `test_entrypoint_calls_no_gh`: `image/entrypoint.sh`, with comments stripped (whole-line comments and trailing ones), has no `gh` as a whole word (`\bgh\b`), so `GH_TOKEN` does not match. It already passes; it is a regression guard.
  - Then replace the entrypoint's stale DEC-17 comment.

- [x] **T2** `scripts/free-spec.sh`, test first → AC-6, AC-7
  - files: `scripts/free-spec.sh`, `tests/test_free_spec.py`
  - check: `.venv/bin/pytest tests/test_free_spec.py`
  - The tests run on the host, calling the script as `/bin/bash scripts/free-spec.sh` (bash 3.2), not in the image. Fixture: a bare repo with:
    - `main`;
    - `011` refs: `autopilot/011-x`, `autonomous/011-y`, `refs/sdd-claims/011`, `011-T1`, and `run-011` (the defensive match);
    - refs that must survive: `refs/sdd-claims/id-011`, `autopilot/012-z`, `refs/sdd-claims/012`, `run-012`, and `refs/sdd-claims/0110`. A stub `gh` first on `PATH` prints `$STUB_GH_OPEN` (default `0`) for `pr list`, and exits `$STUB_GH_EXIT`. `FREE_SPEC_REMOTE` points at the bare repo.
  - Cases:
    - `test_dry_run_lists_and_keeps`: exactly the five `011` refs are listed, and nothing is deleted.
    - `test_yes_deletes_only_the_spec`: the five refs are gone, and every other ref is unchanged, `id-011` included.
    - `test_open_pr_refuses`: `STUB_GH_OPEN=1`; exits 1, names the branch, and deletes nothing.
    - `test_gh_failure_refuses`: `STUB_GH_EXIT=1`; exits 1 and deletes nothing.
    - `test_nothing_to_free`: ID `013` exits 0.
    - `test_remote_failure_refuses`: `FREE_SPEC_REMOTE` points at a missing path; exits 1 and deletes nothing.
    - `test_bad_id`: `11` exits 2.
  - Check the current `gh pr list` and `git push --atomic` docs (Article 6), and record the local `gh --version` in the plan.

- [x] **T3** Docs: what a run leaves, and how to free a spec → AC-6
  - files: `README.md`, `docs/decisions.md`, `BACKLOG.md`, `scripts/check-out-docs.sh`
  - check: `scripts/check-out-docs.sh`
  - Add a README section, "What a run leaves, and freeing a spec": the plan's outcome table, the bot identity (DEC-17), and `scripts/free-spec.sh` with its dry run, `--yes`, and the open pull request refusal.
  - In DEC-24, name `scripts/free-spec.sh` as the one documented command. Under BACKLOG "Kit autopilot as the runtime's flow", answer "Does autopilot's pull request step satisfy FR-OUT and DEC-11?" with "Yes: spec 011".
  - The script checks that the README names `free-spec.sh`, `--yes`, and the three outcomes, and that DEC-24's row names `free-spec.sh`.

- [x] **T4** `scripts/check-pr-output.sh`, and an expected outcome for `check-real-run.sh` → AC-1, AC-5
  - files: `scripts/check-pr-output.sh`, `scripts/check-real-run.sh`
  - check: `scripts/check-pr-output.sh JoDi-27/sample-crm 9 done`
  - Write both as in the plan's Design. Run the check while #9 is still open. Then confirm the script fails on a wrong expectation: `scripts/check-pr-output.sh JoDi-27/sample-crm 9 parked` must exit 1, because #9 is not a draft. Record both runs in Evidence.
  - checked: on 2026-11-11, `scripts/check-pr-output.sh JoDi-27/sample-crm 9 done` passed (ready, against main, open, no approval, author JoDi-27, 4 commits all by the bot, `specs/002-contact-list-page-offset` outcome `done`); with `parked` it exited 1 (not a draft; outcome done, not parked).

- [x] **T5** A real parked run on GCP → AC-2, AC-5
  - files: none in this repository (the owner prepares a spec on sample-crm)
  - check: manual: the owner has readied a tiny sample-crm spec whose only acceptance criterion is a person's check, so it parks at `task.manual_check`, and confirmed it is queued (`jsdd auto queue`). The deployed job ran it. `scripts/check-real-run.sh <execution> parked` and `scripts/check-pr-output.sh JoDi-27/sample-crm <PR> parked` both pass, and the execution's cost is recorded here.
  - Clear any old run branch and claims for that spec first, with `scripts/free-spec.sh JoDi-27/sample-crm <ID> --yes`. This doubles as a real use of T2.
  - checked: Claude, owner-approved (2026-11-11): closed sample-crm#7, freed 003 with scripts/free-spec.sh --yes (deleted autopilot/003-health-check), fired the sweep; execution sdd-run-m96kc parked spec 003 at task.manual_check (123 s, $0.33, 7 turns, ~0.16 GiB); scripts/check-real-run.sh sdd-run-m96kc parked PASS; scripts/check-pr-output.sh JoDi-27/sample-crm 10 parked PASS (draft PR #10, 2 bot commits) (2026-11-11)

### A1 · Follow-up from verify round 1

- [x] **T6** Date DEC-18's revision by spec 011 → (A1/G4)
  - files: `docs/decisions.md`
  - check: `grep -qE "^[|] DEC-18 [|].*revised by spec 011.*[|] 2026-11-11 [|]$" docs/decisions.md`
  - In DEC-18's row, add "revised by spec 011 (2026-11-11): a spent wall-time budget leaves a draft PR" to the reasoning, and set the date column to 2026-11-11.

## Evidence

| Acceptance criterion | Result | Evidence (test, command output, manual check) |
| --- | --- | --- |
| AC-1 | pass (manual) | 2026-11-11: `scripts/check-pr-output.sh JoDi-27/sample-crm 9 done` PASS: ready, base main, open, no approval, author JoDi-27, 4 commits all author and committer `sdd-runtime-bot`, `specs/002-contact-list-page-offset/run-result.json` last run `done` |
| AC-2 | pass (manual) | Execution `sdd-run-m96kc` (2026-11-11, sweep fired by Claude with the owner's approval after closing sample-crm#7 and freeing 003): succeeded, spec 003 `parked` at `task.manual_check`, exit 4, branch pushed, draft PR JoDi-27/sample-crm#10; 123 s, $0.33, 7 turns, ~0.16 GiB. `scripts/check-real-run.sh sdd-run-m96kc parked` PASS; `scripts/check-pr-output.sh JoDi-27/sample-crm 10 parked` PASS (draft, base main, open, not merged, no approval, 2 bot commits, outcome `parked`) |
| AC-3 | pass | `PLATFORM=linux/arm64 .venv/bin/pytest tests` 2026-11-11: `test_run_leaves_its_branch[failed-1]` (branch with the stub commit pushed, outcome `failed`, no `pr create`, exit 1) and `test_stop_pushes_the_branch_as_failed` passed |
| AC-4 | pass | `test_run_leaves_its_branch[done-0, parked-0, budget-5, failed-1]` (no `pr merge`, `pr review`, `pr close` in `gh-calls`) and `test_entrypoint_calls_no_gh` passed |
| AC-5 | pass | `test_run_leaves_its_branch` (every commit past `main` has author and committer `sdd-runtime-bot <sdd-runtime-bot@users.noreply.github.com>`, all four outcomes); `check-pr-output.sh` on #9 and #10 (commits by the bot, PR author JoDi-27, the git token's owner) |
| AC-6 | pass | `.venv/bin/pytest tests/test_free_spec.py` 10 passed (`test_dry_run_lists_and_keeps`, `test_yes_deletes_only_the_spec` incl. `id-011` kept); `scripts/check-out-docs.sh` PASS. Real use: `scripts/free-spec.sh JoDi-27/sample-crm 003` listed `autopilot/003-health-check`, `--yes` deleted it |
| AC-7 | pass | `test_open_pr_refuses`, `test_gh_failure_refuses`, `test_remote_failure_refuses` passed; real use: refused 003 while sample-crm#7 was open ("close its pull request first; nothing deleted", exit 1) |
| AC-8 | pass | `test_run_leaves_its_branch[budget-5]` (outcome `budget`, exit 5, no merge calls); the draft PR is the kit's `/jsdd:auto` step 4, the same step AC-2 proves for a park |
