---
id: SH-062
slug: fleet-health
status: in-progress        # draft → ready → in-progress → shipped
created: 2026-11-30
owner: @benni
---

# SH-062 — `fleet-audit` fleet-health matrix: open escalations + security backlog

## 1. Who is the consumer?

The **operator** of the fleet (today: @benni), the same consumer as SH-057.
`fleet-audit` already answers "is every repo *armed* and are its pipelines
green?" It does **not** answer "is the fleet *healthy in its own terms* — are
there open escalations the human still owes, or unaddressed vulnerabilities?"
A repo can be perfectly armed (every arming/contract/pipeline cell ✅) while
five `needs-human` issues and a CRITICAL Dependabot alert sit open. SH-062 makes
that backlog visible so "FULLY ARMED" can't mask an unhealthy fleet.

## 2. When does the story fire?

On demand — `make fleet-audit` — exactly as SH-057. The health matrix is one
more section of the same one-command snapshot. Not scheduled (SH-020's digest
owns cadence).

## 3. What does success look like?

The report gains a fourth matrix, **Fleet health**, and a second
machine-derived verdict line, **HEALTH**, independent of the existing arming
verdict:

- **needs-human** — count of open issues labelled `needs-human` per repo. ✅ none
  open; ⚠️ open (lists issue numbers, pending-human); ❌ if any is stale (open
  > 7 days — an ignored escalation is a real problem).
- **dep-alerts** — open Dependabot alerts by severity. ✅ 0; ⚠️ MEDIUM/LOW only;
  ❌ any HIGH/CRITICAL (mirrors the §12 default scan scope).
- **secret-alerts** — open secret-scanning alerts. ✅ 0; ❌ any open (a committed
  credential is worst-case regardless of a nominal severity).
- **code-alerts** — open code-scanning alerts by security severity. ✅ 0; ⚠️
  MEDIUM/LOW; ❌ any HIGH/CRITICAL.

**HEALTH** verdict, three states, derived from the health cells only (the
arming `VERDICT` is unchanged and unaffected):

- `HEALTHY` — every health cell ✅.
- `BACKLOG PENDING` — ⚠️ present, no ❌ (open needs-human, MEDIUM/LOW alerts).
- `UNHEALTHY` — any ❌ (HIGH/CRITICAL alert, open secret, or stale escalation).

Mechanically checkable: the report contains a `## Fleet health` section with a
row per FLEET.md repo and a `**HEALTH:**` line. Read-only (never closes an issue
or dismisses an alert). Live cells need `gh` + the right token scope; `--offline`
renders the structure with every live cell ⏭. API `403` (no scope) and `404`
(feature disabled) both render ❔ — never a false ❌.

## 4. How urgent?

- [ ] Security-critical
- [x] Correctness (the current verdict claims "FULLY ARMED — all pipelines
      green" while an open CRITICAL alert or an un-triaged escalation is
      invisible; the audit overstates fleet health)
- [x] Quality-of-life (one glance now covers the backlog the product exists to
      shrink, not just the plumbing)
- [ ] Onboarding

## 5. Happy path

```
$ make fleet-audit
fleet-audit: VERDICT — FULLY ARMED — all 7 repos armed, all pipelines green
fleet-audit: HEALTH  — UNHEALTHY — 2 critical (3 pending): HIGH/CRITICAL alert or open secret
fleet-audit: wrote docs/specs/fleet-audit-2026-11-30.md
$ echo $?
0
```

In the report:

```
## Verdict

**VERDICT:** FULLY ARMED — all 7 repos armed, all pipelines green

**HEALTH:** UNHEALTHY — 2 critical (3 pending): HIGH/CRITICAL alert, open secret, or stale escalation

## Fleet health

| Repo | needs-human | dep-alerts | secret-alerts | code-alerts |
|---|---|---|---|---|
| `bboortz/healthy` | ✅ | ✅ 0 open | ✅ 0 open | ✅ 0 open |
| `bboortz/ham-radio-compass` | ⚠️ 2 open: #12,#15 | ❌ 3 open (1 CRITICAL) | ✅ 0 open | ✅ 0 open |
| `bb-claw/homelab` | ❌ 1 stale >7d: #9 | ⚠️ 2 open (MEDIUM/LOW) | ❌ 1 open | ❔ code scanning not accessible |
```

Exit code is 0 regardless — the audit always succeeds at *auditing*; both
verdicts live in the report, not `$?` (consistent with SH-057).

## 6. Edge cases / failure modes that matter

- **Token lacks the alerts scope (`403`)** → ❔ `(scope or disabled)`, never ❌
  or a false ✅. Same posture as SH-057's Secret cell.
- **A repo has secret-scanning / code-scanning disabled (`404`)** → ❔, not ❌ —
  "enable the scanner" is a separate recommendation, not a health gap this story
  invents (symmetric with the 403 case; both are "can't tell").
- **A private repo the token can't see** (`bb-claw/*` under a `bboortz` token) →
  `unreachable` ❔ for the whole row, exactly as the existing matrices.
- **Open needs-human is the bot working correctly** — an escalation is the
  expected output, so an open issue is ⚠️ (pending human), not ❌. Only a *stale*
  one (> 7 days) is ❌: the human stopped triaging.
- **`date -d` unavailable (non-GNU)** → staleness cutoff is empty, so nothing is
  flagged stale; open needs-human degrades to ⚠️ (never a crash, never a false ❌).
- **Health never touches the arming verdict** — a HIGH alert must not flip
  `FULLY ARMED` → `DRIFT`; the two axes are independent counters.
- **`--offline`** → every health cell ⏭, HEALTH verdict `INCONCLUSIVE`, same as
  the arming verdict offline.

## 7. Out of scope

- No auto-remediation — the audit never closes a `needs-human` issue, dismisses
  an alert, or rotates a secret. Reporting only, symmetric with SH-057's §12
  posture.
- No "enable the scanner" enforcement — a disabled secret/code scanner is ❔
  here, not a ❌ gap. Promoting scanner-enablement to a contract check is a
  separate story if wanted.
- No new `--strict` non-zero exit on `UNHEALTHY` (keeps the audit non-blocking,
  consistent with SH-057 §7).
- No scheduling — SH-020's digest owns cadence.
- No new forge, OS, or model provider.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: offline run renders the fleet-health section and HEALTH verdict
  Given gh is not consulted (--offline)
  When  scripts/fleet-audit.sh --offline --out <tmp> runs
  Then  it exits 0
  And   <tmp> contains a "## Fleet health" section
  And   <tmp> contains a "**HEALTH:**" verdict line
  And   the health table header names needs-human, dep-alerts, secret-alerts, code-alerts

Scenario: health columns appear for every FLEET.md repo
  Given docs/FLEET.md lists N repos in its Active table
  When  the audit runs --offline
  Then  the Fleet health matrix renders exactly those N repo rows

Scenario: offline marks health cells SKIPPED, HEALTH INCONCLUSIVE
  When  scripts/fleet-audit.sh --offline runs
  Then  the HEALTH verdict is INCONCLUSIVE
  And   health cells render ⏭, never ❌

Scenario: the method appendix documents each health probe
  When  the audit runs --offline
  Then  the Appendix documents needs-human, dep-alerts, secret-alerts, code-alerts
  And   it states 403/404 both render ❔ (scope or disabled)

Scenario: health does not alter the arming verdict wording
  When  the audit runs --offline
  Then  the VERDICT line still reads FULLY ARMED / DRIFT DETECTED / INCONCLUSIVE
        exactly as SH-057 (HEALTH is a separate line)
```

The acceptance test is `test/acceptance/test_SH_062_fleet_health.sh` (offline
only; the live `gh` path is exercised by the operator at `make fleet-audit`
time, as with SH-057). SH-057's test gains structural asserts for the new
section so the two stay in lockstep.

## 9. Capabilities delivered or extended

- `fleet.audit.health` — **new.** `scripts/fleet-audit.sh` emits a **Fleet
  health** matrix (open `needs-human` issues with >7-day staleness escalation,
  open Dependabot / secret-scanning / code-scanning alerts) and a second
  machine-derived **HEALTH** verdict (`HEALTHY` / `BACKLOG PENDING` /
  `UNHEALTHY`), independent of the SH-057 arming verdict. Read-only; `403`/`404`
  render ❔; `--offline` renders the structure with live cells ⏭.

New CAP id goes into `docs/specs/CAPABILITIES.md` in this PR with a
bidirectional link to the acceptance test.

---

## Plan doc

[`docs/plan/SH-062-fleet-health-plan.md`](../plan/SH-062-fleet-health-plan.md).
