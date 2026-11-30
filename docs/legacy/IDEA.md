# sdd-runtime — core idea

A cloud-native runtime for the [jsdd kit](https://github.com/JoDi-SDD/JoDi-SDD): a remote
deployment where the kit builds work on its own, without a developer's laptop in the loop.

The runtime picks up work that is ready to build — **backlog items** or **specs that are
not yet implemented** — and drives it through the jsdd lifecycle
(specify → plan → implement → verify) headlessly.

## Shape

**One pod per project.** Each pod is a self-contained build environment for a single
repository:

1. **Git checkout** — the project's repo is cloned into the pod on start, and the pod works
   on branches and pushes its results back (commits / PRs).
2. **Claude Code** — installed in the image and run non-interactively with `claude -p`,
   authenticated with a setup token (`claude setup-token`) injected as a secret.
3. **jsdd plugin** — installed in the project (project-scoped via `.claude/settings.json`),
   so the pod uses the same skills and agents a developer would.
4. **Conductor app** — a lightweight process that leads the build. It reads the project's
   state (`specs/`, `PLAN.md`, `BACKLOG.md`), decides what to build next, and invokes
   `claude -p` with the right `/jsdd:*` skill for each step, checking the result on disk
   before moving on.

```
┌──────────────── pod (project X) ────────────────┐
│  conductor app ──► claude -p "/jsdd:<step> …"   │
│       │                     │                   │
│       ▼                     ▼                   │
│  reads specs/, PLAN.md   edits the git checkout │
│  BACKLOG.md, status      (jsdd plugin loaded)   │
│                             │                   │
│                             ▼                   │
│                    commits / branch / PR ──► remote
└─────────────────────────────────────────────────┘
```

## Why

- Run the kit's build loop unattended, in parallel across projects.
- Keep humans at the decision points (spec approval, plan review, verification gaps)
  instead of babysitting every step.
- Ties into the kit's roadmapped **autonomous mode** (no per-step approval) — this runtime
  is where that mode would actually execute.

## Dogfooding

This repo is itself developed with jsdd. The plugin is already installed here;
`/jsdd:init` has deliberately **not** been run yet — that happens in a dedicated session.

## v0 decisions (2026-11-09) — goal: functional tonight

Simplest thing that works; add complexity later.

- **Cloud runtime: GCP.**
- **Per-runtime repo config** — each runtime is configured with exactly one repo (URL, branch,
  credentials). No multi-repo control plane.
- **Lightweight app + cron** — a small app that a cron job runs periodically; each tick it
  scans for **unclaimed specs** and drives one through the flow. (Answers *trigger model*:
  scheduled polling, not webhooks.)
- **Happy path only** — no retries, failure recovery, or edge cases yet.
- **Follow the jsdd flow** — specify → plan → implement → verify via `/jsdd:*` skills,
  unchanged.
- **Autonomous from draft onwards** — a new jsdd mode (built in the kit) runs without
  human approvals once a spec is drafted: the runtime picks up drafted specs and runs
  plan → implement → verify with no questions. Writing the spec stays with a human.
- **Minimize cloud cost** — stay inside GCP free tiers where possible: scale-to-zero only
  (Cloud Run Job + Cloud Scheduler, no GKE / always-on VM / database), state lives in git,
  the "nothing to do" tick exits in seconds, budget alert on the project.

Still open for v0, to settle in `/jsdd:init`: how a spec is "claimed" (status field, branch,
lock file?), which GCP service runs the cron (Cloud Run Job + Cloud Scheduler is the obvious
fit), and what the run outputs (branch + PR per spec?).

## Open questions (for `/jsdd:init`)

- **Trigger model:** does the conductor poll the repo, react to webhooks, or get jobs from
  a central control plane? Long-lived pod vs. job-per-build?
- **Human checkpoints:** where does the conductor stop and wait for a person (spec approval,
  plan approval, verify gaps), and how is that surfaced (PR comments, issues, a UI)?
- **What counts as "ready to build":** which backlog items / spec statuses the conductor is
  allowed to pick up on its own.
- **Output contract:** one branch + PR per spec? Who merges?
- **Secrets & isolation:** setup token handling, git credentials, network egress, resource
  limits per pod.
- **Orchestration target:** plain Kubernetes manifests, Helm, an operator with a `Project`
  CRD, or something lighter to start (single container on any runtime).
- **Conductor stack:** language/runtime for the app, and how it parses `claude -p` output
  (`--output-format json` / `stream-json`).
- **Observability:** logs, transcripts, cost/usage per project and per spec.
- **Concurrency:** one build at a time per pod, or several specs in parallel worktrees?
