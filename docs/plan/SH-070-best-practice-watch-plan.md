---
id: SH-070
slug: best-practice-watch
story: docs/stories/SH-070-best-practice-watch.md
branch: feat/SH-070-best-practice-watch
status: in-progress    # in-progress → shipped
---

# SH-070 plan — upstream best-practice watch

**Story:** [SH-070](../stories/SH-070-best-practice-watch.md)

## Design delta

- `scripts/best-practice-watch.sh` with `--diff`, `--issue` and `--ack`.
- `policy/best-practice.yml`: upstream URL and the last reviewed commit.
- `.github/workflows/best-practice-watch.yml`: daily run with `contents: read` and `issues: write`.
- `Makefile`: `best-practice-diff` and `best-practice-ack`.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| GitHub "watch" or an RSS feed | Upstream commits many times a day, mostly star counts. The signal would drown. |
| A scheduled Claude session that opens adoption PRs | Third-party text would flow into instruction files, and it costs money every day. Can be added later on top of the issue. |
| A git submodule bumped by Dependabot | Pulls a large third-party repo into this one, and every star update would open a PR. |
| Label `needs-human` | `fleet-audit` counts those as unhealthy after seven days; a new tip is not an incident. |

## Breaking changes

- [x] No — strictly additive.

## Rollout

- [x] README — not affected.
- [x] `docs/specs/DESIGN.md` — not affected: no agent, no third-party action, no new secret.
- [ ] After merging: run the workflow once by hand and check that it reports nothing to review or opens the issue.

## Shipping evidence

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| Nothing new | `test_SH_070…` S1 | ✅ |
| Only star counts and badges changed | `test_SH_070…` S2 | ✅ |
| A real change | `test_SH_070…` S3 | ✅ |
| Rerun and further change | `test_SH_070…` S4 | ✅ |
| Acknowledged | `test_SH_070…` S5 | ✅ |
| Errors are loud | `test_SH_070…` S6 | ✅ |
| The workflow is minimal | `test_SH_070…` S7 | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `best-practice.upstream-watch` | yes | 0, 3 and 10; open, update, close | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 | ✅ |
| New CAP in §9 appears in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (DESIGN §12) | ✅ |
| Budget caps unchanged | n/a |
