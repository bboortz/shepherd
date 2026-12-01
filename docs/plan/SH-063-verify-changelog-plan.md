---
id: SH-063
slug: verify-changelog
story: docs/stories/SH-063-verify-changelog.md
branch: feat/SH-063-verify-changelog
status: in-progress    # in-progress → shipped
---

# SH-063 plan — real `verify-changelog` fleet target + `fleet-audit` changelog probe

**Story:** [SH-063](../stories/SH-063-verify-changelog.md)

## Goals

1. Replace the always-pass `verify-changelog` stub with a real check, wired
   into `check-docs` (pre-push + `ci-branch`), without breaking shepherd's own
   gate — shepherd's `VERSION` (`0.13.6-rc5` at story time) is not stamped;
   its notes live under `## [Unreleased]`.
2. Give `fleet-audit` a live `changelog` column so drift (a stub target, or an
   undocumented version) is visible across the whole fleet, not just locally.
3. Land the canonical implementation + tests + CAP on shepherd first (the hub
   is always the reference impl, per the SH-014/018/019/060 pattern);
   fleet-wide rollout to the other six managed repos is an explicit follow-up,
   not part of this PR.

## Design delta

New files:

- `scripts/verify-changelog.sh` — POSIX `sh`, `set -eu`. Version from
  `./VERSION` (trim) or `./package.json .version`; requires `CHANGELOG.md`;
  PASS on a stamped `## [v<version>]`/`## [<version>]` heading OR a
  non-empty `## [Unreleased]` section (semantics A — see story §3 for exactly
  why this is a superset of healthy's strict stamped-only rule).
  `SKIP_CHANGELOG=1` bypass.
- `test/acceptance/test_SH_063_verify_changelog.sh` — runs the script against
  temp fixtures covering: stamped heading, non-empty Unreleased only, neither
  (fail), missing CHANGELOG.md (fail), `SKIP_CHANGELOG=1` bypass,
  package.json-sourced version (pass + fail cases). `# CAPs:
  contract.changelog-current` header satisfies traceability.
- `docs/stories/SH-063-verify-changelog.md` / `docs/plan/SH-063-verify-changelog-plan.md`
  (this file).

Edited files:

- `Makefile` — `verify-changelog:` recipe becomes `@sh scripts/verify-changelog.sh`;
  added to `check-docs:`'s prerequisite list; help text + `.PHONY` entry
  updated (target moved out of the "Stubs" help block — it is no longer one).
- `scripts/fleet-audit.sh` — new `probe_changelog` (Makefile has a non-stub
  `verify-changelog:` target AND CHANGELOG documents the version per
  semantics A), wired as `add "changelog" "$(probe_changelog)"` in the
  Best-practice matrix row, right after `secret-scan`. Header/separator and
  the "N fleet-contract checks" descriptive line bumped 14 → 15. New Appendix
  method bullet.
- `test/acceptance/test_SH_057_fleet_audit.sh` — `+assert_file_has "changelog"`,
  `15 fleet-contract checks` (was 14), `+assert_file_has "SH-063"`.
- `docs/specs/CAPABILITIES.md` — new `contract.changelog-current` CAP row
  (Dev cycle section — it's a Makefile contract target, same family as
  `dev-cycle.contract.tiered-make-targets` / `dev-cycle.fleet.verify-contract`),
  `active`, Test column pointing at the new test + probe + Makefile target.
- `docs/stories/INDEX.md` — SH-063 row (`in-progress`).
- `CHANGELOG.md` — `[Unreleased] → Added` entry (SH-060/061/062 pattern).
- `VERSION` → `0.13.6-rc6`.

## Fleet rollout (follow-up, out of scope for this PR)

Shepherd ships the canonical `scripts/verify-changelog.sh` + the `fleet-audit`
probe; the other six managed repos (healthy, beaconry, ham-radio-compass,
homelab, kernel-test, forge) each get a dedicated rollout PR, same shape as
SH-019's `dev-cycle.fleet.uniformity` rollout:

1. Copy `scripts/verify-changelog.sh` into the repo (healthy already has a
   STRICT-only variant from before this story — that one stays as-is unless
   the repo owner opts into semantics A; `fleet-audit`'s probe accepts either
   since it only checks the *content* of CHANGELOG.md, not which script
   produced the pass).
2. Wire the repo's own `check-docs` (or equivalent docs-gate wrapper) to call
   it.
3. Re-run `make fleet-audit` (live) and confirm the `changelog` column flips
   ✅ for that repo.
4. `docs/FLEET.md` adoption marker, same convention as other contract columns.

Not scheduled here — tracked as a plain follow-up note, not a sub-story,
since the mechanism (one script + one Makefile line) is trivial per repo.

## Testing

- `test/acceptance/test_SH_063_verify_changelog.sh` — new, 6 scenarios + the
  file-exists/executable sanity pair.
- `test/acceptance/test_SH_057_fleet_audit.sh` — extended, offline-only
  (`--offline`), asserting the new column/count/story-id text render.
- `make check` (full gate, incl. the now-real `verify-changelog` running
  against shepherd's own `CHANGELOG.md`/`VERSION` — the dogfood case this
  story exists to make honest).
- `scripts/fleet-audit.sh --offline --out /tmp/fa.md` — manual smoke, confirms
  the new column/text without needing `gh`.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Strict stamped-heading-only (healthy's rule) | Would immediately break shepherd's own gate — shepherd's convention is to park notes under `## [Unreleased]` until a release is cut, and the current `VERSION` (`0.13.6-rc5`) is deliberately unstamped. |
| Require `fleet-audit --strict` to exit non-zero on a ❌ changelog cell | Keeps the audit a non-blocking operator tool (SH-057 §7); a hard gate belongs to each repo's own `make check`, which this story already delivers. |
| Auto-generate the Unreleased entry from commit messages | Out of scope — human-authored changelog entries stay the fleet norm; this story only verifies presence, not authors content. |

## Breaking changes

- [x] No — `verify-changelog` was a stub that always passed; making it real
      can only newly FAIL a repo that genuinely has no changelog entry for its
      current version. Shepherd itself is verified green before merge.

## Rollout

- [ ] README updated — n/a (internal Makefile target, not part of the public
      Action contract).
- [ ] `memory/project.md` invariants — n/a (no invariant shifted).
- [ ] `docs/specs/DESIGN.md` reconciled — n/a (no §12 decision changed).
- [ ] Downstream notice — the six other managed repos need the follow-up
      rollout described above before their own `fleet-audit` `changelog`
      column can turn ✅; until then they render whatever the probe finds
      (likely ❌ no verify-changelog target, which is accurate — it's a real
      gap, not a story bug).

## Shipping evidence (fill at step 6a)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| stamped heading documents the version | `test/acceptance/test_SH_063_verify_changelog.sh` | ✅ |
| non-empty Unreleased documents the version | `test/acceptance/test_SH_063_verify_changelog.sh` | ✅ |
| empty Unreleased and no stamped heading fails | `test/acceptance/test_SH_063_verify_changelog.sh` | ✅ |
| missing CHANGELOG.md fails | `test/acceptance/test_SH_063_verify_changelog.sh` | ✅ |
| SKIP_CHANGELOG=1 bypasses the check | `test/acceptance/test_SH_063_verify_changelog.sh` | ✅ |
| version sourced from package.json when VERSION is absent | `test/acceptance/test_SH_063_verify_changelog.sh` | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `contract.changelog-current` | ✅ | ✅ pass + fail + bypass + missing-file paths all asserted | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 (out-of-scope) — no fleet rollout bundled into this PR | ✅ |
| New CAPs listed in §9 all appear in `docs/specs/CAPABILITIES.md` | ✅ |
| Shepherd's own `make check` passes with the real target (dogfood) | ✅ |
| `make verify-traceability` green | ✅ |
| `make check` green | ✅ |

## Post-merge notes

<Filled after the PR merges.>
