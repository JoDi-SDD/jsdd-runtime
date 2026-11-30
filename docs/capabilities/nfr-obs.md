# Observability (NFR-OBS)

> How this area of the product works now. `docs/requirements.md` lists its rows in one line each; this document holds the detail. `/jsdd:verify` keeps it current: when a spec or baseline closes, its Capability changes are merged here. Edit it only through a spec.

## NFR-OBS-01 · Each run's entrypoint and runner output, the `claude -p` session stream, the kit's event log, and the remote claims after the run are kept in Cloud Logging, with secret values masked (DEC-29, DEC-34).

Last changed: 010 (2026-11-11)

- When the runner exits, whatever its exit code, the entrypoint shall print to the run's output, in this order and each under a line that names it (`==== sdd-runtime: <name> ====`): the runner's result document (one line of JSON), the Claude session stream, the kit's event log, and the remote claims (DEC-29, DEC-34).
- If one of these items is missing or cannot be read, then the entrypoint shall print a line saying which one, go on with the rest, and keep the run's exit status unchanged.
- The entrypoint shall replace the values of the Claude token and the git token with a placeholder in everything it prints.
- Cloud Logging stores the lines that are valid JSON (the runner result, stream and event lines) as `jsonPayload` and the rest as `textPayload`.

**Proven by:** 010 AC-3, by `tests/test_entrypoint.py::test_sections_printed_in_order`; AC-4, by `test_missing_session_stream_on_nothing_to_do` and `test_missing_items_are_named`; AC-5, by `test_tokens_are_masked_in_every_section`; on GCP, `scripts/check-empty-run.sh` and `scripts/check-real-run.sh sdd-run-mlnkh`.

## History

| Date | Spec | Row | Change |
| --- | --- | --- | --- |
| 2026-11-11 | 010 | NFR-OBS-01 | adds |
