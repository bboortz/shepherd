---
id: SH-075
slug: secret-gate-that-blocks
story: docs/stories/SH-075-secret-gate-that-blocks.md
branch: feat/SH-075-secret-gate-that-blocks
status: shipped        # in-progress → shipped
---

# SH-075 plan — the secret gate stops committed secrets

**Story:** [SH-075](../stories/SH-075-secret-gate-that-blocks.md)

## Decisions (@benni, 2026-12-29)

| Question | Decision |
|---|---|
| Scope | Fix the gate with gitleaks and make the scanner replaceable. Betterleaks is a later story. |
| Authority | The PR check decides. Local hooks warn early. |
| Shared logic | One script owned by shepherd, copied into each repo and checked for drift. |
| Rollout | Shepherd first, then one PR per repo. |
| CI coverage | PR: the commits it adds. Nightly: full history. |
| Exceptions | Only those already on the base branch count. |
| Proof | The verifier plants a fake secret and expects a block. |
| Push protection | Enable where the plan allows, and audit it. |

## Design delta

### `scripts/secret-scan.sh` (new, POSIX sh)

The only place that calls the scanner. Exit 0 clean, 1 findings, 2 could not scan.

| Mode | Scans | Used by |
|---|---|---|
| `staged` | staged content | `make secret-scan-staged` (commit tier) |
| `push` | `PRE_COMMIT_FROM_REF..PRE_COMMIT_TO_REF`; without them, everything reachable from `HEAD` | pre-push hook |
| `range BASE HEAD` | commits in HEAD that are not in BASE | PR check |
| `full` | full history | `make secret-scan`, nightly |

- Resolves every commit with `git rev-parse --verify` first, because gitleaks passes an unknown range.
- Adds `--diff-merges=first-parent`, `--redact` and, for `range`, `--ignore-gitleaks-allow`.
- `range` reads `.gitleaks.toml` and `.gitleaksignore` from BASE into a temporary directory, runs gitleaks there against
  the absolute path of the git directory, and passes the config with `--config`. Without a config on BASE it uses the defaults.
- `push`, `staged` and `full` use the checkout's own config. They warn; `range` decides.

### Wiring in shepherd

- `Makefile`: `secret-scan` and `secret-scan-staged` call the script. `NIGHTLY_STEPS` gains `secret-scan`.
- `.pre-commit-config.yaml`: `gitleaks-system` is replaced by a `repo: local` hook, id `secret-scan-push`, entry
  `scripts/secret-scan.sh push`, stage `pre-push`, `pass_filenames: false`, `always_run: true`.
- `ci-branch.yml`: new step inside the existing `gate` job. The rulesets already require `gate`, so the scan is binding
  without a settings change. The checkout gets `fetch-depth: 0`. The step takes the script from the base commit with
  `git show`, and calls it directly instead of through the PR's Makefile.
- `ci-nightly.yml`: `fetch-depth: 0` and the gitleaks install.
- gitleaks install in CI: release tarball, pinned version and SHA-256, like Zig. No third-party action (invariant 8).

### Verifier and audit

- `bump.zig`, `--verify-secret-scan`: checks the wiring first. It then creates a throwaway repo with the target's
  script and hook config, commits a generated token and runs only the `secret-scan-push` hook through pre-commit.
  Exit 0 blocked, 3 no hook config, 4 wrong wiring or token not blocked, 5 not proven because a tool is missing.
  It runs the target's script only when that is identical to shepherd's.
- `fleet-audit.sh`: `secret-scan` wants the new hook and an identical script. `gitleaks=0` uses `secret-scan.sh full`.
  New `push-prot` column from `security_and_analysis`. Exceptions with their reason live in `policy/default.yml`.
- `validate.sh` and the auto-revert list: protect `scripts/secret-scan.sh`, `.gitleaks.toml` and `.gitleaksignore`. New
  injection drill fixture.
- `templates/`: `pre-commit-secret-scan.snippet`, `pre-commit-config.yaml.snippet`, `Makefile.contract.snippet`,
  `ci-branch.yml` and `ci-nightly.yml` follow.

### Capabilities

New rows land in `docs/specs/CAPABILITIES.md` together with their tests, as the traceability gate requires for `active`.

## Order of work

1. `test_SH_075_secret_gate.sh`, red. It must show that the old hook lets the token pass.
2. `scripts/secret-scan.sh`, Makefile and hook.
3. Verifier. Update `test_SH_059_verify_secret_scan.sh`, whose fixtures expect the old hook to pass.
4. CI steps, then blocklist and drill fixture.
5. Audit columns, templates, capabilities, changelog.
6. `/trust-boundary-review`, `make check`, evidence tables.
7. PR to `dev`. Then the rollout below.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Keep `gitleaks-system` and pass `--log-opts` | Unknown ranges and merge commits would still pass. |
| Put the scan in `BRANCH_STEPS` | `make` would run the PR's own Makefile and script. |
| A separate `secret-scan` job | The rulesets require only `gate`; a new job would not block until they change. |
| `pull_request_target`, to protect the workflow too | It gives PR code a privileged context. Too much risk for this gain. |
| Full history on every PR | An old finding or a new rule would block unrelated PRs. |
| Hook published by shepherd, pinned by version | Each update needs a pin bump in every repo, and CI would still need the script. |
| Stricter config check without a fake secret | That is how the broken hook went unnoticed. |
| Switch to betterleaks now | Its v2 is two weeks old, rejects both existing allowlists and has no `--staged`. |

## Breaking changes

- [x] Yes: `--verify-secret-scan` fails every repo that still has the old hook, and has a new exit code 5. A new allowlist
      entry works only after its own PR is merged. Contributors need gitleaks and pre-commit, as before.

## Risks

| Risk | Answer |
|---|---|
| A false positive blocks a PR | Merge the exception first, in its own PR. Shepherd's gitleaks history scan is clean today. |
| First-parent merge diffs repeat old findings after merging `dev` into a branch | Test it. If it blocks honest PRs, scan merges with `--remerge-diff` instead. |
| `gate` exceeds its 5 minutes | Record the step's time in the PR; the full shepherd history takes under 1 s today. |
| A nightly finding becomes public through the log | Output is redacted. Rotate the secret first, then clean up. |

## Rollout

- [x] Shepherd merged and released (`v0.13.6-rc16`; `v0.13.6-rc17` refuses a config without the built-in rules).
- [x] One PR per repo: kernel-test, healthy, ham-radio-compass, beaconry, forge, homelab. Each copies the script, replaces
      the hook, adds the PR and nightly scan to a **required** job, and passes the verifier.
- [x] Repos with their own `.gitleaks.toml` (beaconry, homelab): `full` stays clean with it.
- [x] Push protection: @benni confirms the settings change, then enable it on the repos the audit flags. Record a private
      repo without the feature as an exception. On in all seven repos, no exception needed.
- [x] `docs/specs/DESIGN.md`: not affected. README: not affected.
- [x] Fleet audit shows no gap in `secret-scan` and `push-prot` (2026-12-30, seven repos).

## Shipping evidence (fill at step 6a)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| A committed secret blocks the push | `test_SH_075_secret_gate.sh`; also a real `git push` through pre-commit | ✅ |
| History inside the range counts | `test_SH_075_secret_gate.sh` | ✅ |
| What cannot be scanned does not pass | `test_SH_075_secret_gate.sh` | ✅ |
| A new branch is scanned | `test_SH_075_secret_gate.sh` | ✅ |
| A PR cannot excuse its own secret | `test_SH_075_secret_gate.sh` (runs the step taken from `ci-branch.yml`) | ✅ |
| An exception on the base branch works | `test_SH_075_secret_gate.sh` | ✅ |
| The verifier wants proof | `test_SH_075_secret_gate.sh`, `test_SH_059_verify_secret_scan.sh` | ✅ |
| The audit shows drift | `test_SH_075_secret_gate.sh` (stand-in `gh`) | ✅ |
| The agent cannot weaken the gate | `test_SH_075_secret_gate.sh`, drill fixtures 28 and 29 | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `supply-chain.secret-scan-hooks` | yes | yes | ✅ |
| `supply-chain.secret-scan-ci` | yes | yes | ✅ |
| `supply-chain.secret-scan-trusted-rules` | yes | yes | ✅ |
| `fleet.audit.push-protection` | yes | yes | ✅ |
| `blocklist.protected-files` | yes | yes | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 | ✅ |
| New CAPs in §9 appear in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (DESIGN §12) | ✅ extended |
| `/trust-boundary-review` found no bypass | ✅ three rounds found gaps; each is fixed with a test or listed in story §6. The fixes of round 3 had no fourth round. |
| Budget caps unchanged | ✅ |
| `make verify-traceability` green | ✅ |
| `make check` green | ✅ |

## Changes to the design during implementation (2026-12-30)

- **Default branch instead of the PR's base.** A check that passed on another base stays green when the PR is moved to
  `dev`, so rules from that other base would have counted. Stacked PRs therefore scan the commits below them as well.
- **`self-test` mode in the script.** The proof lives in `secret-scan.sh`; the verifier embeds the script, compares the copy
  and runs it. Where pre-commit is installed, the proof also runs the real hook with the repo's own config. CI has no
  pre-commit, so there the hook entry is checked by its exact text.
- **`--text` in the log options**, and errors that gitleaks only logs count as "could not scan" (see story §6).
- **The hook must be its own item in the `repos:` list, line by line as in the template.** Other keys could switch the scan
  off, a second key overrules the first, and the same text in a string would never run.
- **Second pass without file names**, because the built-in path allowlist of gitleaks cannot be switched off. It copies
  every block of added lines into its own neutrally named file in a throwaway repo. `gitleaks stdin` was tried first; it
  drops input that looks binary and loses secrets where it cuts its buffer. Exceptions by
  path or commit do not apply there; use a regex or a `.gitleaksignore` line. No finding in the full
  history of six fleet repos.
- **The hook config is protected as well**: `.pre-commit-config.yaml`, `.husky/`, `.githooks/`.
- **`ci-patch.yml` installs gitleaks**, because `make smoke` runs the acceptance tests.
- **Fingerprints in `.gitleaksignore`** that name a commit do not cover the same line in a later merge commit. Use
  `.gitleaks.toml`, or a fingerprint without commit.

Full-history scan time: shepherd 2 s, healthy 2 s, ham-radio-compass 6 s, beaconry 9 s, homelab 25 s, kernel-test 130 s
(nightly and fleet audit only). All clean. The local forge checkout is a shallow clone and is refused; run `git fetch --unshallow` there.
