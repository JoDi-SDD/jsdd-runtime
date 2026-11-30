# Driving the jsdd flow (FR-FLOW)

> How this area of the product works now. `docs/requirements.md` lists its rows in one line each; this document holds the detail. `/jsdd:verify` keeps it current: when a spec or baseline closes, its Capability changes are merged here. Edit it only through a spec.

## FR-FLOW-01 · A run takes the spec through plan, implement, and verify in one headless `/jsdd:auto` session that the kit's runner (`jsdd auto run`) starts in autopilot mode, with no human prompts (DEC-13, DEC-27).

Last changed: 010 (2026-11-11)

- When the clone is ready, the entrypoint shall start the kit's headless runner once, under the kit's cloud profile, in autopilot mode with no human prompts, with no spec ID, and with the configured model, budget cap, turn cap, and an unattended permission mode (DEC-13, DEC-20, DEC-27, DEC-33).
- A real run on GCP shall take one ready spec of the CRM test bed to a pull request, and its wall time, peak memory, `total_cost_usd`, and `num_turns` shall be recorded; from them, new values for the budget cap, the turn cap, and the job's CPU and memory shall be proposed, and applied only once the owner approves them (DEC-20, DEC-35).

**Proven by:** 010 AC-1 (the flag, profile and no-ID tests in `tests/test_entrypoint.py`); AC-7, `scripts/check-real-run.sh sdd-run-mlnkh` (spec 002 `done`, PR JoDi-27/sample-crm#9, 250 s, ~0.77 GiB, $0.61); AC-8, the owner's retune in DEC-20 and DEC-35, `scripts/check-job.sh`.

## FR-FLOW-02 · After the run, its outcome is read from the runner's exit code and the kit's `run-result.json` on the run branch, never from the model's text (DEC-18).

Last changed: 010 (2026-11-11)

- The run's exit status shall come only from the runner's exit code, mapped as DEC-28 says, never from the session's text.
- When the runner exits, whatever its exit code, the entrypoint shall print to the run's output, in this order and each under a line that names it: the runner's result document, the Claude session stream, the kit's event log, and the remote claims (DEC-29, DEC-34).
- A real run on GCP shall take one ready spec of the CRM test bed to a pull request, with its measurements recorded (see FR-FLOW-01).

**Proven by:** 010 AC-2, by `tests/test_entrypoint.py::test_exit_map` and `test_sections_printed_in_order[1-1]`; AC-3, by `test_sections_printed_in_order`; AC-7, sdd-run-mlnkh's `run-result.json` on the PR branch (`outcome: done`).

## FR-FLOW-03 · When a run fails or parks, the spec and its branch are left on the remote as they are for a human; the runner pushes the branch however the session ended (DEC-18).

Last changed: 010 (2026-11-11)

- When the container receives a stop signal while the runner is going, the entrypoint shall pass the signal to the Claude session only, not to the runner, and wait for the runner to exit, then print the run's logs and exit (DEC-45).
- When a run is stopped this way, the run branch with the work committed so far shall be on the remote with its result recorded as failed, and no pull request, before the container is killed. On GCP this is best effort: a slow push can still be cut off by the kill about 10 s after the signal (DEC-30, DEC-45).

**Proven by:** 010 AC-6, by `tests/test_entrypoint.py::test_stop_pushes_the_branch_as_failed` (`docker stop -t 10`); rerun it on every jsdd pin bump (DEC-45).

## History

| Date | Spec | Row | Change |
| --- | --- | --- | --- |
| 2026-11-11 | 010 | FR-FLOW-01 | adds |
| 2026-11-11 | 010 | FR-FLOW-02 | adds |
| 2026-11-11 | 010 | FR-FLOW-03 | adds |
