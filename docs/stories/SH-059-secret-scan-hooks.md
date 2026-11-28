---
id: SH-059
slug: secret-scan-hooks
status: shipped        # draft → ready → in-progress → shipped
created: 2026-11-28
owner: @benni
---

# SH-059 — fleet gitleaks secret-scan at commit + push, on one hook mechanism

## 1. Who is the consumer?

The **contributor** committing to any managed repo, and the **operator**
auditing the fleet. Today a secret can be committed and pushed locally with
nothing to stop it: no repo runs gitleaks in a git hook (verified 2026-11-28 —
only homelab runs it, server-side in `ci-nightly`). Worse, the fleet uses
**three different hook mechanisms** (pre-commit framework, `.husky/`,
`.githooks/`), so there's no single place to add the gate.

## 2. When does the story fire?

On every `git commit` and `git push` in any managed repo — the local hook runs
`gitleaks` before the change can land. Enforced centrally by
`shepherd-bump --verify-secret-scan --root <repo>` (run in audits / onboarding),
symmetric with `--verify-prepush` / `--verify-sha-pin`.

## 3. What does success look like?

Two coupled outcomes:

1. **Mechanism alignment.** Every managed repo uses the **pre-commit framework**
   (`.pre-commit-config.yaml`) as its single hook mechanism (decision
   2026-11-28). homelab + kernel-test migrate off `.githooks/`; HRC migrates off
   husky.
2. **Secret scan both stages.** Each config wires a gitleaks secret-scan hook at
   `stages: [pre-commit, pre-push]`, via a first-party `repo: local` hook calling
   `make secret-scan` (a Makefile target running `gitleaks dir`). It's also a
   member of `COMMIT_STEPS` + `PUSH_STEPS` so `make hook-commit` / `hook-push`
   and CI run it too.

`shepherd-bump --verify-secret-scan` returns **0** when a gitleaks/secret-scan
hook covers both pre-commit and pre-push; **4** when `.pre-commit-config.yaml`
is present but the coverage is missing; **3** when there's no
`.pre-commit-config.yaml` at all (i.e. the repo isn't on the aligned mechanism —
the migration driver).

## 4. How urgent?

- [x] Security-critical (nothing stops a secret entering an armed repo locally)
- [x] Correctness (fleet hook mechanisms diverged; coverage was zero)
- [ ] Quality-of-life
- [ ] Onboarding

## 5. Happy path

```
$ git commit -m "..."
gitleaks secret scan (commit + push)......................................Passed
$ shepherd-bump --verify-secret-scan --root .
verify-secret-scan: ok (gitleaks secret-scan wired at pre-commit AND pre-push)
$ echo $?
0
```

A repo still on `.githooks/` / husky, or missing the gate:

```
$ shepherd-bump --verify-secret-scan --root ../kernel-test
verify-secret-scan: no .pre-commit-config.yaml — the fleet secret-scan gate
requires the pre-commit framework (SH-059) (exit 3)
```

## 6. Edge cases / failure modes that matter

- **gitleaks not installed** → `make secret-scan` fails closed with an install
  hint. A security gate must not silently skip.
- **Secret only in git history, not the working tree** → `gitleaks dir` scans
  the tree; deep-history scanning stays a CI/`gitleaks git` concern (homelab
  already does nightly). Out of scope here (§7).
- **Emergency bypass** → `git commit --no-verify` / `git push --no-verify`,
  documented in the config header; must be called out in the PR body.
- **Repo not yet migrated** → verifier exits 3, not a false pass; that's the
  rollout signal, not a crash.
- **Hook with no `stages:`** → pre-commit framework defaults to pre-commit only;
  the verifier treats that as pre-commit coverage, so pre-push must be covered
  by an explicit stage.

## 7. Out of scope

- Deep git-history secret scanning (`gitleaks git` over all commits) — stays a
  CI/nightly concern; the hook scans the working tree for speed.
- Rotating / revoking any secret already committed historically.
- A shared `.gitleaks.toml` allowlist ruleset (repos use gitleaks defaults for
  now; a shared ruleset can follow).
- No new forge / OS / model provider.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: shepherd dogfoods the gate
  When shepherd-bump --verify-secret-scan --root <shepherd> runs
  Then it exits 0 and reports coverage at pre-commit AND pre-push

Scenario: a repo with the hook only at pre-commit fails
  Given a .pre-commit-config.yaml whose gitleaks hook is stages: [pre-commit]
  Then the verifier exits 4

Scenario: a repo with no gitleaks hook fails
  Given a .pre-commit-config.yaml with no secret-scan/gitleaks hook
  Then the verifier exits 4

Scenario: a repo not on the pre-commit framework fails loud (migration driver)
  Given no .pre-commit-config.yaml
  Then the verifier exits 3

Scenario: both stages (one hook or two) pass
  Given a gitleaks hook with stages [pre-commit, pre-push] (or one hook per stage)
  Then the verifier exits 0

Scenario: shepherd wires it end to end
  Then .pre-commit-config.yaml has a secret-scan hook at both stages
  And  the Makefile has a secret-scan target calling gitleaks, in COMMIT_STEPS + PUSH_STEPS
```

Acceptance test: `test/acceptance/test_SH_059_verify_secret_scan.sh`.

## 9. Capabilities delivered or extended

- `supply-chain.secret-scan-hooks` — every managed repo runs a gitleaks
  secret-scan at both the pre-commit and pre-push git stages, on the single
  fleet-aligned hook mechanism (pre-commit framework). Enforced by
  `shepherd-bump --verify-secret-scan` (exit 0 ok / 4 present-but-uncovered /
  3 not-on-mechanism). First-party `repo: local` hook → `make secret-scan`
  (`gitleaks dir`), also in `COMMIT_STEPS` + `PUSH_STEPS`.

New CAP goes into `docs/specs/CAPABILITIES.md` in this PR with a bidirectional
test link.

---

## Plan doc

[`docs/plan/SH-059-secret-scan-hooks-plan.md`](../plan/SH-059-secret-scan-hooks-plan.md).
