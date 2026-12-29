---
id: SH-075
slug: secret-gate-that-blocks
story: docs/stories/SH-075-secret-gate-that-blocks.md
branch: feat/SH-075-secret-gate-that-blocks
status: in-progress    # in-progress → shipped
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

- [ ] Shepherd merged and released.
- [ ] One PR per repo: kernel-test, healthy, ham-radio-compass, beaconry, forge, homelab. Each copies the script, replaces
      the hook, adds the PR and nightly scan to a **required** job, and passes the verifier.
- [ ] Repos with their own `.gitleaks.toml` (beaconry, homelab): `full` stays clean with it.
- [ ] Push protection: @benni confirms the settings change, then enable it on the repos the audit flags. Record a private
      repo without the feature as an exception.
- [ ] `docs/specs/DESIGN.md`: not affected. README: not affected.
- [ ] Fleet audit shows no gap in `secret-scan` and `push-prot`.

## Shipping evidence (fill at step 6a)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| A committed secret blocks the push | | |
| History inside the range counts | | |
| What cannot be scanned does not pass | | |
| A new branch is scanned | | |
| A PR cannot excuse its own secret | | |
| An exception on the base branch works | | |
| The verifier wants proof | | |
| The audit shows drift | | |
| The agent cannot weaken the gate | | |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `supply-chain.secret-scan-hooks` | | | |
| `supply-chain.secret-scan-ci` | | | |
| `supply-chain.secret-scan-trusted-rules` | | | |
| `fleet.audit.push-protection` | | | |
| `blocklist.protected-files` | | | |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 | |
| New CAPs in §9 appear in `docs/specs/CAPABILITIES.md` | |
| Protected-files invariant intact (DESIGN §12) | |
| `/trust-boundary-review` found no bypass | |
| Budget caps unchanged | |
| `make verify-traceability` green | |
| `make check` green | |

## Resume here (paused 2026-12-29)

**State:** only the story, this plan, the INDEX row and the IDEAS entry exist, on local branch
`feat/SH-075-secret-gate-that-blocks` (not pushed). No test, script or workflow is written. @benni approved the
implementation. No GitHub setting was changed.

**Next step:** step 1 of "Order of work", the red test `test/acceptance/test_SH_075_secret_gate.sh`.

**Check first.** This probe was interrupted, so there is no result. Use a throwaway repo and generated fake tokens:

- Can a PR hide a secret with `.gitattributes` (`*.env binary`), which makes `git log -p` print no content? If so, compare
  `GIT_ATTR_SOURCE=<empty tree>` with `--text` in the log options, for detection and for run time.
- Does gitleaks also exit 1 on its own errors? Then use `--exit-code 42` for findings, and map every other non-zero code to 2.
- Does `--report-format template` with `--report-path -` print rule, file, line and commit without the token? Quote file
  names, because they come from the PR.
- Which variables does pre-commit set on a first push? The script needs the pushed branch, not always `HEAD`.

**Findings and proposed changes to the design above:**

- Proof without pre-commit: the verifier requires the hook entry to be exactly `scripts/secret-scan.sh push`, then runs that
  entry in the throwaway repo with the two `PRE_COMMIT_*_REF` variables set. CI then does not need pre-commit.
  Copy the repo's own `.gitleaks.toml` too, so an allow-everything config fails. Clear `GIT_*` variables, which hooks set.
- `bump.zig` can embed `scripts/secret-scan.sh` with `@embedFile` to compare copies. `$(BUMP)` in the Makefile must then depend on it.
  Zig 0.17 runs child processes with `std.process.run(gpa, io, .{ .argv = … })`.
- `ci-patch` runs the acceptance tests through `make smoke`, so it needs gitleaks too. Without it the new test fails there,
  after the merge.
- Run the PR scan right after the checkout, before any code of the PR. `range` and `full` must refuse a shallow clone.
  `workflow_dispatch` has no base commit: use `full`.
- gitleaks 8.30.1, `gitleaks_8.30.1_linux_x64.tar.gz`, SHA-256 from the release's checksum file:
  `551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb`
- Protected paths live in three places: `validate.sh` (`GATE_RE`), the list in `auto-revert.sh`, and `probe.sh` of the
  trust-boundary-review skill.
- `test_SH_057_fleet_audit.sh` expects the text "16 fleet-contract checks"; the new column makes it 17.
