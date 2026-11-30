# Work selection and claiming (FR-PICK)

> How this area of the product works now. `docs/requirements.md` lists its rows in one line each; this document holds the detail. `/jsdd:verify` keeps it current: when a spec or baseline closes, its Capability changes are merged here. Edit it only through a spec.

## FR-PICK-01 · A run takes the first spec the kit's autopilot queue lists (`jsdd auto queue`, through `jsdd auto run`), in the kit's order, and adds no readiness, dependency, or filtering rules of its own (DEC-14, DEC-26).

Last changed: 010 (2026-11-11)

- When the clone is ready, the entrypoint shall start the kit's headless runner once, under the kit's cloud profile, in autopilot mode with no human prompts, with no spec ID, and with the configured model, budget cap, turn cap, and an unattended permission mode (DEC-13, DEC-20, DEC-27, DEC-33).
- The runtime shall not choose, filter, order, or claim specs, and shall not read the kit's queue; which spec runs and its claim come only from the kit inside the run (DEC-14, DEC-23, DEC-26).

**Proven by:** 010 AC-1, by `tests/test_entrypoint.py` (`test_runner_gets_the_configured_flags`, `test_runner_is_called_with_no_spec_id`, `test_runner_runs_under_the_cloud_profile`, `test_entrypoint_makes_no_queue_or_claim_calls`); AC-7, the real run sdd-run-mlnkh that took spec 002 to JoDi-27/sample-crm#9.

## FR-PICK-02 · The spec a run works is claimed by the kit's skills inside the run, with remote claims recorded in git, and its run branch keeps later runs off it until a human merges or deletes it (DEC-15, DEC-21, DEC-23).

Last changed: 010 (2026-11-11)

- The runtime shall not choose, filter, order, or claim specs, and shall not read the kit's queue; which spec runs and its claim come only from the kit inside the run (DEC-14, DEC-23, DEC-26).

**Proven by:** 010 AC-1, by `tests/test_entrypoint.py::test_entrypoint_makes_no_queue_or_claim_calls`.

## History

| Date | Spec | Row | Change |
| --- | --- | --- | --- |
| 2026-11-11 | 010 | FR-PICK-01 | adds |
| 2026-11-11 | 010 | FR-PICK-02 | adds |
