---
id: SH-064
slug: fleet-push-tier-alignment
story: docs/stories/SH-064-fleet-push-tier-alignment.md
branch: feat/SH-064-push-tier-alignment
status: in-progress    # in-progress → shipped
---

# SH-064 plan — canonical `PUSH_STEPS` fast tier + two-step `--verify-prepush`

**Story:** [SH-064](../stories/SH-064-fleet-push-tier-alignment.md)

## Goals

1. Pin the fleet-canonical fast push tier: a `check-docs` repo resolves
   `PUSH_STEPS` to exactly `lint check-docs`; an npm repo (package.json, no
   `check-docs`) to `check verify-changelog`. Heavy targets (tests / build /
   typecheck / smoke / `check-smart*` / injection-drill) are off-contract and
   belong in `ci-branch`.
2. Teach `shepherd-bump --verify-prepush` a Step 2 that enforces the tier
   content (not just that `make hook-push` is wired).
3. Mirror the tier check in `scripts/fleet-audit.sh::probe_prepush` so drift is
   visible fleet-wide, not only on the local gate.
4. Converge all 7 armed repos to the canonical tier, shepherd first (reference),
   forge last (its `check-smart-strict` migrates to `ci-branch`).

## Approach

- **bump.zig** — `cmdVerifyPrepush` keeps Step 1 (hook-push wiring, exit 3/4),
  then reads the Makefile, extracts `PUSH_STEPS`, and applies the tier rule:
  check-docs repo → token set ⊆ {lint, check-docs} and contains check-docs;
  npm repo (package.json present, no check-docs) → ⊆ {check, verify-changelog,
  lint} and contains check + verify-changelog. Off-tier → exit 4 ("off-contract");
  Makefile missing → exit 3; no PUSH_STEPS → exit 4.
- **test_SH_033** — passing fixtures gain a canonical `Makefile`; new scenarios
  12–16 cover heavy target, npm pass, npm heavy, no-PUSH_STEPS, no-Makefile.
  27 assertions / 16 scenarios, all green.
- **fleet-audit** — `probe_prepush` restructured to determine the wiring
  mechanism, then check `PUSH_STEPS` via `makefile_blob`. Online path only;
  `--offline` still SKIPs, so SH-057 is unaffected (no column added — the
  15-check count is unchanged).
- **CAPABILITIES** — `dev-cycle.prepush.verify` row rewritten (hook-push
  mandatory + Step 2 tier content; stories SH-014+SH-033+SH-043+SH-064).

## Rollout order

1. shepherd (this PR) — reference.
2. kernel-test (already `lint check-docs`; fold parallel `.githooks` gates).
3. healthy (add `lint`).
4. homelab (drop `test-updates`; `lint check-docs`; fold `.githooks`).
5. beaconry (move `verify-changelog` into `check-docs`; `lint check-docs`).
6. HRC (document npm exception `check verify-changelog` via husky).
7. forge — last; drop `check-smart-strict` from `PUSH_STEPS` → `ci-branch`.

## Verification

- `./verify` / `make check` green on shepherd (format, lint, traceability,
  index-status, shipped-status, changelog, acceptance, build, injection-drill).
- `make hook-push` on shepherd stays ≤30 s (measured 1.96 s).
- Per-repo: `shepherd-bump --verify-prepush` exit 0 + `make hook-push` ≤30 s
  before each promote.

## Out of scope

- The `make hook-push` mechanism (SH-033/SH-060).
- CI tier budgets (SH-039).
- Any new `fleet-audit` column.
