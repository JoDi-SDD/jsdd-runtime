# Changelog

## Unreleased

Nothing is released yet. The runtime runs as one deployment against a sample repository.

- Run image: Claude Code and the jsdd plugin at pinned versions, with an entrypoint that checks the settings, clones the repository, and hands over to the kit's headless runner (specs 006, 010).
- Cost guards: a monthly budget and a Cloud Run spend cap (spec 007).
- Deployed Cloud Run job, with its secrets pinned from Secret Manager (spec 008).
- Receiver: a scheduled sweep and GitHub's push webhook start a run unless one is going (specs 009, 012).
- A run pushes a branch and opens a pull request (spec 011).
- One configuration file for everything specific to a deployment, with no defaults in code (spec 013).
- The target's toolchain, test database, and build command come from the configuration (spec 014).
