# 012 · Verify report: Webhook-triggered run

**Round:** 2 · **Date:** 2026-11-11 · **Git range:** origin/main..HEAD (the `[012]` commits)
**Outcome:** converged
**Decision:** none needed
**Planned as:** A1 in plan.md

## Acceptance criteria

| AC | Result | Evidence | Gap |
| --- | --- | --- | --- |
| AC-1 | pass | 22 webhook tests pass, including the new clip test (A1/G3); full suite 124 passed | |
| AC-2 | pass | unchanged from round 1 | |
| AC-3 | pass | unchanged (T8) | |
| AC-4 | pass | unchanged (T9) | |
| AC-5 | pass | unchanged (T6); rerun 21:40 UTC on the redeployed receiver | |
| AC-6 | pass | `secret` mode now reads the project and organization IAM, fails closed, flags custom roles (A1/G1); passed 21:40 UTC | |
| AC-7 | pass | unchanged (T11) | |
| AC-8 | pass | unchanged (T10) | |
| AC-9 | pass | `hook` mode now requires the newest ping to be 200 (A1/G2); passed 21:40 UTC | |

## Requirements

| R | Verdict | Where | Gap |
| --- | --- | --- | --- |
| R1 | delivered | receiver/app.py `webhook_route` → `route()` → `sweep()` | |
| R2 | delivered | receiver/app.py `sweep()` | |
| R3 | delivered | receiver/app.py `route()` | |
| R4 | delivered | receiver/app.py `signature_ok()`; header values clipped by `clip()` | |
| R5 | delivered | infra/receiver.tf; deployed check covers ancestors | |
| R6 | delivered | max 1 instance, concurrency 1, shared busy check | |
| R7 | delivered | lazy `RunApi`; worst cold reply 3.90 s | |
| R8 | delivered | one line per request, `event` and `delivery` capped at 100 characters | |
| R9 | delivered | scripts/github-webhook.sh; deployed check on the newest ping | |

## Unrequested behavior

None left. Round 1's unclipped header values were fixed by A1/G3. That `github-webhook.sh` resends only `config` is caught by `hook` mode, so no action is needed.

## Plan drift

None unrecorded. Round 1's `check-sweep.sh` filter was fixed by A1/G4. `secret` mode greps `HEAD`; the deployed image is commit 1291985, the last commit to touch `receiver/`.

## Proposed actions

None. Round 1's G1 to G4 were built as A1 (T13 to T17) and are closed.

## History

| Round | Date | Outcome | Decision |
| --- | --- | --- | --- |
| 1 | 2026-11-11 | gaps found | approved (owner) |
| 2 | 2026-11-11 | converged | none needed |
