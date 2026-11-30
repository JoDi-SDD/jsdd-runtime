# 013 · Verify report: Runtime configuration file

**Round:** 3 · **Date:** 2026-11-27 · **Git range:** origin/main..bca2b2f
**Outcome:** converged
**Decision:** none needed
**Planned as:** (rounds 1 and 2: A1 and A2 in plan.md)

## Acceptance criteria

| AC | Result | Evidence | Gap |
| --- | --- | --- | --- |
| AC-1 | pass | `pytest tests/test_config.py -k no_deployment_values` passes; T12 removed the last `terraform -chdir=infra` mention | |
| AC-2 | pass | `pytest tests/test_config.py tests/test_free_spec.py tests/test_receiver.py`: 204 passed, also with `SDD_CONFIG=tests/fixtures/other-runtime.yaml` | |
| AC-3 | pass | `test_check_scripts_tf_missing_key_exits_78` covers every `tf.sh` key and each script's own keys, asserting no tool ran (round 1 G2 closed) | |
| AC-4 | pass | T13 (live): `scripts/tf.sh plan -detailed-exitcode` exit 0, "No changes" | |
| AC-5 | pass | T13 (live): `check-job.sh` and `check-receiver.sh` pass in full, schedule step included | |
| AC-6 | pass | template tests; `scripts/check-config-docs.sh`: ok | |
| AC-7 | pass | secret-shape test; T13 live `check-infra-secrets.sh`: no credential-shaped value | |
| AC-8 | pass | `jsdd suite 013`: 292 passed at 4848b3f (image tests included) | |
| AC-9 | pass | round 1 full other-config run (259 passed); A1 changed no image test; 204 config/receiver/free-spec tests pass on the other config | |
| AC-10 | pass | `test_setup_scripts_use_the_config[spend-cap.sh]` (USD 25), `test_tf_passes_every_setting`, `test_check_scripts_tf_budget_compares_with_the_config` (rejects another amount and another currency); T13 live budget EUR 20, spend cap 18 EUR | |

## Requirements

| R | Verdict | Where | Gap |
| --- | --- | --- | --- |
| R1 | delivered | `config/runtime.yaml`, `scripts/lib/config.sh` | |
| R2 | delivered | `scripts/lib/config.sh` (`CFG_TF_KEYS`), `scripts/tf.sh`, `infra/variables.tf` | |
| R3 | delivered | `check-job.sh`, `check-receiver.sh`, `check-budget.sh`, `check-infra-secrets.sh` check every key before their first call | |
| R4 | delivered | `infra/job.tf`, `infra/receiver.tf`, `scripts/free-spec.sh`, `scripts/github-webhook.sh`, `scripts/check-pr-output.sh` (optional author, as R4 now says) | |
| R5 | delivered | `config/runtime.example.yaml`, README "Configure a runtime" | |
| R6 | delivered | no secret keys or shapes | |
| R7 | delivered | `image/entrypoint.sh` | |
| R8 | delivered | T13: full plan exits 0 | |
| R9 | delivered | `infra/budget.tf`, `scripts/spend-cap.sh`, `scripts/check-budget.sh` | |

## Unrequested behavior

- The 6-hour sweep (DEC-47) brought in by T10: recorded as the A1/G1 (T10) Deviation, not a gap.

## Plan drift

None unrecorded. Round 2's G1 (DEC-24), G2 (the receiver's docstring) and G3 (R4's wording) are closed by A2 (T14, T15, and the spec change); `jsdd suite 013`: 292 passed at bca2b2f.

## Proposed actions

None.

## History

| Round | Date | Outcome | Decision |
| --- | --- | --- | --- |
| 1 | 2026-11-27 | gaps found | approved (JoDi27, 2026-11-27); planned as A1 |
| 2 | 2026-11-27 | gaps found | approved (JoDi27, 2026-11-27); planned as A2 |
| 3 | 2026-11-27 | converged | none needed |
