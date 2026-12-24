---
id: SH-073
slug: trust-boundary-review
story: docs/stories/SH-073-trust-boundary-review.md
branch: feat/SH-073-trust-boundary-review
status: in-progress        # in-progress → shipped
---

# SH-073 plan — independent trust-boundary review

**Story:** [SH-073](../stories/SH-073-trust-boundary-review.md)

## Design delta

- `.claude/skills/trust-boundary-review/SKILL.md` — runs with `context: fork`, so the reviewer does not see the author's
  conversation.
- `.claude/skills/trust-boundary-review/probe.sh` — sends one diff through `validate.sh`, `regen-lockfile.sh`,
  `validate.sh` and `open-pr.sh`, then judges the pushed commit.
- `.gitignore` tracks `.claude/skills/`. The blocklist already protects `.claude/**` from the fix bot (SH-069).
- The trust-boundary rule and the plan template name the skill.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Extend the injection drill | The drill replays known attacks against `validate.sh` only. New attacks need a reviewer, and #89 sat between two scripts. |
| Reuse the regex from `validate.sh` in the probe | A shared rule hides its own holes. |
| Put the probe in `scripts/` | Only the skill uses it, and `.claude/**` is already protected from the bot. |
| A Claude review in CI | Needs an API key and a budget in CI, and would publish findings in a public log. |

## Breaking changes

- [x] No — additive; no enforcement script changes.

## Rollout

- [x] README — not affected.
- [x] `docs/specs/DESIGN.md` §12 — unchanged.
- [x] Managed repos — not affected.

## Shipping evidence

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| An ordinary fix lands | `test_SH_073…` S1 | ✅ |
| Today's scripts refuse | `test_SH_073…` S2 | ✅ |
| A hole is reported as a bypass | `test_SH_073…` S3 | ✅ |
| A diff that never applied | `test_SH_073…` S4 | ✅ |
| Own starting tree and bad usage | `test_SH_073…` S5 | ✅ |
| Shipped, isolated and announced | `test_SH_073…` S6 | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `dev-cycle.trust-boundary-review` | yes | all five probe results | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 | ✅ |
| New CAP in §9 appears in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (DESIGN §12) | ✅ |
| Budget caps unchanged | n/a |
