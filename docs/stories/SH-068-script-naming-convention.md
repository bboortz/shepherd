---
id: SH-068
slug: script-naming-convention
status: in-progress  # draft → ready → in-progress → shipped
created: 2026-12-05
owner: @benni
---

# SH-068 — fleet script-naming convention (warn-first)

## 1. Who is the consumer?

The **operator** of the fleet (today: @benni), reading `make fleet-audit`'s
report, and secondarily every **spoke owner** who will eventually rename a
handful of scripts to clear the new column. Origin: the
`shepherd-script-naming-convention` handoff authored by `bb-claw/homelab`
after HL-026 (2026-12-05), which found 67 `verify-*`/`*-verify`/`*-check`/
`*-status`/`lint-*` scripts across 7 fleet repos with no convention tying a
script's name to its operational category.

## 2. When does the story fire?

Every `make fleet-audit` / `scripts/fleet-audit.sh` run (live mode). A new
`script-naming` column is probed against every `scripts/**/*.sh` (and, decision
Q3 below, `*.py`) on each repo's default branch. Also fires locally in any
spoke that adopts the shipped `scripts/verify-script-naming.sh` gate via its
`check-docs` tier — but that per-spoke gate rollout is **out of scope here**
(tracked as follow-ups; this story lands only the hub-side detector + template).

## 3. What does success look like?

**A new `script-naming` column** in `fleet-audit`'s best-practice matrix. For
each repo it reports, from the default-branch tree:

- `✅` — every non-exempt `scripts/**/*.{sh,py}` conforms to the 4-prefix rule
  (or `lint-*`), or there is no `scripts/` directory (rendered `✅|no scripts/`
  — nothing to violate).
- `⚠️` — one or more scripts violate the rule, with a count and the offending
  paths in the finding note.

**Warn-first wiring (the central design point).** At R1 the column is appended
via `add_info()`, NOT `add()` — so a violation is a severity-3 informational
finding that renders in the report but **does not feed `n_warn`/`n_bad`** and
therefore **cannot flip `FULLY ARMED → DRIFT`**. This mirrors how `dev==main`
is already handled. Rationale: a detector that turns 67 scripts red overnight
is hostile; the soak window lets each owner pick up a cheap rename PR before it
bites. Promotion to verdict-affecting is a *later* story (see §7, Rollout).

**Exemptions, matching the handoff:** `scripts/lib/**`, underscore-prefixed
helpers (`**/_*.{sh,py}`), and any basename listed in the target repo's
`scripts/.naming-allowlist` (one entry per line, `#` comments ignored).

**The rule** (basename-based), correcting a bug in the handoff pseudocode:

- OK: `verify-*`, `lint-*`, `*-status.{sh,py}`, `*-verify.{sh,py}`,
  `*-check.{sh,py}`.
- A script whose basename contains none of `verify`/`check`/`status`/`lint` is
  **not subject** to the rule (e.g. `fleet-audit.sh`, `gate-diff-size.sh`).
- Everything else that *does* contain one of those words but doesn't match an
  OK form is a violation (e.g. `check-docs.sh` → should be `verify-docs.sh`;
  `docker-image-check.sh` with no `-check.sh`… actually matches `*-check.sh`, OK).

**Template shipped:** `templates/scripts/verify-script-naming.sh` — the
reference gate a spoke copies into its own `scripts/` and wires into
`check-docs`. (Shipping the template is in scope; *rolling it out* to spokes is
not.)

**Hub self-check passes on day one.** All of shepherd's own
`scripts/**/*.sh` already conform (verified 2026-12-05): the four `verify-*.sh`,
`verify-shepherd-yml.sh`, and the rest carry no trigger word. The reference
implementation is clean without a rename.

## 4. How urgent?

- [ ] Security-critical
- [ ] Correctness
- [x] Quality-of-life (one convention stops 67 scripts re-diverging 7 ways;
      makes Shepherd's verifier portable across the operational layer)
- [ ] Onboarding

## 5. Happy path

```
$ scripts/fleet-audit.sh --offline --out /tmp/fa.md
# Offline: the script-naming column renders ⏭ for every repo (live cell),
# the legend + appendix gain the script-naming method note, the column header
# appears. CI proves the procedure is well-formed without the network.

$ make fleet-audit            # live
# Best-practice matrix gains a `script-naming` column. A spoke with
# check-docs.sh (no verify- prefix) shows ⚠️ there, and a line appears under
# Findings as ℹ️ (informational — does NOT change the VERDICT line):
#   ℹ️ script-naming · `bb-claw/homelab` — 6 script(s) violate naming: scripts/check-docs.sh …
# VERDICT is computed exactly as before — the new column can't move it at R1.
```

## 6. Edge cases / failure modes that matter

- **Repo with no `scripts/` dir** — `✅|no scripts/` (nothing to violate), not
  `❔`. Fast-path return before the tree walk.
- **`lint-*` scripts** — explicitly OK (decision Q4). The handoff's pseudocode
  had them matching the `*lint*` violation arm; this story's OK-arm lists
  `lint-*` first so `lint-updates.sh` passes. Regression-guarded by a fixture.
- **`.naming-allowlist` present** — basenames in it are skipped with their
  stated reason; a blank/`#`-only file is a no-op.
- **`*.py` siblings** (decision Q3) — the same prefix rule applies to `*.py`
  (homelab has `*-check.py`/`*-verify.py`). A repo with Python-only scripts is
  still probed.
- **Tree API unavailable / repo unreachable** — `❔|unreachable` (same degrade
  path as every other live probe), never a false `⚠️`.
- **Warn-first invariant** — a violation feeds NEITHER `n_warn` NOR `n_bad`
  (append via `add_info`). Guarded by an offline assertion that the column's
  presence with a seeded violation leaves the arming tallies untouched.

## 7. Out of scope

- **Promoting the column to verdict-affecting.** R1 is warn-only (`add_info`);
  R2 → health-affecting (`add_health`); R3 → gap (`add`, feeds `VERDICT`). Each
  promotion is its own small story at the matching release cutover. This story
  ships ONLY the R1 warn-only detector.
- **Per-spoke rename PRs.** Each spoke clearing its own violations is a
  follow-up (one small PR per repo); homelab's is HL-027. Not shepherd's work
  here.
- **Wiring `verify-script-naming.sh` into spokes' `check-docs`.** The template
  ships; adoption is per-spoke and follow-up.
- **A 5th `*-alert.sh` prefix** (decision Q2 — rejected; fold timer-fired
  alert generators under `*-check.sh`, per the handoff's own evidence).
- macOS/Windows, non-GitHub forges, non-Anthropic models — unchanged defaults.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: offline run renders the script-naming column + method note
  Given scripts/fleet-audit.sh --offline
  When  the report is generated
  Then  the best-practice matrix header contains "script-naming"
  And   the appendix documents the 4-prefix rule, lint-* allowance, and exemptions
  And   the legend is unchanged

Scenario: a non-conforming script is an informational finding, not a gap/warning
  Given a repo whose scripts/ contains check-docs.sh (no verify- prefix)
  When  probe_script_naming runs live
  Then  the cell is ⚠️ with the violation count and paths
  And   the Findings entry is ranked ℹ️ (severity 3)
  And   n_warn and n_bad are unchanged (VERDICT cannot move)

Scenario: lint-* and underscore-helpers and allowlisted names are exempt
  Given scripts/lint-updates.sh, scripts/_helper.sh, scripts/lib/x.sh,
        and scripts/.naming-allowlist listing vendored-check.sh
  When  probe_script_naming runs
  Then  none of them count as a violation

Scenario: a repo with no scripts/ directory is clean, not unknown
  Given a repo without a scripts/ directory
  When  probe_script_naming runs
  Then  the cell is ✅ "no scripts/"

Scenario: the hub conforms on day one
  Given bboortz/shepherd's own scripts/**/*.sh
  When  probe_script_naming runs against the hub row
  Then  the cell is ✅
```

Live `gh`-dependent scenarios are operator-exercised at `make fleet-audit`
time (SH-057 §7 posture). `test/acceptance/test_SH_068_script_naming.sh` gains
offline-observable assertions (column header, appendix note, legend unchanged,
story reference) plus a unit-level exercise of the rule's case logic against a
local fixture tree so the `lint-*` correction and the exemptions are guarded
without the network.

## 9. Capabilities delivered or extended

- `contract.script-naming` — **new.** Every armed repo's `scripts/**/*.{sh,py}`
  follows the 4-prefix operational convention (`verify-*` dev-cycle gate /
  `*-status` interactive probe / `*-verify` post-deploy assertion / `*-check`
  pre-change-or-timer gate), with `lint-*`, `scripts/lib/**`, `_*`-helpers and
  `scripts/.naming-allowlist` entries exempt. `fleet-audit`'s `script-naming`
  column verifies it live, warn-first (informational at R1 — does not feed the
  arming verdict). Mirrors `contract.changelog-current` (SH-063) as a
  new-column-with-new-CAP.

New CAP id goes into `docs/specs/CAPABILITIES.md` in the same PR, bidirectionally
linked to `test/acceptance/test_SH_068_script_naming.sh`.

---

## Plan doc

Lives at `docs/plan/SH-068-script-naming-convention-plan.md` (created when the
branch is cut, status `ready → in-progress`).

## Decisions taken on the handoff's 5 open questions (for @benni sign-off)

1. **Carry the layer?** YES — as a warn-first best-practice detector, not a
   verdict gate at R1. Consistent with the fleet-consistency precedents
   (SH-030 SHA-pin, SH-033 pre-push, SH-063 changelog). Fleet-side ownership
   stops 7-way re-divergence.
2. **5th `*-alert.sh` prefix?** NO — fold under `*-check.sh` (handoff's own
   evidence says no).
3. **Extend to `*.py`?** YES — same prefix rule; Python scripts are
   semantically identical to their shell siblings.
4. **`lint-*` as an explicit allowed prefix?** YES — zero-cost, matches
   reality; also fixes the handoff pseudocode bug that would have flagged it.
5. **Timing vs R3?** Warn-only now (R1) → health-affecting at R2 → enforced at
   R3 cutover. Each promotion is its own story.
