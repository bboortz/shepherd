---
id: SH-066
slug: check-docs-membership-contract
status: in-progress        # draft → ready → in-progress → shipped
created: 2026-12-01
owner: @benni
---

# SH-066 — `check-docs` membership contract + `--verify-contract` assertion

> **Third sibling of the 2026-12-01 hook-tier drift audit (with SH-064 push /
> SH-065 commit).** SH-055 made every repo expose a `check-docs` wrapper and
> SH-056/SH-063 added `verify-index-status`/`verify-changelog`, but nothing
> pins *what `check-docs` must fire*. A repo can wire `check-docs` into
> `PUSH_STEPS` (SH-064) yet have it run only `verify-traceability` — drift in
> the changelog or the INDEX then sails past the push gate. This story pins the
> membership of the drift tier and asserts it in `--verify-contract`.

## 1. Who is the consumer?

- Repo maintainer: `make check-docs` (and therefore `make hook-push`, which
  calls it) catches ALL three fleet drift classes — traceability, changelog,
  INDEX status — not just whichever one the author happened to wire.
- Shepherd policy / `--verify-contract`: the single structural audit now fails a
  repo whose `check-docs` silently under-covers.

## 2. When does the story fire?

- On every `make check-docs` / `make hook-push` (the wrapper must be complete).
- On every `shepherd-bump --verify-contract --root <repo>` (membership assertion).

## 3. What does success look like?

Mechanically checkable:

- A **non-stub** `check-docs` target (one that declares prerequisites) MUST name
  all three mandatory members: `verify-traceability`, `verify-changelog`,
  `verify-index-status`. A **stub** `check-docs:` (no prerequisites — a test
  fixture, or a repo that expresses members only in the recipe body) is out of
  scope and skipped (no false positives).
- `shepherd-bump --verify-contract` returns the existing exit codes and, when a
  non-stub `check-docs` omits any mandatory member, fails with a message naming
  the missing gate (`checkDocsMembershipViolation`).
- The contract-scan token allowlist is widened so the mandatory members are
  recognised as legitimate `check-docs`/`PUSH_STEPS` content (they do not read
  as off-contract heavy tokens under SH-064's push-tier rule).
- Shepherd converges as the reference: `check-docs: verify-traceability
  verify-index-status verify-changelog verify-memory-size` passes.

## 4. How urgent?

- [x] Correctness (an under-covering drift tier is silently incomplete)
- [x] Quality-of-life (one audit flags the gap instead of a reader diffing Makefiles)
- [ ] Security-critical
- [ ] Onboarding

## 5. Happy path

1. Add `checkDocsMembershipViolation(makefile)` + wire it into `cmdVerifyContract`.
2. Widen the contract-scan allowlist to accept the three mandatory members.
3. Grow `test_SH_055_check_docs.sh` with the membership assertions (test-first).
4. Converge shepherd's `check-docs` to the full membership (reference).
5. Roll out per repo: beaconry (`+verify-changelog`), HRC (create `check-docs`).

## 6. Edge cases / failure modes that matter

- **Stub `check-docs:` (no prereqs).** Skipped — fixtures and recipe-only repos
  must not trip the assertion.
- **`check-docs-foo:` lookalike.** Exact target-name match only
  (`makefileTargetPrereqs`), so sibling targets never satisfy or trip it.
- **Member present only in the recipe body, not prerequisites.** Treated as a
  stub (no prereqs) and skipped — this story audits the prerequisite list, which
  is where the fleet expresses `check-docs` membership.

## 7. Out of scope

- The push tier content itself (SH-064) and the commit tier (SH-065).
- Adding new drift gates — this pins membership of the three that exist.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: Complete non-stub check-docs passes
  Given a Makefile whose check-docs prereqs name verify-traceability, verify-changelog, verify-index-status
  When  shepherd-bump --verify-contract runs
  Then  the check-docs membership assertion passes

Scenario: Under-covering check-docs fails
  Given a Makefile whose check-docs prereqs name only verify-traceability
  When  shepherd-bump --verify-contract runs
  Then  it fails naming the missing gate (verify-changelog / verify-index-status)

Scenario: Stub check-docs is skipped
  Given a Makefile with `check-docs:` and no prerequisites
  When  shepherd-bump --verify-contract runs
  Then  the membership assertion does not fire
```

## 9. Capabilities delivered or extended

- `dev-cycle.tier.check-docs` — **extended.** Beyond "the wrapper exists and is
  wired into `PUSH_STEPS`/`BRANCH_STEPS`", a non-stub `check-docs` must now fire
  `verify-traceability` + `verify-changelog` + `verify-index-status`, asserted by
  `bump.zig::checkDocsMembershipViolation` inside `cmdVerifyContract` and covered
  by `test/acceptance/test_SH_055_check_docs.sh` (membership assertions).

---

## Plan doc

[`docs/plan/SH-066-check-docs-membership-contract-plan.md`](../plan/SH-066-check-docs-membership-contract-plan.md).
