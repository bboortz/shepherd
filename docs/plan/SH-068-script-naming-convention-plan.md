---
id: SH-068
slug: script-naming-convention
story: docs/stories/SH-068-script-naming-convention.md
branch: feat/SH-068-script-naming-convention
status: in-progress    # in-progress → shipped
---

# SH-068 plan — fleet script-naming convention (warn-first)

**Story:** [SH-068](../stories/SH-068-script-naming-convention.md)

## Design delta

Adopts the `shepherd-script-naming-convention` handoff (homelab HL-026) as a
**warn-first detector**, mirroring SH-063's "new column + new CAP" shape.

- **`docs/specs/script-naming-contract.md`** (new) — authoritative definition
  of the 4-category rule (`verify-*`, `*-status`, `*-verify`, `*-check`) plus
  `lint-*`, the exemptions, and the R1→R2→R3 warn-first rollout.
- **`scripts/fleet-audit.sh`** — new `probe_script_naming()` + a `script-naming`
  column appended to the best-practice matrix via **`add_info`** (NOT `add`), so
  a violation is a severity-3 informational finding that renders in the report
  but does not feed `n_warn`/`n_bad` and cannot flip `FULLY ARMED → DRIFT`.
  Legend unchanged; matrix description + appendix gain a method note; the
  "16 fleet-contract checks" count line is left intact (script-naming is
  informational at R1, not a counted contract check).
- **`templates/scripts/verify-script-naming.sh`** (new) — the reference gate a
  spoke copies into `scripts/` and wires into `check-docs`. Accepts `--root` for
  testability; defaults to the repo it lives in.
- **`docs/specs/CAPABILITIES.md`** — new CAP `contract.script-naming`,
  bidirectionally linked to the acceptance test.
- **`test/acceptance/test_SH_068_script_naming.sh`** (new) — offline report
  assertions + the add_info wiring guard + a fixture-tree exercise of the gate
  (conforming / allowlist / violating, `.sh` and `.py`, `lint-*` + exemptions).

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Add a §12.17 to DESIGN.md (as the handoff suggested) | §12 is the *trust boundary*; a naming convention is not a trust-boundary invariant. SH-063 precedent: a fleet-contract check gets a CAP + story, not a DESIGN deepening. |
| Wire the column via `add` (verdict-affecting) at R1 | Would turn 67 fleet scripts into drift overnight — hostile. Warn-first via `add_info` gives spokes a soak window. |
| Ship the gate into spokes' `check-docs` now | Per-spoke rollout is outward-facing and owner-paced (homelab HL-027). This story ships only the hub detector + template. |
| A 5th `*-alert.sh` prefix | Handoff's own evidence did not justify it; timer-fired alert generators fold under `*-check`. |

## Breaking changes

- [ ] Yes
- [x] No — strictly additive. New column is informational; no existing gate,
      default, protected-files entry, or CAP changes. `templates/**` gains a
      file (additive onboarding content), does not modify an existing one.

## Rollout

- [ ] README updated (public contract unchanged — operator/fleet-internal)
- [ ] `memory/project.md` invariants updated (no invariant shifted)
- [ ] `docs/specs/DESIGN.md` reconciled (deliberately NOT touched — see
      alternatives; the convention is an operational contract, not §12)
- [x] Authoritative spec added at `docs/specs/script-naming-contract.md`

## Shipping evidence (fill at step 6a)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| offline run renders column + method note | `test_SH_068_script_naming.sh` S1 | ✅ |
| non-conforming script is informational, not a gap/warning | S2 (add_info wiring guard) | ✅ |
| lint-* / underscore / lib / allowlist exempt | S4, S5 | ✅ |
| repo with no scripts/ is clean | gate S4 path + probe fast-path | ✅ |
| hub conforms on day one | verified by inspection 2026-12-05 (operator-live) | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `contract.script-naming` | yes | gate exit 0 (clean) + exit 1 (violating .sh/.py) | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 (out-of-scope) — no per-spoke rollout, no verdict promotion | ✅ |
| New CAPs listed in §9 all appear in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (DESIGN §12) | ✅ |
| Budget caps unchanged | n/a |
| `make verify-traceability` green | ✅ |
| `make check` green | ✅ |

## Post-merge notes

_To fill after merge._
