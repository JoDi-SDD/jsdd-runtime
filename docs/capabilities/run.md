# Triggering and run lifecycle (FR-RUN)

> How this area of the product works now. `docs/requirements.md` lists its rows in one line each; this document holds the detail. `/jsdd:verify` keeps it current: when a spec or baseline closes, its Capability changes are merged here. Edit it only through a spec.

## FR-RUN-01 · A push to the configured branch starts a run within a minute, through a GitHub webhook (DEC-03).

Last changed: 012 (2026-11-11)

- When a push delivery with a valid signature for the configured branch reaches the receiver, the receiver shall start a run unless one is going, so that a run starts within a minute of the push.
- When a delivery with a valid signature is not a push to the configured branch (a push to another branch or a tag, a branch deletion, or any other event, including GitHub's ping), the receiver shall start no execution and shall reply with success (DEC-03).
- When the receiver is idle and scaled to zero, a valid push delivery shall get its reply within 5 seconds, well under GitHub's 10-second limit.
- For each call to the webhook path, the receiver shall write one line to Cloud Logging saying whether it started an execution (with its name), skipped (with the going execution's name), ignored the delivery (with its event and ref), rejected the call, or failed to reach the job (with the error, starting nothing). Caller-supplied header values on that line are cut to 100 characters.

**Proven by:** 012 AC-2, by `tests/test_webhook.py -k route`; AC-3, by `scripts/check-webhook.sh started` (run created 5 s after a push to sample-crm main, delivery HTTP 200); AC-7, by `scripts/check-webhook.sh cold other|main` (2.38 s, 2.25 s, 3.90 s); `test_long_headers_are_clipped`.

## FR-RUN-01b · A scheduled sweep also starts a run every 6 hours, so specs are picked up when a webhook was missed or a run was busy.

Last changed: DEC-47 (2026-11-13; was every hour, from 009)

- The schedule shall call the receiver once every 6 hours (00, 06, 12, 18 UTC), with a Google-signed token from the sweep's service account, and shall no longer start the job directly. The receiver starts the job unless a run is going (FR-RUN-05).

**Proven by:** 009 AC-5: `scripts/check-receiver.sh` (now checks `0 */6 * * *` since DEC-47; POST to the receiver's `/sweep`, OIDC from `sdd-scheduler`), and the 13:00 and 14:00 UTC sweeps on 2026-11-11 that reached the receiver and started sdd-run-psjsd and sdd-run-tjls6. 008 AC-8 proved the hourly schedule before the receiver existed.

## FR-RUN-02 · A run clones the configured repository and branch into a fresh workspace.

Last changed: 006 (2026-11-10)

- When the container starts, the entrypoint shall clone the configured repository and branch into a fresh workspace, with the bot git identity.

**Proven by:** AC-7, by `.venv/bin/pytest tests/test_entrypoint.py -k clone` (`test_clone_is_the_branch_head_with_bot_identity`, `test_clone_takes_the_configured_branch_not_the_default`, `test_clone_of_a_missing_branch_fails_before_the_runner`). AC-12, a manual real run against sample-crm (PR JoDi-27/sample-crm#8).

## FR-RUN-03 · A run that finds nothing to build exits within a minute without changing the repository.

Last changed: 008 (2026-11-11)

- When the runner exits 0, 3, or 4, the entrypoint shall exit 0; when it exits with any other code, the entrypoint shall exit with that code unchanged (DEC-28).
- When the kit's queue has nothing to build, a run shall end as a successful execution within 60 seconds of starting, without changing the repository.

**Proven by:** AC-6, by `tests/test_entrypoint.py::test_exit_map`; AC-7, by `scripts/check-empty-run.sh` (47 to 51 s, exit 3 mapped to 0, CRM heads unchanged).

## FR-RUN-04 · A run drives at most one spec.

Last changed: 010 (2026-11-11)

- A run shall start the kit's runner at most once, so it drives at most one spec.

**Proven by:** 010 AC-1, by `tests/test_entrypoint.py::test_entrypoint_makes_no_queue_or_claim_calls` (exactly one `jsdd auto run`, no `--loop`); AC-7, the real run sdd-run-mlnkh (one spec, 002).

## FR-RUN-05 · A run does not start while another run of the same runtime is still going (DEC-10, DEC-22).

Last changed: 012 (2026-11-11)

- When the sweep calls the receiver while an execution of the job is running or pending, the receiver shall start no execution and shall reply with success.
- When the sweep calls the receiver while no execution of the job is running or pending, the receiver shall start exactly one execution of the job.
- When a valid push delivery for the configured branch arrives while an execution of the job is running or pending, the receiver shall start no execution and shall reply with success.
- When two valid push deliveries for the configured branch arrive at the same moment, at most one run that does work shall result.

**Proven by:** 012 AC-2 (`tests/test_webhook.py -k route`, pending and running); AC-4, by `scripts/check-webhook.sh skipped`; AC-8, by `scripts/check-webhook.sh race` (one run started, the other delivery skipped 0.1 s later). 009 AC-1, by `tests/test_receiver.py::test_decision` (none, pending, running, succeeded, failed, cancelled, older running); AC-2, by `scripts/check-sweep.sh started`; AC-3, by `scripts/check-sweep.sh skipped` (a run started by hand is still going, the sweep skips with HTTP 200, no new execution).

## History

| Date | Spec | Row | Change |
| --- | --- | --- | --- |
| 2026-11-10 | 006 | FR-RUN-02 | adds |
| 2026-11-11 | 008 | FR-RUN-01b | adds |
| 2026-11-11 | 008 | FR-RUN-03 | adds |
| 2026-11-11 | 009 | FR-RUN-05 | adds |
| 2026-11-11 | 009 | FR-RUN-01b | modifies |
| 2026-11-11 | 010 | FR-RUN-04 | adds |
| 2026-11-11 | 012 | FR-RUN-01 | adds |
| 2026-11-11 | 012 | FR-RUN-05 | modifies |
