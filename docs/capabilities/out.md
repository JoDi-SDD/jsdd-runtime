# Output (FR-OUT)

> How this area of the product works now. `docs/requirements.md` lists its rows in one line each; this document holds the detail. `/jsdd:verify` keeps it current: when a spec or baseline closes, its Capability changes are merged here. Edit it only through a spec.

## FR-OUT-01 · A run pushes the spec's work to a branch of its own on the remote.

Last changed: 013 (2026-11-27)

- When a run ends, whatever its outcome, the spec's work shall be on a branch of its own on the remote, holding every commit of the run and the kit's recorded result (DEC-18).
- A run's commits shall carry the runtime's configured bot identity (`bot.name`, `bot.email`) as both author and committer, and its pull requests shall be opened as the owner of the run's git token (DEC-17).
- The runtime shall provide and document one command with which a human frees a spec: given the spec's ID, on the configured repository, it lists the spec's run branch and claims on the remote, and only when the human confirms does it delete them, touching nothing else (DEC-24).
- If the spec's run branch has an open pull request when a human frees the spec, then the command shall delete nothing and say that the pull request must be closed first.
- The pull request check shall take only the pull request, its expected outcome, and optionally the author (default: the repository's owner); the repository, the base branch, and the bot come from the configuration.

**Proven by:** 011 AC-1 and AC-2 (`scripts/check-pr-output.sh` on PRs #9 and #10, then with the repository as an argument; now `scripts/check-pr-output.sh <PR> done|parked`); AC-3 and AC-5, `tests/test_entrypoint.py::test_run_leaves_its_branch` (the configured bot as author and committer, all four outcomes); AC-6 and AC-7, `tests/test_free_spec.py` and `scripts/check-out-docs.sh`; 013 AC-2, `tests/test_config.py` (`free-spec.sh` and `check-pr-output.sh` against another config).

## FR-OUT-02 · A run opens a pull request for that branch; a human reviews and merges it.

Last changed: 011 (2026-11-11)

- When a run ends with the spec `done`, a ready pull request for that branch shall be open against the configured branch.
- When a run ends with the spec parked, a draft pull request for that branch shall be open against the configured branch, saying what waits for a person; that branch and draft pull request are the parked run's output.
- When a run fails, its session hits its dollar or turn cap, or it is stopped, no pull request shall be opened for its branch (DEC-18).
- When a run ends because the kit's wall-time budget is spent, a draft pull request for its branch shall be open against the configured branch, as for a park, and the execution shall end as failed (DEC-18, DEC-28).
- A run shall never merge, approve, or close a pull request; a human merges (DEC-06, DEC-11).

**Proven by:** 011 AC-1 (PR JoDi-27/sample-crm#9, ready) and AC-2 (PR #10, draft, from sdd-run-m96kc); AC-3, `test_run_leaves_its_branch[failed-1]` and `test_stop_pushes_the_branch_as_failed`; AC-4, `test_run_leaves_its_branch` (no merge, review, or close calls) and `test_entrypoint_calls_no_gh`; AC-8, `test_run_leaves_its_branch[budget-5]`.

## History

| Date | Spec | Row | Change |
| --- | --- | --- | --- |
| 2026-11-11 | 011 | FR-OUT-01 | adds |
| 2026-11-11 | 011 | FR-OUT-02 | adds |
| 2026-11-27 | 013 | FR-OUT-01 | modifies |
