---
id: SH-072
slug: claude-context-gate
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-24
owner: @benni
---

# SH-072 — Claude's launch context cannot grow back unnoticed

## 1. Who is the consumer?

A **contributor** to shepherd, human or agent, who edits `CLAUDE.md`, `memory/` or `.claude/rules/`.

## 2. When does the story fire?

On every commit, push and PR, as part of `make verify-memory-size`.

## 3. What does success look like?

`CLAUDE.md` plus everything it imports stays within 20,000 bytes. A change that exceeds this fails with a list of the
files by size.

## 4. How urgent?

- [ ] Security-critical
- [ ] Correctness
- [x] Quality-of-life (every session pays for this context, and one added import can double it)
- [ ] Onboarding

## 5. Happy path

```
$ make verify-memory-size
verify-claude-context: ok (15075 of 20000 bytes at launch)
```

## 6. Edge cases / failure modes that matter

- **Nested imports** count, and a file imported twice counts once. Import cycles end.
- **Code spans, fenced blocks and `@name` mentions** are not imports.
- **Imports from outside the repo** fail, because CI cannot measure them.
- **Rules without `paths:`** fail, because they load in every session. So do rule paths that match no file.

## 7. Out of scope

- Rollout to managed repos. beaconry, forge, homelab and kernel-test have their own checks with their own budgets.
- User-level files such as `~/.claude/CLAUDE.md`.
- Whether the content is good; only its size and reachability are checked.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: a small context passes

Scenario: imports count
  Then a large direct or nested import fails, and a large file that is not imported passes

Scenario: code and mentions are not imports

Scenario: imports that cannot be measured
  Then a missing import and one from outside the repo fail

Scenario: rules load on demand
  Then a rule without paths and a path without a match fail

Scenario: the budget is exact
  Then the gate passes at the budget and fails one byte over

Scenario: wired in
  Then verify-memory-size runs the gate, and shepherd passes it
```

The acceptance test is `test/acceptance/test_SH_072_claude_context_gate.sh`.

## 9. Capabilities delivered or extended

- `dev-cycle.claude-context-budget` — new: a commit-time gate on the size of Claude Code's launch context.

---

## Plan doc

[`docs/plan/SH-072-claude-context-gate-plan.md`](../plan/SH-072-claude-context-gate-plan.md).
