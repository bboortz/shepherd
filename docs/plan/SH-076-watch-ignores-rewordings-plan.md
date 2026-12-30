---
id: SH-076
slug: watch-ignores-rewordings
story: docs/stories/SH-076-watch-ignores-rewordings.md
branch: feat/SH-076-watch-ignores-rewordings
status: in-progress    # in-progress → shipped
---

# SH-076 plan — ignore reworded command descriptions

**Story:** [SH-076](../stories/SH-076-watch-ignores-rewordings.md)

## Review of issue #101

Upstream `939bdaa3` to `c7b51261`: one line, the description of `/fast`, got shorter. Nothing to adopt.
`policy/best-practice.yml` records it as reviewed.

## Design delta

`scripts/best-practice-watch.sh` filters the diff once more with `awk`. In `best-practice/claude-commands.md` it drops a
numbered table row when the same command is on the removed and on the added side equally often. A hunk or file with nothing
left disappears. `--diff`, the issue table and the digest all use the filtered diff, so a rewording also causes no comment.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Stop watching `claude-commands.md` | New commands are worth knowing, and they are rare. |
| Only record #101 as reviewed | The next wording fix opens the next issue. |
| Another `-I` pattern for `git diff` | It looks at single lines, so it would also hide added and removed commands. |
| Weekly instead of daily | Fewer comments, but still an issue for each wording fix. Real changes would arrive later. |

## Breaking changes

- [x] No — internal to the watch.

## Rollout

- [x] README, `memory/project.md`, `docs/specs/DESIGN.md` — not affected.
- [x] Managed repos — not affected; only shepherd runs the watch.
- [x] Issue #101 closes itself at the first run after the merge.

## Shipping evidence

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| A reworded command description | `test_SH_070…` scenario 8 | ✅ |
| A command is added, removed or renamed | `test_SH_070…` scenario 8 | ✅ |
| Other text changes | `test_SH_070…` scenario 8 | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `best-practice.upstream-watch` | yes | left out and still shown | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 | ✅ |
| CAP in §9 appears in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (DESIGN §12) | ✅ not touched |
| `/trust-boundary-review` | n/a, no trust-boundary file changed |
| Budget caps unchanged | ✅ |
| `make verify-traceability` green | ✅ |
| `make check` green | ✅ |
