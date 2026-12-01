---
id: SH-064
slug: fleet-push-tier-alignment
status: in-progress        # draft → ready → in-progress → shipped
created: 2026-12-01
owner: @benni
---

# SH-064 — Fleet push-tier alignment (canonical `PUSH_STEPS`)

> **Follow-up from the push-tier drift audit (2026-12-01).** SH-033 + SH-060
> made a `make hook-push` pre-push hook mandatory, and SH-055 gave every repo a
> `check-docs` wrapper — but nothing pins *what `hook-push` actually runs*.
> `PUSH_STEPS` has drifted per repo: forge runs `check-smart-strict` (2–3 min),
> homelab carries a stray `test-updates`, healthy omits `lint`. A pre-push gate
> that is "present" but heavy or inconsistent defeats the "measure twice, cut
> once in seconds" intent. This story pins the **content** of the fast tier.

## 1. Who is the consumer?

- Repo maintainer pushing locally: every armed repo's `git push` should run the
  SAME fast, predictable gate — fmt/lint + doc-drift — in well under 30 s.
- Shepherd policy: heavy verification (tests, build, typecheck, smoke,
  injection-drill, check-smart*) belongs server-side in `ci-branch`, never in
  the local pre-push tier.

## 2. When does the story fire?

- On every local `git push`, via `make hook-push` → `PUSH_STEPS`.
- On every `make fleet-audit` run (the pre-push probe now reports tier content).
- On `shepherd-bump --verify-prepush` in any repo's `check-docs`.

## 3. What does success look like?

Mechanically checkable:

- The canonical fast tier is defined: a repo WITH a `check-docs` target resolves
  `PUSH_STEPS` to **exactly `lint check-docs`**; an npm repo (package.json, no
  `check-docs`) to `check verify-changelog`.
- `shepherd-bump --verify-prepush` enforces BOTH steps: (1) `make hook-push`
  wired; (2) `PUSH_STEPS` on the canonical tier. Exit 4 for an off-tier
  `PUSH_STEPS` (e.g. containing `check-smart-strict`, `test-*`, `build`).
- `make fleet-audit`'s pre-push probe mirrors the two-step check live.
- All 7 armed repos converge to the canonical tier (one PR each; shepherd is the
  reference and lands first), with the forge heavy `check-smart-strict` moved to
  `ci-branch` and homelab's `test-updates` dropped.

## 4. How urgent?

- [ ] Security-critical
- [x] Correctness (a heavy/inconsistent pre-push tier is silently off-contract)
- [x] Quality-of-life (push feedback must be seconds and identical fleet-wide)
- [ ] Onboarding

## 5. Happy path

1. Pin `PUSH_STEPS = lint check-docs` on shepherd; confirm `make hook-push`
   stays ≤30 s (measured 1.96 s).
2. Extend `--verify-prepush` with Step 2 (PUSH_STEPS content/tier check) +
   grow `test_SH_033` with the tier scenarios.
3. Mirror the tier check in `fleet-audit`'s `probe_prepush` (online path).
4. Update the `dev-cycle.prepush.verify` CAP + `dev-cycle-contract` reference.
5. Roll out one PR per managed repo (kernel-test, healthy, homelab, beaconry,
   HRC, forge), forge last (its heavy target migrates to `ci-branch`).

## 6. Edge cases / failure modes that matter

- **npm repos (HRC).** No `check-docs` target; the canonical tier is
  `check verify-changelog`. The verifier special-cases `package.json` repos.
- **Makefile missing / no `PUSH_STEPS`.** Exit 3 (nothing to enforce) /
  exit 4 (wired to hook-push but tier undefined) respectively.
- **forge keeps heavy checks on purpose.** They move to `ci-branch`, not deleted
  — the fast tier is additive-safe because CI still runs the full suite.
- **Opt-out.** `.shepherd.yml → dev_cycle.prepush_enforce: false` still bypasses
  the whole verifier (unchanged from SH-033).

## 7. Out of scope

- Changing the `make hook-push` *mechanism* (SH-033/SH-060 already fixed that).
- Server-side CI tier budgets (SH-039 owns those).
- Adding a new `fleet-audit` column (the existing `prepush` column is
  strengthened in place — the 15-check count is unchanged).

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: Canonical check-docs tier passes
  Given a repo wiring make hook-push with PUSH_STEPS = lint check-docs
  When  shepherd-bump --verify-prepush runs
  Then  exit 0

Scenario: Heavy target in PUSH_STEPS fails
  Given a repo wiring make hook-push with PUSH_STEPS = lint check-docs check-smart-strict
  When  shepherd-bump --verify-prepush runs
  Then  exit 4
  And   stdout says the tier is off-contract

Scenario: npm exception passes
  Given an npm repo (package.json, no check-docs) with PUSH_STEPS = check verify-changelog
  When  shepherd-bump --verify-prepush runs
  Then  exit 0

Scenario: hook wired but Makefile has no PUSH_STEPS
  Given a repo wiring make hook-push whose Makefile defines no PUSH_STEPS
  When  shepherd-bump --verify-prepush runs
  Then  exit 4
```

## 9. Capabilities delivered or extended

- `dev-cycle.prepush.verify` — **extended.** The verifier (and the `fleet-audit`
  pre-push probe) gain Step 2: `PUSH_STEPS` must resolve to the canonical fast
  tier (`lint check-docs`, or npm `check verify-changelog`). The CAP row in
  `docs/specs/CAPABILITIES.md` is updated in this PR with the new semantics and
  a bidirectional link to the grown acceptance test.

---

## Plan doc

[`docs/plan/SH-064-fleet-push-tier-alignment-plan.md`](../plan/SH-064-fleet-push-tier-alignment-plan.md).
