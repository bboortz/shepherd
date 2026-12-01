---
id: SH-065
slug: fleet-commit-tier-alignment
status: in-progress        # draft → ready → in-progress → shipped
created: 2026-12-01
owner: @benni
---

# SH-065 — Fleet commit-tier alignment (canonical `COMMIT_STEPS` + `--verify-precommit`)

> **Sibling of SH-064 (push tier), from the same 2026-12-01 hook-tier drift
> audit.** SH-042 gave every repo a `make hook-commit` tier and SH-059 put a
> secret gate on the fleet, but nothing pins *what `hook-commit` actually runs*.
> `COMMIT_STEPS` drifted per repo: some carry a heavy `type`/`test` at commit
> stage (seconds the author pays on every commit), several never run a staged
> secret scan at all. This story pins the **content** of the thin+fast commit
> tier and adds a verifier mirroring SH-033/SH-064's `--verify-prepush`.

## 1. Who is the consumer?

- Repo maintainer committing locally: every armed repo's `git commit` should run
  the SAME thin, predictable gate — formatters + linters + a fast staged secret
  scan — in well under 15 s.
- Shepherd policy: heavy verification (type-check, tests, build, doc-drift,
  smoke, check-smart*, ci-* chains, standalone verify-* chains) belongs at push
  (`check-docs`) or server-side in `ci-branch`, never in the local commit tier.

## 2. When does the story fire?

- On every local `git commit`, via `make hook-commit` → `COMMIT_STEPS`.
- On every `make fleet-audit` run (the new `pre-commit` probe reports tier
  content).
- On `shepherd-bump --verify-precommit` in any repo's `check-docs`.

## 3. What does success look like?

Mechanically checkable:

- The canonical thin tier is defined: `COMMIT_STEPS` MUST include
  `secret-scan-staged` (the mandatory fast staged secret gate) and MUST NOT
  carry any heavy token — `type`, `test`/`test-*`, `build`, `check-docs`,
  `smoke`, `check-smart*`, `ci-*`, or any standalone `verify-*` chain EXCEPT the
  cheap `verify-memory-size` size guard. Formatters/linters (`lint*`, `*-fmt`,
  `*-staged`, `prettier-check`) are allowed.
- `shepherd-bump --verify-precommit` enforces BOTH: (1) a pre-commit mechanism
  wires `make hook-commit`; (2) `COMMIT_STEPS` is on the canonical tier.
  Exit 0 pass; exit 3 nothing wired OR Makefile missing; exit 4 wired-but-off
  (bad wiring OR off-tier `COMMIT_STEPS`); exit 1 bad root.
- `make fleet-audit` gains a `pre-commit` column whose probe mirrors the
  two-step check live (16 fleet-contract checks).
- `--verify-secret-scan` is reconciled to the split model: commit-stage coverage
  from `COMMIT_STEPS/secret-scan-staged`; push-stage coverage from a gitleaks
  framework hook at `stages: [pre-push]` (the `git commit --no-verify` safety
  net). Both halves required.
- Shepherd converges first as the reference (`COMMIT_STEPS` includes
  `secret-scan-staged`; a `secret-scan-staged` target runs `gitleaks … --staged`).

## 4. How urgent?

- [x] Security-critical (a commit tier with no staged secret scan lets secrets
  reach a commit object before the push-stage net)
- [x] Correctness (a heavy/inconsistent commit tier is silently off-contract)
- [x] Quality-of-life (commit feedback must be seconds and identical fleet-wide)
- [ ] Onboarding

## 5. Happy path

1. Add a `secret-scan-staged` target (`gitleaks … --staged`) + token to
   shepherd's `COMMIT_STEPS`; confirm `make hook-commit` stays ≤15 s.
2. Add `--verify-precommit` (new mode mirroring `--verify-prepush`) + a
   test-first `test_SH_065_verify_precommit.sh`.
3. Reconcile `--verify-secret-scan` to the commit+push split; grow
   `test_SH_059`.
4. Add the `pre-commit` column to `fleet-audit` (probe + header + legend);
   extend `test_SH_057` and bump the check-count prose to 16.
5. Add the `dev-cycle.commit-tier` CAP row; roll out one PR per managed repo
   (tracked separately; shepherd is the reference and lands first).

## 6. Edge cases / failure modes that matter

- **No pre-commit mechanism.** Exit 3 — the migration driver.
- **Wired but no `COMMIT_STEPS`.** Exit 3 (Makefile missing) / exit 4
  (hook-commit wired, `COMMIT_STEPS` absent).
- **`verify-memory-size` is allowed** despite matching `verify-*` — it is the one
  cheap size guard that belongs at commit stage.
- **Secret gate split.** `--verify-secret-scan` no longer wants the framework
  hook at pre-commit; the commit-stage scan is `secret-scan-staged` inside
  `hook-commit`, and the framework gitleaks hook covers pre-push only.

## 7. Out of scope

- Changing the `make hook-commit` *mechanism* (SH-042 fixed that).
- The push tier (`PUSH_STEPS`) — SH-064 owns it.
- Pinning `check-docs` membership + the `--verify-contract` assertion — SH-066
  owns that (sibling in the same handoff).

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: Canonical thin tier passes
  Given a repo wiring make hook-commit with COMMIT_STEPS including secret-scan-staged and no heavy tokens
  When  shepherd-bump --verify-precommit runs
  Then  exit 0

Scenario: Heavy token in COMMIT_STEPS fails
  Given a repo wiring make hook-commit with COMMIT_STEPS = lint type test secret-scan-staged
  When  shepherd-bump --verify-precommit runs
  Then  exit 4
  And   stdout says the tier is off-contract

Scenario: Missing staged secret scan fails
  Given a repo wiring make hook-commit with COMMIT_STEPS = lint
  When  shepherd-bump --verify-precommit runs
  Then  exit 4
  And   stdout names secret-scan-staged

Scenario: Nothing wired
  Given a repo with no pre-commit mechanism
  When  shepherd-bump --verify-precommit runs
  Then  exit 3
```

## 9. Capabilities delivered or extended

- `dev-cycle.commit-tier` — **new.** `shepherd-bump --verify-precommit` plus the
  `fleet-audit` `pre-commit` probe enforce the canonical thin+fast commit tier
  (mandatory `secret-scan-staged`, no heavy tokens). The CAP row in
  `docs/specs/CAPABILITIES.md` carries a bidirectional link to
  `test/acceptance/test_SH_065_verify_precommit.sh`.
- `supply-chain.secret-scan-hooks` — **extended** (reconciled to the commit+push
  split): commit-stage via `COMMIT_STEPS/secret-scan-staged`, push-stage via a
  gitleaks framework hook at `stages: [pre-push]`.

---

## Plan doc

[`docs/plan/SH-065-fleet-commit-tier-alignment-plan.md`](../plan/SH-065-fleet-commit-tier-alignment-plan.md).
