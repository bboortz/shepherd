---
id: SH-075
slug: secret-gate-that-blocks
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-29
owner: @benni
---

# SH-075 — the secret gate stops committed secrets

SH-059 added a gitleaks hook at pre-push to catch secrets committed with `--no-verify`. That hook runs
`gitleaks git --staged`. At push time nothing is staged, so it passes without scanning the commits. The verifier and the
fleet audit report it as fine, because they only check that the hook exists.

## 1. Who is the consumer?

The **contributor** pushing to a managed repo, who relies on the gate to stop a secret they committed by mistake.

## 2. When does the story fire?

On `git push`, on every PR, and once a night.

## 3. What does success look like?

- **Push:** a secret in any commit being pushed blocks the push, also when a later commit removes it.
- **PR:** the required check scans every commit the PR adds. This is the authoritative gate; local hooks are an early warning.
- **Nightly:** the full history is scanned.
- **Rules:** on a PR, the scan script, the allowlist and the ignore file come from the default branch. Inline
  `gitleaks:allow` comments do not count.
- **Proof:** `shepherd-bump --verify-secret-scan` commits a generated fake token in a throwaway repo and passes only if
  the repo's push gate blocks it.
- **Push protection:** GitHub's push protection is on wherever the plan offers it, and the fleet audit reports its state.
- **One scanner call:** only `scripts/secret-scan.sh` runs the scanner, so replacing gitleaks means changing one script.

A scan that cannot run, or cannot resolve its commit range, fails.

## 4. How urgent?

- [x] Security-critical (a committed secret reaches GitHub although the gate reports success)
- [x] Correctness (the verifier passes a gate that does not work)
- [ ] Quality-of-life
- [ ] Onboarding

## 5. Happy path

```
$ git commit --no-verify -m "add config"      # holds a token
$ git push
secret scan (pushed commits)..............................Failed
secret-scan: 1 finding in <base>..<head>: github-pat, config.env:1, commit 1a2b3c4
$ echo $?
1

$ shepherd-bump --verify-secret-scan --root .
verify-secret-scan: ok (staged scan + push gate; fake secret blocked)
$ echo $?
0
```

## 6. Edge cases / failure modes that matter

Behaviour marked (T) was confirmed with gitleaks 8.30.1 on 2026-12-29.

- **Secret added and removed within the range**: blocks. It stays readable in the history. (T)
- **Unknown commit in the range**: gitleaks exits 0 (T), so the script resolves both ends first and fails if it cannot.
- **Secret added only in a merge commit**: gitleaks skips merge diffs by default (T). The script compares merges with
  their first parent.
- **PR changes `.gitleaks.toml` or `.gitleaksignore`**: no effect on its own check. gitleaks loads a `.gitleaksignore`
  from the working directory even when `-i` names another file (T), so the script runs it outside the checkout.
- **`.gitleaks.toml` without rules**: without `useDefault = true` gitleaks has none and calls everything clean (T). Before
  each scan the script plants fake secrets of three kinds; if the config misses more than one kind, it refuses. This
  catches rules lost by accident. A config written around the test needs a reviewer. A PR may not
  bring or keep such a file. If the default branch has one, the PR scan uses the built-in rules, so a PR can repair it.
- **New branch, or first push of a repo**: pre-commit passes no range when the root commit is new. The script then scans
  everything reachable from the pushed commit.
- **Several branches in one push**: pre-commit hands over only the first one. The PR check covers the others.
- **Scanner missing**: the gate fails with an install hint. The verifier says "not proven", never "ok".
- **pre-commit missing**: the installed git hook fails. The verifier then checks the hook entry by its exact text and runs
  the script itself; with pre-commit it also runs the real hook. It cannot see whether the hooks are installed in a clone.
- **Git worktree**: git points `GIT_DIR` at the worktree while a hook runs. The scan works there as well.
- **File hides its content**: with `*.env binary` in `.gitattributes`, or a NUL byte in the file, gitleaks finds nothing
  (T). The script scans every file as text, UTF-16 included.
- **File name hides its content**: gitleaks skips many names, such as `*.svg`, `*.pdf`, lock files and `vendor/` (T). A
  second pass scans the added lines without file names. It leaves out the guessing rule `generic-api-key`, so in those
  files only secrets of a known form are found.
- **User git config**: with `color.ui=always` gitleaks finds nothing (T). The script overrides such settings.
- **git fails while gitleaks runs**: gitleaks logs the error and exits 0 (T). The script treats a logged error as a failed scan.
- **PR moved to another base after its check passed**: GitHub keeps the green check. The scan therefore always compares with
  the default branch and takes its rules from there, whatever the PR's base is.
- **Default branch without the script** (the PR that introduces it): CI uses the PR's copy and says so in the log.
- **`git push --no-verify`**: skips the hook. Push protection blocks known token formats, and the PR check catches the rest
  after they have reached GitHub. Such a secret must be rotated, not only removed.
- **PR edits the workflow itself**: GitHub runs the PR's version of `ci-branch.yml`, so a person must review such a
  change. The agent cannot touch workflows.
- **Output**: findings are always redacted; CI logs are public.
- **Not scanned**: file names, tag messages, commit headers such as the author, text after a NUL in a commit message,
  the inside of archives, and text in other encodings than UTF-8 and UTF-16.
- **Agent edits the `Makefile`**: it can drop the staged and nightly scan. The PR check does not depend on the Makefile, and
  such a PR always goes to a human (`gate.dependencies-only`).

## 7. Out of scope

- Replacing gitleaks with betterleaks. Follow-up in `docs/plan/IDEAS.md`.
- Validating found credentials with their provider, or revoking them.
- Rewriting history, or rotating old secrets.
- Paying for a GitHub plan to get push protection on a private repo. Such a repo is a documented exception.
- Making the other repos include `mk/ci.mk`.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: A committed secret blocks the push
  Given a commit made with --no-verify that holds a fake token
  When  the push gate runs for that commit range
  Then  it exits 1 and prints rule, file and commit, but not the token

Scenario: History inside the range counts
  Given one commit adds a fake token and the next removes it
  And   another range adds a fake token only in a merge commit
  When  each range is scanned
  Then  both scans exit 1

Scenario: What cannot be scanned does not pass
  Given an unknown base commit, a missing scanner, or a scanner error
  When  the scan runs
  Then  it exits 2 with a reason

Scenario: A new branch is scanned
  Given a push without a base commit
  When  the push gate runs
  Then  it scans every commit reachable from the pushed one

Scenario: A PR cannot excuse its own secret
  Given a PR that adds a fake token
  And   allows it in .gitleaks.toml, in .gitleaksignore or with gitleaks:allow, or edits the scan script
  When  the PR check runs
  Then  it exits 1

Scenario: An exception on the base branch works
  Given the base branch allowlists a value
  When  a PR adds that value
  Then  the PR check exits 0

Scenario: The verifier wants proof
  Given a repo with the old staged-only pre-push hook
  When  shepherd-bump --verify-secret-scan runs
  Then  it exits 4
  And   it exits 0 once the push gate blocks the fake token
  And   it exits 5 when a needed tool is missing

Scenario: The audit shows drift
  Given a repo whose scan script differs from shepherd's, or whose push protection is off
  When  the fleet audit runs
  Then  that repo's cell is a gap
  And   a documented push-protection exception is shown as an exception, not as a pass

Scenario: The agent cannot weaken the gate
  Given an agent diff that touches the scan script, .gitleaks.toml, .gitleaksignore or the git hook config
  When  validate.sh checks it
  Then  the diff is refused
```

Acceptance test: `test/acceptance/test_SH_075_secret_gate.sh`. Fake tokens are generated at run time and never stored.

## 9. Capabilities delivered or extended

- `supply-chain.secret-scan-hooks` — extended: the push half scans the pushed commits, and the verifier proves it.
- `supply-chain.secret-scan-ci` — new: required PR scan and nightly full scan.
- `supply-chain.secret-scan-trusted-rules` — new: script and exceptions come from the default branch.
- `fleet.audit.push-protection` — new: the audit reports GitHub push protection for each repo.
- `blocklist.protected-files` — extended: scan script and gitleaks config.

---

## Plan doc

[`docs/plan/SH-075-secret-gate-that-blocks-plan.md`](../plan/SH-075-secret-gate-that-blocks-plan.md)
