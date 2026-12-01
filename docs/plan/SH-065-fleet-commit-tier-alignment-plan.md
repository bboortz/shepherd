---
id: SH-065
slug: fleet-commit-tier-alignment
story: docs/stories/SH-065-fleet-commit-tier-alignment.md
branch: feat/SH-064-push-tier-alignment
status: in-progress    # in-progress → shipped
---

# SH-065 plan — canonical `COMMIT_STEPS` thin tier + `--verify-precommit`

**Story:** [SH-065](../stories/SH-065-fleet-commit-tier-alignment.md)

## Goals

1. Pin the fleet-canonical thin+fast commit tier: `COMMIT_STEPS` MUST include
   `secret-scan-staged` and MUST NOT carry any heavy token (`type`, `test`/
   `test-*`, `build`, `check-docs`, `smoke`, `check-smart*`, `ci-*`, or any
   standalone `verify-*` chain except the cheap `verify-memory-size`).
2. Add `shepherd-bump --verify-precommit` mirroring `--verify-prepush`: Step 1
   a pre-commit mechanism wires `make hook-commit`; Step 2 `COMMIT_STEPS` is on
   the canonical tier.
3. Reconcile `--verify-secret-scan` to the commit+push split (commit-stage via
   `COMMIT_STEPS/secret-scan-staged`; push-stage via a gitleaks framework hook
   at `stages: [pre-push]`).
4. Add a `pre-commit` column to `scripts/fleet-audit.sh` so commit-tier drift is
   visible fleet-wide.
5. Converge all 7 armed repos to the canonical tier, shepherd first (reference).

## Approach

- **bump.zig** — new `cmdVerifyPrecommit` (mode `verify_precommit`, arg
  `--verify-precommit`): detect a pre-commit mechanism
  (`.pre-commit-config.yaml` with `entry: … make hook-commit …` + `stages:
  [pre-commit]`; `.husky/pre-commit`; `.githooks/pre-commit`), then validate
  `COMMIT_STEPS` via `makefileCommitStepsValue` + `commitTokenForbidden` +
  `commitStepsViolation`. Exit 0/3/4/1 mirroring `--verify-prepush`.
  `cmdVerifySecretScan` reworked to `secretScanCoverage` (per-stage struct):
  require `COMMIT_STEPS/secret-scan-staged` (commit) AND a gitleaks hook at
  `stages: [pre-push]` (push); exit 0 both, 4 either missing, 3 no config.
- **test_SH_065** (test-first, RED → GREEN) — config-only fixtures + dogfood on
  shepherd. 12 assertions covering wiring forms, heavy tokens, missing staged
  scan, nothing-wired, Makefile-missing.
- **test_SH_059** — rewritten for the split: fixtures now carry both a Makefile
  (`COMMIT_STEPS`) and a pre-commit config; 14 assertions.
- **fleet-audit** — new `probe_precommit` + reconciled `probe_secret_scan`;
  `pre-commit` column added to the conformance matrix header/separator/row +
  appendix legend. `test_SH_057` gains a `pre-commit` assertion and the prose
  count moves 15 → 16.
- **CAPABILITIES** — new `dev-cycle.commit-tier` row (Test → test_SH_065);
  `supply-chain.secret-scan-hooks` row updated to the split model.

## Rollout order

1. shepherd (this PR) — reference (`COMMIT_STEPS` gains `secret-scan-staged`).
2. kernel-test — add `secret-scan-staged`.
3. healthy — add `secret-scan-staged`.
4. homelab — add `secret-scan-staged`.
5. beaconry — move `type` → `ci-branch`; add `secret-scan-staged`.
6. HRC — add staged scan to the npm commit path.
7. forge — drop standalone `verify-*` from `COMMIT_STEPS`; add `secret-scan-staged`.

## Verification

- `./verify` / `make check` green on shepherd (format, lint, traceability,
  acceptance, build, injection-drill).
- `make hook-commit` on shepherd stays ≤15 s.
- Per-repo: `shepherd-bump --verify-precommit` exit 0 + `make hook-commit` ≤15 s
  before each promote.

## Out of scope

- The `make hook-commit` mechanism (SH-042).
- The push tier (SH-064).
- `check-docs` membership + `--verify-contract` assertion (SH-066).
