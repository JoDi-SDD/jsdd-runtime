# 006 · Verify report: Repository layout and image

**Round:** 3 · **Date:** 2026-11-10 · **Git range:** uncommitted working tree against HEAD `21b8773`
**Outcome:** converged
**Decision:** none needed
**Planned as:**

The full suite passes: 40 tests, re-run during this round. Round 2's only gap, G7, is closed by Deviation A2/G7. No code has changed since round 2. The sdd-reviewer, with no prior context, confirmed:
- every AC passes and every R is delivered;
- there is no unrequested behavior;
- every difference from the plan's Design is recorded in its Deviations.

## Acceptance criteria

| AC | Result | Evidence | Gap |
| --- | --- | --- | --- |
| AC-1 | pass | `test_image.py`: versions equal the Dockerfile `ARG`s; `DISABLE_AUTOUPDATER=1` | |
| AC-2 | pass | `test_image.py`: `jsdd` is the seed's real `bin/jsdd`; the seed is not writable | |
| AC-3 | pass | `test_image.py`: the tools run; java 25 | |
| AC-4 | pass | `test_image.py`: `runner`, uid 1000 | |
| AC-5 | pass | `test_entrypoint.py`: exit 143 in under 10 s | (the session itself is not signalled: moved to Phase 1, round 1 G4) |
| AC-6 | pass | `test_secrets.py`: image Env and history; no sentinel in the files a kept full run wrote (scope recorded as Deviation A2/G7); repository scan clean | |
| AC-7 | pass | `test_entrypoint.py`: `main` head and bot identity; `REPO_BRANCH=run-base` gives `run-base`'s head, branch, and `pwd` `/home/runner/work`; red without `--branch` | |
| AC-8 | pass | `test_entrypoint.py`: exact flags, no spec ID, `SDD_PROFILE=cloud` | |
| AC-9 | pass | `test_entrypoint.py`: exit 3; a failing stub exits with the runner's code | |
| AC-10 | pass | `test_entrypoint.py`: 78 for each setting, which it names, with no value shown and no workspace | |
| AC-11 | pass | `scripts/check-clean.sh`: clean copy, build, full suite passed | |
| AC-12 | pass | Manual run, 2026-11-10: PR JoDi-27/sample-crm#8, `outcome: done`, $0.72, jsdd 0.7.11 from the seed with `plugin_errors: null` | |

## Requirements

| R | Verdict | Where | Gap |
| --- | --- | --- | --- |
| R1 | delivered | `image/Dockerfile:7-8,29-36` | |
| R2 | delivered | `image/Dockerfile:44-46` | |
| R3 | delivered | `image/Dockerfile:10-21` | |
| R4 | delivered | `image/Dockerfile:39-43` | |
| R5 | delivered | `image/Dockerfile:48`, `image/entrypoint.sh:40` | |
| R6 | delivered | `image/entrypoint.sh:27-28`; no token `ENV` or `ARG` | |
| R7 | delivered | `image/entrypoint.sh:23-24,30-36` | |
| R8 | delivered | `image/entrypoint.sh:40-44` | |
| R9 | delivered | `image/entrypoint.sh:40` | |
| R10 | delivered | `image/entrypoint.sh:11-20` | |
| R11 | delivered | `scripts/build-image.sh`, `pyproject.toml`, `README.md` | |

## Unrequested behavior

- None unrecorded. The exit 1 for an existing workspace is recorded as Deviation A1/G2.

## Plan drift

- None unrecorded. Every difference from the Design is a Deviations row in plan.md (T1–T3, T4 ×2, T8, A1/G2, A1/G6, A2/G7).

## Proposed actions

- None.

## History

| Round | Date | Outcome | Decision |
| --- | --- | --- | --- |
| 1 | 2026-11-10 | gaps found | approved (owner, 2026-11-10) |
| 2 | 2026-11-10 | gaps found | approved (owner, 2026-11-10) |
| 3 | 2026-11-10 | converged | none needed |
