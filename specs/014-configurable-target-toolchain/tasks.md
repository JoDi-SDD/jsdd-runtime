# 014 · Tasks: Configurable target toolchain

## Tasks

- [x] **T1** Check and read the optional sections in the loader → AC-5
  - files: `scripts/lib/config.sh`, `tests/test_config.py`, `tests/fixtures/other-runtime.yaml`, `tests/fixtures/bare-runtime.yaml`
  - check: `.venv/bin/pytest tests/test_config.py -k "target_loader or template"`
  - Tests first: `cfg_target` with each required key of `toolchain`, `database`, and `probe` removed (exit 78, the key named with its list index, no value printed), several missing at once, an invalid source name, a section with no value, and no section at all. Then `CFG_TARGET_KEYS`, `cfg_toolchain_render`, `cfg_database_json`, `cfg_build_command`, and `cfg_tf_need`.
  - `other-runtime.yaml` gains the three sections with made-up values, and `bare-runtime.yaml` is that file without them (a test keeps them equal otherwise).
  - `test_template_has_the_same_keys` is split here, so the suite stays green: the required keys equal `KEYS` in every file, ignoring the optional sections; the optional settings of a file are within `CFG_TARGET_KEYS`.

- [x] **T2** Put sample-crm's toolchain, database, and build command in the configuration → AC-6, AC-8
  - files: `config/runtime.yaml`, `config/runtime.example.yaml`, `README.md`, `scripts/check-config-docs.sh`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k "template or secret or target_committed or config_docs"`
  - Tests first. `target_committed`: the committed file passes `cfg_target toolchain database probe` and holds Temurin 25, the PostgreSQL 18 sidecar with the three `DB_*` settings, and `./mvnw -B verify`. `template`: the template's commented-out example names every key of `CFG_TARGET_KEYS` and turns none on. `secret`: the only keys named like a secret are `database.password` and those under `database.env`. `config_docs`: `scripts/check-config-docs.sh` passes.
  - The README's key table gets the optional keys, and `check-config-docs.sh` reads them from `CFG_TARGET_KEYS`.

- [x] **T3** Install the toolchain from the configuration when the image is built → AC-1, AC-5
  - files: `image/Dockerfile`, `image/install-toolchain.sh`, `image/toolchain/packages`, `image/toolchain/sources`, `scripts/render-image-context.sh`, `scripts/build-image.sh`, `tests/conftest.py`, `tests/test_image.py`, `tests/test_config.py`, `tests/fixtures/toolchain-runtime.yaml`
  - check: `.venv/bin/pytest tests/test_image.py tests/test_config.py -k "test_image or target_render"`
  - Tests first. `target_render`, with a stub `docker`: `render-image-context.sh` writes the other configuration's packages and sources, and empty files for the bare one; `build-image.sh` hands `docker` the rendered directory, not `image/`; with an incomplete toolchain it exits 78 naming the key before `docker` is called.
  - Image tests, with real Docker: the session image is built from `bare-runtime.yaml` as `sdd-runtime:test` and has no `java`; a second image, `sdd-runtime:test-toolchain`, built from the toolchain fixture, reports Java 25; the DEC-32 tools run in both. Both fixtures set `SDD_CONFIG` themselves; `IMAGE` still overrides the first tag.

- [x] **T4** Build from the rendered context in Cloud Build → AC-5
  - files: `scripts/cloud-build.sh`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k "target_build or setup_scripts"`
  - Tests first, with a stub `gcloud`: `cloud-build.sh` submits the rendered directory, not `image/`; with an incomplete toolchain it exits 78 naming the key before any stub is called; `cloud-build.sh receiver` is unchanged. `run_tool` also copies `image/` into its temporary repository, so the existing `setup_scripts` tests keep passing.

- [x] **T5** Build the job's sidecar and environment from the configuration → AC-2, AC-3, AC-5
  - files: `infra/variables.tf`, `infra/job.tf`, `infra/probes.tf`, `scripts/tf.sh`, `scripts/check-job.sh`, `scripts/check-receiver.sh`, `scripts/check-budget.sh`, `scripts/check-infra-secrets.sh`, `scripts/check-infra-render.sh`, `infra/tests/with_target.tftest.hcl`, `infra/tests/without_target.tftest.hcl`, `tests/test_infra_render.py`, `tests/test_config.py`, `.gitignore`
  - check: `.venv/bin/pytest tests/test_infra_render.py tests/test_config.py -k "render or tf"`
  - Tests first: the two plan-mode tests against a mocked provider (plan, Test strategy AC-2 and AC-3, test ids `with_target` and `no_target`), including a run with a database and no build command; `tf.sh` passes `TF_VAR_database` and `TF_VAR_build_command` in both shapes; `test_tf_target_incomplete…`: `tf.sh` exits 78 before `terraform` on an incomplete `database` or `probe`; `test_check_scripts_tf_missing_key_exits_78` gains one incomplete optional setting per check script.
  - `probes.tf` changes only as far as it must here: its `local.db_*` uses move to `var.database`, and the sidecar probe gets its literal password. The probe itself changes in T6. The four check scripts switch to `cfg_tf_need`. `.gitignore` gets `infra/.terraform-test/`.

- [x] **T6** Turn the mvnw probe into a build probe → AC-4
  - files: `infra/probes.tf`, `infra/variables.tf`, `scripts/run-probes.sh`, `infra/tests/with_target.tftest.hcl`, `infra/tests/without_target.tftest.hcl`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_infra_render.py tests/test_config.py -k "render or probe"`
  - Tests first: probe runs in both test files. With probes on and a command set, one `sdd-probe-build` job with the fixture's `BUILD_COMMAND`, cloning the configured repository and branch; none with no command or with probes off; with a command and no database, the probe has one container; the SIGTERM and sidecar probes are still planned with probes on. `run-probes.sh build` reads the `probe-build-*` lines, and `mvnw` is no longer a probe name.
  - The clone line keeps the form spec 013's `TF_USES` test reads. The `probes` variable's description names the build probe.

- [x] **T7** Compare the deployed job's database with the configuration → AC-6
  - files: `scripts/check-job.sh`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k "check_scripts_tf_job"`
  - Tests first, with canned `gcloud` replies: a job matching the other configuration passes; another sidecar image, another probe port, a missing or extra database setting each fail; with the bare configuration, a one-container job passes and a job with a `db` container fails.

- [x] **T8** [P] Guard against target values written into the image, Terraform, or scripts → AC-1
  - files: `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k "no_target_values"`
  - The scan of plan "Tests": the committed file's package names, source URLs, database name, `env` names, and build command appear in no tracked file of `image/`, `infra/`, or `scripts/`; a planted line proves each pattern.

- [x] **T9** [P] Bring the docs and decisions in step → AC-1, AC-2, AC-3, AC-4
  - files: `README.md`, `CLAUDE.md`, `docs/decisions.md`, `BACKLOG.md`, `scripts/check-config-docs.sh`, `scripts/tf.sh`
  - check: `scripts/check-config-docs.sh`
  - `check-config-docs.sh` first: the README says the three sections are optional, names `run-probes.sh sigterm|sidecar|build`, and no longer says the image carries Java for the CRM test bed; `docs/decisions.md` has DEC-49, and DEC-40 says "one run image per configuration".
  - Then the README (layout, local run with and without a database, the deployed run, the probes, `terraform` for the tests), CLAUDE.md, DEC-40 and DEC-32 revised, the three BACKLOG items, and `tf.sh`'s header comment (the offline init, plan Decisions 13).

- [x] **T10** Add the idle-project check → AC-7
  - files: `scripts/check-no-idle-database.sh`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k "no_idle_database"`
  - Tests first, with canned `gcloud` replies against the other configuration: an idle project passes; a second Cloud Run service fails; a Cloud SQL instance with its API enabled fails; a running execution exits 2 with a message to run it again; a missing `gcp.project` or `gcp.region` exits 78 before any call.

- [x] **T11** Rebuild, deploy, and check the live job → AC-6
  - files: `infra/image.auto.tfvars`
  - check: `scripts/check-job.sh`
  - Acts on live GCP: ask the owner first. In order: `scripts/cloud-build.sh`; `scripts/tf.sh plan -out=tfplan` must change only the run image, and if it shows anything else, stop and fix the Terraform; `scripts/tf.sh apply tfplan`; then the check. The commit is the tag file. Record the plan summary and the check's output in Evidence.

- [x] **T12** Check the idle project → AC-7
  - files: none
  - check: `scripts/check-no-idle-database.sh`
  - Reads live GCP: ask the owner first. If an execution is running, wait for it to end and run the check again. Record the output in Evidence.

### A1 · Follow-up from verify round 1

- [x] **T13** Reject a wrongly shaped list or port in the loader → AC-5 (A1/G1)
  - files: `scripts/lib/config.sh`, `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k target_loader`
  - Tests first: `toolchain.apt_sources` as a map and `toolchain.packages` as a string each exit 78 with `invalid setting: <key>`; a `database.port` of `abc` or `54.3` exits 78 with `invalid setting: database.port`; a port written as `"5432"` passes; no value is printed. A wrongly shaped `packages` prints `invalid` only, not `missing` as well, and an absent `apt_sources` still passes. Then the check in `cfg_target`.

- [x] **T14** Assert that the build probe runs its command → AC-4 (A1/G4)
  - files: `tests/test_config.py`
  - check: `.venv/bin/pytest tests/test_config.py -k probe`
  - `test_probe_build_command_reaches_the_probe_only_through_terraform` also asserts that `build_script` in `infra/probes.tf` runs `bash -c "$${BUILD_COMMAND}"` and records its exit code.
  - Test only, so the check passes before and after. Before committing, change the `bash -c` line in `infra/probes.tf` in the working copy, see the new assertion fail, then restore it.

## Evidence

| Acceptance criterion | Result | Evidence (test, command output, manual check) |
| --- | --- | --- |
| AC-1 | pass | `PLATFORM=linux/arm64 .venv/bin/pytest tests/test_image.py` (2026-11-30): the image built with no toolchain has no `java` and only Debian's and GitHub CLI's apt sources; the image built from `tests/fixtures/toolchain-runtime.yaml` reports Java 25; the DEC-32 tools run in both. Also passed on linux/amd64 in the full suite (`jsdd suite 014`, 377 passed, commit `ff3512d`) |
| AC-2 | pass | `.venv/bin/pytest tests/test_infra_render.py -k with_target`: `terraform test` against a mocked provider, settings from `other-runtime.yaml` through `tf.sh` |
| AC-3 | pass | `.venv/bin/pytest tests/test_infra_render.py -k no_target`, settings from `bare-runtime.yaml` |
| AC-4 | pass | The probe runs of both Terraform test files, and `.venv/bin/pytest tests/test_config.py -k probe`, which since T14 also asserts the probe script runs `bash -c "$${BUILD_COMMAND}"` (seen to fail on a changed line) |
| AC-5 | pass | `.venv/bin/pytest tests/test_config.py -k target`: the loader, `render-image-context.sh`, `build-image.sh`, `cloud-build.sh`, `tf.sh`, and the four check scripts stop with exit 78 naming the key, before any stubbed tool runs. Since T13 a list that is not a list, or a port that is not a whole number, exits 78 with `invalid setting: <key>` |
| AC-6 | pass | Live, 2026-11-30, with the owner's OK. Before the build, `scripts/tf.sh plan` with the old tag: "No changes". `scripts/cloud-build.sh` built `run:7cae0a3be3c1` (90 s, 385 MiB). `scripts/tf.sh plan -out=tfplan`: "0 to add, 1 to change, 0 to destroy", the one change being the `run` container's image `5f343ae60591` → `7cae0a3be3c1`. After the apply, `scripts/check-job.sh`: "job: europe-west1, run:7cae0a3be3c1 2 CPU / 8Gi, 0 retries, 8 h timeout, DEC-41 env, the configured db sidecar with probe: ok" and "terraform plan: no changes". The Cloud Build log of `run:7cae0a3be3c1` shows step 10/11 running `install-toolchain.sh` and installing `temurin-25-jdk` from `packages.adoptium.net` (amd64) |
| AC-7 | pass | Live, 2026-11-30: `scripts/check-no-idle-database.sh`: "executions: none running; Cloud Run services: only sdd-receiver; sqladmin, alloydb, compute: API not enabled; no database exists outside a job execution: ok". Offline, `pytest tests/test_config.py -k no_idle_database` shows the script fails on each thing it looks for |
| AC-8 | pass | `.venv/bin/pytest tests/test_config.py -k "secret or template"` |
