# 014 · Plan: Configurable target toolchain

## Approach

`config/runtime.yaml` gains three optional sections: `toolchain` (extra apt packages and the apt sources they come from), `database` (one test database sidecar), and `probe` (the target's build command). A section left out means "none". A section that is present must be complete, or the tool stops with exit 78 and `missing setting: <key>`, the contract spec 013 set (DEC-48).

- **Image.** The Dockerfile loses Temurin. A late layer runs `install-toolchain.sh`, which reads two plain files from the build context, `toolchain/sources` and `toolchain/packages`. Both are committed empty, so a plain build gives an image with no target toolchain. `scripts/build-image.sh` and `scripts/cloud-build.sh` build from a temporary copy of `image/` into which the loader has rendered those two files from the configuration.
- **Job.** `scripts/tf.sh` passes the database to Terraform as one object variable (`null` when not set) and the build command as a string (`""` when not set). `job.tf` builds the sidecar, the run container's `depends_on`, and the extra environment from that variable.
- **Probe.** The mvnw probe becomes `sdd-probe-build`. It exists only with `-var probes=true` and a build command, and gets the command as an environment variable.
- **Proof.** Terraform's own test command renders the plan offline against a mocked Google provider, once for a configuration with every section and once for one with none. Two real image builds prove the image in both shapes.

The committed file gets sample-crm's values, so the first plan after the image is rebuilt changes only the image tag.

## Constitution check

| Article | How the plan complies |
| --- | --- |
| P1 State lives in git | The toolchain and database are settings in a committed file. The sidecar's data lives only inside one execution, as today (DEC-40) |
| P2 The kit decides | No run logic changes. The entrypoint is not touched; the runtime only prepares the environment the kit's run builds in |
| P3 Cheap | No new resource. The sidecar still exists only inside an execution, and with no database configured there is none at all |
| 1 Happy path first | One database sidecar, apt packages only, PostgreSQL's image convention for the sidecar's own settings, a fixed sidecar size. More sidecars and other engines go to BACKLOG |
| 2 Tests prove ACs | AC-1 to AC-5 and AC-8 are `pytest`; AC-6 and AC-7 are live checks run with the owner's OK |
| 3 Small increments | 12 tasks, one commit each |
| 4 Specs are living | R6's example was corrected, and R9 and AC-8 added, while planning (Decisions 12 and 15) |
| 5 Decisions written down | DEC-49 records the three sections, added with this plan. DEC-40 and DEC-32 describe what is deployed, so they are revised in T9, when the code has changed |
| 6 Verify current docs | Terraform 1.17.1 as installed; `terraform test` with `mock_provider` (Terraform 1.7 and later, "Tests" and "Mocks" in the Terraform language docs). Tried on 2026-11-30 against a copy of `infra/` with `hashicorp/google` 8.11.0 (the locked version): `init -backend=false`, then a plan-mode test with a mocked provider passed in seconds, asserting on the job's containers and on a probe job's count. Also tried: an object variable takes `TF_VAR_x=null` and a JSON object from the environment, and rejects an object with a required attribute missing. `yq` (mikefarah) 4.54.3: `-o=json -I=0` prints compact JSON. Docker 29.9.2: BuildKit `COPY --chmod`, already in use |
| Checklist: nothing runs all the time | Unchanged, and now checked by AC-7's script |
| Checklist: the receiver only receives | Not touched |

## Design

### The configuration file

```yaml
# Optional sections (spec 014, DEC-49). Leave one out and the runtime has none of it.
toolchain:                              # what the target's build needs in the run image
  apt_sources:                          # optional: sources beyond Debian's own
    - name: adoptium                    # names the keyring and list files
      gpg_url: https://packages.adoptium.net/artifactory/api/gpg/key/public
      uri: https://packages.adoptium.net/artifactory/deb
      suite: bookworm
      components: main
  packages:
    - temurin-25-jdk
database:                               # one test database, a sidecar of every execution (DEC-40)
  image: postgres:18-alpine
  port: 5432                            # the startup probe's port
  name: samplecrm
  user: samplecrm
  password: samplecrm                   # a throwaway value: the database lives for one execution
  env:                                  # what the run container gets, as written
    DB_URL: jdbc:postgresql://localhost:5432/samplecrm
    DB_USERNAME: samplecrm
    DB_PASSWORD: samplecrm
probe:
  build_command: ./mvnw -B verify       # what scripts/run-probes.sh build runs
```

`config/runtime.example.yaml` shows the three sections commented out, each under a line saying it is optional and what leaving it out means. A copied template therefore starts with none of them (S1). Its header changes from "fill in every key" to "fill in every key that is not commented out".

The 14 settings of spec 013 stay the required ones (`KEYS` in the tests). The optional settings have one list of their own, `CFG_TARGET_KEYS` in the loader, written without list indexes or `env` names: `toolchain.apt_sources[].name`, `toolchain.packages[]`, `database.env`, and so on. The checks below, the template test, and the README check all read that list.

Rules for a present section (R6):

| Section | Required | Optional |
| --- | --- | --- |
| `toolchain` | `packages`, a non-empty list | `apt_sources`; each entry needs `name` (letters, digits, `-`), `gpg_url`, `uri`, `suite`, `components` |
| `database` | `image`, `port`, `name`, `user`, `password` | `env`, a map of names to values |
| `probe` | `build_command` | |

A list entry is named by its index: `missing setting: toolchain.apt_sources[0].gpg_url`. A list written as something else (`apt_sources` as a map, a forgotten dash), or a `port` that is not a whole number, stops the tool with `invalid setting: <key>` (changed in A1). A source name with other characters stops the tool the same way, with `invalid setting: toolchain.apt_sources[0].name`. A section written with no value (`database:` alone) counts as left out. A misspelled section name is not caught: it means none, like any unknown key today (BACKLOG).

The sidecar always gets `name`, `user`, and `password` as `POSTGRES_DB`, `POSTGRES_USER`, and `POSTGRES_PASSWORD`, the convention of the PostgreSQL image and the images built on it. `env` values are literal: the file says `DB_URL` in full, with no templating.

### The loader, `scripts/lib/config.sh`

New functions, bash 3.2 like the rest:

- `CFG_TARGET_KEYS` lists every optional setting, as above.
- `cfg_target <section>...` checks each named section by the rules above. It collects every missing key, prints `missing setting: <key> (<file>)` for each, and exits 78. It prints no value.
- `cfg_toolchain_render <dir>` writes `<dir>/packages` (one package per line) and `<dir>/sources` (one source per line: name, gpg_url, uri, suite, components, separated by tabs). Both are empty when there is no toolchain.
- `cfg_database_json` prints the `database` section as compact JSON, or `null`.
- `cfg_build_command` prints `probe.build_command`, or nothing.
- `cfg_tf_need` does `cfg_need $CFG_TF_KEYS` and `cfg_target database probe`. `tf.sh` and the four check scripts that call it use this one call, so they can't drift (as spec 013 A1-2 did for the keys).

### The image

- **`image/Dockerfile`:** the Adoptium key, source, and `temurin-25-jdk` go. After the plugin seed becomes root-owned, a new layer:

  ```dockerfile
  COPY toolchain/ /tmp/toolchain/
  COPY --chmod=755 install-toolchain.sh /tmp/install-toolchain.sh
  RUN /tmp/install-toolchain.sh /tmp/toolchain && rm -rf /tmp/toolchain /tmp/install-toolchain.sh
  ```

  It comes after Claude Code and the plugin, so a toolchain change reuses those layers.
- **`image/install-toolchain.sh`:** with both files empty it does nothing. Otherwise, for each source it fetches the key into `/usr/share/keyrings/<name>.gpg` and writes `/etc/apt/sources.list.d/<name>.list` as `deb [signed-by=…] <uri> <suite> <components>`. Then one `apt-get update`, one `apt-get install -y --no-install-recommends <packages>`, and it removes the apt lists.
- **`image/toolchain/packages`, `image/toolchain/sources`:** committed empty, so `docker build image/` works and gives the image with no target toolchain.
- **`scripts/render-image-context.sh <dir>`** (new): copies `image/` into `<dir>`, runs `cfg_target toolchain`, then `cfg_toolchain_render <dir>/toolchain`.
- **`scripts/build-image.sh`** and **`scripts/cloud-build.sh`** (run image only): render into a temporary directory, build from it, and remove it. The check comes first, so an incomplete toolchain stops them before `docker` or `gcloud` is called. `cloud-build.sh` still needs a clean tree, and the configuration is committed, so the tag still names the image's content.

### Terraform

- **`variables.tf`:** two more deployment variables, without defaults.
  - `database`: `object({ image = string, port = number, name = string, user = string, password = string, env = optional(map(string), {}) })`, which may be `null`.
  - `build_command`: `string`, `""` for none.
- **`scripts/tf.sh`:** `cfg_tf_need`, then `TF_VAR_database="$(cfg_database_json)"` and `TF_VAR_build_command="$(cfg_build_command)"`. It uses `GOOGLE_OAUTH_ACCESS_TOKEN` when it is already set and asks `gcloud` only otherwise, so the offline test needs no login.
- **The check scripts that call `tf.sh`** (`check-job.sh`, `check-receiver.sh`, `check-budget.sh`, `check-infra-secrets.sh`): `cfg_tf_need` replaces their `cfg_need $CFG_TF_KEYS`, so an incomplete section stops them before any call.
- **`job.tf`:**
  - The `db_*` locals go. `local.db = var.database == null ? [] : [var.database]`.
  - `run_env` merges `try(var.database.env, {})`.
  - The run container's `depends_on` is `["db"]` with a database and `null` without.
  - The `db` container becomes a `dynamic "containers"` block over `local.db`: the configured image, the three `POSTGRES_*` settings, and a TCP startup probe on the configured port. The size stays 1 vCPU / 1 GiB, with the same probe timings.
- **`probes.tf`:**
  - `probe_mvnw` becomes `probe_build`, named `sdd-probe-build`, with `count = var.probes && var.build_command != "" ? 1 : 0`.
  - The command reaches the container as `BUILD_COMMAND` and the script runs `bash -c "$BUILD_COMMAND"`, so nothing from the configuration is written into the script text. The log lines become `probe-build-exit` and `probe-build-wall-seconds`.
  - Its sidecar is the same dynamic block over `local.db`; with no database it runs the command alone.
  - The clone line keeps its form, `--branch ${var.repo_branch} ${local.repo_url}`, which spec 013's `TF_USES` test reads.
  - The sidecar lifecycle probe keeps its own `postgres:18-alpine` and gets a literal throwaway password. It measures Cloud Run, not the target.
- **`scripts/run-probes.sh`:** `build` replaces `mvnw`.

### Checks

- **`scripts/check-infra-render.sh <with|without>`** (new): runs `terraform init -backend=false` once with `TF_DATA_DIR=infra/.terraform-test` (git-ignored, apart from the real `infra/.terraform`), then `scripts/tf.sh test -filter=tests/<with|without>_target.tftest.hcl` with `SDD_CONFIG` set to `tests/fixtures/other-runtime.yaml` or `tests/fixtures/bare-runtime.yaml`. The init is the one Terraform call outside `tf.sh` (Decisions 13).
- **`infra/tests/with_target.tftest.hcl`**, **`infra/tests/without_target.tftest.hcl`** (new): `mock_provider "google" {}` and plan-mode runs that assert on the job and the probes (Test strategy below).
- **`scripts/check-job.sh`:** the two database asserts read the configuration. With a database: the `db` container's image and probe port, and the run container's plain environment is exactly the nine settings of DEC-41 minus the two tokens, plus `database.env`. Without: one container, and exactly those seven settings.
- **`scripts/check-no-idle-database.sh`** (new, live): reads `gcp.project` and `gcp.region`.
  - If an execution of `sdd-run` is running, it says so and exits 2: the check is about the idle project, so run it again when the execution ends.
  - The project's Cloud Run services are exactly `sdd-receiver`.
  - For each of the Cloud SQL, AlloyDB, and Compute Engine APIs that is enabled in the project, its instance list is empty. An API that is not enabled has nothing to list.

### Tests

- **Fixtures.**
  - `tests/fixtures/other-runtime.yaml` gains the three sections with made-up values (image `otherdb:9`, port 6543, a package `other-pkg` from a source at `example.invalid`, the command `make other-check`).
  - `tests/fixtures/bare-runtime.yaml` (new) is the same file without the three sections. A test keeps the two equal apart from them.
  - `tests/fixtures/toolchain-runtime.yaml` (new) holds only a real toolchain (Temurin 25 from Adoptium) for the one test that builds it.
- **Existing tests that change.**
  - `test_template_has_the_same_keys` is split. The required keys equal `KEYS` in the committed file, the template, and both fixtures, ignoring the optional sections. Separately, the optional settings of the committed file and of `other-runtime.yaml`, with list indexes and `env` names removed, are within `CFG_TARGET_KEYS`, and the template's commented-out example names every one of them.
  - `run_tool` also copies `image/` into its temporary repository, because `cloud-build.sh` now renders from it.
  - `test_check_scripts_tf_missing_key_exits_78` gains one incomplete optional setting per check script.
- **`tests/test_config.py`:**
  - `cfg_target`: every required key of every section removed in turn; several missing at once; no section at all; no value in the output.
  - The render script: its two files for the other configuration, and empty ones for none.
  - `build-image.sh`, `cloud-build.sh`, and `tf.sh` with an incomplete section exit 78 naming the key, with no stub called. These tests have "target" in their names (`test_tf_target_incomplete…`), so one `-k target` selects all of AC-5.
  - `check-no-idle-database.sh` with canned replies: an idle project passes; a second Cloud Run service, a Cloud SQL instance, and a running execution each stop it; a missing key exits 78.
  - `check-config-docs.sh` passes on the README, run from a test.
  - `tf.sh` passes `TF_VAR_database` and `TF_VAR_build_command`, for both shapes.
  - The check-job tests answer with a job in each shape.
  - The secret-name test keeps refusing keys named like a secret, except exactly `database.password` and `database.env.*`.
  - A new scan: none of the committed file's toolchain, database, or probe values (package names, source URLs, the database name, the `env` names, the build command) appears in the tracked files of `image/`, `infra/`, or `scripts/`. A planted line proves each pattern.
- **`tests/test_infra_render.py`** (new): runs `scripts/check-infra-render.sh` for `with` and `without`, with the test ids `with_target` and `no_target`. The test files also cover the mixed shapes by setting a variable inside a run: a build command with no database (the probe has one container and no `depends_on`), and a database with no build command (a sidecar, no build probe).
- **`tests/conftest.py`, `tests/test_image.py`:** the session image is built from `bare-runtime.yaml` and tagged `sdd-runtime:test`, so the tests no longer replace `sdd-runtime:dev`, which the README's local run uses. A second session fixture builds `sdd-runtime:test-toolchain` from the toolchain fixture. `IMAGE` still overrides the first tag, and the second is `$IMAGE-toolchain`. Both fixtures set `SDD_CONFIG` themselves, so a suite run with `SDD_CONFIG=tests/fixtures/other-runtime.yaml` (spec 013 AC-9) never tries to build that file's made-up toolchain. `test_java_25` moves to it; a new test asserts the plain image has no `java` on PATH; the DEC-32 tools test runs on both.

### Docs

- **`README.md`:** the three sections and their keys in "Configure a runtime"; the layout row; the local run (a target with a database, and one without); the deployed run; the probes (`build`); `terraform` as a requirement of the tests.
- **`scripts/check-config-docs.sh`:** the required keys still come from the template; the optional ones come from `CFG_TARGET_KEYS`, so the README explains `toolchain.apt_sources[].gpg_url`, `toolchain.packages[]`, and `database.env` once each, not per entry. It also wants the README to say the three sections are optional and to name `run-probes.sh sigterm|sidecar|build`.
- **`CLAUDE.md`:** the image row and the tests' requirements.
- **`docs/decisions.md`:** DEC-49 (new, added with this plan); DEC-40 revised ("one run image per configuration"; the database is configured); DEC-32 revised (the toolchain comes from the configuration).
- **`BACKLOG.md`:** more than one sidecar; database engines that don't follow the PostgreSQL image's settings; stopping on an unknown top-level key in the configuration file.

## Requirement coverage

| Requirement | Covered by |
| --- | --- |
| R1 | `toolchain` section; the rendered build context; `install-toolchain.sh` |
| R2 | The Dockerfile without Temurin; the empty committed `toolchain/` files |
| R3 | `database` variable; the dynamic `db` container, `depends_on`, the startup probe, and `run_env` in `job.tf` |
| R4 | `local.db` empty when the variable is `null` |
| R5 | `probe.build_command`; `probe_build` and its `count`; `run-probes.sh build` |
| R6 | `cfg_target`, called by the render script and by `cfg_tf_need` before anything else |
| R7 | The sidecar is a container of the job, with no resource of its own; `check-no-idle-database.sh` |
| R8 | The committed file's three sections; the live plan in T11 |
| R9 | The three sections are optional in the loader and commented out in the template; the secret-name test allows only `database.password` and `database.env` |

## Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| 1 | Three optional sections, `toolchain`, `database`, `probe`; absent means none, present must be complete (DEC-49) | Required sections with an explicit "none" value; one `target` section | The spec asks for off by default. Absent is the shortest way to say none, and completeness keeps a half-written section from deploying |
| 2 | The toolchain is apt packages plus structured apt sources | A shell snippet in the configuration, run as root at build time; build arguments per tool (`JAVA_VERSION`, ...) | The spec names packages and sources. Structured fields can be checked by name (R6); a snippet can't. One build argument per tool is the per-target image the spec ruled out |
| 3 | The build scripts render the toolchain into a temporary copy of the build context, as two plain files | `--build-arg` values | Lists and source lines would need quoting through `docker build` and again through Cloud Build's comma-separated substitutions. Files need none, and the same Dockerfile serves both builders |
| 4 | The toolchain layer comes after Claude Code and the plugin | Keep it in the first `apt-get` layer | A toolchain change, and the tests' second image, reuse the slow layers |
| 5 | The sidecar gets `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`: PostgreSQL's image convention | A free map of sidecar settings, for any engine | The spec names the database name, user, and password. One engine is the happy path; other engines go to BACKLOG |
| 6 | `database.env` values are literal | Templates such as `${name}` | No template language to write or explain; the file shows exactly what the run gets |
| 7 | The database password stays a plain, committed value, and the secret-name test allows exactly `database.password` and `database.env.*` | A Secret Manager secret | DEC-40 already made it plain job configuration: a fresh database every execution, reachable only inside it. A secret would add setup for no protection |
| 8 | Terraform takes the database as one nullable object variable, and the build command as a string | One variable per field; Terraform reading the YAML | One variable is present or absent as a whole. Everything still enters through `tf.sh` (DEC-48) |
| 9 | The plan is rendered offline with `terraform test` and a mocked provider, through `tf.sh` | Text checks on the `.tf` files, as spec 013 did; a real plan against GCP | Text can't prove a conditional block. A real plan needs credentials and the live project. This runs the real configuration with the fixture's values, in seconds |
| 10 | The sidecar's size (1 vCPU / 1 GiB) and probe timings stay fixed | Settings in the file | Nobody has asked to change them (Article 1) |
| 11 | The tests build `sdd-runtime:test` and `sdd-runtime:test-toolchain` | Keep building `sdd-runtime:dev` | The tests' image has no toolchain now; it must not replace the image a local run uses |
| 12 | Spec R6's example becomes "a package source without its signing key" | Keep "a package without its required source" | The runtime can't know which source a package needs, so that case can't be detected |
| 13 | `check-infra-render.sh` calls `terraform init -backend=false` itself, with its own `TF_DATA_DIR` | `scripts/tf.sh init -backend=false` | `tf.sh init` always adds the state bucket and would set up the real backend in the real `.terraform`. This init takes no deployment value and reaches no backend, so spec 013's rule (deployment values enter only through `tf.sh`) still holds; `tf.sh`'s header comment says so |
| 14 | The template shows the optional sections commented out | Live example values | A copied template must start with no toolchain and no sidecar (S1) |
| 15 | Spec R9 and AC-8 added while planning, and FR-CFG-04 marked as modified | Leave FR-CFG-04's entry as it is | That entry says the file holds no secret and is proven by the secret-name test, which this spec changes; and some settings are now optional. Confirmed by the owner (2026-11-30) |

## Test strategy

| Acceptance criterion | Verified by (unit, integration, e2e, manual) |
| --- | --- |
| AC-1 | `pytest tests/test_image.py -k "toolchain or tool_runs"`: `java -version` reports 25 in the image built from the toolchain fixture; the image built with no sections has no `java`; the DEC-32 tools run in both |
| AC-2 | `pytest tests/test_infra_render.py -k with_target`: two containers; the `db` container's image, three settings, and probe port are the fixture's; the run container depends on `db`; its plain environment is exactly the seven settings plus the fixture's `env` |
| AC-3 | `pytest tests/test_infra_render.py -k no_target`: one container, no `depends_on`, exactly the seven settings |
| AC-4 | The same two tests, in their probe runs: with `probes = true` and a build command, one `sdd-probe-build` job whose `BUILD_COMMAND` is the fixture's and whose script clones the configured repository and branch; with no build command, or with `probes = false`, none |
| AC-5 | `pytest tests/test_config.py -k target`: each incomplete section through the loader, `build-image.sh`, `cloud-build.sh`, and `tf.sh`; exit 78, the key named, no value printed, no stub called |
| AC-6 | Live, with the owner's OK (T11): after `scripts/cloud-build.sh`, the plan changes only the run image (its summary goes in Evidence); after the apply, `scripts/check-job.sh` passes, which includes a plan with no changes |
| AC-7 | Live, with the owner's OK (T12): `scripts/check-no-idle-database.sh`. Offline, `pytest tests/test_config.py -k no_idle_database` proves the script fails on each thing it looks for (T10) |
| AC-8 | `pytest tests/test_config.py -k "secret or template"` |

## Risks and unknowns

- **The first plan may show more than the image tag.** Moving the `db` container into a dynamic block and the environment into a merged map should render the same job, and the offline test asserts the same shape. If the live plan differs, T11 stops before applying and the difference is fixed in the Terraform.
- **The tests need `terraform` and one provider download.** `check-infra-render.sh` runs `init -backend=false` the first time (about 5 s here), and again in every clean copy `check-clean.sh` makes. The README and CLAUDE.md say so. Without `terraform` the test fails with a message, as for `yq`.
- **Two image builds.** The toolchain image adds a Temurin install to the first test session, slow under amd64 emulation on Apple Silicon. Layer caching makes later sessions quick, and `PLATFORM=linux/arm64` avoids the emulation.
- **A source's key is fetched at build time over HTTPS**, as the Dockerfile does today for Adoptium and GitHub CLI. No checksum is pinned; that is unchanged.
- **Cloud Build's context.** `gcloud builds submit` on a temporary directory has no `.gcloudignore` or `.gitignore` to apply, so it uploads everything rendered there. That is the intent; T4's stub test checks the context path is the rendered one.

## Deviations

| Task | Change | Why |
| --- | --- | --- |
| T3 | `run_tool` copies `image/` into its temporary repository in T3, not T4 | `build-image.sh` renders from `image/` as soon as T3 changes it, so T3's own stub tests need the copy |
| T10 | The README gets a paragraph on `scripts/check-no-idle-database.sh` in T10, a file the task did not list | Operator-facing scripts are documented when they are added (CLAUDE.md, "Keep docs in step") |
| T5 | `infra/tests/*.tftest.hcl` tell a plain setting from a secret by `length(e.value_source) == 0` | The plan did not say how to tell them apart; counting the `value_source` block does not depend on how a provider reports an unset `value` |
| A1/G1 | R6 and AC-5 also cover a wrongly shaped list or port, reported as `invalid setting: <key>` | R6 says "incomplete" and AC-5 "the missing setting"; the owner chose to fix the code (verify round 1, G1 option a), which is R6's "stop before acting, naming the setting" for a shape it does not spell out |
| A1/G6 | A source name takes lowercase letters, digits and `-` only, where Design says "letters, digits, `-`" | The name becomes a keyring and a list file name; the template and README say lowercase, and the code checks it |
| A1/G6 | `cfg_target` also reports `invalid setting: <section>` when a section is not a map, and `invalid setting: database.env` when `env` is not a map | Both are R6's "stop before acting, naming the setting" for a shape the plan did not list; without them the section would be read wrongly later |
| A1/G6 | `scripts/check-config-docs.sh` also wants the README to name `scripts/check-infra-render.sh` (T9) | The tests need it and Terraform, so the README's Development section names it; the check keeps that from going stale |

## Amendments

### A1 · Verify round 1 (2026-11-30)

Source: verify-report.md round 1, approved by JoDi27 (2026-11-30).

| Gap | Action | Became |
| --- | --- | --- |
| G1 | Fix the code: `cfg_target` rejects a list key that is not a list and a `database.port` that is not a whole number (chosen a) | T13 |
| G3 | Move to BACKLOG.md: the idle-project check counts running executions of `sdd-run` only (chosen a) | BACKLOG.md "Next", from spec 014 |
| G4 | Fix the code (a test): assert that the build probe's script runs `BUILD_COMMAND` | T14 |
| G5 | Move to BACKLOG.md: names under `database.env` can replace the run's own settings (chosen a) | BACKLOG.md "Next", from spec 014 |
| G6 | Record a Deviation | Deviations rows A1/G6 |
| G7 | Leave the FR-CFG-05 row as worded (chosen a) | No change: the capability entry written at close holds R5's statement |

#### Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| A1-1 | G1: a present `toolchain.packages` or `toolchain.apt_sources` that is not a list, and a `database.port` that is not a whole number, are `invalid setting: <key>` | Report a list key that is not a list as missing (what `packages` gets today); leave the port to Terraform | `invalid` is the existing message for a wrong shape, and it names the key the operator has to fix. The port fails in Terraform today, after the image may have been built |
| A1-2 | G3, G5: BACKLOG.md "Next" items | Fix now | The owner chose it (2026-11-30): probe jobs exist only after a deliberate apply, and refusing names under `database.env` is new behavior that would need its own R |

#### Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| AC-4 | `.venv/bin/pytest tests/test_config.py -k probe`: the probe's script runs `bash -c "$${BUILD_COMMAND}"` (T14). The code already does, so the check passes before and after; T14 shows the assertion fails on a changed line before it commits |
| AC-5 | `.venv/bin/pytest tests/test_config.py -k target_loader`: `apt_sources` as a map, `packages` as a string, and a port of `"abc"` or `54.3` each exit 78 with `invalid setting: <key>`, no value printed; a port written as a string of digits passes (T13) |

#### Risks

- A port quoted in the YAML (`"5432"`) is a string to `yq`. T13 accepts any whole number written either way, so a quoted port keeps working; Terraform converts it to a number.
