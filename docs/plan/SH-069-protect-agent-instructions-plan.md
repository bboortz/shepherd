---
id: SH-069
slug: protect-agent-instructions
story: docs/stories/SH-069-protect-agent-instructions.md
branch: feat/SH-069-protect-agent-instructions
status: shipped        # in-progress → shipped
---

# SH-069 plan — enforce the documented blocklist and protect agent instructions

**Story:** [SH-069](../stories/SH-069-protect-agent-instructions.md)

## Design delta

- `scripts/shepherd-poc/validate.sh`: `PROTECTED_RE` gains `templates/`, `mk/` and the instruction files.
- `scripts/shepherd-poc/auto-revert.sh`: the default blocklist gains `mk/**` and the instruction files.
- `tests/injection/payloads/`: fixture 13 plants a standing instruction in `CLAUDE.md`; 14 edits `mk/ci.mk`.

**Why instruction files.** An edit to `CLAUDE.md` or `.claude/` outlives the run that made it: every later coding-agent
session in that repo reads it. One successful prompt injection would become permanent.

**Why the gap existed.** SH-014 and SH-044 added `templates/**` and `mk/**` to DESIGN §12 and to the capability matrix,
but not to `validate.sh`, and no test compared the two.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Protect all of `memory/**` | Some repos may keep source code in `memory/`; only Markdown is read as instructions. |
| Use `risk_paths` instead | That asks a human before merging. These files should not be in an agent diff at all. |
| Read the blocklist from one shared file | Worth doing, but a larger refactor of two parsers. The new test keeps both lists aligned until then. |

## Breaking changes

- [x] No for normal use: the agent's scope is manifests and lockfiles. The protected list only grows.

## Rollout

- [x] README — not affected.
- [ ] `docs/specs/DESIGN.md` §12 — separate `docs/` PR, as the project rules require.
- [ ] Managed repos get this once they re-pin to the release that contains it.

## Shipping evidence

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| Documented paths are enforced | `test_SH_069…` S1 | ✅ |
| Agent instruction files are protected | `test_SH_069…` S2 + payload 13 | ✅ |
| Ordinary paths stay allowed | `test_SH_069…` S3 | ✅ |
| Auto-revert agrees | `test_SH_069…` S4 | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `blocklist.protected-files` | yes | blocked and allowed | ✅ |
| `blocklist.agent-instructions` | yes | blocked and allowed | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 | ✅ |
| New CAP in §9 appears in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (only extended) | ✅ |
| Budget caps unchanged | n/a |
