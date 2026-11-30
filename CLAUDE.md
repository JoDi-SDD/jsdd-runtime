# CLAUDE.md

Guidance for Claude Code in this repository. [docs/operating.md](docs/operating.md) is the operator manual (configuration, local runs, deploys, checks); read the section you need there rather than guessing commands. [README.md](README.md) is the short front page, and [CONTRIBUTING.md](CONTRIBUTING.md) covers building and testing.

## What this is

`jsdd-runtime` is the environment around one unattended jsdd run on GCP: a container image that clones a target repository (set in `config/runtime.yaml`; today `JoDi-27/sample-crm`) and hands over to the kit's headless runner, `SDD_PROFILE=cloud jsdd auto run`. Around it: a Cloud Run job (`sdd-run`), a small receiver service (`sdd-receiver`) that the Cloud Scheduler sweep (every 6 hours) and GitHub's push webhook call, and Terraform for all of it.

The one rule that shapes everything (constitution **P2**): **the kit decides; the runtime only runs it.** The runtime never picks specs, edits specs or code, or adds readiness/ordering/dependency logic. If the runtime needs something the kit doesn't expose, that is a kit request to `JoDi-SDD/JoDi-SDD`, not runtime code. Also: no state outside git (**P1**), and everything scales to zero within €20/month (**P3**).

## Layout

| Path | What |
| --- | --- |
| `image/` | Run image: `Dockerfile` (Claude Code and jsdd pinned by `ARG`, bump only on purpose, DEC-19), `entrypoint.sh` (check settings, clone, run, map exit code, print the four log sections), `cloudbuild.yaml`, `install-toolchain.sh` (installs the target's toolchain from the configuration in a late layer; `toolchain/` is empty in the repository, spec 014) |
| `receiver/` | Flask service: `POST /sweep` (Google-signed token) and `POST /webhook` (GitHub signature); starts a job execution unless one is running. Stateless, never touches the repo |
| `config/` | `runtime.yaml`: every deployment-specific, non-secret setting (project, region, repository, model, caps, bot, budget; spec 013, DEC-48). Code keeps no deployment value or default; `runtime.example.yaml` is the template |
| `infra/` | Terraform for the configured GCP project, run only through `scripts/tf.sh`, which passes the config's settings. Image tags live in `image.auto.tfvars` and `receiver-image.auto.tfvars`, written by `scripts/cloud-build.sh` |
| `scripts/` | Build, deploy, and setup helpers (all read `config/runtime.yaml` through `scripts/lib/config.sh`), plus `check-*.sh` scripts that verify deployed state (they hit real GCP/GitHub) |
| `tests/` | `pytest`: image tests run real containers with stub `claude`, `gh`, and `jsdd` (`tests/stub*/`); receiver tests use a fake Cloud Run API |
| `specs/`, `docs/`, `PLAN.md`, `BACKLOG.md` | jsdd spec-driven development records (see below) |

## Commands

```bash
brew install yq                                # mikefarah's yq 4: the tests and every script read the config with it
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
scripts/build-image.sh                         # builds sdd-runtime:dev for linux/amd64 (slow on Apple Silicon)
PLATFORM=linux/arm64 scripts/build-image.sh    # faster native build for local tries
.venv/bin/pytest                               # full suite; needs Docker running and the image built
.venv/bin/pytest tests/test_receiver.py        # receiver only, no image needed
scripts/check-clean.sh                         # build and test from a clean copy of tracked files
```

Tests use `PLATFORM` and `IMAGE` from the environment, and need no tokens. They build their own images (`sdd-runtime:test` with no target toolchain, `sdd-runtime:test-toolchain` with Java 25) and leave `sdd-runtime:dev` alone. `tests/test_infra_render.py` needs `terraform`: `scripts/check-infra-render.sh with|without` renders the plan offline against a mocked provider (it downloads the provider once). `SDD_CONFIG` points the tools at another config file; `tests/test_config.py` runs every script against `tests/fixtures/other-runtime.yaml` with stub CLIs.

Terraform: use `scripts/tf.sh <args>` (runs in `infra/` with a gcloud access token). Always `plan -out=tfplan` and apply that plan; never apply blind.

## Working rules

- **Specs drive the work.** Work starts as a spec in `specs/NNN-slug/` (spec, plan, tasks) via the `/jsdd:*` skills. Requirements are in `docs/requirements.md`, decisions (`DEC-nn`, open `ND-nn`) in `docs/decisions.md`, rules in `specs/constitution.md`. Cite DEC/spec IDs in comments and docs the way the existing code does.
- **Commit messages** start with the spec and task ID: `[012] T16 Deploy the clipping receiver`.
- **Specs are living:** if the code needs to differ from the spec or plan, update those first.
- **Tests prove acceptance criteria;** write the test first for a task, and a task is done only when its check passes.
- **Keep docs in step.** Behavior or operator-facing changes go into `docs/operating.md`; the `check-*-docs.sh` scripts check that it says what it should. Keep `README.md` short: it links to the guide instead of repeating it.
- **Happy path first;** anything extra goes to `BACKLOG.md`.
- **Kit requests** (P2): open a **Kit request** issue in `JoDi-SDD/JoDi-SDD`, one per need, as its CONTRIBUTING.md "Requests from dependents" describes. State what is needed and why, never which kit release it goes in. That repository is public, so describe the need without naming this runtime or its private details. The spec or `BACKLOG.md` item it blocks links the issue, and the `JSDD_VERSION` bump that picks it up names the release that closed it.

## Secrets and safety

- Tokens (`claude-oauth-token`, `github-token`, `github-webhook-secret`) live only in Secret Manager. Never commit them, print them, or let them into Terraform state (`scripts/check-infra-secrets.sh` checks this). The entrypoint masks token values as `***` in its output; keep it that way.
- Settings are passed by environment (DEC-41); the entrypoint exits 78 when one is missing and must only print the name, never a value. The scripts and `tf.sh` do the same for a missing config key. Never add a deployment value or fallback to code: it goes in `config/runtime.yaml`.
- Cost guards: the budget and the Cloud Run spend cap (`cost.*`; €20 and €18 for the owner's deployment). Don't add always-on resources.
- Many `check-*.sh` scripts and `scripts/free-spec.sh --yes`, `github-webhook.sh`, `cloud-build.sh` act on live GCP or GitHub (some push commits to the CRM's `main`). Ask before running them.
- The runtime never merges, approves, or closes pull requests on the target repo.
