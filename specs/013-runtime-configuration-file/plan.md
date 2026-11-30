# 013 · Plan: Runtime configuration file

## Approach

Add one committed file, `config/runtime.yaml`, holding today's deployment, and a commented template next to it, `config/runtime.example.yaml`. A small shell library, `scripts/lib/config.sh`, is the only thing that reads YAML. It uses `yq`. Every script sources it and asks for the keys it needs by name. A missing or empty key stops the script with exit 78 and `missing setting: <key>` before anything else runs, the same contract the entrypoint already has (DEC-41).

Terraform gets its values only through `scripts/tf.sh`. It loads the config, exports one `TF_VAR_*` per setting, and sets `TF_INPUT=0`, so a missing variable fails instead of prompting. On `init` it adds `-backend-config=bucket=<state bucket>`. The variables lose their defaults. The few check scripts that call `terraform` directly call `scripts/tf.sh` instead.

The bot's git identity moves out of the entrypoint into two new run settings, `BOT_NAME` and `BOT_EMAIL`, which the job gets from Terraform.

Tests prove three things:
- **The committed tree is clean** of deployment values (a pattern scan).
- **Every tool fails by name** when a key is missing.
- **Every tool uses the configured value.** Each script runs against a different config with stubbed `gcloud`, `gh`, `terraform`, `curl` and `git` on `PATH`, and the test reads what they were called with.

Last, a live check confirms the deployed job and receiver match the committed file.

## Constitution check

| Article | How the plan complies |
| --- | --- |
| P1 State lives in git | The config is a committed file; nothing new is stored outside git |
| P2 The kit decides | No run logic changes. The entrypoint still clones and hands over; the two new settings only set the git identity it already set |
| P3 Cheap | No new resource. The first apply changes only the job's environment (two settings) |
| 1 Happy path first | One flat file, one loader, fixed resource names. A one-command deploy stays in BACKLOG |
| 2 Tests prove ACs | AC-1, AC-2, AC-3, AC-6 to AC-9 are `pytest` or scripts that run offline; AC-4, AC-5 are live checks run with the owner's OK |
| 3 Small increments | 9 tasks, one commit each |
| 4 Specs are living | R8, AC-4 and S3 were corrected while planning (the bot settings are a deployed change) |
| 5 Decisions written down | DEC-48 records the configuration file; DEC-41 is revised for the two bot settings |
| 6 Verify current docs | `yq` (mikefarah) 4.54.3, the current stable per `brew info yq` on 2026-11-27: `yq '<path> // ""' file` prints a key or empty, `--version` names mikefarah. Terraform 1.17.1 as installed: partial backend configuration with `init -backend-config=bucket=…` and `TF_VAR_<name>` environment variables are documented in the Terraform CLI docs (backend configuration, input variables). Both are confirmed again by T1 and T3's tests on the installed versions |
| Checklist: nothing runs all the time | Unchanged |
| Checklist: the receiver only receives | Unchanged; it still gets `BRANCH` from its environment, now fed from the file |

## Design

### The file

```yaml
# config/runtime.yaml: this runtime's deployment (spec 013, DEC-48). No secrets here.
gcp:
  project: sdd-runtime
  billing_account: <billing account>
  region: europe-west1
  state_bucket: sdd-runtime-tfstate     # created by scripts/bootstrap-state.sh
repo:
  name: JoDi-27/sample-crm              # owner/name on GitHub
  branch: main
run:
  model: claude-sonnet-5-5              # DEC-33
  max_budget_usd: 5                     # DEC-20
  max_turns: 500                        # DEC-20
bot:
  name: sdd-runtime-bot                 # DEC-17
  email: sdd-runtime-bot@users.noreply.github.com
cost:
  currency: EUR                         # the billing account's currency; the budget API rejects any other
  budget_amount: 20                     # DEC-05
  spend_cap_amount: 18                  # DEC-42
```

The template has the same keys with placeholder values and a comment on each. A test keeps the two files' key sets equal.

The clone URL is derived as `https://github.com/<repo.name>.git`. Owner/name is the form the webhook, `free-spec.sh` and `check-pr-output.sh` need, and the runtime only supports GitHub. The run container still takes a full `REPO_URL` (DEC-41), so the tests can keep cloning a local fixture.

The budget currency is a setting because a billing account has one currency and the Budget API rejects budgets in any other (owner, 2026-11-27).

`SDD_CONFIG` points the tools at another file (tests and AC-2). When it is unset, the tools read `config/runtime.yaml` at the repository root. That path is a location, not a deployment value.

### The loader, `scripts/lib/config.sh`

- `cfg_need <key>...`
  - For each dotted key, reads it with `yq` into a shell variable named after the key: `gcp.project` → `CFG_GCP_PROJECT`.
  - Collects every missing or empty key, prints `missing setting: <key> (<file>)` for each, and exits 78. It never prints a value.
  - Fails with a clear message when the file is absent, when `yq` is not on PATH, or when it is not mikefarah's `yq`.
- `cfg_repo_url` echoes the derived clone URL.
- It finds the default file from its own location (`$(dirname "${BASH_SOURCE[0]}")/../..`), not the current directory, because `tf.sh` changes into `infra/` first.
- It stays bash 3.2-compatible, because `free-spec.sh` runs on macOS's `/bin/bash`: no `declare -g`, no `${x^^}`, no associative arrays. The variable name is built with `tr` and set with `printf -v`.

Scripts drop their `PROJECT="${PROJECT:-sdd-runtime}"`-style fallbacks and environment overrides; the file is the only source. Test seams that are not deployment values stay: `FREE_SPEC_REMOTE` and the secret `VERSION` pin.

### Terraform

- **`variables.tf`:** `project_id`, `billing_account` and `region` lose their defaults. New variables, all without defaults: `repo`, `repo_branch`, `claude_model`, `max_budget_usd`, `max_turns`, `bot_name`, `bot_email`, `budget_currency`, `budget_amount`. These 12 are the deployment variables. `image_tag` and `receiver_image_tag` (from the tag files) and `probes` and `receiver_probes` (default `false`) are not deployment settings and stay as they are.
- **`job.tf`:** `REPO_URL = "https://github.com/${var.repo}.git"`, `REPO_BRANCH = var.repo_branch`, `CLAUDE_MODEL`, `MAX_BUDGET_USD`, `MAX_TURNS` from variables, plus `BOT_NAME` and `BOT_EMAIL`. `local.repo_branch` goes; `receiver.tf`'s `BRANCH` uses `var.repo_branch`.
- **`probes.tf`:** the mvnw probe clones `var.repo` at `var.repo_branch`. Its build command stays `./mvnw -B verify` until spec 014.
- **`budget.tf`:**
  - `currency_code = var.budget_currency` and `units = tostring(var.budget_amount)`.
  - `display_name = "sdd-runtime monthly ${local.currency_sign}${var.budget_amount}"`, where `currency_sign` is `€`, `$` or `£` for EUR, USD and GBP, and the code plus a space otherwise. For EUR 20 that renders today's name, `sdd-runtime monthly €20`, so the plan shows no change.
  - A new output, `budget_display_name`, lets `check-budget.sh` find the budget without repeating that rule.
- **`versions.tf`:** `backend "gcs" { prefix = "infra" }`, with no bucket (partial configuration).
- **`scripts/tf.sh`:**
  - loads all of `gcp.*`, `repo.*`, `run.*`, `bot.*`, `cost.currency` and `cost.budget_amount`, and exports the matching `TF_VAR_*` and `TF_INPUT=0`;
  - when the first argument is `init`, adds `-backend-config=bucket=$CFG_GCP_STATE_BUCKET`;
  - otherwise unchanged (gcloud access token, `exec terraform`).

  The existing `infra/.terraform` was set up with the literal bucket. One `scripts/tf.sh init -reconfigure` against the same bucket moves it over (T9).

### Entrypoint

`SETTINGS` gains `BOT_NAME BOT_EMAIL`, so the existing missing-setting loop covers them (R7). The two `git config --global user.*` lines read them. Neither is a secret, so the masking is unchanged.

### Scripts

| Script | Keys | Change |
| --- | --- | --- |
| `bootstrap-state.sh` | gcp.project, gcp.region, gcp.state_bucket | bucket `gs://<state_bucket>` |
| `cloud-build.sh` | gcp.project, gcp.region | |
| `spend-cap.sh` | gcp.project, gcp.billing_account, cost.currency, cost.spend_cap_amount | `UNITS` and the currency from config, in the create body and in `--check` |
| `webhook-secret.sh` | gcp.project | |
| `github-webhook.sh` | gcp.project, gcp.region, repo.name | `CRM` from config |
| `run-probes.sh` | gcp.project, gcp.region | |
| `free-spec.sh` | repo.name | CLI becomes `free-spec.sh <ID> [--yes]` |
| `check-budget.sh` | gcp.project, gcp.billing_account, cost.currency, cost.budget_amount | plan through `tf.sh`; name from the `budget_display_name` output; amount and currency from config |
| `check-empty-run.sh` | gcp.project, gcp.region, repo.name | |
| `check-job.sh` | gcp.project, gcp.region, repo.*, run.*, bot.* | env compared with config, `BOT_*` included; region in the message from config; plan through `tf.sh`. Its database asserts stay until spec 014 |
| `check-pr-output.sh` | repo.name, repo.branch, bot.* | CLI becomes `<PR> <done\|parked> [<author>]`; base is `repo.branch` |
| `check-receiver.sh` | gcp.project, gcp.region, repo.branch | asserts the receiver's `BRANCH` value equals `repo.branch` (today it only checks that the variable exists); plan through `tf.sh` |
| `check-real-run.sh`, `check-reject.sh`, `check-sweep.sh` | gcp.project, gcp.region | |
| `check-webhook.sh` | gcp.project, gcp.region, repo.name, repo.branch | `CRM` from config |
| `check-infra-secrets.sh` | gcp.* (through `tf.sh`) | `terraform state pull` through `tf.sh` |
| `check-out-docs.sh` | none | wants the README to name `bot.name` instead of the literal `sdd-runtime-bot` |
| `build-image.sh`, `check-clean.sh`, `check-run-docs.sh`, `check-webhook-docs.sh` | none | unchanged |

### Tests

`tests/test_config.py` (new, no Docker):
- **Loader:** missing key, empty key, several missing (each named), no file, no values printed.
- **Template parity:** both files have the same key set, and the template comments every key.
- **No secrets:** token, key and webhook-secret shapes in either file (the patterns from `check-infra-secrets.sh`).
- **No deployment values (AC-1):** reads the deployment values from the committed `config/runtime.yaml` and scans the tracked files in `infra/`, `scripts/`, `tests/` and `image/entrypoint.sh`:
  - repo name, billing account, region, state bucket, bot name and email, and model, as literal strings;
  - the project as a project: `projects/<id>`, `@<id>.iam`, `<id>.iam.gserviceaccount`, `:-<id>}`, `default = "<id>"`;
  - the caps, amounts and currency as assignments: `MAX_BUDGET_USD = "5"`, `units = "20"`, `UNITS=18`, `currency_code = "EUR"`, `currencyCode == "EUR"` and similar;
  - the branch, which is too generic to search for everywhere, at the spots that held it: no `repo_branch = "main"` local and no `--branch main` in `infra/`, and no `:-main}` or `base="${4:-main}"`-style fallback in `scripts/`.

  Fixed names that contain `sdd-runtime` (log headers, the registry repository, display names, the local image tag) are not project uses and don't match these patterns.
- **Terraform references (AC-2):** a text check of `infra/*.tf`. Each of the 12 deployment variables is declared without a `default`. Each is used where the design says: `REPO_URL` from `var.repo`, `REPO_BRANCH` and the receiver's `BRANCH` from `var.repo_branch`, the run settings and `BOT_*` from their variables, the budget from `var.budget_currency` and `var.budget_amount`, and the probe's clone from `var.repo`. That proves the files use the values offline. The full render against GCP is proven live by AC-4 and AC-5.
- **Tools against another config (AC-2, AC-3):**
  - A fixture `tests/fixtures/other-runtime.yaml` has every value different: project `other-proj`, region `us-central1`, repo `other-owner/other-repo` on `trunk`, and so on.
  - The stub tools (`tests/stub-cli/`) log their argv and the `TF_VAR_*` environment, and print minimal canned output.
  - Each script runs with a timeout and `sleep` stubbed out. The test asserts that the log holds the other config's values and none of today's.
  - With one key removed, each script exits 78 naming it, and no stub was called.

Updated tests:
- **Receiver:** `test_receiver.py` uses neutral project and region values.
- **Entrypoint:** `conftest.py` `SETTINGS` gets a test model and bot. `test_entrypoint.py` asserts the configured bot, not a literal, and the parametrized missing-setting test covers the two new settings.
- **Free-spec:** `test_free_spec.py` calls the new CLI with `SDD_CONFIG` pointing at the fixture.

### Docs

- **`README.md`:** a "Configure a runtime" section (copy the template, the keys, `SDD_CONFIG`, install `yq`). Commands lose `PROJECT=…` overrides, and the `free-spec.sh` and `check-pr-output.sh` usage changes.
- **`CLAUDE.md`:** the target comes from `config/runtime.yaml`, and `yq` joins Docker and the venv as a requirement of the tests.
- **`docs/requirements.md`:** FR-CFG-01 stays as worded. "URL, branch, and credentials" still holds: the URL is derived from `repo.name`, and the token is the credential.
- **`docs/decisions.md`:**
  - DEC-48 (new). It also says that the values in DEC-05, DEC-20, DEC-33, DEC-35 and DEC-42 are the owner's deployment, now held in `config/runtime.yaml`.
  - DEC-41 revised (nine settings).
  - DEC-17 revised: the bot identity is configured (`bot.*`), and `sdd-runtime-bot` is the owner's value.
- **`scripts/check-config-docs.sh`** (new): checks that the README names the file, the template, `SDD_CONFIG`, `yq`, and every key.

## Requirement coverage

| Requirement | Covered by |
| --- | --- |
| R1 | `config/runtime.yaml` with every listed setting; loader |
| R2 | Terraform variables without defaults, fed by `tf.sh`; every script reads the loader; tests use fixtures; the AC-1 scan |
| R3 | `cfg_need` (exit 78, names only); `TF_INPUT=0` in `tf.sh` |
| R4 | `job.tf` and `receiver.tf` from variables; `github-webhook.sh`, `free-spec.sh`, `check-pr-output.sh` from `repo.name` |
| R5 | `config/runtime.example.yaml`; README section; `check-config-docs.sh` |
| R6 | No secret keys in the schema; the secret-shape test |
| R7 | `BOT_NAME` and `BOT_EMAIL` in the entrypoint's `SETTINGS` and in `job.tf` |
| R8 | Committed file holds today's values; `budget.tf` renders the same name; live plan in T9 |

## Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| 1 | One YAML file, `config/runtime.yaml`, committed, with `SDD_CONFIG` to point elsewhere; no defaults in code (DEC-48) | An env file; a tfvars file; values left as overridable defaults | The owner chose YAML, committed, with required settings (2026-11-27) |
| 2 | Read YAML with `yq` (mikefarah v4) in one shell library | PyYAML in `.venv` (tools would need the venv, and Python startup in every script); `yamldecode` in Terraform plus another reader for the scripts (two parsers that could disagree) | One parser for every tool; a single static binary like `jq`, which the scripts already need |
| 3 | Terraform gets its values as `TF_VAR_*` from `tf.sh`, and the bucket via `-backend-config`; every Terraform call goes through `tf.sh` | Terraform reads the YAML itself | The backend block can't read variables or files, so `tf.sh` must pass the bucket anyway; one loader keeps the missing-key message the same everywhere and lets a stub `terraform` prove the values offline |
| 4 | `repo.name` is GitHub owner/name; the clone URL is derived | A full URL in the config | The webhook, `free-spec.sh` and PR checks need owner/name; the runtime is GitHub-only (DEC-25, DEC-37) |
| 5 | The bot identity becomes two run settings, `BOT_NAME` and `BOT_EMAIL`, required like the rest (DEC-41 revised) | Bake it into the image at build time; git's own `GIT_AUTHOR_*` and `GIT_COMMITTER_*` variables | The entrypoint already reads its settings from the environment and fails by name; git config keeps the identity for every git process the kit starts |
| 6 | `free-spec.sh` and `check-pr-output.sh` take the repository from the config, not an argument | Keep the argument | One source of the repository (R4); an argument could name a repo the runtime doesn't run |
| 7 | Scripts and Terraform use exit 78 and `missing setting: <key>` like the entrypoint | Each tool its own message | One contract, already documented (DEC-41) |
| 8 | The budget currency is a setting (`cost.currency`), with amount keys that don't name a currency | EUR fixed, with the billing account required to be in EUR | The owner chose it (2026-11-27): the Budget API takes only the billing account's currency |

## Test strategy

| Acceptance criterion | Verified by (unit, integration, e2e, manual) |
| --- | --- |
| AC-1 | `pytest tests/test_config.py -k no_deployment_values` |
| AC-2 | `pytest tests/test_config.py -k "tf or setup_scripts or check_scripts"`: `tf.sh` and every script against `other-runtime.yaml` with stub CLIs, plus the Terraform reference check. The full render against GCP is proven live by AC-4 and AC-5 |
| AC-3 | `pytest tests/test_config.py -k "loader or missing"`: each script and `tf.sh` with each of its keys removed |
| AC-4 | Live, with the owner's OK: `scripts/tf.sh plan -detailed-exitcode` shows only `BOT_NAME`, `BOT_EMAIL` and the image tag; after the apply, it exits 0 (T9) |
| AC-5 | Live, with the owner's OK: `scripts/check-job.sh` and `scripts/check-receiver.sh` pass against the committed config (T9) |
| AC-6 | `pytest tests/test_config.py -k template` and `scripts/check-config-docs.sh` |
| AC-7 | `pytest tests/test_config.py -k secret`; live `scripts/check-infra-secrets.sh` (T9) |
| AC-8 | `pytest tests/test_entrypoint.py -k "settings or identity"` (image tests) |
| AC-9 | Evidence: the AC-1 scan covers `tests/` (no test holds a deployment value), and every config-reading test runs against `other-runtime.yaml`. At verify, the full suite passes with `SDD_CONFIG=tests/fixtures/other-runtime.yaml .venv/bin/pytest`; the AC-1 scan always reads the committed file, by design |

## Risks and unknowns

- **Backend move.** Moving the backend to partial configuration needs one `init -reconfigure` on the owner's machine. Same bucket, same prefix, so the state is untouched, but it is the first step of T9 and is done with the owner present.
- **Stub-based script tests.** These can be brittle: a script that polls (`check-real-run.sh`, `check-webhook.sh`) may loop on canned output. Mitigations: `sleep` stubbed, a per-script timeout, and the test reads the log either way. If one script can't be driven sensibly, its AC-2 evidence is its first stubbed call, noted as a Deviation.
- **A new host tool.** `yq` must be installed for the tests, `check-clean.sh` and every script. T1 installs it first (`brew install yq`), and the README and CLAUDE.md list it. Without it, the tests fail with the loader's install message instead of skipping.
- **The wrong `yq`.** Two tools are called `yq`; the Python one has different syntax. The loader checks `yq --version` for mikefarah and says what to install.
- **Deploy order.** The job gets `BOT_*` in the T9 apply, and the new image needs them. Apply first, then build and deploy the new image, so the running image is never missing a setting. The old image ignores the extra variables.

## Deviations

| Task | Change | Why |
| --- | --- | --- |
| A1/G1 (T10) | The T10 commit carries DEC-47's own change from the gcp-cost-growth worktree: the sweep every 6 hours (`infra/job.tf`, `infra/receiver.tf`, the check scripts), the FR-RUN-01b row reworded, and its `docs/capabilities/run.md` entry. None of it is an R of spec 013, and close does not merge FR-RUN-01b | The owner chose to bring that work here (verify round 1, G1 option c) so the live project matches this branch; it is DEC-47's change, proven by `check-receiver.sh`'s schedule step |
| T3 | The first T9 plan also adds the `budget_display_name` output, besides `BOT_NAME` and `BOT_EMAIL` | `check-budget.sh` reads the name from it (plan Design). An output is not infrastructure, so AC-4's "only the bot settings" still holds for resources |
| T4 to T6 | The stub CLI also takes canned replies (`STUB_REPLIES`) and failing calls (`STUB_FAIL`) | Without them the check scripts stop at their first `jq -e`, which would prove the project and region but not that they compare the deployed values with the config |
| T9 | The live plan and apply target `google_cloud_run_v2_job.run`; the decision is DEC-48, not DEC-47; AC-4's final no-change plan waits until both branches are merged | The deployed sweep runs every 6 hours, applied from the gcp-cost-growth worktree's unmerged work, which records it as DEC-47. A full apply from this branch would set it back to hourly. The owner chose the targeted apply (2026-11-27) |

## Amendments

### A1 · Verify round 1 (2026-11-27)

Source: verify-report.md round 1, approved by JoDi27 (2026-11-27).

| Gap | Action | Became |
| --- | --- | --- |
| G1 | Bring the gcp-cost-growth work into this branch (chosen c), then rerun the full plan and the live checks | T10, T13 |
| G2 | Fix the code: the check scripts that call `tf.sh` check every key `tf.sh` needs before their first external call | T11 |
| G3 | Change the spec: R4 also tags FR-OUT-01 (chosen a) | spec.md R4 and Capability changes by /jsdd:specify; no build change (the code already does it) |
| G4 | Change the spec: R9 and AC-10 for the cost settings (chosen a) | spec.md R9, AC-10 and Capability changes by /jsdd:specify; T11 adds the missing "other amount" case to the budget check test |
| G5 | Fix the code: the `run-probes.sh` comment | T12 |

#### Decisions

| # | Decision | Alternatives | Why |
| --- | --- | --- | --- |
| A1-1 | G1: apply the gcp-cost-growth worktree's uncommitted diff (the 6-hour sweep, DEC-47) to this branch as one commit, resolving the conflicts in favor of both changes | (a) keep 013 open until that branch merges; (b) close with AC-4 and AC-5 deferred | The owner chose it ("merge the work to here"). The sweep runs every 6 hours live already, so with the diff here a full plan from this branch can show no change. The gcp-cost-growth worktree is left as it is; its owner can discard it once this lands |
| A1-2 | G2: one key list, `CFG_TF_KEYS` in `scripts/lib/config.sh`, used by `tf.sh` and by the four check scripts that call it; those scripts check it before any gcloud call | Each script repeats `tf.sh`'s keys | One list can't drift from `tf.sh` |

#### Constitution check

| Article | How the amendment complies |
| --- | --- |
| 3 Small increments | The merged work lands as its own commit (T10), apart from 013's fixes |
| 4 Specs are living | G3 and G4 went through /jsdd:specify first |
| 5 Decisions written down | DEC-47 (sweep interval) arrives with the merged work; this spec's decision stays DEC-48 |
| 1 Happy path first (scope) | The 6-hour sweep is not 013's behavior: it arrives as DEC-47's own change in one commit (T10), recorded as a Deviation, not as an R of this spec |
| P3 Cheap | The merged change lowers cost (4 sweeps a day instead of 24, DEC-47); nothing new runs |

#### Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| AC-3 | `pytest tests/test_config.py -k check_scripts_tf_missing`, now over every `tf.sh` key for the four check scripts, asserting no stub ran (T11) |
| AC-4 | Live: `scripts/tf.sh plan -detailed-exitcode` exits 0 from this branch (T13) |
| AC-5 | Live: `scripts/check-job.sh` and `scripts/check-receiver.sh` pass in full (T13) |
| AC-10 | `pytest tests/test_config.py -k "test_tf_passes_every_setting or tf_variable_has_no_default_and_is_used or spend-cap or check_scripts_tf_budget"`, with `check_scripts_tf_budget` also rejecting a budget of another amount (T11); live `scripts/check-budget.sh` and `scripts/spend-cap.sh --check` (T13) |

#### Risks

- The merged diff edits files this branch also changed (`infra/job.tf`, `README.md`, `CLAUDE.md`, `docs/decisions.md`, `scripts/check-receiver.sh`); the conflicts are resolved by hand in T10. In `check-receiver.sh`, keep 013's `cfg_need` and `scripts/tf.sh` lines and take only the schedule expression and its comments. The full suite runs again at verify.

### A2 · Verify round 2 (2026-11-27)

Source: verify-report.md round 2, approved by JoDi27 (2026-11-27).

| Gap | Action | Became |
| --- | --- | --- |
| G1 | Fix the docs: DEC-24 names the new free-spec CLI; `check-out-docs.sh` rejects the old one | T14 |
| G2 | Fix the comment: the receiver's docstring says every 6 hours (DEC-47), under the T10 Deviation | T15 |
| G3 | Change the spec: R4 allows the optional author (chosen a) | spec.md R4 by /jsdd:specify; no build change |

#### Test strategy

| Acceptance criterion | Verified by |
| --- | --- |
| AC-2 (R4) | `scripts/check-out-docs.sh` also fails when DEC-24 shows `<owner/name>` (T14) |

