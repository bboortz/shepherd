# Handoff — eliminating `❔` cells in the fleet audit (for hermes)

**From:** investigation session 2026-12-02 (benni)
**Branch context:** `dev` (audit snapshot: a `fleet-audit-2026-12-02.md` run under `docs/specs/`, not committed — regenerate with `make fleet-audit`)
**Produced by:** `scripts/fleet-audit.sh` (SH-057), fleet-health rows SH-062.
**Scope:** 7 armed repos — shepherd (hub), healthy, beaconry, ham-radio-compass
(HRC, npm), homelab, kernel-test, forge.

This document is self-contained. It captures *why* every `❔` in the 2026-12-02
audit is there, which ones are real gaps vs by-design N/A, and the exact work to
turn each into a true ✅/❌. Live-probed 2026-12-02 ~05:48 CET. Everything below
is **diagnosed** unless marked `OPEN`.

Legend (audit): ✅ conformant · ⚠️ partial · ❌ violating · ⏭ offline · ❔
unreachable/no-access.

---

## 1. The problem

The live audit renders 18 `❔` cells. `❔` collapses four unrelated failure
modes into one symbol — "can't tell". That is honest (never a false ❌) but it
hides which cells are *fixable gaps* vs *correctly N/A*. This handoff splits
them so the fleet can reach an all-`✅`/`❌` audit with no unknowns that aren't
structurally N/A.

The 18 cells, by root cause:

| # | Root cause | Cells | Real gap? |
|---|---|---|---|
| A | Hub self-audit N/A (shepherd *is* the reusable workflow) | 6 | No — by design |
| B | `shepherd cron` probes a workflow name the hub doesn't have | 1 | No — script bug |
| C | `ci-patch` caught a transient empty `gh run list` | 1 | No — stale/robustness |
| D | Security scanners not enabled on the repos | 10 | **Yes** |

A+B+C are **script-side** (track B below). D is **repo config** (track A below).

---

## 2. Diagnosis — the four causes

### 2a. Hub self-audit N/A (6 cells) — by design, not a gap

Rows for `bboortz/shepherd`:

- Arming matrix: **Caller, Gates, Secret, Pin**
- Best-practice matrix: **shepherd, gates**

Shepherd is the fleet HUB — it *is* `reusable-shepherd.yml` /
`reusable-shepherd-gates.yml`. It has no caller workflow calling itself, no
`shepherd-gates.yml` caller, no managed-repo `ANTHROPIC_API_KEY`, and no caller
`@<sha>` pin to compare. `probe_caller` (L185), `probe_gates` (L191),
`probe_secret` (L198), `probe_pin` (L216) all short-circuit to `❔|hub — …`.

Nothing is missing. The only way to make these cells *positive* is to give the
hub its own probe variant asserting the authoritative artifact exists — both are
present on `dev`:

```
.github/workflows/reusable-shepherd.yml
.github/workflows/reusable-shepherd-gates.yml
```

See track B, §4b, for the proposed hub-positive probes. **Decision needed
(`OPEN: hub cells`):** make them ✅-when-reusable-present, or leave them `❔`
with a legend note that `❔` on the hub row means N/A-by-design.

### 2b. `shepherd cron` ❔ — naming mismatch (1 cell, script bug)

`run_concl shepherd.yml` (called L746) looks for a workflow file literally named
`shepherd.yml`. The hub has **no such file** (`HTTP 404`). The hub dogfoods via
**`bump.yml`** (DESIGN §7) — last run ✅ `success` 2026-12-02 04:02Z. So the
cell should read the hub's `bump.yml` conclusion, not be blank.

Hub workflow inventory (live):
```
bump.yml  ci-branch.yml  ci-nightly.yml  ci-patch.yml  ci-release.yml
digest.yml  discover.yml  injection-drill.yml
reusable-shepherd-gates.yml  reusable-shepherd.yml  reusable-verify.yml
```

Managed repos call `shepherd.yml` (the caller) — so `run_concl shepherd.yml` is
correct for them, wrong for the hub. Fix: hub maps the "shepherd cron" column to
`bump.yml`. See §4a.

### 2c. `ci-patch` ❔ — stale / transient (1 cell, robustness)

`ci-patch.yml` has **3 successful runs**; the exact audit query
(`gh run list -R bboortz/shepherd --workflow ci-patch.yml -L 1 --json
conclusion,status --jq '.[0].conclusion // .[0].status'`) returns `success`
right now. The 05:42 audit caught a transient empty result from `gh run list`,
which `run_concl` (L531–534) maps to `""` → `❔|no runs` — **indistinguishable
from a workflow that genuinely never ran**. Re-running the audit clears this
cell today.

Robustness gap: a failed/rate-limited API call reads identically to "never ran".
See §4c for the suggested hardening (retry / distinguish error from empty).

### 2d. Security-alert block (10 cells) — scanners not enabled (REAL gaps)

**Not a token-scope problem.** The session token has scopes
`gist, read:org, repo, workflow` (no `security_events`), but `repo` reads alerts
fine wherever the scanner is *on* — proven below (dep-alerts OK on 6/7). The `❔`s
are **enablement**, confirmed by the distinct HTTP errors the script hides:

Live per-repo alert-API state (2026-12-02):

| Repo | vis | dep-alerts | secret-alerts | code-alerts |
|---|---|---|---|---|
| bboortz/shepherd | public | ✅ OK | ✅ OK | ❔ 404 no analysis |
| bboortz/healthy | public | ✅ OK | ❔ 404 disabled | ❔ 404 no analysis |
| bboortz/beaconry | public | ✅ OK | ✅ OK | ❔ 404 no analysis |
| bboortz/ham-radio-compass | public | ✅ OK | ✅ OK | ❔ 404 no analysis |
| bb-claw/homelab | **private** | ❔ 403 disabled | ❔ 404 disabled | ❔ 403 Code Security off |
| bb-claw/kernel-test | public | ✅ OK | ❔ 404 disabled | ❔ 404 no analysis |
| bboortz/forge | public | ✅ OK | ✅ OK | ❔ 404 no analysis |

Breakdown of the 10 real-gap cells:

- **code-alerts — all 7.** CodeQL / code scanning has never run on any repo
  (`404 no analysis found`, or `403 Code Security must be enabled` on private
  homelab). Nothing to query → `❔` is honest. Enable code scanning + one
  analysis run.
- **secret-alerts — 3** (healthy, kernel-test, homelab). `secret scanning is
  disabled`. The other 4 already have it on (read OK). Enable it.
- **dep-alerts — 1** (homelab). `Dependabot alerts are disabled` on a private
  bb-claw repo. Enable Dependabot alerts.

---

## 3. Track A — enable the scanners (the 10 real cells)

**These are outward-facing config changes to live repos. Confirm the exact set
with benni before running; nothing here is reversible-by-accident but it does
turn on scanning + potential alert noise.** All read-only until benni approves.

### 3a. Dependabot alerts — homelab (1 cell → dep-alerts)

```sh
gh api -X PUT repos/bb-claw/homelab/vulnerability-alerts
```

Idempotent. Clears homelab `dep-alerts` once the first scan completes.

### 3b. Secret scanning — healthy, kernel-test, homelab (3 cells)

Public repos (healthy, kernel-test) — free:

```sh
gh api -X PATCH repos/bboortz/healthy \
  -f 'security_and_analysis[secret_scanning][status]=enabled'
gh api -X PATCH repos/bb-claw/kernel-test \
  -f 'security_and_analysis[secret_scanning][status]=enabled'
```

### 3c. Code scanning (CodeQL default setup) — all 7 (7 cells)

```sh
for r in bboortz/shepherd bboortz/healthy bboortz/beaconry \
         bboortz/ham-radio-compass bb-claw/kernel-test bboortz/forge; do
  gh api -X PUT "repos/$r/code-scanning/default-setup" -f state=configured
done
```

Default setup picks languages automatically; the first analysis runs async —
the `❔` → ✅/❌ flip lands only after it completes (minutes to an hour). Repos
with **no CodeQL-supported language** (e.g. a pure-Zig or pure-shell repo) may
reject default setup — `OPEN: code-scanning language coverage` — for those,
either a custom CodeQL workflow or accept `❔|code scanning not applicable` as a
legitimate N/A (track B could special-case it like the hub).

### 3d. `bb-claw/homelab` — private-repo wrinkle (`OPEN: homelab GHAS`)

homelab is **private**. Secret scanning and code scanning on private repos need
**GitHub Advanced Security**, which may require an org-level setting or billing
on `bb-claw`. The PATCH/PUT above will fail if GHAS isn't available. Decide:
enable GHAS for bb-claw, or accept homelab secret/code cells stay `❔` and
document them as "private, no GHAS" in the audit legend. Dependabot alerts
(3a) work on private repos without GHAS.

---

## 4. Track B — script fixes (the 8 structural cells)

All edits are to `scripts/fleet-audit.sh` (not §12-protected). Add matching
appendix-method notes + update `test/acceptance/test_SH_057_fleet_audit.sh` and
`test_SH_062_fleet_health.sh`. Follows the DD-TGD exception path as a
`fix/`/`chore/` **unless** the hub-positive probes (§4b) change observable
contract — then it wants an SH-NNN story.

### 4a. Hub `shepherd cron` → `bump.yml` (fixes 2b)

In the pipeline-health row build (L744–L753), the "shepherd cron" column calls
`run_concl shepherd.yml`. Make it hub-aware:

```sh
if [ "$r" = "$hub" ]; then add "shepherd cron" "$(run_concl bump.yml)"
else                        add "shepherd cron" "$(run_concl shepherd.yml)"; fi
```

`$hub` is already computed (L106–110). Appendix note: "shepherd cron — managed
repos probe the `shepherd.yml` caller; the hub probes its dogfood `bump.yml`."

### 4b. Hub-positive caller/gates/pin/secret (addresses 2a — `OPEN: hub cells`)

Instead of `❔|hub …`, assert the authoritative hub artifacts:

- `probe_caller` hub branch → ✅ iff `reusable-shepherd.yml` present.
- `probe_gates` hub branch → ✅ iff `reusable-shepherd-gates.yml` present.
- `probe_pin` hub branch → N/A stays honest (no caller to pin) — keep `❔` or
  render a dedicated `—` glyph; **do not** fake a ✅.
- `probe_secret` hub branch → keep `❔` (hub is not a managed target) or `—`.

Recommendation: flip **Caller** and **Gates** to ✅ (they assert something real);
leave **Pin** and **Secret** as explicit N/A. This needs benni's call because it
changes what the hub row *means* — hence `OPEN: hub cells`.

### 4c. Distinguish API failure from "no runs" (hardens 2c)

`run_concl` (L527–538): an empty `gh run list` currently always → `❔|no runs`.
Separate the two:

- capture `rc=$?` from the `gh run list` call; on `rc != 0` emit `❔|run list not
  accessible` (transient/scope), distinct from a real empty result.
- optionally one retry on empty-with-rc-0 before concluding "no runs", to absorb
  the eventual-consistency blip that produced the 2026-12-02 `ci-patch` `❔`.

This won't change steady-state output but stops a transient blip from reading as
a permanent gap.

---

## 5. Sequencing

1. **Track B first** (§4a is a one-liner; §4c is low-risk hardening). These make
   the *next* audit truthful for the hub without touching any repo. Re-run
   `make fleet-audit` → hub `shepherd cron` ✅ (bump.yml), `ci-patch` ✅,
   6 hub cells resolved per the §4b decision.
2. **Track A §3a + §3b** (Dependabot + public-repo secret scanning) — low blast
   radius, immediate.
3. **Track A §3c** (code scanning) — async; expect the audit to show `❔` until
   the first CodeQL run completes, then re-run the audit.
4. **Resolve the two OPENs** (`homelab GHAS`, `code-scanning language coverage`)
   with benni before declaring the security block closed — some cells may be
   *legitimately* N/A and should be documented as such, not force-enabled.

---

## 6. Acceptance (how hermes proves it done)

- `make fleet-audit` (live, authenticated) produces a report whose **only** `❔`
  cells are ones explicitly documented as N/A-by-design (hub Pin/Secret, and any
  repo the OPENs rule out). No `❔` for a scanner that *could* be on.
- Hub row: `shepherd cron` = `bump.yml`'s real conclusion; `ci-patch` = ✅ (not
  `❔`); Caller/Gates per the §4b decision.
- `gh api repos/bb-claw/homelab/dependabot/alerts?state=open` returns 200 (not
  403) → homelab `dep-alerts` is ✅/⚠️/❌, never `❔`.
- `secret-scanning/alerts` returns 200 on healthy + kernel-test (+ homelab iff
  GHAS enabled).
- `code-scanning/alerts` returns 200 on every repo with a CodeQL-supported
  language after the first analysis; language-less repos documented as N/A.
- Appendix-method notes updated for the hub `bump.yml` mapping and any new N/A
  semantics; SH-057 / SH-062 acceptance tests still green.
- The audit's `HEALTH` verdict is derived from cells that are now real signal,
  not masked unknowns.

---

## 7. OPEN items for benni

- `OPEN: hub cells` — flip hub Caller/Gates to ✅ (assert reusable-* present), or
  keep the hub row `❔` = N/A-by-design with a legend note? (§4b)
- `OPEN: homelab GHAS` — enable GitHub Advanced Security on private
  `bb-claw/homelab` (unlocks secret + code scanning), or accept those two cells
  as documented N/A? (§3d)
- `OPEN: code-scanning language coverage` — for any repo CodeQL default setup
  can't analyze (no supported language), add a custom workflow or treat
  code-alerts as N/A for that repo? (§3c)
