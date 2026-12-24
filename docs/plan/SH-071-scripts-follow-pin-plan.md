---
id: SH-071
slug: scripts-follow-pin
story: docs/stories/SH-071-scripts-follow-pin.md
branch: feat/SH-071-scripts-follow-pin
status: shipped        # in-progress → shipped
---

# SH-071 plan — the caller's pin selects shepherd's scripts

**Story:** [SH-071](../stories/SH-071-scripts-follow-pin.md)

## Design delta

- Both reusable workflows check out shepherd at `job.workflow_sha` instead of `github.job_workflow_sha`.
- A guard step before that checkout stops the run unless the value is a full commit SHA.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Pass the SHA as a workflow input | Every caller would state the commit twice, and the two could differ. |
| Hard-code a release tag in the workflow | Must be edited for every release, and a tag can move. |
| Only change the property, without a guard | The original fault was silent. A guard makes the next one visible. |

## Breaking changes

- [x] Yes, in behaviour: after re-pinning, a managed repo no longer picks up new scripts from `dev` by itself.

## Rollout

- [x] README — not affected.
- [x] `docs/specs/DESIGN.md` — not affected: pinning by SHA is already the rule in §12.
- [ ] Release `v0.13.6-rc12`, then re-pin the managed repos.

## Shipping evidence

Probed live on 2026-12-24 with a temporary reusable workflow pinned to an older commit than its caller:
`github.job_workflow_sha` was empty, `job.workflow_sha` was the pinned commit, and the checkout landed on it.

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| The empty property is gone | `test_SH_071…` S1 | ✅ |
| Scripts follow the pin | `test_SH_071…` S2 | ✅ |
| Guard first | `test_SH_071…` S3 | ✅ |
| Unknown commit | `test_SH_071…` S4 | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `supply-chain.scripts-follow-pin` | yes | guard accepts and rejects | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 | ✅ |
| New CAP in §9 appears in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (DESIGN §12) | ✅ |
| Budget caps unchanged | n/a |
