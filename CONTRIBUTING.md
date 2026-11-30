# Contributing

Issues and pull requests are welcome. For anything bigger than a fix, open an issue first so we can agree on the shape.

One rule shapes every change: **the kit decides; the runtime only runs it.** The runtime never picks specs, edits specs or code, or adds readiness, ordering, or dependency logic. A change that needs something the kit doesn't expose starts as a request to [the kit](https://github.com/JoDi-SDD/JoDi-SDD/blob/main/CONTRIBUTING.md), not as runtime code. The other rules are in [specs/constitution.md](specs/constitution.md).

## Building and testing

You need Docker (running), Python 3.11 or newer, mikefarah's `yq` 4 (the tests and every script read the configuration with it), and Terraform (the tests render the plan offline). No tokens and no cloud project are needed.

```bash
brew install yq
```

```bash
brew install hashicorp/tap/terraform
```

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
```

```bash
.venv/bin/pytest
```

The receiver's tests need no image:

```bash
.venv/bin/pytest tests/test_receiver.py
```

The tests build two images of their own: `sdd-runtime:test`, with no target toolchain, and `sdd-runtime:test-toolchain`, with Java 25 from a test configuration. `IMAGE` renames the first, and the second is `<IMAGE>-toolchain`. They build for `linux/amd64`, the platform Cloud Run runs, which is slow under emulation on an Apple Silicon Mac. Build natively instead with `PLATFORM`:

```bash
PLATFORM=linux/arm64 .venv/bin/pytest
```

What stands in for the real services:

- A stub `claude` (through the kit's `JSDD_CLAUDE`) stands in for Claude Code, a stub `gh` passes the runner's `gh auth status` check, and a fixture repository is cloned from a mounted directory (`tests/stub/`). `tests/stub-jsdd/` holds a stub runner for the exit-code tests.
- The receiver's tests use a fake Cloud Run API and token check.
- `tests/test_config.py` runs every script against `tests/fixtures/other-runtime.yaml`, with stub CLIs (`tests/stub-cli/`).
- `scripts/check-infra-render.sh with|without` renders the Terraform plan offline, against a mocked provider, for a configuration with every optional section and for one with none. It downloads the Google provider into `infra/.terraform-test` the first time.

The tests need the network to build the images and for that one download.

Before a pull request, build and test from a clean copy of the tracked files:

```bash
scripts/check-clean.sh
```

To try an image by hand, `scripts/build-image.sh` builds `sdd-runtime:dev` with the toolchain your `config/runtime.yaml` lists (`PLATFORM` works here too). [docs/operating.md](docs/operating.md#run-it-locally) shows a local run. The tests leave that image alone.

## Scripts that act on real services

Most `scripts/check-*.sh` scripts, and `cloud-build.sh`, `github-webhook.sh`, `webhook-secret.sh`, `spend-cap.sh`, `bootstrap-state.sh`, `tf.sh`, and `free-spec.sh --yes`, act on the Google Cloud project and the GitHub repository in your `config/runtime.yaml`. Some push commits to the target repository. Run them only against a deployment of your own. The four `check-*-docs.sh` scripts, `check-clean.sh`, and `check-infra-render.sh` are local.

## Layout

| Path | What |
| --- | --- |
| `image/Dockerfile` | The run image: Claude Code and the jsdd plugin at pinned versions (the `ARG`s at the top), the tools, user `runner`, tini as PID 1 |
| `image/entrypoint.sh` | One run: check the settings, clone, hand over to `jsdd auto run`, map the exit code, print the logs |
| `image/install-toolchain.sh`, `image/toolchain/` | A late layer that installs what `toolchain` in the configuration lists. The directory is empty in the repository; the build scripts fill a copy |
| `image/cloudbuild.yaml` | The Cloud Build recipe `scripts/cloud-build.sh` uses |
| `receiver/` | The receiver: a small Flask service with `POST /sweep` and `POST /webhook`, which starts a run unless one is going |
| `config/runtime.example.yaml` | The template of `config/runtime.yaml`, which git ignores |
| `infra/` | Terraform for the configured project, run only through `scripts/tf.sh`. The two `*.auto.tfvars` files hold the deployed image tags, written by `scripts/cloud-build.sh` |
| `scripts/` | Build, deploy, and setup helpers, and the `check-*.sh` scripts. All read the configuration through `scripts/lib/config.sh` |
| `tests/` | `pytest` tests, with their stubs and fixtures |
| `specs/`, `docs/`, `PLAN.md`, `BACKLOG.md` | The spec-driven development records (below) |

## How work is recorded

The runtime is built with the kit. Work starts as a spec in `specs/NNN-slug/` (spec, plan, tasks); [specs/README.md](specs/README.md) describes the workflow. Requirements are in [docs/requirements.md](docs/requirements.md) and decisions (`DEC-nn`) in [docs/decisions.md](docs/decisions.md).

- **Specs are living.** If the code needs to differ from the spec or plan, update those first.
- **Tests prove acceptance criteria.** Write the test first, and a task is done only when its check passes.
- **Keep the docs in step.** A change an operator would notice goes into [docs/operating.md](docs/operating.md). The `check-*-docs.sh` scripts check that it still says what it should.
- **Happy path first.** Anything extra goes to `BACKLOG.md`.

## Conventions

- Commit messages start with the spec and task ID, for example `[012] T16 Deploy the clipping receiver`. A change outside any spec starts with `[meta]`.
- Code keeps no deployment value or default: it goes in `config/runtime.yaml`, and a missing key stops the tool by name.
- A tool never prints a secret's value. The entrypoint masks both tokens as `***` in its output.
- To bump Claude Code or jsdd, change the `ARG` in `image/Dockerfile` on purpose (DEC-19), rebuild, and run the tests.
- No always-on resources: everything scales to zero, inside the budget in [docs/intent.md](docs/intent.md).
- The product and this repository are `jsdd-runtime`. The names it gives things keep the earlier name, `sdd-runtime`: the image tags, the registry repository, the resources' display names, the log section headers. Deployed resources and the checks rely on them, so don't rename them in passing.
