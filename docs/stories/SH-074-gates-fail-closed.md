---
id: SH-074
slug: gates-fail-closed
status: shipped        # draft → ready → in-progress → shipped
created: 2026-12-25
owner: @benni
---

# SH-074 — auto-merge gates judge the PR, not its claims

## 1. Who is the consumer?

The **owner of a managed repo** with auto-merge on, who relies on the §12 gates instead of reading every bot PR.

## 2. When does the story fire?

Each time `reusable-shepherd-gates.yml` evaluates a PR labelled `shepherd-agent`.

## 3. What does success look like?

A PR merges by itself only if the gates could verify it from trusted data:

- **Dependencies only:** the PR changes the version of packages the repo already uses, and nothing else.
- **Waiting period:** every package version the lockfile newly installs is old enough. The agent's intent file does not decide.
- **Pipelines:** every check counts, also when several share a name, and at least one has really run. So must every check
  the repo lists by name.
- **Scan:** both scans use the base branch's Trivy config, and Trivy must have read every package of the changed lockfile.
- **Labels:** label names are data and cannot change what the job reads.
- **Rules:** the limits come from `.shepherd.yml` on the base branch, not from the PR.
- **Merge:** only the commit that was checked can be merged. Each evaluation first takes back an earlier approval.

Whatever a gate cannot determine stops the merge and opens a needs-human issue.

## 4. How urgent?

- [x] Security-critical (gate bypass, `SECURITY.md` category 4)
- [ ] Correctness
- [ ] Quality-of-life
- [ ] Onboarding

## 5. Happy path

```
PR changes package.json, package-lock.json, .shepherd-intent.json
→ gate.dependencies-only (new-versions.sh)
                                      npm  compression  1.8.2
                                      npm  on-headers   1.1.0
→ age-of-release.sh for each          both older than gates.waiting_period_hours
→ auto-merge decision: enabled for PR #N
```

## 6. Edge cases / failure modes that matter

- **Transitive versions**: one bump can pull in others. Each one is aged, not only the package named in the intent.
- **Other files in the PR**: the lockfile cannot vouch for them, so the PR goes to a human. Fix scope is level 1.
- **Added, removed or replaced package**: human. New transitive packages are allowed, because honest bumps bring them; they are
  aged and scanned.
- **Spec that is not a plain version** (`1.2.3`, `^1.2.3`, `~1.2.3`), or a version the lockfile does not hold: human.
- **Override**: allowed for a package in the base lockfile, because that is how the agent fixes a transitive one. It must state a version; npm would otherwise take the range from its key.
- **Lockfile entry that holds another package** than its name says, or marks a production package as dev or optional: human.
  Aliases that a package itself asks for are fine.
- **Manifest edits outside the dependency fields**, also of the manifest's own `version`: human. If the base branch moved on
  in such a field, the PR needs a rebase first.
- **Lockfile that npm would not install exactly as it is**: human. npm checks this itself, offline and without scripts.
- **Lockfile written by the agent**: `validate.sh` refuses the diff. Only `regen-lockfile.sh` writes lockfiles.
- **Renamed file**: counts under both names, for this gate and for `risk_paths`.
- **Dependency field of an unusual type, or a lockfile field npm does not write**: human. Scanners may stop reading there.
  `regen-lockfile.sh` already refuses such a manifest.
- **Tarball that is not the registry's file for that name and version**: human.
- **Unknown version, unreadable date, registry error**: human. An unreadable date used to count as very old.
- **Wrong intent, harmless PR**: merges, because the intent has no say. A missing intent still stops the merge (SH-010).
- **Limit that is not a plain number**: human. Falling back to the default could shorten a longer waiting period.
- **Pipeline list that is neither `all` nor a list on one line**: human.
- **Empty or broken scan result, or a package missing from it**: human.
- **Waiting period of 0**: switches off the age check only.
- **Workspace member manifests, version 1 lockfiles, bundled packages the registry does not know**: human.
- **Check still running next to a finished one of the same name**: the gate waits.

## 7. Out of scope

- pip, Go and other ecosystems. `regen-lockfile.sh` only produces npm lockfiles; the others already need a human.
- The Dependabot flow (`templates/dependabot-automerge.yml`).
- Telling patch, minor and major bumps apart in the gates workflow.
- The defaults for a missing `auto_merge` block, and reading `.shepherd.yml` with a real YAML parser.
- The legacy `dependencies` section of version 2 lockfiles, which npm 7 and later ignore.
- A `shepherd-hold` label set while the job is already running.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: a clean bump still merges
  Given every new version in the lockfile is old enough and all checks are green
  Then  auto-merge is enabled

Scenario: the waiting period follows the lockfile
  Given a new version in the lockfile, direct or transitive, is too young
  When  the intent names another version, package or ecosystem
  Then  gate.waiting-period fails

Scenario: what cannot be determined goes to a human
  Given an unsupported file, an unreadable lockfile or a foreign tarball
  Then  gate.dependencies-only fails, also with a waiting period of 0
  Given an unknown release date
  Then  gate.waiting-period fails

Scenario: every check with the same name counts
  Given two checks share a name and one of them is not green
  Then  the PR is not merged
  And   a PR whose only checks were skipped or are our own is not merged either

Scenario: label text stays data
  Given label names that look like workflow output
  Then  every label and every other output is read unchanged

Scenario: the base branch sets the rules
  Given a PR that changes .shepherd.yml
  Then  the limits of the base branch apply
  And   both scans start in the base checkout

Scenario: broken scan results do not pass
  Given a scan result that is unreadable or misses a package of the lockfile
  Then  gate.scan-not-worse fails

Scenario: only the lockfile step writes lockfiles
  Given an agent diff that touches a lockfile in any directory
  Then  validate.sh --agent refuses it
  And   the regenerated lockfile passes the second validation

Scenario: unusual types and fields stop early
  Given a dependency field that is no object of strings, or a lockfile field npm does not write
  Then  gate.dependencies-only fails

Scenario: a fix bumps packages the repo already uses
  Given a PR that adds, removes or replaces a package, or asks for more than a plain version
  Then  gate.dependencies-only fails
  Given a PR that bumps or overrides a package from the base lockfile
  Then  auto-merge is enabled

Scenario: an earlier approval does not outlive its commit
  Given auto-merge is already on
  When  the gates run again
  Then  auto-merge is switched off first and comes back only if every gate passes
```

The acceptance test is `test/acceptance/test_SH_074_gates_fail_closed.sh`. It runs the real workflow steps with the real npm.

## 9. Capabilities delivered or extended

- `gate.dependencies-only` — new: the PR changes versions of packages the repo already uses and nothing else.
- `gate.waiting-period` — extended: ages the versions in the lockfile and fails closed.
- `gate.pipelines-green` — extended: judges every check, also with shared names.
- `gate.scan-not-worse` — extended: counts dev packages and refuses results that are unreadable or incomplete.
- `gate.trusted-inputs` — new: rules and scan config come from the base branch, label names stay data, the merge is tied to
  the checked commit.
- `blocklist.protected-files` — extended: the agent's own diff may not contain a lockfile.

---

## Plan doc

[`docs/plan/SH-074-gates-fail-closed-plan.md`](../plan/SH-074-gates-fail-closed-plan.md).
