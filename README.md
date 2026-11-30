# jsdd-runtime

A cloud runtime for [JoDi-SDD](https://github.com/JoDi-SDD/JoDi-SDD), the spec-driven development kit. It builds drafted specs unattended: each run clones a repository into a fresh container, runs the kit's headless runner (`SDD_PROFILE=cloud jsdd auto run`), and leaves a branch and a pull request for a person to review. No developer laptop is in the loop.

> **Early, and built for one deployment.** It runs today on Google Cloud against a sample repository. You can point it at your own project and repository ([Configure a runtime](#configure-a-runtime)), but nothing is released or packaged yet, and names and settings may still change.

See [docs/intent.md](docs/intent.md) for the why, and [PLAN.md](PLAN.md) for the roadmap.

## How it relates to the kit

The kit decides; the runtime only runs it. The runtime:

- installs a pinned kit release into its image and uses it only through `jsdd` and the shipped skills, never its internals;
- never picks, orders, or edits specs: which spec is built, every build step, the claims, and the pull request are the kit's;
- keeps no state outside git, and never merges, approves, or closes a pull request.

If the runtime needs something the kit doesn't expose, that is a kit change first, released, then a pin bump here.

## The name

The product and this repository are `jsdd-runtime`. The names it gives things keep the earlier name, `sdd-runtime`: the local image tags, the registry repository, the resources' display names, the log section headers, and the example bot. They are identifiers that deployed resources and the checks rely on, not the product's name.

## How a run starts

A small receiver service starts a run of the job unless one is already going. Two things call it: a scheduled sweep, and GitHub's webhook on a push to the configured branch. Everything scales to zero between runs, under a monthly budget and a spend cap.

## Layout

| Path | What |
| --- | --- |
| `image/Dockerfile` | The run image: Claude Code and the jsdd plugin at pinned versions (the `ARG`s at the top), the tools, user `runner`, tini as PID 1. The target's toolchain is not in it: a late layer installs what `toolchain` in `config/runtime.yaml` lists (spec 014) |
| `image/entrypoint.sh` | One run: check the settings, clone, hand over to `jsdd auto run` |
| `config/runtime.yaml` | Your deployment (not committed): project, region, repository, model, caps, bot, budget (spec 013). `config/runtime.example.yaml` is the template |
| `receiver/` | The receiver (specs 009 and 012): a small Flask service that the sweep (every 6 hours) and GitHub's push webhook call; it starts a run unless one is going |
| `scripts/build-image.sh` | Build the image with local Docker, with the configured toolchain |
| `scripts/check-clean.sh` | Build and test from a clean copy of the repository |
| `infra/` | Terraform for the configured GCP project; run it through `scripts/tf.sh` |
| `scripts/tf.sh` | Terraform with the settings from `config/runtime.yaml` |
| `scripts/bootstrap-state.sh` | Create the Terraform state bucket and enable the APIs Terraform needs first |
| `scripts/spend-cap.sh` | Create or check the Cloud Run spend cap (DEC-42) |
| `tests/` | `pytest` tests that run containers from the image, with a stub `claude` and `gh` (`tests/stub/`); `tests/test_receiver.py` tests the receiver with a fake Cloud Run API and token check |

## Development

Needs Docker (running), Python 3.11 or newer, mikefarah's `yq` 4 (the tests and every script read `config/runtime.yaml` with it), and Terraform (the tests render the plan offline):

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
scripts/build-image.sh
```

```bash
.venv/bin/pytest
```

`scripts/build-image.sh` builds `sdd-runtime:dev` for `linux/amd64`, the platform Cloud Run runs, with the toolchain that `config/runtime.yaml` lists. On an Apple Silicon Mac it runs under emulation. For a faster local try, build natively with `PLATFORM=linux/arm64 scripts/build-image.sh`.

The tests use `PLATFORM` from the environment too. They build two images of their own and leave `sdd-runtime:dev` alone: `sdd-runtime:test`, with no target toolchain, and `sdd-runtime:test-toolchain`, with Java 25 from a test configuration. `IMAGE` renames the first, and the second is `<IMAGE>-toolchain`.

The tests need no tokens. They need the network to build the images, and once more for `scripts/check-infra-render.sh`, which downloads the Google provider into `infra/.terraform-test` the first time. That script renders the Terraform plan offline, against a mocked provider, for a configuration with every optional section (`with`) and for one with none (`without`). A stub `claude` (through the kit's `JSDD_CLAUDE`) stands in for Claude Code, a stub `gh` passes the runner's `gh auth status` check, and a fixture repository is cloned from a mounted directory.

To bump Claude Code or jsdd, change the `ARG` in `image/Dockerfile` on purpose (DEC-19), rebuild, and run the tests.

## Running it locally

The container takes nine settings from its environment (DEC-41). It exits 78 if any is missing. On GCP, Terraform sets them from `config/runtime.yaml`:

| Variable | Value |
| --- | --- |
| `REPO_URL` | Clone URL, for example `https://github.com/JoDi-27/sample-crm.git` |
| `REPO_BRANCH` | Branch to clone and work from, for example `main` |
| `CLAUDE_CODE_OAUTH_TOKEN` | Claude setup token, made with `claude setup-token` (secret) |
| `GH_TOKEN` | Fine-grained PAT for that repository: Contents read/write, Pull requests write (DEC-25; secret) |
| `CLAUDE_MODEL` | For example `claude-sonnet-5-5` (DEC-33) |
| `MAX_BUDGET_USD` | Claude spend cap for the session, for example `5` (DEC-20) |
| `MAX_TURNS` | Turn cap, for example `500` (DEC-20) |
| `BOT_NAME` | Git author and committer name of the run's commits (DEC-17), for example `sdd-runtime-bot` |
| `BOT_EMAIL` | The bot's email, for example `sdd-runtime-bot@users.noreply.github.com` |

The two secrets are already in Secret Manager, in the GCP project `sdd-runtime`: `claude-oauth-token` and `github-token` (spike 004, Q12). For a local run, read them into a temporary env file outside the repository at run time, and delete it afterwards. Never commit it.

```bash
umask 077; secrets=$(mktemp); trap 'rm -f "$secrets"' EXIT; printf 'CLAUDE_CODE_OAUTH_TOKEN=%s\nGH_TOKEN=%s\n' "$(gcloud secrets versions access latest --secret=claude-oauth-token --project=sdd-runtime)" "$(gcloud secrets versions access latest --secret=github-token --project=sdd-runtime)" >"$secrets"
```

Run this in the same shell as the `docker run` below, so the `trap` deletes the file when the shell exits.

The target repository must be set up for the kit: `jsdd init` done, and a committed `specs/jsdd.yml` with `modes: [manual, autopilot]` and `claims: remote` (DEC-21, DEC-27). Since jsdd 0.8.0 the repository must also set a test command (`test_command` in `specs/jsdd.yml`, or the constitution's `Test command:` line): the kit runs the whole suite before a feature closes or its pull request leaves draft. A run takes the first spec in the kit's autopilot queue (`jsdd auto queue`). If none is ready, it exits 3.

A target that needs no database runs with the nine settings alone: leave out `--network` and the three `DB_*` settings below.

For the CRM test bed, whose tests need PostgreSQL, start a database on a shared Docker network first. On GCP this is the sidecar that `database` in `config/runtime.yaml` describes (DEC-40), and the run gets the settings under `database.env`; locally you pass them yourself. The CRM reads `DB_URL`, `DB_USERNAME`, and `DB_PASSWORD`; its CI uses `samplecrm` for all three names:

```bash
docker network create sdd-local
```

```bash
docker run -d --rm --name sdd-pg --network sdd-local -e POSTGRES_DB=samplecrm -e POSTGRES_USER=samplecrm -e POSTGRES_PASSWORD=samplecrm postgres:18-alpine
```

Then run once:

```bash
docker run --rm --network sdd-local --env-file "$secrets" -e REPO_URL=https://github.com/JoDi-27/sample-crm.git -e REPO_BRANCH=main -e CLAUDE_MODEL=claude-sonnet-5-5 -e MAX_BUDGET_USD=3 -e MAX_TURNS=200 -e BOT_NAME=sdd-runtime-bot -e BOT_EMAIL=sdd-runtime-bot@users.noreply.github.com -e DB_URL=jdbc:postgresql://sdd-pg:5432/samplecrm -e DB_USERNAME=samplecrm -e DB_PASSWORD=samplecrm sdd-runtime:dev
```

The caps here (`MAX_BUDGET_USD=3`, `MAX_TURNS=200`) are low on purpose, for a one-spec try. The job uses `run.max_budget_usd` and `run.max_turns` from `config/runtime.yaml`.

When the runner exits, the container prints the run's logs to stdout in four sections, each under a header line (DEC-29, spec 010):

| Header | What it holds |
| --- | --- |
| `==== sdd-runtime: runner result ====` | The runner's JSON document on one line (the spec, `outcome`, `exit`, the branch, the pull request, and cost and turns under `.data.result.claude`), then any messages it printed |
| `==== sdd-runtime: session stream ====` | The Claude session's stream-json lines, then its stderr |
| `==== sdd-runtime: event log ====` | The kit's events, one JSON line each |
| `==== sdd-runtime: claims ====` | `jsdd claims` after the run: leftover claims show here (DEC-34) |

The values of both tokens are masked as `***` in all four. An item that is missing (no session on a nothing-to-do run, for example) shows `(missing: …)` under its header, and never changes the exit code.

The runner's own code is always in the `runner result` line. The container maps it for the job (DEC-28). A run that needs no human ends with 0, and anything else fails the execution:

| Runner code | Meaning | Container exits |
| --- | --- | --- |
| 0 | Done (or nothing changed) | 0 |
| 3 | Nothing to do | 0 |
| 4 | Parked (a draft PR waits for a human) | 0 |
| 1 | Failed | 1 |
| 2 | The doctor's checks failed | 2 |
| 5 | Budget spent | 5 |
| 6 | Claim lost | 6 |
| 7 | Remote unreachable | 7 |
| (none) | A setting is missing | 78 |

## Configure a runtime

Everything specific to one deployment lives in one file, `config/runtime.yaml` (spec 013, DEC-48). It is local to your deployment and git ignores it; the repository carries only the template. Terraform (through `scripts/tf.sh`), every script, and the job's settings read it, and none has a default of its own: a missing or empty setting stops the tool before it acts, with exit 78 and `missing setting: <key>`. The file holds no secrets; the tokens stay in Secret Manager.

To run the runtime against your own repository and project, copy the template and fill in every key:

```bash
cp config/runtime.example.yaml config/runtime.yaml
```

| Key | What |
| --- | --- |
| `gcp.project` | The GCP project. One runtime per project: resource names (`sdd-run`, `sdd-receiver`, ...) are fixed |
| `gcp.billing_account` | The billing account the project is billed to |
| `gcp.region` | The region for everything regional |
| `gcp.state_bucket` | The Terraform state bucket, without `gs://`; `scripts/bootstrap-state.sh` creates it |
| `repo.name` | The target repository on GitHub, as owner/name; runs clone `https://github.com/<name>.git` |
| `repo.branch` | The branch runs clone, and whose pushes start a run |
| `run.model` | The Claude model of every run (DEC-33) |
| `run.max_budget_usd` | Claude spend cap per run, in US dollars (DEC-20) |
| `run.max_turns` | Turn cap per run (DEC-20) |
| `bot.name` | Git author and committer name of the run's commits (DEC-17) |
| `bot.email` | The bot's email |
| `cost.currency` | The billing account's currency; the Budget API takes no other |
| `cost.budget_amount` | The monthly budget, alerting at 50%, 90% and 100% (DEC-05) |
| `cost.spend_cap_amount` | The monthly Cloud Run spend cap, below the budget (DEC-42) |

Three more sections are optional (spec 014, DEC-49). They are commented out in the template: left out, the image carries no target toolchain, the job runs no database, and there is no build probe. A section that is present must be complete, or the tool stops by name as above. It must also be well formed: `toolchain.packages` and `toolchain.apt_sources` must be lists, `database.port` a whole number, and a source's `name` lowercase letters, digits, and `-`. Otherwise the tool stops the same way, with exit 78 and `invalid setting: <key>`.

| Key | What |
| --- | --- |
| `toolchain.packages[]` | Extra apt packages the target's build needs in the run image |
| `toolchain.apt_sources[].name` | An apt source those packages come from, when Debian's own don't carry them; the name (lowercase letters, digits, `-`) names its keyring and list files |
| `toolchain.apt_sources[].gpg_url` | Where the source's signing key is downloaded from when the image is built |
| `toolchain.apt_sources[].uri` | The source's address: `deb <uri> <suite> <components>` |
| `toolchain.apt_sources[].suite` | Its suite, for example `bookworm` |
| `toolchain.apt_sources[].components` | Its components, for example `main` |
| `database.image` | The test database's container image, run as a sidecar of every execution (DEC-40). It must take `POSTGRES_DB`, `POSTGRES_USER` and `POSTGRES_PASSWORD`, as PostgreSQL's does |
| `database.port` | The port it listens on; the run starts once it accepts connections there |
| `database.name` | The database the sidecar creates |
| `database.user` | Its user |
| `database.password` | Its password: a throwaway value, not a secret, because the database lives for one execution and is reachable only inside it |
| `database.env` | Optional: settings the run container gets, names and values as written (for example `DB_URL`) |
| `probe.build_command` | The command that builds and tests the target; `scripts/run-probes.sh build` measures it |

The examples in this README come from the first deployment: the CRM test bed `JoDi-27/sample-crm` on `main`, in the project `sdd-runtime` (europe-west1), with a €20 budget and an €18 spend cap. Use your own values. Keep a copy of your `config/runtime.yaml` somewhere safe: git does not track it.

`SDD_CONFIG` points every tool at another file, for example `SDD_CONFIG=/path/to/other.yaml scripts/tf.sh plan`. The tests use it with `tests/fixtures/other-runtime.yaml`.

## Infrastructure

Everything on GCP lives in the configured project and is described in `infra/` as Terraform (DEC-39). Run Terraform only through `scripts/tf.sh`: it passes the settings from `config/runtime.yaml`, the state bucket, and a gcloud access token. There are two exceptions, each made by a script you can run again:

- the state bucket, which must exist before Terraform starts;
- the Cloud Run spend cap, which Terraform can't create yet (DEC-42).

Needs Google Cloud CLI 592 or newer, jq 1.7, and Terraform 1.17 (the versions this was set up with):

```bash
brew tap hashicorp/tap && brew install hashicorp/tap/terraform
```

Sign in. You need Billing Account Administrator on the billing account:

```bash
gcloud auth login && gcloud auth application-default login
```

If you skip the application-default login, give Terraform your gcloud token for the shell session instead. The token lasts about an hour. The check scripts do this for you:

```bash
export GOOGLE_OAUTH_ACCESS_TOKEN="$(gcloud auth print-access-token)"
```

Set up once. `scripts/bootstrap-state.sh` creates the state bucket (`gcp.state_bucket`) with versioning on, and enables the Resource Manager and Budget APIs:

```bash
scripts/bootstrap-state.sh
```

```bash
scripts/tf.sh init
```

A checkout that was initialized before spec 013 (when the bucket was written into `infra/versions.tf`) needs `scripts/tf.sh init -reconfigure` once.

Change the infrastructure: review the plan, then apply exactly what it shows. Right after an API is enabled, an apply can fail with a 403 for a few minutes; run it again.

```bash
scripts/tf.sh plan -out=tfplan && scripts/tf.sh apply tfplan
```

### Cost guards (spec 007)

- **Budget (€20 here, `cost.budget_amount`):** a monthly budget on the project (`infra/budget.tf`) emails the billing account's admins and users at 50%, 90%, and 100% of actual spend.
- **Cloud Run spend cap (€18 here, `cost.spend_cap_amount`):** once Cloud Run's monthly cost passes the cap, the cap pauses the project's Cloud Run jobs and services until the next month. Nothing is deleted. Its alerts are fixed by Google at 50%, 80%, and 100%, and go to the billing admins and the project owners. Enforcement is not instant, which is why the cap sits below €20.

Create the cap, then check it:

```bash
scripts/spend-cap.sh
```

```bash
scripts/spend-cap.sh --check
```

To lift an enforced cap before the month ends, use Billing > Budgets & alerts in the console.

Checks: `scripts/check-budget.sh` confirms the budget and that Terraform has nothing to change. `scripts/check-infra-secrets.sh` confirms that the Terraform state holds no credential.

### The deployed run (spec 008)

What runs on GCP:

- **The job:** the Cloud Run job `sdd-run` in the configured region.
  - The `run` container uses the image from `infra/image.auto.tfvars`, with 2 vCPU and 8 GiB.
  - The `db` container is the test database that `database` in `config/runtime.yaml` describes, a sidecar with 1 vCPU and 1 GiB and a fresh database every execution (DEC-40). The run container starts once it accepts connections, and gets the settings under `database.env`. With no `database` section the job has only the `run` container.
  - It never retries, and has an 8-hour timeout.
  - It clones `repo.name` on `repo.branch` and runs the kit's runner, with the settings of DEC-41 set in `infra/job.tf` from `config/runtime.yaml`.
- **The secrets:** both tokens come from Secret Manager, pinned to version 1. The entrypoint strips a trailing newline from them.
- **The schedule:** Cloud Scheduler `sdd-run-hourly` calls the receiver every 6 hours, at 00:00, 06:00, 12:00, and 18:00 UTC (DEC-47; the name is from when it ran hourly); the receiver starts the job (spec 009, below).
- **The exit codes:** an execution counts as a success when the runner reports done, nothing to do, or parked; anything else fails it (DEC-28).

Deploy a change to the image: commit it, then build. `scripts/cloud-build.sh` builds the commit in Cloud Build, with the toolchain from your `config/runtime.yaml`, and writes its tag to `infra/image.auto.tfvars`. The tag names the commit, not the configuration: rebuild after you change `toolchain`. Commit that file, then review and apply:

```bash
scripts/cloud-build.sh
```

```bash
scripts/tf.sh plan -out=tfplan && scripts/tf.sh apply tfplan
```

Start a run by hand, as the schedule would (through the receiver, so it is skipped while a run is going):

```bash
gcloud scheduler jobs run sdd-run-hourly --location=europe-west1
```

`scripts/check-empty-run.sh` does the same, then checks the result. The kit's queue must be empty for it to pass.

List runs, and read one run's output (Cloud Run → Jobs → `sdd-run` in the console shows the same):

```bash
gcloud run jobs executions list --job=sdd-run --region=europe-west1
```

```bash
gcloud logging read 'resource.type="cloud_run_job" AND labels."run.googleapis.com/execution_name"="EXECUTION"' --order=asc --format='value(textPayload)'
```

Each execution's output holds the four sections above. Cloud Run stores each line that is valid JSON (the runner result, the stream and event lines) as a structured `jsonPayload` entry, and the rest as text. To read only the runner result, with its cost:

```bash
gcloud logging read 'resource.type="cloud_run_job" AND labels."run.googleapis.com/execution_name"="EXECUTION" AND jsonPayload.schema:"jsdd.auto-run/"' --format=json | jq '.[0].jsonPayload.data | {spec, outcome, pr, cost: .result.claude.cost_usd, turns: .result.claude.turns}'
```

**A stopped run** (the 8-hour timeout, or a cancel): the entrypoint stops only the Claude session, so the runner records the run as `failed`, commits, and pushes the run branch with the work done so far, with no pull request, and the four sections print; the execution ends as failed (exit 1). This has to fit in the ~10 s Cloud Run allows before the kill (DEC-45), so it is best effort. The spec's claim stays on the remote either way: free the spec with `scripts/free-spec.sh` (below, DEC-24).

Stop the scheduled runs, for example while the test bed is being changed, and start them again:

```bash
gcloud scheduler jobs pause sdd-run-hourly --location=europe-west1
```

```bash
gcloud scheduler jobs resume sdd-run-hourly --location=europe-west1
```

Probes: `scripts/tf.sh apply -var probes=true` creates one-off test jobs. `scripts/run-probes.sh sigterm|sidecar|build` runs one and prints what it measured. An apply without the variable removes them.

- `sigterm` and `sidecar` measure Cloud Run itself: the time from SIGTERM to the kill, and whether a task ends while a sidecar still runs.
- `build` runs the target's build command (`probe.build_command`) on the job's machine size, next to the configured database, and prints its exit code, wall time, and peak memory. The job exists only when the command is set.

`scripts/check-no-idle-database.sh` checks that nothing database-related exists while no run is going (spec 014): no always-on Cloud Run service besides `sdd-receiver`, and no Cloud SQL, AlloyDB, or Compute Engine instance. It exits 2 while an execution runs; run it again when the execution ends.

Checks: `scripts/check-job.sh` covers the job's shape, the pinned secrets, least-privilege IAM, and that Terraform has no changes.

### What a run leaves, and freeing a spec (spec 011)

A run's output is a branch of its own, `autopilot/<ID>-<slug>`, and usually a pull request against `main` for you to review and merge (DEC-11). The kit pushes the branch and opens the pull request; the runtime never merges, approves, or closes one.

| Outcome | Execution | Branch | Pull request |
| --- | --- | --- | --- |
| done | succeeds | every commit, and `run-result.json` saying `done` | ready for review |
| parked | succeeds | the same, `parked`, with the spec's `parked:` line | draft, saying what waits for you |
| budget (the kit's wall-time budget spent) | fails (exit 5) | the same, `budget` | draft, as for a park |
| failed (a crash, the session's dollar or turn cap, a stop) | fails | the same, `failed` | none (DEC-18) |

Commits are authored and committed by the configured bot (`bot.name` and `bot.email`; `sdd-runtime-bot` here); the session's commits also carry a `Co-Authored-By: Claude` trailer. Pull requests are opened as the owner of the git token (DEC-17).

**Freeing a spec.** After you close a run's pull request without merging it, or after a run was killed, the spec's run branch and claim stay on the remote, and the kit skips the spec. Free it from your own machine, with your own `gh` login (DEC-24). The repository is `repo.name` from `config/runtime.yaml`:

```bash
scripts/free-spec.sh 002
```

Without `--yes` it is a dry run: it lists the refs it would delete (the run branches `autopilot/<ID>-*` and `autonomous/<ID>-*`, and the claims `refs/sdd-claims/<ID>` and `<ID>-T*`) and deletes nothing. Run it again with `--yes` to delete them, all in one push:

```bash
scripts/free-spec.sh 002 --yes
```

It refuses, deleting nothing, while a run branch still has an open pull request (close it first), or when it cannot reach GitHub or the repository. It never touches `refs/sdd-claims/id-<ID>`, the ID reservation the kit makes for each spec.

`scripts/check-pr-output.sh <PR> done|parked` checks a run's pull request on `repo.name`: draft or ready as expected, against `repo.branch`, open and not approved, the bot on every commit, and the outcome on the branch.

### The receiver (specs 009 and 012)

The sweep and GitHub's push webhook go through a receiver, so that a run never starts while another is going (FR-RUN-05, DEC-22, DEC-44, DEC-46):

- **The service:** the Cloud Run service `sdd-receiver` in the configured region, at `https://sdd-receiver-<project number>.<region>.run.app`.
  - It is public (DEC-37) and checks every call itself. On `/sweep`, only a Google-signed token from `sdd-scheduler`, for the receiver's own URL, is accepted; anything else gets 401 or 403. On `/webhook`, only a valid GitHub signature for the webhook secret is accepted; anything else gets 401.
  - It scales to zero, runs at most one instance, and handles one request at a time. It runs in the gen2 execution environment.
- **What it does:** `POST /sweep` lists the job's 10 newest executions. If one has not completed (pending or running), it skips with HTTP 200. Otherwise it starts one execution.
- **The webhook:** `POST /webhook` takes the CRM's push webhook. A push to the configured branch (`repo.branch`) goes through the same check as the sweep. Any other signed delivery (GitHub's ping, run branches, tags, other events) gets HTTP 200 and starts nothing (`ignored`). GitHub never retries a failed delivery; the sweep is the safety net, so a missed push is picked up within 6 hours.
- **Its account:** `sdd-receiver` holds `run.jobsExecutor` and `run.viewer` on `sdd-run`, and `secretAccessor` on `github-webhook-secret`, and nothing else. `sdd-scheduler` holds no role; it only signs the token.
- **Its log:** one JSON line per request, with `decision` set to `started`, `skipped`, `ignored`, `rejected`, or `error`. Webhook lines also carry `event`, `ref`, and `delivery` (GitHub's `X-GitHub-Delivery` ID).

Read the receiver's decisions:

```bash
gcloud logging read 'resource.type="cloud_run_revision" AND resource.labels.service_name="sdd-receiver" AND jsonPayload.decision:*' --limit=20 --format='value(timestamp,jsonPayload.decision,jsonPayload.message)'
```

Deploy a change to the receiver: commit it, then build. `scripts/cloud-build.sh receiver` builds the commit and writes its tag to `infra/receiver-image.auto.tfvars`. Commit that file, then review and apply:

```bash
scripts/cloud-build.sh receiver
```

```bash
scripts/tf.sh plan -out=tfplan && scripts/tf.sh apply tfplan
```

#### The webhook secret and the CRM's webhook (spec 012)

The webhook secret is `github-webhook-secret` in Secret Manager. It is created outside Terraform, so its value never reaches the state (DEC-36), and it is pinned into the receiver as `WEBHOOK_SECRET`. Set it up once, after the first apply of the receiver:

```bash
scripts/webhook-secret.sh
```

Then point the CRM's push webhook at the receiver. The script uses your `gh` login, creates the hook (or resends its secret), and pings it:

```bash
scripts/github-webhook.sh
```

To rotate the secret:

1. Add a new version:

   ```bash
   openssl rand -hex 32 | tr -d '\n' | gcloud secrets versions add github-webhook-secret --data-file=-
   ```

2. Pin the new version number in `infra/receiver.tf` (`WEBHOOK_SECRET`), then review and apply.
3. Resend the secret to GitHub: `VERSION=<n> scripts/github-webhook.sh`. Deliveries in between are rejected; the next sweep (within 6 hours) covers them.

Read the CRM's recent deliveries (status code and time):

```bash
gh api repos/JoDi-27/sample-crm/hooks --jq '.[0].id' | xargs -I{} gh api 'repos/JoDi-27/sample-crm/hooks/{}/deliveries?per_page=10' --jq '.[] | "\(.delivered_at) \(.event) \(.status_code) \(.duration)s"'
```

Checks:

- `scripts/check-receiver.sh` covers the service's shape, its IAM, the schedule, and that Terraform has no changes.
- `scripts/check-sweep.sh started|skipped` fires the sweep by hand and checks the decision; the kit's queue must be empty.
- `scripts/check-webhook.sh <mode>` checks the webhook path on the deployed project: `secret`, `reject`, `hook`, `started`, `skipped`, `race`, and `cold other|main` (spec 012). `started` and `skipped` push an empty commit to the CRM's main.
- `scripts/check-reject.sh` tries four callers that must be turned away. It needs the two probe Scheduler jobs: `scripts/tf.sh apply -var receiver_probes=true` creates them, and an apply without the variable removes them.

## License

[MIT](LICENSE)
