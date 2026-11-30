# Constitution

The non-negotiable rules every spec and plan is checked against. Each plan has a "Constitution check" that names the articles it touches.

`docs/intent.md` stays the source of product intent; the product articles distill the parts of it that constrain day-to-day design. To change an article, record the decision in the amendments log at the bottom, and update the intent doc if the product intent changed too.

## Product articles

- **P1 State lives in git.** The runtime keeps no state outside the repository: claims, progress, and results are files, branches, PRs, or refs on the remote (kit claims under `refs/sdd-claims/`) in the repo, and a fresh run can recover everything from a clone.
- **P2 The kit decides; the runtime only runs it.** The jsdd kit dictates how the work goes: which specs are ready and in what order, dependencies, claims, gates, and every build step. The runtime is only the environment around it: triggers, containers, secrets, capacity, and pushing results. A run is the kit's headless runner (`jsdd auto run`): which spec runs comes from the kit's queue, and every build step is a `/jsdd:*` skill inside the `claude -p` session it starts; the runtime's entrypoint never edits specs or code and adds no readiness, ordering, filtering, or dependency rules of its own. When the runtime needs something the kit doesn't expose yet, it becomes a kit request (jodi-sdd), not runtime code.
- **P3 Cheap, not free at any cost.** Cloud infrastructure stays within €20 a month (DEC-05). Within that, a plan may pick the faster or simpler design over squeezing into free tiers, but anything idle scales to zero.

## Engineering articles

1. **Happy path first.** Build the simplest version that moves the current roadmap item forward. Anything else goes to the backlog, not into the current spec.
2. **Tests prove acceptance criteria.** Every acceptance criterion maps to an automated test or a recorded manual check. A task is done only when its check passes.
3. **Small, traceable increments.** One spec is one reviewable slice (a few days at most; split it otherwise). One task is about one commit, and commit messages start with the spec and task ID, for example `[003] T2 Add invite table`.
4. **Specs are living.** When implementation shows the spec or plan is wrong, update them first, then the code. Code never silently diverges from its spec.
5. **Decisions are written down.** Every choice between real alternatives gets a row in the plan's Decisions table (or a spike's Recommendation). A choice that settles an open decision moves its row in `docs/decisions.md` from Still open to Decided, and ticks the backlog item.
6. **Verify current docs.** Before using a library, SDK, or tool API, check its current documentation rather than relying on memory, and note the version in the plan.

## Project specifics

What the kit's skills and the reviewer need to know about this project.

- **Test command:** `pytest` (the receiver in Python, and the shell entrypoint against a stub `claude`; see DEC-04)

### Architecture checklist

- **Nothing runs all the time.** Every component scales to zero when idle and the whole runtime fits in €20 a month of cloud spend (DEC-05).
- **The receiver only receives.** It checks the webhook signature, checks that no run is going, and starts a job execution. It keeps no state and never touches the repository (P1, DEC-03, DEC-22).

## Amendments

| Date | Article | Change | Why |
| --- | --- | --- | --- |
| 2026-11-09 | P1 | Refs on the remote (kit claims under `refs/sdd-claims/`) count as state in git | Remote claims (DEC-21) store claims as refs; a fresh clone recovers them through the kit's fetch. Spike 002 |
| 2026-11-10 | P3 (new) | Cost bound of €20/month of cloud infrastructure; idle components scale to zero | The owner raised the cost limit from "minimize" to €20/month, which allows event-driven triggering (DEC-03, DEC-05) |
| 2026-11-10 | P2 | Renamed to "The kit decides; the runtime only runs it"; readiness, order, and dependencies come from the kit (`jsdd next`), and gaps become kit requests | The owner made explicit that the kit dictates how the work goes and the runtime is only its environment (DEC-26) |
| 2026-11-10 | P2 | A run is the kit's headless runner (`jsdd auto run`); the runtime's code is a thin entrypoint, with no conductor logic | jsdd 0.7.11 ships the cloud profile and the runner, which pick, run, and record the result (DEC-13, DEC-27) |
