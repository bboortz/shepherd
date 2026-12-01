---
id: SH-063
slug: verify-changelog
status: in-progress        # draft → ready → in-progress → shipped
created: 2026-12-01
owner: @benni
---

# SH-063 — real `verify-changelog` fleet target + `fleet-audit` changelog probe

## 1. Who is the consumer?

The **operator** of the fleet (today: @benni) and every PR author across the
managed repos. `make check`/`check-docs` already runs `verify-changelog`, but
it is a stub (`@echo "verify-changelog: stub …"`) that always "passes" without
checking anything — a PR can bump `VERSION` and ship with zero mention of it
in `CHANGELOG.md`, and the gate stays green. SH-063 makes the target real and
gives `fleet-audit` a live, cross-repo view of the same fact.

## 2. When does the story fire?

Every `make check` / `make check-docs` / pre-push / `ci-branch` run on every
armed repo (the target is wired into `check-docs`, which is already in
`PUSH_STEPS` and `BRANCH_STEPS`). `fleet-audit`'s new `changelog` column fires
on demand, exactly as the rest of the Best-practice conformance matrix.

## 3. What does success look like?

**`scripts/verify-changelog.sh`** (POSIX `sh`, `set -eu`), the canonical fleet
implementation:

- Honors `SKIP_CHANGELOG=1` (prints a skip line, exit 0).
- Determines the current version from `./VERSION` (trimmed), falling back to
  `.version` in `./package.json` for repos with no `VERSION` file. No version
  source => FAIL.
- Requires `CHANGELOG.md` at the repo root; missing => FAIL.
- **Semantics A ("documented")** — PASSes when the version is documented
  EITHER as a stamped heading `## [v<VERSION>]` (or `## [<VERSION>]`) OR there
  is a non-empty `## [Unreleased]` section (at least one non-blank line under
  it that is not itself a heading). Otherwise FAIL, naming the version and
  pointing at both remediations plus the `SKIP_CHANGELOG=1` bypass.
- Idempotent, side-effect-free.

This is a deliberate *superset* of the strict "stamped heading only" rule used
by `healthy/scripts/verify-changelog.sh` — shepherd's own convention parks
in-flight notes under `## [Unreleased]` until a release is cut (shepherd's
current `VERSION`, `0.13.6-rc5`, is NOT stamped; its notes live under
Unreleased, and the gate must keep passing for that).

**`Makefile`** — the stub recipe is replaced with `@sh scripts/verify-changelog.sh`
and wired into `check-docs` (already a prerequisite of `PUSH_STEPS` and
`BRANCH_STEPS`, so the check now actually runs pre-push and in CI, not just at
`make check` time).

**`scripts/fleet-audit.sh`** gains a `changelog` column in the Best-practice
conformance matrix (now 15 checks): ✅ when the repo's Makefile exposes a
non-stub `verify-changelog:` target AND its `CHANGELOG.md` documents the
current version per semantics A; ❌ on a stub/missing target, a missing
CHANGELOG, or an undocumented version; ❔ unreachable/no version source; ⏭
offline.

## 4. How urgent?

- [ ] Security-critical
- [x] Correctness (the stub silently always passes — a release note gap is
      invisible today; the gate claims coverage it doesn't have)
- [x] Quality-of-life (closes the SH-NNN-stub debt list one entry at a time,
      same pattern as SH-056/058/060/062)
- [ ] Onboarding

## 5. Happy path

```
$ make check-docs
...
verify-changelog: ok (0.13.6-rc5 documented under [Unreleased])
$ echo $?
0
```

```
$ sh scripts/verify-changelog.sh
verify-changelog: ok (0.13.6-rc5 documented under [Unreleased])
```

In the `fleet-audit` report:

```
| Repo | ... | secret-scan | changelog | no-legacy | ... |
|---|---|---|---|---|
| `bboortz/shepherd` | ... | ✅ | ✅ up to date (0.13.6-rc6) | ✅ | ... |
```

## 6. Edge cases / failure modes that matter

- **Shepherd's own current state** — `VERSION` not stamped, notes live under
  `## [Unreleased]` — MUST pass (the whole reason for semantics A over the
  strict healthy-style rule).
- **Stamped heading present, Unreleased empty** — still PASS (either side of
  the OR is sufficient).
- **Neither** — FAIL, message names the version and both remediations.
- **No `VERSION` and no `package.json`** — FAIL (no version source), not a
  silent pass.
- **`package.json` present but malformed / no `.version` key** — extraction
  yields empty string, same as "no version source" => FAIL.
- **`CHANGELOG.md` missing** — FAIL, clear message, independent of version
  source.
- **`SKIP_CHANGELOG=1`** — always exits 0, for emergencies; must be visible in
  the skip message so it's never silently relied upon.
- **fleet-audit probe degradation** — `GH!=1` => ⏭; unreachable repo => ❔; no
  version source => ❔ (can't tell, not a gap); missing CHANGELOG => ❌.

## 7. Out of scope

- No fleet-wide rollout of `scripts/verify-changelog.sh` to the other six
  managed repos in this PR — shepherd ships the canonical implementation and
  the audit probe; per-repo adoption is tracked as a follow-up (see the plan
  doc), mirroring the SH-014/018/019 contract-rollout pattern.
- No `--strict` exit-nonzero mode for `fleet-audit` on a ❌ changelog cell —
  the audit stays non-blocking (SH-057 §7 posture).
- No auto-generation of changelog entries — human-authored only.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: stamped heading documents the version
  Given CHANGELOG.md has "## [v<VERSION>]"
  When  scripts/verify-changelog.sh runs
  Then  it exits 0

Scenario: non-empty Unreleased documents the version
  Given CHANGELOG.md has a non-blank, non-heading line under "## [Unreleased]"
  And   no stamped heading for the current version exists
  When  scripts/verify-changelog.sh runs
  Then  it exits 0

Scenario: empty Unreleased and no stamped heading fails
  Given CHANGELOG.md's Unreleased section has no content
  And   no stamped heading for the current version exists
  When  scripts/verify-changelog.sh runs
  Then  it exits 1

Scenario: missing CHANGELOG.md fails
  When  scripts/verify-changelog.sh runs with no CHANGELOG.md present
  Then  it exits 1

Scenario: SKIP_CHANGELOG=1 bypasses the check
  When  SKIP_CHANGELOG=1 scripts/verify-changelog.sh runs
  Then  it exits 0

Scenario: version sourced from package.json when VERSION is absent
  Given no ./VERSION file but a ./package.json with .version
  When  scripts/verify-changelog.sh runs
  Then  it behaves identically to the VERSION-file case
```

The acceptance test is `test/acceptance/test_SH_063_verify_changelog.sh`,
running the script directly against temp fixtures (never the real repo's
`CHANGELOG.md`). `test/acceptance/test_SH_057_fleet_audit.sh` gains structural
asserts for the new `changelog` column and the `15 fleet-contract checks`
count so the two stay in lockstep.

## 9. Capabilities delivered or extended

- `contract.changelog-current` — **new.** Every armed repo exposes a real
  `verify-changelog` Makefile target asserting the current `VERSION` is
  documented in `CHANGELOG.md` (stamped heading or non-empty Unreleased
  section). `fleet-audit`'s `changelog` column verifies it live across the
  fleet.

New CAP id goes into `docs/specs/CAPABILITIES.md` in this PR with a
bidirectional link to the acceptance test.

---

## Plan doc

[`docs/plan/SH-063-verify-changelog-plan.md`](../plan/SH-063-verify-changelog-plan.md).
