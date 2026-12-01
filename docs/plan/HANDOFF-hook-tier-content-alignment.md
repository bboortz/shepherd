# Handoff — hook-tier content alignment (for hermes)

**From:** design session 2026-12-01 (benni)
**Branch context:** `feat/SH-064-push-tier-alignment`
**Supersedes the name-layer work of:** SH-042 (tier names), and amends SH-064 (push tokens).
**Scope:** 7 armed repos — shepherd, healthy, beaconry, ham-radio-compass (HRC, npm),
homelab, kernel-test, forge.

This document is self-contained. It captures the decided contract, the exact
per-repo edits, the enforcement changes, and the story breakdown. Everything
below is **decided** unless a line is marked `OPEN`.

---

## 1. The problem

Three layers of the local-gate contract were aligned over SH-042/SH-055/SH-064:
tier *names* (`hook-commit`/`hook-push`), a `check-docs` wrapper in each repo, and
the push *tokens*. Two gaps remain:

1. **The commit tier has no content contract.** `COMMIT_STEPS` drifted —
   beaconry runs a full typecheck (`type`), healthy/forge run whole-repo
   `verify-*` chains at commit. Commit should be fast, staged/affected, static.
2. **"Always-on" gates can be silently dropped.** The strict push tier is
   `lint check-docs` (SH-064 strips every other token). Gates that must run on
   every push — `verify-traceability`, `verify-changelog`, `verify-index-status` —
   only survive if they are *inside* `check-docs`. Today three repos don't wire
   them in, so they don't run at push at all.

---

## 2. The decided contract

### 2a. Commit tier (`hook-commit` / `COMMIT_STEPS`)

- Budget ≤ 15 s. Fast, static, scoped to the change.
- **Mandatory member (decision — gitleaks):** every repo's `COMMIT_STEPS` MUST
  include a staged secret-scan step `secret-scan-staged` (gitleaks over the
  staged diff). This is the commit-tier analogue of `check-docs` membership on
  push — it cannot be dropped.
- **Allowed otherwise:** formatters and linters (`*-fmt`, `*-staged`,
  `prettier-check`, `lint`, `lint-context`, cheap size guards like
  `verify-memory-size`).
- **Forbidden:** typecheck (`type`), tests (`test`, `test-*`), `build`, and
  whole-repo doc/verify chains (`verify-traceability`, `verify-sid-pins`,
  `check-docs`). Those run at push (via `check-docs`) or in `ci-branch`.
- **`secret-scan-staged` is a NEW fleet-standard target, distinct from the
  existing full-repo `secret-scan`** (shepherd L123 = `gitleaks git .`, a manual
  / CI / nightly scan — too slow for a 15 s commit gate). The staged target is
  bounded by the diff:

  ```make
  secret-scan-staged:
  	@command -v gitleaks >/dev/null 2>&1 || { echo "secret-scan-staged: gitleaks not installed — https://github.com/gitleaks/gitleaks#installing"; exit 1; }
  	@gitleaks git . --staged --redact --no-banner
  ```

  Fails closed if gitleaks is absent (same policy as shepherd's `secret-scan`).

### 2b. Push tier (`hook-push` / `PUSH_STEPS`) — amends SH-064

- Budget target well under ~30 s on a normal repo.
- Shape: **`<fast-lint-token> [<affected-test-token>] check-docs`**.
- `check-docs` is **mandatory in `PUSH_STEPS` for every repo, including npm.**
- Fast-lint token allowlist (decision 1 — big repos keep their smart variants,
  no forced rename): `lint` | `lint-updates` | `lint-staged` | `check` (npm's
  tsc+eslint alias).
- Optional affected-test token for large repos: `test-updates` (changed-files /
  changed-roles only, slow markers excluded). **Only the affected form** is
  allowed — never full `test`.
- **Forbidden in push:** full `test`, `build`, `type`, `check-smart*`, `smoke`,
  any `ci-*`, and any standalone `verify-*` token (those must reach push only
  through `check-docs`).
- Canonical examples:
  - default repo: `PUSH_STEPS = lint check-docs`
  - big/affected repo (homelab): `PUSH_STEPS = lint-updates test-updates check-docs`
  - npm repo (HRC): `PUSH_STEPS = check check-docs`

### 2c. `check-docs` membership (decision 3 — locked)

Every repo's `check-docs` target MUST fire, at minimum:

```
verify-traceability   verify-changelog   verify-index-status
```

Repo-specific extras are fine (forge `verify-sid-pins`, beaconry
`verify-docs-drift`, etc.). This is the mechanism that makes the always-on set
un-droppable under the strict push tier.

### What stays repo-native (do NOT canonicalize)

- Step names inside each `*_STEPS` list (SH-042 principle holds).
- `make check` and `make test` meanings.
- Each repo's `check-docs` *extras* beyond the mandatory three.

---

## 3. Exact per-repo edits

Legend: ✅ already conformant · ✏️ edit required.

### Commit tier

Every repo adds `secret-scan-staged` as a mandatory member — none has the target
today (shepherd's `secret-scan` is the full-repo variant, kept separately). The
"Target" column already folds it in.

| Repo | Current `COMMIT_STEPS` | Target | Action |
|---|---|---|---|
| shepherd | `yaml-lint md-lint verify-memory-size` | `yaml-lint md-lint verify-memory-size secret-scan-staged` | ✏️ add `secret-scan-staged` target + token |
| healthy | `zig-fmt shell-lint verify-traceability` | `zig-fmt shell-lint secret-scan-staged` | ✏️ drop `verify-traceability` (runs at push); add `secret-scan-staged` |
| beaconry | `lint type` | `lint secret-scan-staged` | ✏️ move `type` → `BRANCH_STEPS`; add `secret-scan-staged` |
| forge | `lint verify-sid-pins verify-traceability` | `lint secret-scan-staged` | ✏️ drop both `verify-*` (run at push); add `secret-scan-staged` |
| HRC | `prettier-check` | `prettier-check secret-scan-staged` | ✏️ add `secret-scan-staged` |
| homelab | `lint-context shellcheck-staged yamllint-staged` | `lint-context shellcheck-staged yamllint-staged secret-scan-staged` | ✏️ add `secret-scan-staged` |
| kernel-test | `shellcheck-staged` | `shellcheck-staged secret-scan-staged` | ✏️ add `secret-scan-staged` |

### Push tier

| Repo | Current `PUSH_STEPS` | Target | Action |
|---|---|---|---|
| shepherd | `lint check-docs` | same | ✅ landed (cd3bc8c) |
| kernel-test | `lint check-docs` | same | ✅ |
| healthy | `check-docs` | `lint check-docs` | ✏️ add `lint` |
| beaconry | `lint check-docs verify-version-bumped verify-changelog verify-feature-complete` | `lint check-docs` | ✏️ strip trailing `verify-*` (see sequencing guard §5) |
| homelab | `lint-updates test-updates check-docs` | `lint-updates test-updates check-docs` | ✅ **now legal** under the widened allowlist (was flagged before decision 1) |
| forge | `check-docs check-smart-strict` | `lint check-docs` | ✏️ add `lint`; move `check-smart-strict` → `ci-branch` (`BRANCH_STEPS`) |
| HRC | `check verify-changelog` | `check check-docs` | ✏️ add `check-docs` target (see below); drop explicit `verify-changelog` (now inside `check-docs`) |

### `check-docs` membership

| Repo | Current `check-docs` members | Action |
|---|---|---|
| shepherd | `verify-traceability verify-index-status verify-shipped-status verify-memory-size verify-changelog` | ✅ |
| healthy | `verify-index-status verify-traceability verify-version-bumped verify-changelog` | ✅ |
| forge | `verify-traceability verify-sid-pins verify-promises-version-bump verify-index-status verify-changelog` | ✅ |
| beaconry | `verify-docs-drift verify-docs-layout verify-version-sync verify-evidence-pointers verify-traceability verify-install-doc verify-index-status` | ✏️ **add `verify-changelog`** (target exists; currently only reached via explicit PUSH token) |
| homelab | `verify-index-status verify-changelog` | ✏️ **add `verify-traceability`** (target exists at Makefile L913) |
| kernel-test | `verify-plan-docs verify-index-status verify-changelog` | ✏️ **add `verify-traceability`** (target exists at Makefile L276) |
| HRC | *(no `check-docs` target)* | ✏️ **create `check-docs`** firing `verify-changelog` (exists) + `verify-index-status` + `verify-traceability` |

**HRC new targets:** HRC has no `verify-index-status` / `verify-traceability`
targets. Implement them as fleet-standard, mirroring the `scripts/verify-changelog.sh`
pattern shepherd already ships (a shared script vendored per repo). If an Expo
app genuinely has no story/plan/INDEX chain, the target may be a light check that
still exits non-zero on an obviously broken docs tree — confirm the intended
semantics with benni before hand-waving it to a no-op. `OPEN: HRC traceability semantics`.

---

## 4. Enforcement changes (shepherd — `shepherd-bump` + `fleet-audit.sh`)

1. **Widen the push allowlist** in `scripts/fleet-audit.sh` (around L349–L359) and
   the `--verify-prepush` Step-2 logic + `test/acceptance/test_SH_033_verify_prepush.sh`:
   - lint slot: accept `lint | lint-updates | lint-staged | check`.
   - accept optional `test-updates`.
   - keep rejecting `test` (bare), `build`, `type`, `check-smart*`, `smoke`, `ci-*`.
   - require `check-docs` present in `PUSH_STEPS` for **every** repo (drop the
     npm `{check, verify-changelog}` branch — npm now uses `check check-docs`).
2. **NEW `shepherd-bump --verify-precommit`** mirroring `--verify-prepush`:
   assert `hook-commit` is wired, `COMMIT_STEPS` passes the §2a denylist
   (no `type`/`test*`/`build`/`verify-*` chains/`check-docs`), **and
   `COMMIT_STEPS` contains the mandatory `secret-scan-staged` token.** Add a
   `precommit` column to the fleet-audit matrices + appendix method note.
3. **`check-docs` membership assertion:** a non-stub `check-docs` must fire
   `verify-traceability` + `verify-changelog` + `verify-index-status`. Natural
   home: extend `--verify-changelog` (SH-063) and/or the `check-docs` probe
   (SH-055) rather than a new flag. Exit non-zero if any of the three is absent
   from the resolved `check-docs` prerequisite list.
4. **Reconcile `--verify-secret-scan` (SH-059).** Today it checks
   `.pre-commit-config.yaml` for a `gitleaks-system` hook at
   `stages: [pre-commit, pre-push]`. After this change the **commit-stage**
   coverage comes from `COMMIT_STEPS → secret-scan-staged` (asserted by
   `--verify-precommit`), so `--verify-secret-scan` should assert commit-stage
   coverage via COMMIT_STEPS and keep only the **pre-push** `gitleaks-system`
   framework hook (see §4a). Avoid asserting both the make-token and the
   commit-stage framework hook, or every repo double-scans on commit.

### 4a. `.pre-commit-config.yaml` rewiring (not §12-protected — safe to edit)

To keep "hook YAML calls `make hook-*` only" true and avoid a double scan on commit:

- **Commit stage:** the framework's commit-stage entry becomes `make hook-commit`
  (which now runs `secret-scan-staged`). **Drop `pre-commit` from the
  `gitleaks-system` hook's `stages:`.** HRC/others that today have *no*
  `make hook-commit` entry gain one.
- **Push stage:** keep `gitleaks-system` at `stages: [pre-push]` as the
  bypass safety net — it catches commits made with `git commit --no-verify`,
  since the push tier (`<lint> check-docs`) carries no secret-scan token.
- `commit-msg` hook unchanged.

Keep every `uses:` SHA-pinned (SH-001); touch no workflow YAML (§12 protected).
`.pre-commit-config.yaml` is **not** protected — human/agent edits are fine.

---

## 5. Story breakdown + sequencing

- **SH-064 (in progress) — finish push-token alignment.** One PR per repo:
  healthy (+`lint`), forge (+`lint`, move `check-smart-strict` → ci-branch),
  beaconry (strip trailing `verify-*`), HRC (`check check-docs`). homelab +
  kernel-test already conformant once the allowlist widens. shepherd is the
  landed reference.
- **SH-065 (new) — commit-tier content contract + `--verify-precommit`.**
  Touches **all 7 repos** (each adds the `secret-scan-staged` target + token and
  the `.pre-commit-config.yaml` rewiring of §4a); the three drifted repos
  (healthy, beaconry, forge) also shed their off-tier commit steps. Shepherd
  reference first.
- **SH-066 (new) — pin `check-docs` membership + verifier assertion + widened
  push allowlist.** This is what makes decision 3 machine-checked. Includes the
  HRC `check-docs` target creation.

**Sequencing guards (critical):**

- **beaconry:** adding `verify-changelog` to `check-docs` (SH-066) MUST land in
  the same PR — or before — the SH-064 PR that strips `verify-changelog` from its
  `PUSH_STEPS`. Otherwise beaconry loses changelog verification on push in the gap.
- **HRC:** creating the `check-docs` target (SH-066) MUST precede the SH-064 PR
  that changes its `PUSH_STEPS` to `check check-docs`.
- Land the **enforcement widening** (SH-066 allowlist change) before or with the
  homelab/kernel-test convergence, so the audit doesn't false-flag their legal
  smart variants.

Recommended order: **SH-065** (commit, independent) ∥ **SH-066 enforcement +
check-docs membership**, then **SH-064 per-repo push PRs** consuming the new
check-docs guarantees.

---

## 6. Acceptance (how hermes proves it done)

- `make hook-commit` and `make hook-push` exit 0 on all 7 repos.
- `shepherd-bump --verify-precommit` exit 0 on all 7; exit non-zero on a fixture
  with `type`/`test`/`build` in `COMMIT_STEPS`, and on one missing the mandatory
  `secret-scan-staged` token.
- `make -n hook-commit` on every repo shows `secret-scan-staged` (gitleaks over
  the staged diff) in the resolved step list; planting a staged secret makes
  `make hook-commit` exit non-zero.
- `shepherd-bump --verify-prepush` exit 0 on all 7 (incl. homelab's
  `lint-updates test-updates check-docs` and HRC's `check check-docs`);
  exit 4 on a fixture with `check-smart-strict` or bare `test`.
- `make check-docs` on every repo fires `verify-traceability`, `verify-changelog`,
  `verify-index-status` (grep the resolved prerequisite list / `make -n`).
- `make fleet-audit` shows the push + (new) precommit columns ✅ for all armed repos.
- Each push measured ≤ ~30 s; each commit ≤ ~15 s.

---

## 7. OPEN items for benni — RESOLVED (2026-12-01)

- ~~`OPEN: HRC traceability semantics`~~ **RESOLVED:** HRC gets the **full
  fleet-standard** story/plan/INDEX traceability — treat it like the infra
  repos. This means standing up a real story/plan/INDEX docs chain in HRC
  *first*, then vendoring fleet-standard `verify-traceability` /
  `verify-index-status` scripts (no light check, no no-op). Expands SH-066's HRC
  work into a docs-chain bootstrap before the check-docs target can be created.
- ~~beaconry `verify-feature-complete`~~ **RESOLVED:** **pin it into beaconry's
  `check-docs`** so it keeps running on every push (inside the wrapper), rather
  than dropping it. beaconry check-docs membership therefore =
  verify-traceability + verify-changelog + verify-index-status (mandatory) **+
  verify-feature-complete** (beaconry-only, preserved).
