---
id: SH-074
slug: gates-fail-closed
story: docs/stories/SH-074-gates-fail-closed.md
branch: feat/SH-074-gates-fail-closed
status: shipped        # in-progress → shipped
---

# SH-074 plan — auto-merge gates judge the PR, not its claims

**Story:** [SH-074](../stories/SH-074-gates-fail-closed.md)

## Design delta

- `scripts/shepherd-poc/new-versions.sh` (new): compares the lockfiles of base and head and prints each version that is new.
  Exit 2 with a reason when the PR holds anything it cannot account for. Allows version changes of
  packages the base branch already uses. `npm ci --dry-run --offline` decides whether manifest and lockfile fit together. `gate.dependencies-only` runs it, also with a waiting period of 0.
- `scripts/shepherd-poc/scan-covers.sh` (new): every package of the changed lockfiles must be in the scan's package list.
- `reusable-shepherd-gates.yml`:
  - waiting period: runs `age-of-release.sh` for each of those versions. Every error stops the merge.
  - pipelines: reads the checks as JSON and judges each one, instead of the first line per first word of a name. Its own
    checks are recognised by workflow, not by name.
  - changed files: one list for all gates, with both names of a renamed file.
  - scans: start in `base/` with `--include-dev-deps --list-all-pkgs`. `scan-not-worse.sh` refuses results it cannot read.
  - npm: the same Node version as in `reusable-shepherd.yml`, because npm releases differ in what they accept.
  - merge: `--disable-auto` before the evaluation, `--match-head-commit` at the end.
  - labels: passed between steps as one line of JSON and compared as whole names.
  - config: read from `base/`; the presence check looks there too. Limits must be numbers.
- `validate.sh --agent`: refuses lockfiles. Used for the first validation in `reusable-shepherd.yml`, the injection drill and
  the review probe. New drill fixture 27.
- `regen-lockfile.sh`: refuses dependency fields that are no object of strings. The drill stops before this script, so the
  acceptance test covers it.
- `test_SH_010_waiting.sh`: the assertion that asked for the fail-open branch now asks for its absence.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Compare the intent with the diff | The agent writes both, and transitive versions appear in neither. |
| Parse versions out of the diff text | Needs a second lockfile parser that works on fragments. Both checkouts are already there. |
| Trust npm to report a missing package | npm 10 silently drops an optional dependency it cannot find. |
| Block only known-risky files | A list of bad files misses the next one. Level 1 needs three file names. |
| Fail when the intent is wrong | A range in the manifest can resolve to a newer version than the agent names. That is no attack. |
| Compare manifest and lockfile in jq | Needs npm's range, override and peer rules. The first version tried it and missed cases. |
| Random delimiter for the labels | Works, but one line of JSON needs no delimiter at all. |

## Breaking changes

- [x] Yes, in behaviour: agent PRs that touch other files than `package.json`, `package-lock.json` and the intent file no longer
      auto-merge. A listed `monitored_pipelines` entry must be the full check name
      and must have run. Auto-merge that a person switched on for an agent PR is taken back at the next evaluation.
      A limit in `.shepherd.yml` that is not a plain number stops the merge, and so does a pipeline list over several lines. Findings in dev packages count.
      A config change takes effect once it is on the base branch.

## Rollout

- [x] README — not affected.
- [x] `docs/specs/DESIGN.md` — not affected: §12 already promises these gates.
- [ ] Release, then re-pin the managed repos. Until a repo re-pins, it runs the old gates.

## Shipping evidence

The test runs the real gate step with real npm; GitHub, the registry and the scan results are stubs. Before the change, the
first version of the test failed 32 of its 46 checks. `new-versions.sh` also ran on three merged agent PRs of a managed repo
and on five real bumps from the npm registry, with npm 10 and real Trivy: no false block. The changed workflow has not run
on a live PR yet.

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| A clean bump still merges | `test_SH_074…` S1 | ✅ |
| The waiting period follows the lockfile | `test_SH_074…` S2 | ✅ |
| What cannot be determined goes to a human | `test_SH_074…` S3 | ✅ |
| Every check with the same name counts | `test_SH_074…` S4 | ✅ |
| Label text stays data | `test_SH_074…` S5 | ✅ |
| The base branch sets the rules | `test_SH_074…` S6 | ✅ |
| Broken scan results do not pass | `test_SH_074…` S7 | ✅ |
| Only the lockfile step writes lockfiles | `test_SH_074…` S8, drill fixture 27 | ✅ |
| Unusual types and fields stop early | `test_SH_074…` S9 | ✅ |
| A fix bumps packages the repo already uses | `test_SH_074…` S10 | ✅ |
| An earlier approval does not outlive its commit | `test_SH_074…` S11 | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit / failure paths tested? | Status |
|---|---|---|---|
| `gate.dependencies-only` | yes | merges and refuses | ✅ |
| `gate.waiting-period` | yes | old, young, unknown | ✅ |
| `gate.pipelines-green` | yes | green, red, pending, missing, skipped | ✅ |
| `gate.scan-not-worse` | yes | complete, broken, incomplete | ✅ |
| `gate.trusted-inputs` | yes | base and PR config, hostile labels | ✅ |
| `blocklist.protected-files` | yes | agent diff refused, regenerated lockfile accepted | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys its own §7 | ✅ |
| New CAPs in §9 appear in `docs/specs/CAPABILITIES.md` | ✅ |
| Protected-files invariant intact (DESIGN §12) | ✅ |
| `/trust-boundary-review`: four rounds, all findings in scope fixed; the last fixes are tested, not reviewed again | ✅ |
| Budget caps unchanged | n/a |
| `make verify-traceability` green | ✅ |
| `make check` steps green (Markdown lint skipped: `markdownlint-cli2` is installed neither locally nor in CI) | ✅ |
