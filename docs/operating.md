# Operating a runtime

How to configure, deploy, run, and check one runtime. The [README](../README.md) has the overview; [CONTRIBUTING.md](../CONTRIBUTING.md) covers building and testing the code.

- [Before you start](#before-you-start)
- [Configure a runtime](#configure-a-runtime)
- [Secrets](#secrets)
- [The target repository](#the-target-repository)
- [First deployment](#first-deployment)
- [Run it locally](#run-it-locally)
- [Logs and exit codes](#logs-and-exit-codes)
- [Infrastructure](#infrastructure)
- [Cost guards](#cost-guards)
- [The deployed run](#the-deployed-run)
- [What a run leaves, and freeing a spec](#what-a-run-leaves-and-freeing-a-spec)
- [The receiver](#the-receiver)

Resources, image tags, and log headers are named `sdd-runtime`, `sdd-run`, `sdd-receiver`, and so on. That is the product's earlier name, kept because deployed resources and the checks rely on it.

## Before you start

You need:

- A Google Cloud project with billing, and Billing Account Administrator on its billing account.
- Google Cloud CLI 592 or newer, Terraform 1.17, jq 1.7, and mikefarah's `yq` 4 (the versions this was set up with). Every script reads the configuration with `yq`.
- Docker, for local builds and runs.
- The GitHub CLI (`gh`), signed in as someone who can manage the target repository's webhooks.

```bash
brew install yq jq gh
```

```bash
brew tap hashicorp/tap && brew install hashicorp/tap/terraform
```

Sign in to Google Cloud:

```bash
gcloud auth login && gcloud auth application-default login
```

If you skip the application-default login, `scripts/tf.sh` and the check scripts use your gcloud token instead. To give Terraform that token yourself for a shell session (it lasts about an hour):

```bash
export GOOGLE_OAUTH_ACCESS_TOKEN="$(gcloud auth print-access-token)"
```

The `gcloud` and `gh` commands in this document take the project, region, and repository from three shell variables. Once `config/runtime.yaml` exists (next section), set them in the shell you work in:

```bash
export CLOUDSDK_CORE_PROJECT="$(yq .gcp.project config/runtime.yaml)" REGION="$(yq .gcp.region config/runtime.yaml)" REPO="$(yq .repo.name config/runtime.yaml)"
```

The scripts in `scripts/` don't need them: they read the configuration themselves.

## Configure a runtime

Everything specific to one deployment lives in one file, `config/runtime.yaml` (spec 013, DEC-48). It is local to your deployment and git ignores it; the repository carries only the template. Terraform (through `scripts/tf.sh`), every script, and the job's settings read it, and none has a default of its own: a missing or empty setting stops the tool before it acts, with exit 78 and `missing setting: <key>`. The file holds no secrets; the tokens stay in Secret Manager.

Copy the template and fill in every key:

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

Keep a copy of your `config/runtime.yaml` somewhere safe: git does not track it.

`SDD_CONFIG` points every tool at another file, for example `SDD_CONFIG=/path/to/other.yaml scripts/tf.sh plan`. The tests use it with `tests/fixtures/other-runtime.yaml`.

## Secrets

A runtime holds three secrets, all in Secret Manager in the configured project. They are created outside Terraform, so their values never reach its state (DEC-36). Never put one in `config/runtime.yaml`, a Terraform variable, or a commit.

| Secret | What | Made by |
| --- | --- | --- |
| `claude-oauth-token` | A Claude setup token, from `claude setup-token` | you, below |
| `github-token` | A fine-grained personal access token for the target repository only: Contents read and write, Pull requests read and write (DEC-25). Pull requests are opened as its owner | you, below |
| `github-webhook-secret` | The secret GitHub signs webhook deliveries with | `scripts/webhook-secret.sh` |

Enable Secret Manager, then create the two tokens. Each command reads the value from the terminal: paste the token, press Enter, then Ctrl-D. This keeps the token out of your shell history, and the entrypoint strips the trailing newline.

```bash
gcloud services enable secretmanager.googleapis.com
```

```bash
gcloud secrets create claude-oauth-token --replication-policy=automatic --data-file=-
```

```bash
gcloud secrets create github-token --replication-policy=automatic --data-file=-
```

Create the webhook secret (32 random bytes; the script never prints it, and refuses to run if the secret exists):

```bash
scripts/webhook-secret.sh
```

The job and the receiver pin each secret to a version, starting at 1. To replace a token, add a new version with `gcloud secrets versions add <name> --data-file=-`, pin its number (`run_secrets` in `infra/job.tf`), then review and apply. [The webhook secret](#the-webhook-secret-and-the-repositorys-webhook) has one more step.

## The target repository

The repository in `repo.name` must be set up for the kit before a run can do anything:

- `jsdd init` done, and a committed `specs/jsdd.yml` with `modes: [manual, autopilot]` and `claims: remote` (DEC-21, DEC-27).
- A test command: `test_command` in `specs/jsdd.yml`, or the constitution's `Test command:` line. The kit runs the whole suite before a feature closes or its pull request leaves draft.

A run takes the first spec in the kit's autopilot queue (`jsdd auto queue`). If none is ready, the runner exits 3 and the run ends in seconds.

## First deployment

> This order has not been replayed from start to finish on a fresh project: the first deployment was built up one spec at a time. Each step is a command the sections below describe; expect to adjust the staged apply in step 4.

1. Write `config/runtime.yaml` ([Configure a runtime](#configure-a-runtime)) and set the three shell variables.
2. Create the state bucket and initialize Terraform ([Infrastructure](#infrastructure)):

   ```bash
   scripts/bootstrap-state.sh && scripts/tf.sh init
   ```

3. Create the three [secrets](#secrets). Terraform looks them up, so they must exist before the first plan.
4. Create the registry and the build account first, because the job and the receiver need their images to exist:

   ```bash
   scripts/tf.sh plan -out=tfplan \
     -target=google_artifact_registry_repository_iam_member.build_writer \
     -target=google_storage_bucket_iam_member.build_src_reader \
     -target=google_project_iam_member.build_logs
   ```

   ```bash
   scripts/tf.sh apply tfplan
   ```

5. Build both images. Each build needs a clean working tree and writes its tag to a file in `infra/`, replacing the tag this repository carries; commit the file before the next build.

   ```bash
   scripts/cloud-build.sh
   ```

   ```bash
   scripts/cloud-build.sh receiver
   ```

6. Review and apply everything:

   ```bash
   scripts/tf.sh plan -out=tfplan && scripts/tf.sh apply tfplan
   ```

7. Create the Cloud Run spend cap ([Cost guards](#cost-guards)):

   ```bash
   scripts/spend-cap.sh
   ```

8. Point the target repository's push webhook at the receiver:

   ```bash
   scripts/github-webhook.sh
   ```

9. Check the result: `scripts/check-budget.sh`, `scripts/check-job.sh`, `scripts/check-receiver.sh`, and `scripts/check-infra-secrets.sh`. They read the deployed project and change nothing.

## Run it locally

One run in a local container, against the real repository, with real tokens. Build the image first (`scripts/build-image.sh`; see [CONTRIBUTING.md](../CONTRIBUTING.md)).

The container takes nine settings from its environment (DEC-41). It exits 78 if any is missing, naming it. On GCP, Terraform sets them from `config/runtime.yaml`:

| Variable | Value |
| --- | --- |
| `REPO_URL` | Clone URL, for example `https://github.com/my-org/my-repo.git` |
| `REPO_BRANCH` | Branch to clone and work from, for example `main` |
| `CLAUDE_CODE_OAUTH_TOKEN` | The Claude setup token (secret) |
| `GH_TOKEN` | The GitHub token (secret) |
| `CLAUDE_MODEL` | For example `claude-sonnet-5-5` (DEC-33) |
| `MAX_BUDGET_USD` | Claude spend cap for the session, for example `5` (DEC-20) |
| `MAX_TURNS` | Turn cap, for example `500` (DEC-20) |
| `BOT_NAME` | Git author and committer name of the run's commits (DEC-17), for example `my-runtime-bot` |
| `BOT_EMAIL` | The bot's email, for example `my-runtime-bot@users.noreply.github.com` |

Read the two tokens from Secret Manager into a temporary env file outside the repository, and never commit it. Run this in the same shell as the `docker run` below, so the `trap` deletes the file when the shell exits:

```bash
umask 077; secrets=$(mktemp); trap 'rm -f "$secrets"' EXIT
printf 'CLAUDE_CODE_OAUTH_TOKEN=%s\nGH_TOKEN=%s\n' \
  "$(gcloud secrets versions access latest --secret=claude-oauth-token)" \
  "$(gcloud secrets versions access latest --secret=github-token)" >"$secrets"
```

Then run once:

```bash
docker run --rm --env-file "$secrets" \
  -e REPO_URL="https://github.com/$REPO.git" -e REPO_BRANCH=main \
  -e CLAUDE_MODEL=claude-sonnet-5-5 -e MAX_BUDGET_USD=3 -e MAX_TURNS=200 \
  -e BOT_NAME=my-runtime-bot -e BOT_EMAIL=my-runtime-bot@users.noreply.github.com \
  sdd-runtime:dev
```

The caps here (`MAX_BUDGET_USD=3`, `MAX_TURNS=200`) are low on purpose, for a one-spec try. The job uses `run.max_budget_usd` and `run.max_turns` from `config/runtime.yaml`.

### A target that needs a database

A target whose tests need PostgreSQL gets one on a shared Docker network. On GCP this is the sidecar that `database` in `config/runtime.yaml` describes (DEC-40), and the run gets the settings under `database.env`; locally you pass them yourself, under the names your target reads. This example's target reads `DB_URL`, `DB_USERNAME`, and `DB_PASSWORD`:

```bash
docker network create sdd-local
```

```bash
docker run -d --rm --name sdd-pg --network sdd-local \
  -e POSTGRES_DB=app -e POSTGRES_USER=app -e POSTGRES_PASSWORD=app postgres:18-alpine
```

Add the network and the database settings to the run:

```bash
docker run --rm --network sdd-local --env-file "$secrets" \
  -e REPO_URL="https://github.com/$REPO.git" -e REPO_BRANCH=main \
  -e CLAUDE_MODEL=claude-sonnet-5-5 -e MAX_BUDGET_USD=3 -e MAX_TURNS=200 \
  -e BOT_NAME=my-runtime-bot -e BOT_EMAIL=my-runtime-bot@users.noreply.github.com \
  -e DB_URL=jdbc:postgresql://sdd-pg:5432/app -e DB_USERNAME=app -e DB_PASSWORD=app \
  sdd-runtime:dev
```

## Logs and exit codes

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

## Infrastructure

Everything on GCP lives in the configured project and is described in `infra/` as Terraform (DEC-39). Run Terraform only through `scripts/tf.sh`: it passes the settings from `config/runtime.yaml`, the state bucket, and a gcloud access token. There are three exceptions, each made by a script or a command you can run again:

- the state bucket, which must exist before Terraform starts;
- the [secrets](#secrets), whose values must stay out of the state;
- the Cloud Run spend cap, which Terraform can't create yet (DEC-42).

Set up once. `scripts/bootstrap-state.sh` creates the state bucket (`gcp.state_bucket`) with versioning on, and enables the Resource Manager and Budget APIs:

```bash
scripts/bootstrap-state.sh
```

```bash
scripts/tf.sh init
```

Change the infrastructure: review the plan, then apply exactly what it shows. Right after an API is enabled, an apply can fail with a 403 for a few minutes; run it again.

```bash
scripts/tf.sh plan -out=tfplan && scripts/tf.sh apply tfplan
```

## Cost guards

Two guards cover the cloud bill (spec 007). Claude usage is capped separately, per run, by `run.max_budget_usd` and `run.max_turns`.

- **Budget (`cost.budget_amount`):** a monthly budget on the project (`infra/budget.tf`) emails the billing account's admins and users at 50%, 90%, and 100% of actual spend.
- **Cloud Run spend cap (`cost.spend_cap_amount`):** once Cloud Run's monthly cost passes the cap, the cap pauses the project's Cloud Run jobs and services until the next month. Nothing is deleted. Its alerts are fixed by Google at 50%, 80%, and 100%, and go to the billing admins and the project owners. Enforcement is not instant, which is why the cap sits below the budget (€18 under €20 in the first deployment).

Create the cap, then check it:

```bash
scripts/spend-cap.sh
```

```bash
scripts/spend-cap.sh --check
```

To lift an enforced cap before the month ends, use Billing > Budgets & alerts in the console.

Checks: `scripts/check-budget.sh` confirms the budget and that Terraform has nothing to change. `scripts/check-infra-secrets.sh` confirms that the Terraform state holds no credential.

## The deployed run

What runs on GCP (spec 008):

- **The job:** the Cloud Run job `sdd-run` in the configured region.
  - The `run` container uses the image from `infra/image.auto.tfvars`, with 2 vCPU and 8 GiB.
  - The `db` container is the test database that `database` in `config/runtime.yaml` describes, a sidecar with 1 vCPU and 1 GiB and a fresh database every execution (DEC-40). The run container starts once it accepts connections, and gets the settings under `database.env`. With no `database` section the job has only the `run` container.
  - It never retries, and has an 8-hour timeout.
  - It clones `repo.name` on `repo.branch` and runs the kit's runner, with the settings of DEC-41 set in `infra/job.tf` from `config/runtime.yaml`.
- **The secrets:** both tokens come from Secret Manager, each pinned to a version. The entrypoint strips a trailing newline from them.
- **The schedule:** Cloud Scheduler `sdd-run-hourly` calls the receiver every 6 hours, at 00:00, 06:00, 12:00, and 18:00 UTC, despite its name (DEC-47); the receiver starts the job ([below](#the-receiver)).
- **The exit codes:** an execution counts as a success when the runner reports done, nothing to do, or parked; anything else fails it (DEC-28).

### Deploy a change to the image

Commit the change, then build. `scripts/cloud-build.sh` builds the commit in Cloud Build, with the toolchain from your `config/runtime.yaml`, and writes its tag to `infra/image.auto.tfvars`. The tag names the commit, not the configuration: rebuild after you change `toolchain`. Commit that file, then review and apply:

```bash
scripts/cloud-build.sh
```

```bash
scripts/tf.sh plan -out=tfplan && scripts/tf.sh apply tfplan
```

### Start, list, and read runs

Start a run by hand, as the schedule would (through the receiver, so it is skipped while a run is going):

```bash
gcloud scheduler jobs run sdd-run-hourly --location="$REGION"
```

`scripts/check-empty-run.sh` does the same, then checks the result. The kit's queue must be empty for it to pass.

List runs, and read one run's output (Cloud Run → Jobs → `sdd-run` in the console shows the same). Replace `EXECUTION` with the execution's name:

```bash
gcloud run jobs executions list --job=sdd-run --region="$REGION"
```

```bash
gcloud logging read \
  'resource.type="cloud_run_job" AND labels."run.googleapis.com/execution_name"="EXECUTION"' \
  --order=asc --format='value(textPayload)'
```

Each execution's output holds the [four sections](#logs-and-exit-codes). Cloud Run stores each line that is valid JSON (the runner result, the stream and event lines) as a structured `jsonPayload` entry, and the rest as text. To read only the runner result, with its cost:

```bash
gcloud logging read \
  'resource.type="cloud_run_job" AND labels."run.googleapis.com/execution_name"="EXECUTION" AND jsonPayload.schema:"jsdd.auto-run/"' \
  --format=json |
  jq '.[0].jsonPayload.data | {spec, outcome, pr, cost: .result.claude.cost_usd, turns: .result.claude.turns}'
```

### A stopped run

On the 8-hour timeout or a cancel, the entrypoint stops only the Claude session, so the runner records the run as `failed`, commits, and pushes the run branch with the work done so far, with no pull request, and the four sections print; the execution ends as failed (exit 1). This has to fit in the ~10 s Cloud Run allows before the kill (DEC-45), so it is best effort. The spec's claim stays on the remote either way: free the spec with `scripts/free-spec.sh` ([below](#what-a-run-leaves-and-freeing-a-spec), DEC-24).

### Pause the schedule

Stop the scheduled runs, for example while the target repository is being changed, and start them again:

```bash
gcloud scheduler jobs pause sdd-run-hourly --location="$REGION"
```

```bash
gcloud scheduler jobs resume sdd-run-hourly --location="$REGION"
```

### Probes and checks

`scripts/tf.sh apply -var probes=true` creates one-off test jobs. `scripts/run-probes.sh sigterm|sidecar|build` runs one and prints what it measured. An apply without the variable removes them.

- `sigterm` and `sidecar` measure Cloud Run itself: the time from SIGTERM to the kill, and whether a task ends while a sidecar still runs.
- `build` runs the target's build command (`probe.build_command`) on the job's machine size, next to the configured database, and prints its exit code, wall time, and peak memory. The job exists only when the command is set.

`scripts/check-no-idle-database.sh` checks that nothing database-related exists while no run is going (spec 014): no always-on Cloud Run service besides `sdd-receiver`, and no Cloud SQL, AlloyDB, or Compute Engine instance. It exits 2 while an execution runs; run it again when the execution ends.

`scripts/check-job.sh` covers the job's shape, the pinned secrets, least-privilege IAM, and that Terraform has no changes.

## What a run leaves, and freeing a spec

A run's output is a branch of its own, `autopilot/<ID>-<slug>`, and usually a pull request against `repo.branch` for you to review and merge (spec 011, DEC-11). The kit pushes the branch and opens the pull request; the runtime never merges, approves, or closes one.

| Outcome | Execution | Branch | Pull request |
| --- | --- | --- | --- |
| done | succeeds | every commit, and `run-result.json` saying `done` | ready for review |
| parked | succeeds | the same, `parked`, with the spec's `parked:` line | draft, saying what waits for you |
| budget (the kit's wall-time budget spent) | fails (exit 5) | the same, `budget` | draft, as for a park |
| failed (a crash, the session's dollar or turn cap, a stop) | fails | the same, `failed` | none (DEC-18) |

Commits are authored and committed by the configured bot (`bot.name` and `bot.email`); the session's commits also carry a `Co-Authored-By: Claude` trailer. Pull requests are opened as the owner of the GitHub token (DEC-17).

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

## The receiver

The sweep and GitHub's push webhook go through a receiver, so that a run never starts while another is going (specs 009 and 012; FR-RUN-05, DEC-22, DEC-44, DEC-46):

- **The service:** the Cloud Run service `sdd-receiver` in the configured region, at `https://sdd-receiver-<project number>.<region>.run.app`.
  - It is public (DEC-37) and checks every call itself. On `/sweep`, only a Google-signed token from `sdd-scheduler`, for the receiver's own URL, is accepted; anything else gets 401 or 403. On `/webhook`, only a valid GitHub signature for the webhook secret is accepted; anything else gets 401.
  - It scales to zero, runs at most one instance, and handles one request at a time. It runs in the gen2 execution environment.
- **What it does:** `POST /sweep` lists the job's 10 newest executions. If one has not completed (pending or running), it skips with HTTP 200. Otherwise it starts one execution.
- **The webhook:** `POST /webhook` takes the target repository's push webhook. A push to the configured branch (`repo.branch`) goes through the same check as the sweep. Any other signed delivery (GitHub's ping, run branches, tags, other events) gets HTTP 200 and starts nothing (`ignored`). GitHub never retries a failed delivery; the sweep is the safety net, so a missed push is picked up within 6 hours.
- **Its account:** `sdd-receiver` holds `run.jobsExecutor` and `run.viewer` on `sdd-run`, and `secretAccessor` on `github-webhook-secret`, and nothing else. `sdd-scheduler` holds no role; it only signs the token.
- **Its log:** one JSON line per request, with `decision` set to `started`, `skipped`, `ignored`, `rejected`, or `error`. Webhook lines also carry `event`, `ref`, and `delivery` (GitHub's `X-GitHub-Delivery` ID).

Read the receiver's decisions:

```bash
gcloud logging read \
  'resource.type="cloud_run_revision" AND resource.labels.service_name="sdd-receiver" AND jsonPayload.decision:*' \
  --limit=20 --format='value(timestamp,jsonPayload.decision,jsonPayload.message)'
```

Deploy a change to the receiver: commit it, then build. `scripts/cloud-build.sh receiver` builds the commit and writes its tag to `infra/receiver-image.auto.tfvars`. Commit that file, then review and apply:

```bash
scripts/cloud-build.sh receiver
```

```bash
scripts/tf.sh plan -out=tfplan && scripts/tf.sh apply tfplan
```

### The webhook secret and the repository's webhook

The webhook secret is `github-webhook-secret` in Secret Manager (spec 012). It is created outside Terraform, so its value never reaches the state (DEC-36), and it is pinned into the receiver as `WEBHOOK_SECRET`. Create it once, before the receiver is first applied:

```bash
scripts/webhook-secret.sh
```

Once the receiver is deployed, point the target repository's push webhook at it. The script uses your `gh` login, creates the hook (or resends its secret), and pings it:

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

Read the repository's recent deliveries (status code and time):

```bash
gh api "repos/$REPO/hooks" --jq '.[0].id' |
  xargs -I{} gh api "repos/$REPO/hooks/{}/deliveries?per_page=10" \
    --jq '.[] | "\(.delivered_at) \(.event) \(.status_code) \(.duration)s"'
```

### Receiver checks

These act on the deployed project, and some push to the target repository:

- `scripts/check-receiver.sh` covers the service's shape, its IAM, the schedule, and that Terraform has no changes.
- `scripts/check-sweep.sh started|skipped` fires the sweep by hand and checks the decision; the kit's queue must be empty.
- `scripts/check-webhook.sh <mode>` checks the webhook path: `secret`, `reject`, `hook`, `started`, `skipped`, `race`, and `cold other|main` (spec 012). `started` and `skipped` push an empty commit to the configured branch.
- `scripts/check-reject.sh` tries four callers that must be turned away. It needs the two probe Scheduler jobs: `scripts/tf.sh apply -var receiver_probes=true` creates them, and an apply without the variable removes them.
