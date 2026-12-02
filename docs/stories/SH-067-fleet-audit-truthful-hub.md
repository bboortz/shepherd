---
id: SH-067
slug: fleet-audit-truthful-hub
status: in-progress        # draft → ready → in-progress → shipped
created: 2026-12-02
owner: @benni
---

# SH-067 — fleet-audit: truthful hub cells + run-list robustness

## 1. Who is the consumer?

The **operator** of the fleet (today: @benni), reading `make fleet-audit`'s
report. `docs/plan/HANDOFF-fleet-audit-unknowns.md` (investigation session
2026-12-02) found 8 of the audit's 18 `❔` cells are **script-side**: either a
genuine script bug (a probe looks for a workflow name the hub doesn't have,
or collapses an API failure into "no runs"), or a blanket N/A that could
instead assert something real. This story fixes all 8 without touching any
repo's live configuration (that's Track A of the handoff, out of scope here).

## 2. When does the story fire?

Every `make fleet-audit` / `scripts/fleet-audit.sh` run, live or `--offline`.
The hub row (`bboortz/shepherd`) and every repo's pipeline-health
`shepherd cron` / `ci-*` cells render differently after this change.

## 3. What does success look like?

**New glyph** `NAD="—"` (em-dash) for "N/A by design" — a cell that cannot
structurally apply, as opposed to `❔` ("can't tell, might be fixable").
Tallied identically to `$NA` by the existing `record()`/`add()`/`add_info()`/
`add_health()` functions (neither symbol matches a `$BAD`/`$WARN`/`$SKIP` case
arm, so neither is ever counted as a gap or a warning — verified by
inspection, no counter logic changed).

**Hub-aware `shepherd cron`** (pipeline-health row): the hub has no
`shepherd.yml` caller (`404`) — it dogfoods via `bump.yml`. The column now
probes `bump.yml` for the hub row and `shepherd.yml` for every managed repo.

**Hub-positive Caller/Gates probes** (arming matrix): instead of a blanket
`❔|hub …`, the hub row asserts its own authoritative artifact — ✅ iff
`.github/workflows/reusable-shepherd.yml` (Caller) /
`reusable-shepherd-gates.yml` (Gates) is present on the hub's default branch.
Both are real assertions (they could legitimately render ❌ if the file were
ever removed), not a fake-always-green.

**Hub Pin/Secret → `—`**: the hub structurally has no caller to pin and no
managed-repo secret to check — this is N/A *by design*, not "can't tell", so
it renders the new `NAD` glyph instead of `NA`.

**`run_concl` API-failure/no-runs distinction**: captures `rc=$?` from the
`gh run list` call. `rc != 0` → `❔|run list not accessible` (API/scope
failure) — returned immediately, never retried. `rc == 0` and empty output →
one retry (absorbs an eventual-consistency blip) before concluding
`❔|no runs`. The success/failure/cancelled/etc mapping is unchanged.

**Legend + Appendix**: the legend gains a `— N/A by design …` clause; the
method notes document the hub's `bump.yml` cron mapping and the hub
Caller/Gates/Pin/Secret semantics. The "16 fleet-contract checks" count line
is unchanged (no new column, no new check).

## 4. How urgent?

- [ ] Security-critical
- [x] Correctness (the hub row and a transient-blip `ci-patch` cell render
      indistinguishable "can't tell" when the real state is knowable)
- [x] Quality-of-life (shrinks the audit's unknown-cell count from 18 toward
      the 10 that are genuinely repo-config gaps, per the handoff's Track A/B
      split)
- [ ] Onboarding

## 5. Happy path

```
$ scripts/fleet-audit.sh --offline --out /tmp/fa.md
$ grep -A2 'N/A by design' /tmp/fa.md
Legend: ✅ conformant · ⚠️ partial / contract-permitted alias · ❌ missing or
violating · ⏭ not checked (offline) · ❔ unreachable / no access · — N/A by
design (hub cell that cannot structurally apply).
```

Live (operator-exercised, not run in CI):

```
$ make fleet-audit
...
| `bboortz/shepherd` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | — | ✅ | — |   # Caller/Gates ✅, Pin/Secret —
...
| `bboortz/shepherd` | ✅ |   ...   |                           # shepherd cron now bump.yml's real conclusion
```

## 6. Edge cases / failure modes that matter

- **Hub's `reusable-shepherd.yml`/`reusable-shepherd-gates.yml` ever removed**
  — Caller/Gates correctly flip to ❌ (a real assertion, not a rubber stamp).
- **`gh run list` genuinely transient-empty** (the 2026-12-02 `ci-patch`
  incident) — one retry absorbs it; if still empty after the retry, `❔|no
  runs` stands (honest — could be either a real never-ran or a slower
  eventual-consistency window than one retry covers).
- **`gh run list` hard-fails** (rate limit, revoked scope, repo deleted mid-run)
  — `❔|run list not accessible` immediately, no retry (retrying a confirmed
  failure wastes an API call and risks compounding the rate limit).
- **A managed repo matching `$hub`'s string by coincidence** — `$hub` is
  derived from `$root`'s own git remote (SH-060 mechanism, unchanged here), so
  this can't happen without the script's own checkout being misconfigured.
- **NAD tallying** — verified `record()` already treats any symbol other than
  `$BAD`/`$WARN`/`$SKIP` as a no-op; `$NAD` needs no new case arm, so there is
  no way for `—` to accidentally feed a gap/warning counter.

## 7. Out of scope

- Track A of the handoff (enabling scanners on live repos — Dependabot,
  secret scanning, code scanning) — a separate, outward-facing, approval-gated
  change to repo configuration, not a script fix.
- The `OPEN:` items in the handoff (`homelab GHAS`, `code-scanning language
  coverage`) — repo-config decisions for benni, not a fleet-audit.sh edit.
- No change to the `n` column counts or the Best-practice conformance matrix's
  "16 fleet-contract checks" line — this story touches only the Arming matrix
  (Caller/Gates/Pin/Secret hub cells) and Pipeline health (`shepherd cron`,
  `run_concl` robustness), neither of which adds or removes a column.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: hub shepherd-cron probes bump.yml, not shepherd.yml
  Given the current repo ($r) equals the hub ($hub)
  When  the pipeline-health row is built
  Then  the "shepherd cron" cell is run_concl's conclusion for bump.yml

Scenario: managed repo shepherd-cron still probes shepherd.yml
  Given the current repo is NOT the hub
  When  the pipeline-health row is built
  Then  the "shepherd cron" cell is run_concl's conclusion for shepherd.yml

Scenario: hub Caller/Gates assert the reusable artifacts
  Given the current repo equals the hub
  When  probe_caller / probe_gates run
  Then  each echoes probe_file's result for reusable-shepherd(-gates).yml

Scenario: hub Pin/Secret render N/A-by-design, not a bare unknown
  Given the current repo equals the hub
  When  probe_pin / probe_secret run
  Then  each echoes "$NAD|...(N/A by design)"

Scenario: run_concl distinguishes API failure from no runs
  Given gh run list exits non-zero
  When  run_concl runs
  Then  it echoes "$NA|run list not accessible" without retrying
  Given gh run list exits zero with empty output
  When  run_concl runs
  Then  it retries once before concluding "$NA|no runs"

Scenario: NAD never feeds a gap/warning counter
  Given a cell carries the NAD symbol
  When  record()/add()/add_info()/add_health() process it
  Then  n_bad/n_warn/h_bad/h_warn are unchanged (same as NA today)
```

The live `gh`-dependent scenarios (hub probes, `run_concl` rc-distinction) are
**operator-exercised at `make fleet-audit` time**, not run in CI — mirroring
every other live cell in `scripts/fleet-audit.sh` (SH-057 §7 posture).
`test/acceptance/test_SH_057_fleet_audit.sh` gains offline-observable
assertions instead: the legend's new `—`/`N/A by design` clause, the hub
`bump.yml` method note, and the `SH-067` story reference — all render
regardless of `gh` availability. `test_SH_062_fleet_health.sh` is unaffected
(no fleet-health column touched) and stays green.

## 9. Capabilities delivered or extended

- `fleet.audit.repeatable` — **extended.** The arming matrix's hub row
  (Caller/Gates/Pin/Secret) now renders real signal instead of a blanket
  unknown, and the pipeline-health `shepherd cron` cell is hub-aware. No new
  CAP id: this is the same capability rendering more truthfully, not a new
  check or column.

---

## Plan doc

[`docs/plan/SH-067-fleet-audit-truthful-hub-plan.md`](../plan/SH-067-fleet-audit-truthful-hub-plan.md).
