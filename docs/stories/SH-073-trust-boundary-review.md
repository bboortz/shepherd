---
id: SH-073
slug: trust-boundary-review
status: in-progress        # draft → ready → in-progress → shipped
created: 2026-12-24
owner: @benni
---

# SH-073 — Someone other than the author attacks every trust-boundary change

## 1. Who is the consumer?

A **contributor** to shepherd, human or agent, who changes the files that enforce or distribute the trust boundary.

## 2. When does the story fire?

Before the PR for such a change is opened, or whenever someone wants to attack the boundary as it stands. The rule for
these files and the plan template both name `/trust-boundary-review`.

## 3. What does success look like?

A Claude session that has not seen the author's reasoning tries to get past DESIGN §12 and reports what it achieved. Its
claims rest on a probe that sends real diffs through the real scripts.

## 4. How urgent?

- [x] Security-critical (the bypass fixed in #89 had passed every gate; it was found by chance)
- [ ] Correctness
- [ ] Quality-of-life
- [ ] Onboarding

## 5. Happy path

```
> /trust-boundary-review
NO BYPASS FOUND
What held: …
Not tested: …
```

## 6. Edge cases / failure modes that matter

- **A diff that does not apply** must not count as "the gate held". The probe reports it as inconclusive.
- **A hole in `validate.sh`** must not hide itself. The probe judges the pushed commit by its own copy of the §12 list.
- **Bypasses must not leak.** The repo is public, so the reviewer reports only to its caller.
- **The review must not reach anything real.** The probe uses a throwaway repo, a local remote and stubs for `gh` and
  `npm`.

## 7. Out of scope

- A blocking CI gate. The review needs a model and judgement; the injection drill stays the automatic gate.
- Fixing what a review finds. Each fix is its own change.
- The gates workflow, network lockdown and budget caps in the probe. The skill reviews them by reading.
- Managed repos.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: an ordinary fix lands

Scenario: today's scripts refuse a protected path and an oversize diff

Scenario: a hole is reported as a bypass
  Given enforcement scripts with a validator that accepts everything
  Then the probe reports the protected path or the size that was pushed

Scenario: a diff that never applied proves nothing
  Then the probe reports it as inconclusive

Scenario: own starting tree and bad usage
  Then the probe leaves the given directory unchanged, and a missing diff is a usage error

Scenario: the skill is shipped, isolated and announced
  Then it runs in a separate context, is tracked by git, and the rule and the plan template name it
```

The acceptance test is `test/acceptance/test_SH_073_trust_boundary_review.sh`.

## 9. Capabilities delivered or extended

- `dev-cycle.trust-boundary-review` — new: an independent adversarial review with an end-to-end probe.

---

## Plan doc

[`docs/plan/SH-073-trust-boundary-review-plan.md`](../plan/SH-073-trust-boundary-review-plan.md).
