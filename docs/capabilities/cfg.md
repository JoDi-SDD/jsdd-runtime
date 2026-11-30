# Configuration and secrets (FR-CFG)

> How this area of the product works now. `docs/requirements.md` lists its rows in one line each; this document holds the detail. `/jsdd:verify` keeps it current: when a spec or baseline closes, its Capability changes are merged here. Edit it only through a spec.

## FR-CFG-01 · Each runtime is configured with exactly one repository: URL, branch, and credentials.

Last changed: 013 (2026-11-27)

- The job shall be configured with exactly one repository, branch, and git token, with the model and caps of DEC-20 and DEC-33 (DEC-41), all taken from `config/runtime.yaml` (DEC-48).
- The deployed job shall clone the configured repository and branch, with the configured model and caps; the receiver shall start runs for pushes to the configured branch; and the webhook and spec-freeing scripts shall act on the configured repository.
- The command with which a human frees a spec shall take only the spec's ID, and the pull request check only the pull request, its expected outcome, and optionally the author (default: the repository's owner); both take the repository, and the check also the base branch and the bot, from the configuration.

**Proven by:** 013 AC-2, by `pytest tests/test_config.py -k "tf or setup_scripts or check_scripts"` (every script and `tf.sh` against `tests/fixtures/other-runtime.yaml` with stub CLIs) and `tests/test_free_spec.py`; 013 AC-5, live `scripts/check-job.sh` and `scripts/check-receiver.sh` (the job's `REPO_URL`, `REPO_BRANCH`, `CLAUDE_MODEL`, `MAX_BUDGET_USD`, `MAX_TURNS`, `BOT_*`, and the receiver's `BRANCH` equal the config, 2026-11-27).

## FR-CFG-02 · The Claude setup token and the git credentials reach the run as injected secrets at start, never stored in the image or the repository.

Last changed: 008 (2026-11-11)

- The image and the repository shall hold no secrets; the Claude token and the git token reach the container only through its environment at start.
- The job shall get the Claude setup token and the CRM's git token from stored secrets pinned to numbered versions, injected into its environment at start; no secret value shall be in the repository, the Terraform state, or the job's plain configuration (DEC-36).
- A trailing newline or carriage return in an injected token is removed before use.

**Proven by:** AC-6, by `.venv/bin/pytest tests/test_secrets.py`:
- the image's Env and build history set no token;
- no file a full run added or changed holds a token value, including `~/.gitconfig` and `~/work/.git/config`;
- no token-shaped string appears in the repository.

AC-3 of 008, by `scripts/check-job.sh` (both tokens `secretKeyRef` version 1, no token in plain env) and `scripts/check-infra-secrets.sh`; `tests/test_entrypoint.py::test_tokens_lose_a_trailing_newline`.

## FR-CFG-02b · The webhook secret reaches the receiver as an injected secret, never stored in the image or the repository.

Last changed: 012 (2026-11-11)

- The webhook secret shall reach the receiver only as an injected secret at start, readable by the receiver's account and no other service account; its value shall not be in the image, the repository, the Terraform state, or the receiver's plain configuration (DEC-36, DEC-38).
- It is `github-webhook-secret` in Secret Manager, created outside Terraform by `scripts/webhook-secret.sh` and pinned to a numbered version in the receiver's environment as `WEBHOOK_SECRET`; a trailing newline is removed before use (DEC-46).

**Proven by:** 012 AC-6, by `scripts/check-webhook.sh secret` (pinned version 1, only sdd-receiver on the secret, no service account with owner, secretmanager or custom roles on the project or organization, value absent from the repository, the state and the service config).

## FR-CFG-03 · The receiver ignores any webhook call that does not carry a valid GitHub signature for the configured secret, and starts no run for it.

Last changed: 012 (2026-11-11)

- If a call to the webhook path does not carry a signature that is valid for the configured secret and the exact body received, then the receiver shall reject it, start no execution, and never reveal the expected signature or the secret (DEC-37).
- The signature is `X-Hub-Signature-256`, HMAC-SHA256 of the raw body, compared in constant time; a rejected call gets HTTP 401 (DEC-46).

**Proven by:** 012 AC-1, by `tests/test_webhook.py -k signature` (GitHub's test vector; valid, none, sha1, non-hex, empty, other secret, changed body); AC-5, by `scripts/check-webhook.sh reject`.

## FR-CFG-04 · Every non-secret, deployment-specific setting (GCP project, billing account, region, state bucket, repository and branch, model and caps, bot identity, budget amounts and currency) lives in one configuration file, local to the deployment and not committed; code keeps no deployment-specific value or default, and a missing setting stops the tool by name.

Last changed: 014 (2026-11-30)

- The runtime shall read every non-secret, deployment-specific setting from one configuration file, `config/runtime.yaml`, which is local to the deployment and not committed (DEC-48, revised 2026-11-30): the GCP project, billing account, region, Terraform state bucket, target repository and branch, Claude model, per-run budget and turn caps, the bot's git name and email, and the monthly budget and Cloud Run spend cap amounts and their currency.
- Terraform, every script under `scripts/`, and the tests shall contain no deployment-specific value or fallback for any of those settings; they shall take it from the configuration file (Terraform only through `scripts/tf.sh`, DEC-48).
- If a required setting is missing or empty in the configuration file, then the tool that needs it shall stop before acting on anything, with exit 78 and `missing setting: <key>`, naming the setting and never printing any setting's value.
- The repository shall include a template of the configuration file, `config/runtime.example.yaml`, that names and explains every setting, and `docs/operating.md` shall describe how to configure a runtime from it, linked from `README.md`.
- The configuration file shall hold no secret value; secrets stay in Secret Manager.
- The toolchain, test database, and build command shall be optional settings of the configuration file, shown in its template as examples that are off until filled in; the test database's password, a throwaway value for a database that lives for one execution, shall be the only credential-like setting the file may hold.
- If the run container starts without the bot's git name or email (`BOT_NAME`, `BOT_EMAIL`), then it shall exit 78 before cloning, naming the missing setting, like every other DEC-41 setting.

**Proven by:** 014 AC-8, `pytest tests/test_config.py -k "secret or template"` (the only settings named like a secret are `database.password` and those under `database.env`; the template names every optional setting and turns none on); 013 AC-1, `pytest tests/test_config.py -k no_deployment_values`; AC-3, `pytest tests/test_config.py tests/test_free_spec.py -k "loader or missing"` (every key of every tool, no tool run before the check); AC-6, `pytest -k template` and `scripts/check-config-docs.sh`; AC-7, `pytest -k secret` and `scripts/check-infra-secrets.sh`; AC-8, `pytest tests/test_entrypoint.py -k "settings or identity"`; AC-9, `SDD_CONFIG=tests/fixtures/other-runtime.yaml pytest`.

## FR-CFG-05 · The target's toolchain (extra image packages) and its test database sidecar are set in the configuration file; with neither set, the image carries no target toolchain and the job runs no sidecar.

Last changed: 014 (2026-11-30)

- When the run image is built, it shall install the extra system packages the configuration file lists, from the package sources it lists, and no target toolchain besides them.
- While the configuration file sets no extra packages, the run image shall contain no target toolchain (no Java).
- Where the configuration file sets a test database, the job shall run it as a sidecar with the configured container image, database name, user, and password, start the run container only once the database accepts connections, and pass the configured settings into the run container's environment (DEC-40).
- While the configuration file sets no test database, the job shall have no sidecar and its run container shall start with no database settings.
- Where the configuration file sets a build command, the build probe shall clone the configured repository and branch and run that command against the configured test database, logging its exit code, wall time, and peak memory; while no build command is set, no build probe job shall exist.
- If the configuration file sets a test database or toolchain incompletely (for example a database without an image, or a package source without its signing key), or in the wrong shape (a list that is not a list, a port that is not a whole number), then the build or plan shall stop before acting, naming the setting and never printing a value.
- The sidecar shall exist only inside a job execution: nothing database-related runs while no execution runs.
- The settings are the optional `toolchain`, `database`, and `probe` sections of `config/runtime.yaml` (DEC-49). The build scripts render the toolchain into a copy of the image's build context, and Terraform gets the database through `scripts/tf.sh`. The owner's deployment sets Temurin 25, a PostgreSQL 18 sidecar for sample-crm, and `./mvnw -B verify`.

**Proven by:** 014 AC-1, `tests/test_image.py` (an image built with no toolchain has no `java`; one built from a toolchain reports Java 25; the runtime's tools run in both); AC-2 and AC-3, `scripts/check-infra-render.sh with|without` through `tests/test_infra_render.py` (the plan rendered against a mocked provider); AC-4, the probe runs of those tests and `pytest tests/test_config.py -k probe`; AC-5, `pytest tests/test_config.py -k target`; AC-6, live `scripts/tf.sh plan` (only the image changed) and `scripts/check-job.sh` (2026-11-30); AC-7, live `scripts/check-no-idle-database.sh` (2026-11-30).

## History

| Date | Spec | Row | Change |
| --- | --- | --- | --- |
| 2026-11-10 | 006 | FR-CFG-02 | adds |
| 2026-11-11 | 008 | FR-CFG-01 | adds |
| 2026-11-11 | 008 | FR-CFG-02 | modifies |
| 2026-11-11 | 012 | FR-CFG-02b | adds |
| 2026-11-11 | 012 | FR-CFG-03 | adds |
| 2026-11-27 | 013 | FR-CFG-01 | modifies |
| 2026-11-27 | 013 | FR-CFG-04 | adds |
| 2026-11-30 | 014 | FR-CFG-04 | modifies |
| 2026-11-30 | 014 | FR-CFG-05 | adds |
