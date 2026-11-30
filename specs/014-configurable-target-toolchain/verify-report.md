# 014 · Verify report: Configurable target toolchain

**Round:** 2 · **Date:** 2026-11-30 · **Git range:** `origin/main..HEAD` (`e87a60a [014] Plan` to `8aa7fec [014] T14`)
**Outcome:** converged
**Decision:** none needed
**Planned as:** A1 in plan.md (round 1)

Full suite: `jsdd suite 014` passed on commit `8aa7fec` (images built for linux/amd64, 288 s). Round 1's gaps were planned as amendment A1 and built as T13 and T14.

## Acceptance criteria

| AC | Result | Evidence | Gap |
| --- | --- | --- | --- |
| AC-1 | pass | `tests/test_image.py`, in the full suite at `8aa7fec` (amd64) and on arm64 | |
| AC-2 | pass | `tests/test_infra_render.py` `with_target` | |
| AC-3 | pass | `tests/test_infra_render.py` `no_target` | |
| AC-4 | pass | The probe runs of both Terraform test files; `test_probe_build_command_reaches_the_probe_only_through_terraform` now also asserts the script runs `bash -c "$${BUILD_COMMAND}"` and records its exit code (T14), and was seen to fail on a changed line | |
| AC-5 | pass | `pytest tests/test_config.py -k target`, now also covering a list that is not a list and a port that is not a whole number (`invalid setting: <key>`, T13) | |
| AC-6 | pass | Live, recorded in tasks.md Evidence (2026-11-30); A1 changed no deployed infrastructure | |
| AC-7 | pass | Live, recorded in tasks.md Evidence (2026-11-30); offline `-k no_idle_database` | |
| AC-8 | pass | `pytest tests/test_config.py -k "secret or template"` | |

## Requirements

| R | Verdict | Where | Gap |
| --- | --- | --- | --- |
| R1 | delivered | `image/install-toolchain.sh:10-19`, `image/Dockerfile:40-44`, `scripts/render-image-context.sh:10` | |
| R2 | delivered | `image/Dockerfile:3-5`, `:12-19`, the empty `image/toolchain/` files | |
| R3 | delivered | `infra/job.tf:10`, `:23`, `:82`, `:113-149` | |
| R4 | delivered | `infra/job.tf:10`, `:23`, `:82` | |
| R5 | delivered | `infra/probes.tf:27-52`, `:112`; `scripts/run-probes.sh` | |
| R6 | delivered | `scripts/lib/config.sh:80-143` (list shapes `:91-103`, port `:128-130`) | |
| R7 | delivered | `infra/job.tf:113`: a container of the job, no resource of its own | |
| R8 | delivered | `config/runtime.yaml:26-46`; the live plan and the Cloud Build log (AC-6) | |
| R9 | delivered | `config/runtime.example.yaml:45-78`; `scripts/lib/config.sh:70-73` | |

Round 1's gaps: G1 and G4 closed by T13 and T14; G3 and G5 in BACKLOG.md "Next"; G6 recorded as Deviations; G7 left as chosen. No repeated gap.

## Unrequested behavior

None from A1.

## Plan drift

None unrecorded: A1's differences are in the plan's Deviations (A1/G1, A1/G6).

## Proposed actions

None. The reviewer's notes are not gaps against an R or AC: the README does not yet mention `invalid setting` for a wrong shape; the port check takes any whole number; a package entry that is itself a map or list still passes. They are reported to the owner.

## History

| Round | Date | Outcome | Decision |
| --- | --- | --- | --- |
| 1 | 2026-11-30 | gaps found | approved (JoDi27, 2026-11-30) |
| 2 | 2026-11-30 | converged | none needed |
