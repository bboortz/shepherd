---
id: SH-062
slug: fleet-health
story: docs/stories/SH-062-fleet-health.md
branch: feat/SH-062-fleet-health
status: in-progress    # in-progress → shipped
---

# SH-062 plan — `fleet-audit` fleet-health matrix: open escalations + security backlog

**Story:** [SH-062](../stories/SH-062-fleet-health.md)

## Design delta

Extends `scripts/fleet-audit.sh` (SH-057) with a fourth matrix and a second,
independent verdict. Strictly additive — no existing probe, column, counter, or
verdict wording changes.

New files:

- `test/acceptance/test_SH_062_fleet_health.sh` — runs the script `--offline`
  against the real `docs/FLEET.md`; asserts the `## Fleet health` section, the
  `**HEALTH:**` verdict line, the four column headers, one health row per repo,
  `INCONCLUSIVE` offline, ⏭ (never ❌) in health cells, and the appendix method
  bullets. `# CAPs: fleet.audit.health` header satisfies traceability.

Edited `scripts/fleet-audit.sh`:

- **Four new probes**, each printing `SYM|note` like the existing ones, guarded
  by `GH`/`reachable`, `403`/`404` → `❔`:
  - `probe_needs_human` — `gh issue list --label needs-human --state open --json
    number,createdAt`. ✅ none · ⚠️ open (lists `#n`) · ❌ any `createdAt` older
    than a `date -u -d '7 days ago'` cutoff (lexical ISO-8601 compare; empty
    cutoff on non-GNU `date` ⇒ nothing stale, degrade to ⚠️).
  - `probe_dep_alerts` — `gh api repos/<r>/dependabot/alerts?state=open`,
    `.security_advisory.severity`. ✅ 0 · ❌ ≥1 `high|critical` · ⚠️ only
    `medium|low`.
  - `probe_secret_alerts` — `gh api repos/<r>/secret-scanning/alerts?state=open`.
    ✅ 0 · ❌ any open.
  - `probe_code_alerts` — `gh api repos/<r>/code-scanning/alerts?state=open`,
    `.rule.security_severity_level`. ✅ 0 · ❌ ≥1 `high|critical` · ⚠️ otherwise.
- **`add_health`** — a sibling of `add`/`add_info` that appends the cell to
  `$ROW`, writes a findings line (severity 1 for ❌, 2 for ⚠️) **and feeds a
  separate `h_bad`/`h_warn` tally** — it must NOT touch `n_bad`/`n_warn`/`rbad`/
  `rwarn`, so health can never flip the arming `VERDICT`.
- **`healthbuf`** scratch file (mktemp + trap cleanup alongside the others).
- **Per-repo loop** gains a fourth `ROW` block → `healthbuf`.
- **HEALTH verdict** computed after the arming verdict: offline/empty ⇒
  `INCONCLUSIVE`; `h_bad==0 && h_warn==0` ⇒ `HEALTHY`; `h_bad==0` ⇒
  `BACKLOG PENDING`; else `UNHEALTHY`.
- **Render**: a `**HEALTH:**` line under `**VERDICT:**`, a `## Fleet health`
  section (4-column table from `healthbuf`) after `## Pipeline health`, and four
  appendix method bullets. `say` emits a `HEALTH — …` stderr line.

Edited files:

- `test/acceptance/test_SH_057_fleet_audit.sh` — +structural asserts
  (`## Fleet health`, `**HEALTH:**`, the four headers) so the two tests stay in
  lockstep.
- `docs/specs/CAPABILITIES.md` — new `fleet.audit.health` CAP row under the
  Fleet-audit section, bidirectionally linked to the new test.
- `docs/stories/INDEX.md` — SH-062 row (`in-progress`).
- `VERSION` → `0.13.6-rc5`.
- `CHANGELOG.md` — `[Unreleased] → Added` entry (SH-060/061 pattern).

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Fold backlog into the existing `FULLY ARMED`/`DRIFT` verdict | Conflates two orthogonal axes — "is the plumbing wired" vs "is the human/vuln backlog clear". A HIGH alert is not arming drift. Separate HEALTH line keeps each honest (story §3, iteration-1 decision). |
| Informational-only (like `dev==main`) | Under-sells the product's own purpose: the whole point is shrinking the vuln/escalation backlog. It deserves a verdict, not a footnote. |
| Reuse `fleet.audit.repeatable` CAP (SH-060/061 pattern) | SH-060/061 added columns to existing axes. Health is a new axis with its own verdict — a distinct capability earns a distinct CAP id for traceability. |
| Any open `needs-human` ⇒ ❌ | An open escalation is the bot working *correctly*; only an ignored (stale >7d) one is a problem. ⚠️-with-staleness-escalation rewards timely triage without punishing correct behaviour. |
| Treat a disabled scanner (`404`) as ❌ | "Can't tell" ≠ "gap". Enabling scanners is a separate contract decision (story §7); a false ❌ would make `UNHEALTHY` untrustworthy. |

## Breaking changes

- [x] No — strictly additive. No existing column, counter, verdict string, exit
      code, or CAP changes. SH-057's `VERDICT` wording is untouched; HEALTH is a
      new, separate line.

## Rollout

- [ ] README updated — n/a (fleet-audit is an internal operator tool, not part
      of the public Action contract).
- [ ] `memory/project.md` invariants — n/a (no invariant shifted; read-only
      posture preserved).
- [ ] `docs/specs/DESIGN.md` reconciled — n/a (no §12 decision changed; this
      surfaces the backlog §12 already implies).
- [ ] Downstream notice — n/a (no gate default moved).

## Shipping evidence (fill at step 6a)

Three lenses. Any ⚠️/❌ row blocks shipping — cycle back to step 4.

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| offline run renders the fleet-health section and HEALTH verdict | `test/acceptance/test_SH_062_fleet_health.sh` | ✅ |
| health columns appear for every FLEET.md repo | `test/acceptance/test_SH_062_fleet_health.sh` | ✅ |
| offline marks health cells SKIPPED, HEALTH INCONCLUSIVE | `test/acceptance/test_SH_062_fleet_health.sh` | ✅ |
| the method appendix documents each health probe | `test/acceptance/test_SH_062_fleet_health.sh` | ✅ |
| health does not alter the arming verdict wording | `test/acceptance/test_SH_062_fleet_health.sh` | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `fleet.audit.health` | ✅ | ✅ offline ⏭/INCONCLUSIVE + arming-verdict isolation asserted | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 (out-of-scope) — no scope creep (read-only, no --strict, no scanner-enforce) | ✅ |
| New CAPs listed in §9 all appear in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (DESIGN §12) — audit stays read-only | ✅ |
| Budget caps unchanged | n/a |
| `make verify-traceability` green | ✅ |
| `make check` green | ✅ |

## Post-merge notes

<Filled after the PR merges.>
