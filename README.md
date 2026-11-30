<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/banner-dark.svg">
  <img src=".github/assets/banner-light.svg" alt="jsdd-runtime: A cloud runtime for JoDi-SDD, the spec-driven development kit." width="100%">
</picture>

# jsdd-runtime

A cloud runtime for [JoDi-SDD](https://github.com/JoDi-SDD/JoDi-SDD), the spec-driven development kit.

The kit can take a spec you wrote and approved through plan, implement, and verify with nobody at the keyboard. That still needs a machine: a laptop left open, with a session someone has to start. jsdd-runtime is that machine, in the cloud. You push a spec, and a pull request comes back for you to review.

```
GitHub push ──webhook──► receiver ──┐
                     (sleeps when    ├──► starts one run, if none is going
6-hourly sweep ─────────  idle)  ───┘

┌────────────────────── one run ────────────────────┐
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

> **Early, and built for one deployment.** It runs today on Google Cloud against a sample repository. You can point it at your own project and repository, but nothing is released or packaged, a deployment from scratch has not been replayed end to end, and names and settings may still change. Feedback and issues are welcome.

## What you get

- **A pull request for each spec.** A run works on a branch of its own and opens a pull request: ready for review when the work is done, a draft that says what it needs from you when it is parked.
- **Runs that start themselves.** A push to the configured branch starts a run within seconds. A sweep every 6 hours picks up anything a webhook missed.
- **One run at a time.** A small receiver starts a run only when none is going, so two runs never work on the same repository at once.
- **You stay at the decision points.** You write the spec, and you review and merge the result. The runtime never merges, approves, or closes a pull request.
- **Bounded cost.** Everything scales to zero between runs. A monthly budget alerts you, a Cloud Run spend cap pauses the runtime when it is passed, and each run has a cap on Claude spend and turns.
- **No state outside git.** What is claimed, in progress, and done lives in the repository. There is no database to run or back up.
- **One configuration file.** The project, repository, model, caps, and the target's toolchain and test database are set in `config/runtime.yaml`. Tokens live only in Secret Manager.

## How it relates to the kit

The kit decides; the runtime only runs it. The runtime:

- installs a pinned kit release into its image and uses it only through `jsdd` and the shipped skills;
- never picks, orders, or edits specs: which spec is built, every build step, the claims, and the pull request are the kit's;
- adds no workflow logic of its own. If it needs something the kit doesn't expose, that is a change to the kit first, then a new pin here.

So a run in the cloud does what `/jsdd:auto` does on your machine, with the same skills and the same checks.

## Requirements

- A Google Cloud project with billing. One runtime serves one repository, in one project.
- A GitHub repository set up for the kit (`jsdd init`), with autopilot mode, remote claims, and a test command.
- A Claude setup token (`claude setup-token`) and a fine-grained GitHub token for that repository.
- On your machine: Google Cloud CLI, Terraform, Docker, `gh`, `jq`, and mikefarah's `yq` 4.

## Deploy your own

[docs/operating.md](docs/operating.md) has every command. In short:

1. Copy `config/runtime.example.yaml` to `config/runtime.yaml` and fill it in ([Configure a runtime](docs/operating.md#configure-a-runtime)).
2. Create the Terraform state bucket and the three secrets ([Secrets](docs/operating.md#secrets)).
3. Build the two images with Cloud Build and apply the Terraform ([First deployment](docs/operating.md#first-deployment)).
4. Create the spend cap and point the repository's push webhook at the receiver.
5. Push a spec that is ready for autopilot. The run's pull request arrives when it ends.

To try one run without deploying anything, build the image and [run it locally](docs/operating.md#run-it-locally) with Docker.

## What a run leaves

| Outcome | Pull request |
| --- | --- |
| Done | Ready for review |
| Parked: something only you can decide | Draft, saying what waits for you |
| Budget spent | Draft, as for a park |
| Failed | None; the branch holds the work so far |

The run's logs, with the result, cost, and turns, are in Cloud Logging ([Logs and exit codes](docs/operating.md#logs-and-exit-codes)).

## Documentation

| Document | What |
| --- | --- |
| [docs/operating.md](docs/operating.md) | Configure, deploy, run locally, read runs, free a spec, rotate secrets, and the checks |
| [docs/intent.md](docs/intent.md) | What this is for, and its three principles |
| [docs/requirements.md](docs/requirements.md) and [docs/decisions.md](docs/decisions.md) | The requirements, and the decisions (`DEC-nn`) the code and docs cite |
| [PLAN.md](PLAN.md) and [BACKLOG.md](BACKLOG.md) | The roadmap, and what is open |
| [CHANGELOG.md](CHANGELOG.md) | What changed |

The runtime is built with the kit it runs: every piece of work is a spec in [specs/](specs/).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the layout, building the image, and running the tests. Report a vulnerability privately, as [SECURITY.md](SECURITY.md) describes.

## License

[MIT](LICENSE)
