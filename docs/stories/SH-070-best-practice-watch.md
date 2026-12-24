---
id: SH-070
slug: best-practice-watch
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-24
owner: @benni
---

# SH-070 — notice upstream Claude Code best-practice changes within a day

## 1. Who is the consumer?

The **operator** of the fleet, who adopted Claude Code best practices once and wants to hear when they change.

## 2. When does the story fire?

Daily at 06:41 UTC, or on `workflow_dispatch`. Locally with `make best-practice-diff`.

## 3. What does success look like?

While upstream holds real changes that nobody has reviewed, exactly one open issue labelled `best-practice` lists the
changed files and links the comparison. Without such changes there is no open issue. Star counts and date badges
never raise one.

## 4. How urgent?

- [ ] Security-critical
- [ ] Correctness
- [x] Quality-of-life (no manual polling of a repo that commits many times a day)
- [ ] Onboarding

## 5. Happy path

```
06:41  the watch finds two changed files and opens the issue
$ make best-practice-diff      # read what changed
$ make best-practice-ack       # in the PR that adopts or rejects it
next run: the issue closes itself
```

## 6. Edge cases / failure modes that matter

- **Noise**: a hunk is dropped only when every changed line in it is a star count or a date badge.
- **Prompt injection**: upstream is third-party text. The issue carries counts, checked file names and a link, never
  the text. Nothing is written to the repo.
- **Same changes the next day**: no new comment, because the issue stores a digest of what it reported.
- **Rewritten upstream history or a broken pin**: exit 3, so the workflow run fails visibly.

## 7. Out of scope

- Adopting changes automatically. Instruction files steer agents, so a human reviews what enters them.
- Watching other sources, such as the Claude Code changelog.
- A Claude API call; the watch needs no key and costs nothing.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: nothing new
  Then --diff exits 0 and no issue is opened

Scenario: only star counts and badges changed
  Then --diff exits 0

Scenario: a real change
  Then --diff exits 10, one issue is opened, and it contains no upstream text

Scenario: rerun and further change
  Then a rerun is silent, and a further change updates the same issue

Scenario: acknowledged
  When --ack records upstream HEAD
  Then the next run closes the issue

Scenario: errors are loud
  Then a missing commit, a malformed pin and a missing mode exit 3

Scenario: the workflow is minimal
  Then it cannot write contents, has a timeout and pins its actions by SHA
```

The acceptance test is `test/acceptance/test_SH_070_best_practice_watch.sh`.

## 9. Capabilities delivered or extended

- `best-practice.upstream-watch` — new: one tracking issue while upstream best practices have unreviewed changes.

---

## Plan doc

[`docs/plan/SH-070-best-practice-watch-plan.md`](../plan/SH-070-best-practice-watch-plan.md).
