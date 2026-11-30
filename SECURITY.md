# Security

The runtime runs Claude Code unattended, with permission prompts off, on a clone of the configured repository, holding a Claude token and a GitHub token that can push branches and open pull requests there. It also deploys a public endpoint, the receiver, which starts runs. A bug in the entrypoint, the receiver, or the Terraform could leak a token, start runs for a caller who should be turned away, or widen what a run can reach.

## Reporting a vulnerability

Please report it privately through [GitHub's security advisories](https://github.com/JoDi-SDD/jsdd-runtime/security/advisories/new), not as a public issue. Include what an attacker controls (a request to the receiver, a file or a commit in the target repository, a setting), what it leads to, and the steps to reproduce.

You'll get a reply within a week. The advisory is published once the fix is on `main`.

A problem in the kit itself (the `jsdd` rules, skills, or hooks) belongs in [the kit's repository](https://github.com/JoDi-SDD/JoDi-SDD/security/policy).

## Supported versions

Nothing is released yet: only `main` gets fixes.

## Your own deployment

The tokens live only in Secret Manager; never put them in `config/runtime.yaml`, Terraform variables, or a commit. If one leaks, revoke it at its issuer first, then add a new secret version and pin it (README, "The webhook secret and the CRM's webhook", shows the steps for the webhook secret).
