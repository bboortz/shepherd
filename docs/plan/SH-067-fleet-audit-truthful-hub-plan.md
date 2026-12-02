---
id: SH-067
slug: fleet-audit-truthful-hub
story: docs/stories/SH-067-fleet-audit-truthful-hub.md
branch: feat/SH-067-fleet-audit-truthful-hub
status: in-progress    # in-progress → shipped
---

# SH-067 plan — fleet-audit: truthful hub cells + run-list robustness

**Story:** [SH-067](../stories/SH-067-fleet-audit-truthful-hub.md)

## Goals

1. Eliminate the **script-side** `❔` cells identified in
   `docs/plan/HANDOFF-fleet-audit-unknowns.md` (root causes A, B, C — 8 cells
   total) without touching any repo's live GitHub configuration (Track A of
   the handoff stays a separate, approval-gated change).
2. Give the audit a vocabulary for "N/A by design" (`—`) distinct from "can't
   tell" (`❔`), so a reader can trust that every remaining `❔` is either a
   live API hiccup or a genuinely unresolved access problem — never a
   structural certainty disguised as an unknown.
3. Harden `run_concl` so a transient `gh run list` API failure can never read
   identically to "this workflow has never run".

## Design delta

Edited file: `scripts/fleet-audit.sh` only (not §12-protected). No new files
besides this story/plan pair and the test/CHANGELOG/INDEX/CAPABILITIES edits
below.

- **Glyph** — `NAD="—"` added next to the existing `OK/WARN/BAD/SKIP/NA`
  defs. No change to `record()`/`add()`/`add_info()`/`add_health()`: those
  functions already only match `$BAD`/`$WARN`/`$SKIP` in their `case`
  statements, so any other symbol (including the pre-existing `$NA` and the
  new `$NAD`) is already a tally no-op. Verified by reading the functions,
  not by adding a redundant case arm.
- **`probe_caller` / `probe_gates`** — hub branch changed from
  `echo "$NA|hub — …"` to `probe_file .github/workflows/reusable-shepherd.yml`
  / `reusable-shepherd-gates.yml` respectively (reusing the existing
  `probe_file` helper, which already returns `$OK|`/`$BAD|<path> missing`).
- **`probe_secret`** — hub branch changed from `$NA|hub — not a managed
  target …` to `$NAD|hub — not a managed target (N/A by design)`.
- **`probe_pin`** — hub branch changed from `$NA|hub — is the reusable
  workflow (no caller to pin)` to `$NAD|hub — no caller to pin (N/A by
  design)`.
- **Pipeline-health row build** — `add "shepherd cron" "$(run_concl
  shepherd.yml)"` wrapped in `if [ "$r" = "$hub" ]; then … bump.yml … else …
  shepherd.yml … fi`. `$hub` is already computed earlier in the script
  (SH-060 mechanism) — no new state needed.
- **`run_concl`** — captures `rc=$?` right after the `gh run list` call.
  `rc != 0` → immediate `$NA|run list not accessible` (no retry — a confirmed
  API failure shouldn't spend a second call). `rc == 0` and `$c` empty → one
  retry of the identical `gh run list` call before falling into the existing
  `case` statement (so `success`/`failure`/etc mapping is untouched; only the
  "empty" path gained a retry + the new rc-failure branch).
- **Legend line** — appended
  `· — N/A by design (hub cell that cannot structurally apply).`
- **Appendix method notes** — new "Hub row (SH-067)" bullet (Caller/Gates
  assert real artifacts; Pin/Secret render `—`); new "shepherd cron (SH-067)"
  bullet (hub probes `bump.yml`, managed repos probe `shepherd.yml`);
  "Pipeline health" bullet extended with the rc-distinction + one-retry note.
- The Best-practice conformance matrix's "16 fleet-contract checks" line is
  **unchanged** — this story adds no column, it only makes two existing
  arming-matrix cells and one pipeline-health cell truthful.

Edited files (docs/test, not script):

- `test/acceptance/test_SH_057_fleet_audit.sh` — 3 new offline-observable
  assertions: `"N/A by design"` (legend clause), `"bump.yml"` (method note),
  `"SH-067"` (story reference). The live hub-flip and `run_concl`
  rc-distinction are **not** asserted here — they need `gh` against the real
  hub/repos and are operator-exercised at `make fleet-audit` time, consistent
  with every other live cell in this script (SH-057 §7 posture). Every
  pre-existing assertion is kept, unmodified.
- `test/acceptance/test_SH_062_fleet_health.sh` — untouched; this story adds
  no fleet-health column and the file's existing assertions don't reference
  any cell this story changes. Re-run to confirm it stays green (not edited).
- `docs/stories/SH-067-fleet-audit-truthful-hub.md` / this plan doc.
- `docs/stories/INDEX.md` — SH-067 row after SH-066 (`in-progress`).
- `CHANGELOG.md` — `[Unreleased] → Added` entry.
- `docs/specs/CAPABILITIES.md` — no new CAP row; `fleet.audit.repeatable`'s
  existing row already covers the arming matrix this story makes truthful,
  and its bidirectional test pointer (`test_SH_057_fleet_audit.sh`) is
  unchanged in location, only grown in assertion count.
- `VERSION` — **unchanged** (`0.13.6-rc8`). Shepherd batches unreleased notes
  under `## [Unreleased]`; it stamps a version only at release time
  (`dev-cycle-contract.md` convention), so this PR does not bump it.

## Testing

- `sh test/acceptance/test_SH_057_fleet_audit.sh` — grown assertions, green.
- `sh test/acceptance/test_SH_062_fleet_health.sh` — unmodified, confirmed
  still green (proves this change has no fleet-health blast radius).
- `scripts/fleet-audit.sh --offline --out /tmp/fa.md` — manual smoke; confirms
  the legend/method-note text renders without `gh`.
- `make check` (full gate) — green before pushing.
- Live acceptance (**operator-exercised, documented here, not run in CI**):
  after merge, `make fleet-audit` (authenticated) should show the hub row's
  Caller/Gates ✅ (reusable-*.yml present on dev), Pin/Secret `—`, and
  `shepherd cron` reflecting `bump.yml`'s real last-run conclusion.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Keep hub Caller/Gates as blanket `❔` (leave §4b at the handoff's "OPEN" state) | The handoff explicitly resolves this: both reusable-*.yml files are known-present on dev, so a real ✅/❌ assertion is strictly more informative than "can't tell" and costs nothing extra (`probe_file` already exists). |
| Reuse `$NA` for Pin/Secret instead of a new `$NAD` glyph | Collapses "structurally can't apply, ever" with "today unreachable, might resolve on retry" — exactly the ambiguity this story exists to remove. A distinct glyph lets a reader skip N/A-by-design cells without wondering if they're a live gap. |
| Retry `run_concl` on API failure (rc!=0), not just on empty-with-rc-0 | A failed `gh` call (bad scope, rate limit, repo gone) won't self-heal on an immediate retry; spending a second API call on a confirmed failure is wasted budget. Retry only the ambiguous "succeeded but empty" case, which the handoff's §2c incident shows IS a transient blip. |
| Promote this as a `fix/`/`chore/` branch per the handoff's default DD-TGD path | The handoff itself flags: hub-positive probes change the *observable contract* (new glyph, hub cells flip from always-❔ to real ✅/❌/—), which the fleet's own convention treats as a real story, not a chore — hence SH-067 with a full plan doc. |

## Breaking changes

- [x] No — every change narrows an existing `❔` to a more specific symbol
      (`✅`/`❌`/`—`) or a more specific `❔` message; no cell that was
      previously ✅/⚠️/❌ changes meaning, and no counter logic changes (NAD
      tallies identically to NA, which already tallied as a no-op).

## Rollout

- [ ] README updated — n/a (internal audit tooling, not part of the public
      Action contract).
- [ ] `memory/project.md` invariants — n/a (no invariant shifted).
- [ ] `docs/specs/DESIGN.md` reconciled — n/a (no §12 decision changed).
- [ ] Downstream notice — Track A of the handoff (enabling scanners on
      Dependabot/secret-scanning/code-scanning across the fleet) remains a
      separate, benni-approved follow-up; this story does not block or
      precede it.

## Shipping evidence (fill at step 6a)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| hub shepherd-cron probes bump.yml | `test_SH_057_fleet_audit.sh` (method note, offline) + live operator check | ✅ |
| managed repo shepherd-cron still probes shepherd.yml | code inspection (`else` branch unchanged) | ✅ |
| hub Caller/Gates assert the reusable artifacts | live operator check (`make fleet-audit`) | documented, not CI-run |
| hub Pin/Secret render N/A-by-design | `test_SH_057_fleet_audit.sh` (legend assertion, offline) + live check | ✅ |
| run_concl distinguishes API failure from no runs | live operator check (needs `gh`) | documented, not CI-run |
| NAD never feeds a gap/warning counter | code inspection (`record()` case arms) | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `fleet.audit.repeatable` (extended) | ✅ | ✅ offline structure asserted; live hub/run_concl paths documented as operator-exercised (same posture as every other live cell) | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 (out-of-scope) — no Track A / repo-config change bundled in | ✅ |
| §9 Capabilities section — no new CAP, existing CAP row's pointer unchanged | ✅ |
| `make check` green | pending — run before push |
| `make verify-traceability` green | pending — run before push |

## Post-merge notes

<Filled after the PR merges.>
