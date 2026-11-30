---
id: 013
title: "Runtime configuration file"
type: feature
status: done
phase: 2
depends_on: []
refs: ["BACKLOG: Next / Package for other jsdd users: config template, setup docs, one-command deploy", "DEC-02", "DEC-41", "FR-CFG-01", "FR-CFG-04", "FR-OUT-01", "NFR-COST-01", "NFR-COST-02"]
updated: 2026-11-27
---

# 013 · Runtime configuration file

## Problem

The runtime was built around one deployment: the CRM test bed (`JoDi-27/sample-crm`, branch `main`) in the GCP project `sdd-runtime` in `europe-west1`, billed to one billing account. Those values are written straight into the Terraform files and the state backend, and repeated as fallbacks in every build, deploy, setup, and check script and in the tests. Pointing the runtime at another repository or another GCP project today means hunting through a dozen files, and a missed one silently keeps acting on the old deployment.

The owner wants the runtime to be target-agnostic: everything specific to one deployment becomes configuration. This spec makes one committed configuration file the single place those values live, and removes them from code. It is the first half of the BACKLOG item "Package for other jsdd users". Spec 014 moves the target's toolchain and test database into the same file.

It refines FR-CFG-01 (one repository per runtime, which DEC-02 keeps) and adds FR-CFG-04 (one committed file, no defaults in code).

## Scope

**In:**

- One configuration file, committed to the repository, holding every non-secret setting specific to one deployment:
  - the GCP project, its billing account, and the region;
  - the Terraform state bucket;
  - the target repository (owner and name) and its branch;
  - the Claude model and the per-run caps (budget, turns);
  - the bot's git identity (name and email);
  - the monthly budget and the Cloud Run spend cap amounts, and their currency (the billing account's).
- A documented template of that file, so a new operator can fill one in.
- Terraform (including the state backend), every script under `scripts/` (build, deploy, setup, `check-*`, `free-spec.sh`, `github-webhook.sh`), and the deployed job's and receiver's settings take these values from the file. None of them keeps a deployment-specific value or fallback in code.
- The run container still takes its settings from its environment (DEC-41), fed from the file; the bot's git identity, written into the entrypoint today, becomes two more of those settings.
- Fail-fast behavior: a required setting missing from the file stops the tool before it acts, naming the setting and never printing a value.
- The repository's committed file holds today's deployment (sample-crm on `sdd-runtime`), so deploying from it changes nothing on GCP.
- The tests no longer assert sample-crm or `sdd-runtime` values as fixed facts; they assert that the configured value is the one used.
- Living docs updated: `README.md` (how to configure a runtime), `CLAUDE.md`, the FR-CFG-01 row's wording if needed, and a decision row for the configuration file.

**Out:**

- The target's toolchain in the run image (Java) and the optional database sidecar, including the spec-008 mvnw probe: spec 014.
- Fixed resource names (`sdd-run`, `sdd-receiver`, `sdd-scheduler`, `sdd-run-job`, `sdd-build`, the Artifact Registry repository, the `sdd-runtime:` log section headers): they stay fixed, one runtime per GCP project (decided 2026-11-27).
- The kit's marketplace source (`JoDi-27/jodi-sdd`) and the Claude Code and jsdd version pins: they stay in the image definition, bumped on purpose (DEC-19; decided 2026-11-27).
- Secrets: unchanged, still only in Secret Manager (FR-CFG-02, FR-CFG-02b).
- More than one repository per runtime: DEC-02 stands.
- Historical records (closed spec folders, spike findings, dated decision rows) keep their sample-crm mentions as history.
- A one-command deploy for new users: stays in BACKLOG "Next" under "Package for other jsdd users".

## User scenarios

### S1 · Configure a new runtime

An operator wants to run the runtime against their own repository in their own GCP project, so that their specs get built without editing the runtime's code.

1. They copy the template to the configuration file and fill in their project, billing account, region, state bucket, repository, branch, model, caps, bot identity, budget amounts, and their billing account's currency.
2. They create the secrets as the README already describes.
3. They run the existing setup, build, and deploy steps unchanged; every step acts on their project and repository.

### S2 · A setting is missing

An operator forgets a required setting.

1. They run a deploy, build, or check script, or a Terraform plan.
2. It stops before acting on anything, and names the missing setting.

### S3 · The owner keeps their deployment

The owner pulls this change and redeploys.

1. The committed configuration file holds sample-crm on `sdd-runtime`.
2. A Terraform plan shows only the run's two new bot identity settings; after one apply, nothing changes and the check scripts pass as before.

## Requirements

- **R1** (FR-CFG-04) The runtime shall read every non-secret, deployment-specific setting from one configuration file committed to the repository: the GCP project, billing account, region, Terraform state bucket, target repository and branch, Claude model, per-run budget and turn caps, the bot's git name and email, and the monthly budget and Cloud Run spend cap amounts and their currency.
- **R2** (FR-CFG-04) Terraform, every script under `scripts/`, and the tests shall contain no deployment-specific value or fallback for any setting R1 lists; they shall take it from the configuration file.
- **R3** (FR-CFG-04) If a required setting is missing or empty in the configuration file, then the tool that needs it shall stop before acting on anything, naming the setting and never printing any setting's value.
- **R4** (FR-CFG-01, FR-OUT-01) The deployed job shall clone the configured repository and branch, with the configured model and caps; the receiver shall start runs for pushes to the configured branch; and the webhook and spec-freeing scripts shall act on the configured repository. The command with which a human frees a spec shall take only the spec's ID, and the pull request check only the pull request, its expected outcome, and optionally the author (default: the repository's owner); both take the repository, and the check also the base branch and the bot, from the configuration.
- **R5** (FR-CFG-04) The repository shall include a template of the configuration file that names and explains every setting, and `README.md` shall describe how to configure a runtime from it.
- **R6** (FR-CFG-04) The configuration file shall hold no secret value; secrets stay in Secret Manager (FR-CFG-02, FR-CFG-02b).
- **R7** (FR-CFG-04) If the run container starts without the bot's git name or email, then it shall exit 78 before cloning, naming the missing setting, like every other DEC-41 setting.
- **R8** The committed configuration file shall describe today's deployment, so that deploying from it leaves the deployed infrastructure unchanged apart from the run's two new bot identity settings (R7).
- **R9** (NFR-COST-01, NFR-COST-02) The project's monthly budget and its Cloud Run spend cap shall be created and checked with the configured currency and amounts; the budget keeps its alert thresholds (50%, 90%, 100%) and the spend cap its behavior (it pauses Cloud Run once passed, deletes nothing, and lifts next month).

## Acceptance criteria

- **AC-1** Given the repository, when its tracked files outside closed spec folders, `docs/decisions.md` history rows, and the configuration file and its template are searched for today's deployment values (the repository `JoDi-27/sample-crm`, the project ID `sdd-runtime` as a project, the billing account, `europe-west1`, the state bucket, `sdd-runtime-bot`, the model, the cap and budget amounts, and the currency), then none is found in Terraform, scripts, tests, or the run entrypoint (the run image's toolchain comment is spec 014's). (R2)
- **AC-2** Given a configuration file with every setting changed to other values (another repository and branch, project, region, billing account, bot identity, model, caps, budget amounts, currency), when the Terraform plan is rendered against it and the scripts are run in a dry or test mode, then every value they would use is the changed one. (R1, R2, R4)
- **AC-3** Given a configuration file with one required setting removed, when each tool that needs it (a Terraform plan through `scripts/tf.sh`, a build, deploy, or check script) is run, then it exits non-zero before acting, its output names the missing setting, and it prints no setting's value; this holds for every setting R1 lists. (R3)
- **AC-4** Given the committed configuration file, when `scripts/tf.sh plan` is run against the deployed project, then the only planned change is the job's bot name and email settings (and its image tag, once the image is rebuilt); after that apply, a second plan shows no change. (R8)
- **AC-5** Given the deployed job and receiver after an apply from the committed file, when `scripts/check-job.sh` and `scripts/check-receiver.sh` read them, then the job's repository, branch, model, and caps and the receiver's branch match the configuration file, and the checks pass. (R4, R8)
- **AC-6** Given the template, when it is compared with the settings R1 lists, then it names and explains each one, and `README.md` has a section on configuring a runtime that points to it. (R5)
- **AC-7** Given the configuration file and its template, when they are scanned for secret-shaped values (tokens, keys, webhook secret), then none is found, and `scripts/check-infra-secrets.sh` still passes. (R6)
- **AC-8** Given the run image started under `pytest` with a bot name and email, when it commits, then the commits carry that name and email; started without either, it exits 78 naming it and never printing a value. (R7)
- **AC-9** Given the full `pytest` suite run with the configuration file changed to other values, then it passes: no test depends on sample-crm or `sdd-runtime` values. (R2)
- **AC-10** Given a configuration file with another currency and other budget and spend cap amounts, when the Terraform settings, `scripts/spend-cap.sh` and `scripts/check-budget.sh` are run against it with stub tools, then the budget is planned and the spend cap created in that currency with those amounts, and the budget check accepts only a budget in that currency and amount; against the committed file, the live budget (EUR 20) and spend cap (EUR 18) pass their checks. (R9)

## Capability changes

| Row | Change | Requirements |
| --- | --- | --- |
| FR-CFG-01 | modifies | R4 |
| FR-CFG-04 | adds | R1, R2, R3, R5, R6, R7 |
| FR-OUT-01 | modifies | R4 |
| NFR-COST-01 | modifies | R9 |
| NFR-COST-02 | modifies | R9 |

## Open questions

- Q: Where does the configuration live, and is it committed? A: One YAML file, committed; the settings are not secrets. (owner, 2026-11-27)
- Q: Do settings keep today's values as defaults in code? A: No: required settings have no defaults in code; a missing one fails by name. Today's values move into the committed file. (owner, 2026-11-27)
- Q: Do resource names become configurable? A: No: they stay fixed, one runtime per GCP project. (owner, 2026-11-27)
- Q: Do the kit's marketplace source and the version pins move into the file? A: No: they stay in the image definition (DEC-19). (owner, 2026-11-27)
- Q: Is the budget currency fixed to EUR? A: No: the currency is a setting, so a billing account in another currency works. (owner, 2026-11-27)
- Q: One spec or two? A: Two: this one (configuration file and identifiers), then 014 (toolchain and database sidecar). (owner, 2026-11-27)

## Changelog

- 2026-11-27 Created from the owner's request to make the runtime target-agnostic; split from 014.
- 2026-11-27 R8, AC-4 and S3 allow the two new bot settings in the first plan: moving the bot identity into the job's settings (R7) is itself a change to the deployed job (found while planning).
- 2026-11-27 Approved (by JoDi27, by running /jsdd:plan).
- 2026-11-27 The budget currency becomes a setting (owner, after plan review): a billing account in another currency rejects EUR budgets.
- 2026-11-27 Planned: plan.md and tasks.md (9 tasks), reviewed by sdd-reviewer (plan mode).
- 2026-11-27 Implementing (plan approved by JoDi27, by running /jsdd:implement).
- 2026-11-27 Verification round 1 found gaps; spec changes approved (G3, G4), see verify-report.md.
- 2026-11-27 Verify round 1/G3: R4 also tags FR-OUT-01 and says the spec-freeing command and the pull request check take the repository from the configuration; FR-OUT-01 added to Capability changes as modifies.
- 2026-11-27 Verify round 1/G4: R9 and AC-10 added (configured budget and spend cap currency and amounts); NFR-COST-01 and NFR-COST-02 added to Capability changes as modifies.
- 2026-11-27 Revised spec approved (by JoDi27, by running /jsdd:plan); amendment A1 planned (T10 to T13).
- 2026-11-27 Verification round 2 found gaps; spec change approved (G3), see verify-report.md.
- 2026-11-27 Verify round 2/G3: R4 allows the pull request check's optional author argument.
- 2026-11-27 Revised spec approved (by JoDi27); amendment A2 planned (T14, T15).
- 2026-11-27 Done: verification round 3 converged; every AC passes, the full suite passes (292), capability changes merged into cfg.md, out.md and nfr-cost.md.
