---
id: SH-066
slug: check-docs-membership-contract
story: docs/stories/SH-066-check-docs-membership-contract.md
branch: feat/SH-064-push-tier-alignment
status: in-progress    # in-progress → shipped
---

# SH-066 plan — `check-docs` membership contract + `--verify-contract` assertion

**Story:** [SH-066](../stories/SH-066-check-docs-membership-contract.md)

## Goals

1. A non-stub `check-docs` must fire `verify-traceability` + `verify-changelog`
   + `verify-index-status`; stubs (no prerequisites) are skipped.
2. Assert membership in `shepherd-bump --verify-contract` so one structural
   audit catches an under-covering drift tier.
3. Widen the contract-scan allowlist so the three members are not misread as
   off-contract heavy tokens under SH-064's push-tier rule.

## Approach

- **bump.zig** — `makefileTargetPrereqs(makefile, "check-docs")` (exact
  target-name match) + `checkDocsMembershipViolation(makefile)` returning a
  message naming the first missing mandatory member, or null for stubs / fully
  covered targets. Wire the call into `cmdVerifyContract`. Widen the push/
  branch token allowlist to accept `verify-traceability`, `verify-changelog`,
  `verify-index-status` as legitimate `check-docs`/`PUSH_STEPS` members.
- **test_SH_055_check_docs.sh** (test-first) — membership assertions: complete
  passes, under-covering fails naming the gap, stub skipped, lookalike target
  (`check-docs-foo:`) neither satisfies nor trips.
- **CAPABILITIES** — extend `dev-cycle.tier.check-docs` (stories + SH-066; Test
  cites `checkDocsMembershipViolation`).

## Rollout order

1. shepherd (this PR) — reference (`check-docs` already names all three).
2. beaconry — `check-docs` gains `verify-changelog` (+ `verify-feature-complete`)
   BEFORE its SH-064 push-tier PR (sequencing guard).
3. HRC — create the `check-docs` target (vendor the fleet-standard verifier
   scripts) BEFORE its SH-064 PR.

## Verification

- `make check` green on shepherd (traceability + acceptance incl. test_SH_055).
- `shepherd-bump --verify-contract --root .` on shepherd exits 0.
- Per-repo: `--verify-contract` exit 0 before each promote.

## Out of scope

- The push tier content (SH-064) and commit tier (SH-065).
- Introducing new drift gates — this pins membership of the existing three.
