# 013 · Tasks: Runtime configuration file

## Tasks

- [x] **T1** Add the configuration file, its template, and the loader → AC-3, AC-6, AC-7
  - files: `config/runtime.yaml`, `config/runtime.example.yaml`, `scripts/lib/config.sh`, `tests/test_config.py`, `tests/fixtures/other-runtime.yaml`
  - check: `.venv/bin/pytest tests/test_config.py -k "loader or template or secret"`
  - Test first: the loader names every missing or empty key, exits 78, prints no value; it fails clearly with no file, no `yq`, or the wrong `yq`. The two files have the same keys. Neither holds a secret shape.
  - First, install mikefarah `yq` 4.x (`brew install yq`) and record `yq --version` in the commit message (Article 6). Without `yq`, the tests fail with the loader's install message; they don't skip.

- [x] **T2** Take the bot identity from two new run settings → AC-8
  - files: `image/entrypoint.sh`, `tests/conftest.py`, `tests/test_entrypoint.py`
  - check: `.venv/bin/pytest tests/test_entrypoint.py -k "settings or identity"`
  - `SETTINGS` gains `BOT_NAME BOT_EMAIL`. Test values: a test bot and a test model in `conftest.py`. The identity test asserts the configured name and email; the bot assertion near the outcome tests uses the same values.

- [x] **T3** Feed Terraform from the file through `scripts/tf.sh` → AC-2, AC-3
  - files: `scripts/tf.sh`, `infra/variables.tf`, `infra/versions.tf`, `infra/job.tf`, `infra/receiver.tf`, `infra/probes.tf`, `infra/budget.tf`, `tests/stub-cli/`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k tf`
  - Test first with a stub `terraform` and `gcloud`. Against `other-runtime.yaml`, every `TF_VAR_*` holds the other value, `TF_INPUT=0`, and `init` gets `-backend-config=bucket=<other bucket>`. With a key removed, it exits 78 before calling `terraform`.
  - Also the Terraform reference check from the plan's Tests section: the 12 deployment variables have no `default`, and each is used where the design says. `budget_display_name` is an output.

- [x] **T4** Read the file in the setup, build, and deploy scripts → AC-2, AC-3
  - files: `scripts/bootstrap-state.sh`, `scripts/cloud-build.sh`, `scripts/spend-cap.sh`, `scripts/webhook-secret.sh`, `scripts/github-webhook.sh`, `scripts/run-probes.sh`, `scripts/free-spec.sh`, `tests/test_config.py`, `tests/test_free_spec.py`
  - check: `.venv/bin/pytest tests/test_config.py tests/test_free_spec.py -k "setup_scripts or free"`
  - Parametrized over the scripts, with the keys from the plan's Scripts table. Against `other-runtime.yaml` the stub log holds only the other values; with each key removed, the script exits 78 naming it and no stub runs.
  - `free-spec.sh` becomes `<ID> [--yes]`.

- [x] **T5** Read the file in the check scripts that call Terraform → AC-2, AC-3
  - files: `scripts/check-budget.sh`, `scripts/check-job.sh`, `scripts/check-receiver.sh`, `scripts/check-infra-secrets.sh`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k check_scripts_tf`
  - Same test shape as T4. Every direct `terraform` call goes through `scripts/tf.sh`.
  - `check-job.sh` also asserts `BOT_NAME` and `BOT_EMAIL`.
  - `check-receiver.sh` asserts that the receiver's `BRANCH` equals `repo.branch`.
  - `check-budget.sh` finds the budget by the `budget_display_name` output and checks the configured amount and currency.

- [x] **T6** Read the file in the other check scripts → AC-2, AC-3
  - files: `scripts/check-empty-run.sh`, `scripts/check-pr-output.sh`, `scripts/check-real-run.sh`, `scripts/check-reject.sh`, `scripts/check-sweep.sh`, `scripts/check-webhook.sh`, `scripts/check-out-docs.sh`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k check_scripts_other`
  - Same test shape as T4.
  - `check-pr-output.sh` becomes `<PR> <done|parked> [<author>]`.

- [x] **T7** Remove deployment values from the tests and prove the tree is clean → AC-1, AC-9
  - files: `tests/test_receiver.py`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k no_deployment_values`
  - Neutral project and region in the receiver fixtures. Then the scan from the plan's Tests section, with values read from the committed file, including the branch spots.
  - AC-9's evidence is this scan over `tests/` plus the fixture runs of T3 to T6 (plan Test strategy).

- [x] **T8** Document configuring a runtime and record the decisions → AC-6
  - files: `README.md`, `CLAUDE.md`, `docs/decisions.md`, `scripts/check-config-docs.sh`
  - check: `scripts/check-config-docs.sh`
  - README: a "Configure a runtime" section; commands lose `PROJECT=` overrides; the new CLIs of `free-spec.sh` and `check-pr-output.sh`.
  - Decisions: DEC-48 (configuration file, plan decisions 1 to 4, 7 and 8; the deployment values in DEC-05, DEC-20, DEC-33, DEC-35 and DEC-42 now live in the file), DEC-41 revised (nine settings, plan decision 5), DEC-17 revised (configured bot identity).
  - README and CLAUDE.md list `yq` as a requirement.
  - The existing `check-*-docs.sh` scripts still pass.

- [x] **T9** Move the deployed project onto the file → AC-4, AC-5, AC-7
  - files: `infra/image.auto.tfvars` (written by `scripts/cloud-build.sh`)
  - check: manual: with the owner's OK, on live GCP, in order:
    1. `scripts/tf.sh init -reconfigure` succeeds against the same bucket.
    2. `scripts/tf.sh plan -out=tfplan` shows only the job's `BOT_NAME` and `BOT_EMAIL`; apply that plan.
    3. `scripts/cloud-build.sh` builds the new run image; plan and apply the image tag.
    4. `scripts/tf.sh plan -detailed-exitcode` exits 0.
    5. `scripts/check-job.sh`, `scripts/check-receiver.sh`, `scripts/check-budget.sh`, `scripts/check-infra-secrets.sh` and `scripts/spend-cap.sh --check` pass.
  - Apply before the image build, so the new image never runs without `BOT_*` (plan Risks).
  - checked: Claude, with the owner's OK, 2026-11-27: init -reconfigure ok; targeted plan/apply showed only BOT_NAME/BOT_EMAIL, then image 5f343ae60591, then the budget_display_name output. Job, secrets, IAM, receiver (branch main), budget (EUR 20), state secrets, spend cap (18 EUR, CONFIGURED) all pass. The only remaining plan change is the sweep schedule (live every 6 h from the unmerged gcp-cost-growth work, DEC-47 there), which also fails check-receiver's schedule step and the final no-change plan; AC-4's last step waits for both branches to merge (2026-11-27)

### A1 · Follow-up from verify round 1

- [x] **T10** Bring the 6-hour sweep (DEC-47) from the gcp-cost-growth worktree into this branch → AC-4, AC-5 (A1/G1)
  - files: `infra/job.tf`, `infra/receiver.tf`, `scripts/check-empty-run.sh`, `scripts/check-receiver.sh`, `scripts/check-sweep.sh`, `scripts/check-webhook.sh`, `README.md`, `CLAUDE.md`, `BACKLOG.md`, `docs/decisions.md`, `docs/intent.md`, `docs/requirements.md`, `docs/capabilities/run.md`
  - check: `.venv/bin/pytest tests/test_config.py -k sweep_schedule`
  - Apply its uncommitted diff with a three-way merge and resolve the conflicts keeping both changes. The schedule is `0 */6 * * *`. Commit it on its own.
  - Conflicts: `infra/job.tf`, `README.md`, `CLAUDE.md`, `docs/decisions.md`, `scripts/check-receiver.sh`. In `check-receiver.sh`, keep 013's `cfg_need` and `scripts/tf.sh` lines; take only the schedule expression and comments.
  - Test first: `test_sweep_schedule_is_every_6_hours` asserts that `infra/job.tf` and `scripts/check-receiver.sh` both carry `0 */6 * * *`. Run `tests/test_receiver.py` and the rest of `tests/test_config.py` as the regression guard.

- [x] **T11** Check every `tf.sh` key up front in the check scripts that call it → AC-3, AC-10 (A1/G2, A1/G4)
  - files: `scripts/lib/config.sh`, `scripts/tf.sh`, `scripts/check-job.sh`, `scripts/check-receiver.sh`, `scripts/check-budget.sh`, `scripts/check-infra-secrets.sh`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k check_scripts_tf_missing`
  - Test first: every `tf.sh` key removed in turn, each of the four scripts exits 78 naming it, and no stub ran (the token check moves after the config check).
  - Also, for AC-10: `test_check_scripts_tf_budget_compares_with_the_config` rejects a budget of another amount, not only another currency.

- [x] **T12** [P] Point the `run-probes.sh` comment at `scripts/tf.sh` (A1/G5)
  - files: `scripts/run-probes.sh`
  - check: `.venv/bin/pytest tests/test_config.py -k no_deployment_values`

- [x] **T13** Prove the deployed project has nothing left to change → AC-4, AC-5, AC-10 (A1/G1)
  - check: manual: with the owner's OK, on live GCP: `scripts/tf.sh plan -detailed-exitcode` exits 0 (apply a saved plan first if anything shows), then `scripts/check-job.sh`, `scripts/check-receiver.sh`, `scripts/check-budget.sh`, `scripts/check-infra-secrets.sh` and `scripts/spend-cap.sh --check` pass in full.
  - checked: Claude, on the owner's go-ahead (run specify, plan and implement), 2026-11-27: scripts/tf.sh plan -detailed-exitcode exit 0 (No changes); check-job.sh, check-receiver.sh (schedule 6-hourly, branch main), check-budget.sh (EUR 20), check-infra-secrets.sh, spend-cap.sh --check (18 EUR, CONFIGURED) all pass in full (2026-11-27)

### A2 · Follow-up from verify round 2

- [x] **T14** Name the new free-spec command in DEC-24 → AC-2 (A2/G1)
  - files: `docs/decisions.md`, `scripts/check-out-docs.sh`
  - check: `scripts/check-out-docs.sh`
  - Test first: `check-out-docs.sh` fails while the DEC-24 row holds `<owner/name>`.

- [x] **T15** [P] Say "every 6 hours" in the receiver's docstring (A2/G2)
  - files: `receiver/app.py`
  - check: `.venv/bin/pytest tests/test_receiver.py -q`

## Evidence

| Acceptance criterion | Result | Evidence (test, command output, manual check) |
| --- | --- | --- |
| AC-1 | pass | `pytest tests/test_config.py -k no_deployment_values`: 2 passed (scan, and every pattern catches a planted value) |
| AC-2 | pass | `pytest tests/test_config.py -k "tf or setup_scripts or check_scripts"`: all passed; 204 config/free-spec/receiver tests pass with `SDD_CONFIG=tests/fixtures/other-runtime.yaml` |
| AC-3 | pass | `pytest tests/test_config.py tests/test_free_spec.py -k "loader or missing"`; `test_check_scripts_tf_missing_key_exits_78` over every `tf.sh` key, no tool run first (A1/T11) |
| AC-4 | pass | T9: targeted plans showed only `BOT_NAME`/`BOT_EMAIL`, the image tag, the output; T13: `scripts/tf.sh plan -detailed-exitcode` exit 0, "No changes" (live, 2026-11-27) |
| AC-5 | pass | T13: `scripts/check-job.sh` and `scripts/check-receiver.sh` pass in full against the committed config (live, 2026-11-27) |
| AC-6 | pass | `pytest tests/test_config.py -k template`; `scripts/check-config-docs.sh`: ok |
| AC-7 | pass | `pytest tests/test_config.py -k secret`; T13 live `scripts/check-infra-secrets.sh`: no credential-shaped value |
| AC-8 | pass | `pytest tests/test_entrypoint.py -k "settings or identity"`: 12 passed; `-k leaves_its_branch`: 4 passed |
| AC-9 | pass | `SDD_CONFIG=tests/fixtures/other-runtime.yaml pytest`: 259 passed (round 1); `jsdd suite 013`: 292 passed at the final commit |
| AC-10 | pass | `pytest tests/test_config.py -k "test_tf_passes_every_setting or tf_variable_has_no_default_and_is_used or spend-cap or check_scripts_tf_budget"`; T13 live `check-budget.sh` (EUR 20) and `spend-cap.sh --check` (18 EUR) |
