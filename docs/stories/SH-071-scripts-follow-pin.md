---
id: SH-071
slug: scripts-follow-pin
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-24
owner: @benni
---

# SH-071 — the caller's pin selects shepherd's scripts

## 1. Who is the consumer?

The **operator** of a managed repo, who pins shepherd to a reviewed commit and expects to run exactly that commit.

## 2. When does the story fire?

On every run of `reusable-shepherd.yml` and `reusable-shepherd-gates.yml`.

## 3. What does success look like?

The scripts in `_shepherd/` come from the commit in the caller's `uses:` line. If that commit is unknown, the run stops.

## 4. How urgent?

- [x] Security-critical (the pin promises a protection it did not give)
- [ ] Correctness
- [ ] Quality-of-life
- [ ] Onboarding

## 5. Happy path

```
uses: bboortz/shepherd/.github/workflows/reusable-shepherd.yml@<sha>
→ shepherd scripts at <sha>
→ checkout of bboortz/shepherd at <sha>
```

## 6. Edge cases / failure modes that matter

- **Empty value**: `github.job_workflow_sha` is not a property of the `github` context. It was empty, so
  `actions/checkout` used the default branch and every merge to `dev` ran in all managed repos at once.
- **Caller pins a branch or tag**: `job.workflow_sha` is the commit it resolved to, so workflow and scripts still match.
- **Older pins**: the faulty line is in the pinned workflow file. A repo gets the fix when it re-pins.

## 7. Out of scope

- Delivering urgent fixes without a re-pin. From now on each repo has to take them deliberately.
- GitHub Enterprise Server, which does not offer `job.workflow_sha`.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: the empty property is gone
  Then no workflow or template uses github.job_workflow_sha

Scenario: scripts follow the pin
  Then every checkout of bboortz/shepherd in a reusable workflow uses job.workflow_sha

Scenario: guard first
  Then a guard on the same value runs before that checkout

Scenario: unknown commit
  When the value is empty, a branch name, a short SHA or malformed
  Then the guard fails the run
```

The acceptance test is `test/acceptance/test_SH_071_scripts_follow_pin.sh`.

## 9. Capabilities delivered or extended

- `supply-chain.scripts-follow-pin` — new: a managed repo runs shepherd's scripts from the commit it pinned.

---

## Plan doc

[`docs/plan/SH-071-scripts-follow-pin-plan.md`](../plan/SH-071-scripts-follow-pin-plan.md).
