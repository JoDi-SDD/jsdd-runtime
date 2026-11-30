# Intent

> What we are building, for whom, and why: the short version. When a requirement, design, or decision conflicts with this file, either this file is wrong or the other thing is; resolve it, don't ignore it.

## The product in one sentence

A cloud runtime for the [jsdd kit](https://github.com/JoDi-SDD/JoDi-SDD) that picks up drafted specs in a repository and drives them through plan → implement → verify headlessly with `claude -p`, pushing the results back to git, with no developer laptop in the loop.

## Who it is for

Developers who build with jsdd and want their drafted specs built unattended. The first version runs on the author's own repositories, with a sample CRM repository as the test bed; packaging it for any jsdd user comes after.

## Why it should exist

- Run the kit's build loop unattended, and in parallel across projects (one runtime per repository).
- Keep humans at the decision points (writing the spec, reviewing and merging the result) instead of babysitting every step.
- The kit has **autopilot** and **autonomous** modes (no per-step approval once a spec is drafted) and a headless runner for them (`jsdd auto run`, with its `cloud` profile). They need somewhere to execute; this runtime is it.

## What we are building

One runtime per repository. Each run:

1. Clones the configured repository (URL, branch, credentials) into a fresh container.
2. Starts the kit's headless runner, `SDD_PROFILE=cloud jsdd auto run`, with Claude Code and the jsdd plugin baked into the image and a setup token injected as a secret.
3. The runner does the work the kit owns: it picks the next ready spec from the kit's queue, runs `/jsdd:auto` with `claude -p`, records how the run ended in `run-result.json`, and exits with a code that says what happened. A thin **entrypoint** around it only sets up the clone, credentials, and logs.
4. The work goes back to the remote: `/jsdd:auto` pushes a branch and opens a pull request, and the runner pushes the branch even when the session failed.

A push to the repository starts a run within seconds: GitHub sends a webhook to a small **receiver** that wakes only when called, and it starts the run. A scheduled sweep every 6 hours starts a run as well, as a safety net. A run with nothing to do exits in seconds.

```
GitHub push ──webhook──► receiver ──┐
                     (sleeps when    ├──► starts one run, if none is going
6-hourly sweep ─────────  idle)  ───┘
```

```
┌───────────────── run (project X) ─────────────────┐
│  entrypoint: clone, credentials, logs             │
│       │                                           │
│       ▼                                           │
│  jsdd auto run (kit) ──► claude -p "/jsdd:auto"   │
│   picks from the kit's      edits the checkout    │
│   queue, records the        (jsdd plugin loaded)  │
│   result, exits with            │                 │
│   the outcome                   ▼                 │
│                     commits / branch / PR ──► remote
└───────────────────────────────────────────────────┘
```

## Principles

1. **State lives in git.** The repository is the only source of truth: what is claimed, in progress, and done is read from and written to the repo. No database.
2. **The kit decides; the runtime only runs it.** The jsdd kit dictates how the work goes: which specs are ready, in what order, dependencies, claims, and every build step through its `/jsdd:*` skills, the same ones a developer uses. The runtime is only the environment: it triggers runs, provides containers, secrets, and capacity, and pushes the results. It adds no build or workflow logic that bypasses, forks, or second-guesses the kit; what it is missing, it asks the kit to add.
3. **Cheap, not free at any cost.** Cloud infrastructure stays under €20 a month. Within that, prefer the design that reacts faster or is simpler to run over squeezing into free tiers, and keep anything that sits idle scaled to zero.

## What success looks like

In a year, jsdd-runtime is a documented, deployable runtime that other jsdd users run on their own repositories: they write a spec, and a reviewed-ready pull request comes back without them touching a laptop.

## Not now

- A multi-repository control plane: each runtime serves exactly one repository.
- Retries, failure recovery, and edge cases beyond the happy path.
- Kubernetes, GKE, or an always-on server: the receiver and the runs only exist while there is work.
- A UI.
- Packaging and setup docs for other users (after the first version).

## First version

See [PLAN.md](../PLAN.md) Phases 0 and 1. Goal: functional against the sample CRM test-bed repository, on GCP, as fast as possible (the target was the night of 2026-11-09).
