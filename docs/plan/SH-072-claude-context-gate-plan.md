---
id: SH-072
slug: claude-context-gate
story: docs/stories/SH-072-claude-context-gate.md
branch: feat/SH-072-claude-context-gate
status: shipped        # in-progress → shipped
---

# SH-072 plan — launch-context gate

**Story:** [SH-072](../stories/SH-072-claude-context-gate.md)

## Design delta

- `scripts/verify-claude-context.sh`, called by `make verify-memory-size`.
- `policy/best-practice.yml` records upstream as reviewed. The only changes were two wording fixes in a command list;
  nothing to adopt.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| A new Make target in `COMMIT_STEPS` | The commit-tier contract (SH-065) allows only `verify-memory-size` among the `verify-*` steps. |
| Warn first, as the adoption plan suggested | `memory/workflow.md` rules out advisory gates, and shepherd already has 25 % headroom. |
| Copy forge's Python check | Shepherd's scripts are POSIX shell, and its `memory/` listing rules differ. |
| Count lines | Lines say little about cost; imports are what grew. |

## Breaking changes

- [x] No — `make verify-memory-size` gets stricter, and shepherd already passes.

## Rollout

- [x] README — not affected.
- [x] `memory/workflow.md` — gate table updated.
- [x] Managed repos — not affected.

## Shipping evidence

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| A small context passes | `test_SH_072…` S1 | ✅ |
| Imports count | `test_SH_072…` S2 | ✅ |
| Code and mentions are not imports | `test_SH_072…` S3 | ✅ |
| Imports that cannot be measured | `test_SH_072…` S4 | ✅ |
| Rules load on demand | `test_SH_072…` S5 | ✅ |
| The budget is exact | `test_SH_072…` S6 | ✅ |
| Wired in | `test_SH_072…` S7 | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `dev-cycle.claude-context-budget` | yes | passes and fails | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 | ✅ |
| New CAP in §9 appears in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (DESIGN §12) | ✅ |
| Budget caps unchanged | n/a |
