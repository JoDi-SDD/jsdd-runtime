---
id: 014
title: "Configurable target toolchain"
type: feature
status: done
phase: 2
depends_on: ["013"]
refs: ["BACKLOG: Next / Package for other jsdd users: config template, setup docs, one-command deploy", "DEC-40", "FR-CFG-05"]
updated: 2026-11-30
---

# 014 · Configurable target toolchain

## Problem

A run builds and tests the target repository inside the run container, so the container needs that repository's toolchain and test services. Today both are the CRM test bed's, written into the runtime: the run image always installs Java 25 (Temurin) for sample-crm's `./mvnw`, and the job always runs a PostgreSQL sidecar with `samplecrm` credentials and `DB_URL`, `DB_USERNAME`, `DB_PASSWORD` in the run's environment (DEC-40). The spec-008 mvnw probe also clones sample-crm and runs its Maven build. A target in another language, or one with no database, gets a heavier image, an idle sidecar, and settings it doesn't use.

Spec 013 makes one committed configuration file the home of every deployment-specific setting. This spec moves the target's toolchain and its test database into that file, off by default: with neither configured, the image carries no target toolchain and the job runs no sidecar. It adds FR-CFG-05 and revises DEC-40's "one run image per test bed" into "one run image per configuration".

## Scope

**In:**

- The target's toolchain in the run image: a list of extra system packages, and the package sources they need (for example Temurin's), from the configuration file. With none configured, the image has only what the runtime itself needs.
- An optional test database sidecar, configured in the file: its container image, the database name, user, and password, and the settings it puts into the run's environment (names and values, for example `DB_URL`). With none configured, the job has no sidecar and the run container starts on its own.
- The spec-008 mvnw probe becomes a build probe: it runs the target's build command from the file against the configured sidecar; with no build command configured, the probe job is not created. The SIGTERM and sidecar lifecycle probes stay as they are.
- The committed configuration file holds sample-crm's needs (Temurin 25, PostgreSQL 18 with the `samplecrm` database and its three `DB_*` settings, `./mvnw -B verify`), so the deployed job and image keep working as today.
- The tests cover both shapes: an image and job with the toolchain and sidecar configured, and without.
- Living docs: `README.md`, `CLAUDE.md`, a revision of DEC-40, and the FR-CFG-05 row.

**Out:**

- The configuration file itself and the identifiers in it: spec 013.
- More than one sidecar, or services other than one database container: BACKLOG "Next" if a target needs it.
- Per-target images built from a runtime base image: considered and not chosen (2026-11-27).
- Caching Maven or other build downloads between runs: still fetched fresh each run (DEC-40).
- Java memory options and other build tuning: they belong to the target repository (DEC-40).

## User scenarios

### S1 · A target with no database

An operator runs the runtime against a repository that needs no extra toolchain and no database.

1. They leave the toolchain and database sections out of the configuration file.
2. They build the image and deploy: the image has no Java and the job has one container, no sidecar.
3. A run clones, runs the kit, and ends as before.

### S2 · A target with a toolchain and a database

The owner keeps the CRM test bed.

1. The committed file lists Temurin 25 and its package source, a PostgreSQL 18 sidecar with the `samplecrm` database, and the `DB_*` settings.
2. They build and deploy: the image has Java 25, the job has the sidecar, and the run container gets the three `DB_*` settings, as today.

### S3 · Measuring a target's build

An operator wants to know whether a new target's build fits the job's size.

1. They set the build command in the file and apply with the probes on.
2. The build probe runs that command against the configured sidecar and logs wall time and peak memory.

## Requirements

- **R1** (FR-CFG-05) When the run image is built, it shall install the extra system packages the configuration file lists, from the package sources it lists, and no target toolchain besides them.
- **R2** (FR-CFG-05) While the configuration file sets no extra packages, the run image shall contain no target toolchain (no Java).
- **R3** (FR-CFG-05) Where the configuration file sets a test database, the job shall run it as a sidecar with the configured container image, database name, user, and password, start the run container only once the database accepts connections, and pass the configured settings into the run container's environment (DEC-40).
- **R4** (FR-CFG-05) While the configuration file sets no test database, the job shall have no sidecar and its run container shall start with no database settings.
- **R5** (FR-CFG-05) Where the configuration file sets a build command, the build probe shall clone the configured repository and branch and run that command against the configured test database, logging its exit code, wall time, and peak memory; while no build command is set, no build probe job shall exist.
- **R6** (FR-CFG-05) If the configuration file sets a test database or toolchain incompletely (for example a database without an image, or a package source without its signing key), then the build or plan shall stop before acting, naming the missing setting and never printing a value.
- **R7** (FR-CFG-05) The sidecar shall exist only inside a job execution: nothing database-related runs while no execution runs.
- **R8** The committed configuration file shall describe sample-crm's toolchain and database, so that the deployed image and job keep today's behavior.
- **R9** (FR-CFG-04) The toolchain, test database, and build command shall be optional settings of the configuration file, shown in its template as examples that are off until filled in; the test database's password, a throwaway value for a database that lives for one execution, shall be the only credential-like setting the file may hold.

## Acceptance criteria

- **AC-1** Given a configuration file listing a package and its source (Temurin 25), when the image is built and inspected under `pytest`, then `java -version` reports 25; given a file with no extra packages, the built image has no `java` on PATH, and the kit's own tools still work. (R1, R2)
- **AC-2** Given a configuration file with a test database, when the Terraform plan is rendered, then the job has a sidecar with the configured image, database name, user, and password, a startup probe on the database port, the run container depends on it, and the run container's environment holds exactly the configured database settings. (R3)
- **AC-3** Given a configuration file with no test database, when the Terraform plan is rendered, then the job has only the run container and no database settings in its environment. (R4)
- **AC-4** Given a configuration file with a build command and the probes on, when the plan is rendered, then a build probe job exists that clones the configured repository and runs the configured command; with no build command, no build probe job is planned. (R5)
- **AC-5** Given a configuration file with an incomplete database or toolchain section, when the image build or the Terraform plan runs, then it exits non-zero before acting, names the missing setting, and prints no value. (R6)
- **AC-6** Given the committed configuration file, when `scripts/tf.sh plan` runs against the deployed project after the image is rebuilt from it, then the only planned change is the new image tag; the deployed job keeps its sidecar and `DB_*` settings, and `scripts/check-job.sh` passes. (R3, R8)
- **AC-7** Given the deployed job, when no execution is running, then no database container or instance exists in the project. (R7)
- **AC-8** Given the committed configuration file and its template, when the configuration checks run, then neither holds a credential shape, the only settings named like a secret are the test database's password and the settings the run gets from the database section, and the template names every optional setting without turning any on. (R9)

## Capability changes

| Row | Change | Requirements |
| --- | --- | --- |
| FR-CFG-05 | adds | R1, R2, R3, R4, R5, R6, R7 |
| FR-CFG-04 | modifies | R9 |

## Open questions

- Q: How far does "agnostic" go for the target's toolchain and database? A: Both become configuration, off by default; today's sample-crm setup lives in the committed configuration file. (owner, 2026-11-27)
- Q: What happens to the spec-008 mvnw probe? A: It runs the target's build command from the configuration file; with no command set, the probe job isn't created. (owner, 2026-11-27)

## Changelog

- 2026-11-27 Created from the owner's request to make the runtime target-agnostic; split from 013.
- 2026-11-30 Approved (by JoDi27, by running /jsdd:plan).
- 2026-11-30 R6's example corrected while planning: "a package source without its signing key" (was "a package without its required source", which the runtime cannot detect).
- 2026-11-30 R9, AC-8, and the FR-CFG-04 capability change added while planning (plan Decisions 15): the new settings are optional, and the test database's password is a plain value in the file. Confirmed by the owner (2026-11-30).
- 2026-11-30 Planned: plan.md and tasks.md (12 tasks).
- 2026-11-30 Implementing (plan approved by JoDi27, by running /jsdd:implement).
- 2026-11-30 Verification round 1 found gaps; fixes approved, see verify-report.md.
- 2026-11-30 Amendment A1 planned from verification round 1: T13, T14; G3 and G5 to BACKLOG.md; G6 recorded as Deviations; G7 leaves the row.
- 2026-11-30 Implementing amendment A1 (by JoDi27, by running /jsdd:implement).
- 2026-11-30 Closed: verification round 2 converged (8 ACs pass, full suite passes on 8aa7fec); FR-CFG-05 added and FR-CFG-04 modified in docs/capabilities/cfg.md.
