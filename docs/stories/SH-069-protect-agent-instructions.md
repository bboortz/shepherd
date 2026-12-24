---
id: SH-069
slug: protect-agent-instructions
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-24
owner: @benni
---

# SH-069 — the blocklist enforces what it documents, plus agent instruction files

## 1. Who is the consumer?

The **repo owner** who relies on the promise that the smart-fix agent cannot change its own rules.

## 2. When does the story fire?

On every agent run, when `validate.sh` checks the diff, and on an opted-in auto-revert.

## 3. What does success look like?

`validate.sh` exits 2 for a diff that touches `templates/**`, `mk/**` or a file that instructs coding agents:
`CLAUDE.md`, `CLAUDE.local.md` or `AGENTS.md` at any depth, `.claude/**`, `.mcp.json` and `memory/**/*.md`.
`auto-revert.sh decide` returns `SKIP:touches-blocklist` for the same paths. Ordinary paths still pass.

## 4. How urgent?

- [x] Security-critical (protected-file breach)
- [ ] Correctness
- [ ] Quality-of-life
- [ ] Onboarding

## 5. Happy path

```
$ scripts/shepherd-poc/validate.sh agent.diff      # agent.diff edits CLAUDE.md
validate: diff touches protected path(s):
  CLAUDE.md
$ echo $?
2
```

## 6. Edge cases / failure modes that matter

- **Nested files**: `pkg/CLAUDE.md` and `pkg/.claude/…` are protected too, because Claude Code loads them.
- **Lookalikes**: `src/templates/`, `src/memory/`, `memory/pool.c` and `src/claude.md` are ordinary files.
- **Mixed revert**: reverting a PR that touched code and `CLAUDE.md` goes to a human instead of running by itself.

## 7. Out of scope

- Per-repo unblocking (`blocklist.unblock-per-repo`).
- Any change to budgets, diff size or scope levels.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: documented paths are enforced
  Given a diff that edits templates/** or mk/**
  Then validate.sh exits 2

Scenario: agent instruction files are protected
  Given a diff that edits an instruction file at any depth
  Then validate.sh exits 2

Scenario: ordinary paths stay allowed
  Given a diff that edits a manifest or a lookalike path
  Then validate.sh exits 0

Scenario: auto-revert agrees
  Given auto_revert is enabled and the revert touches one of these paths
  Then the decision is SKIP:touches-blocklist
```

The acceptance test is `test/acceptance/test_SH_069_protect_agent_instructions.sh`.

## 9. Capabilities delivered or extended

- `blocklist.protected-files` — extended: `templates/**` and `mk/**` are now enforced, not only documented.
- `blocklist.agent-instructions` — new: agent-produced diffs cannot touch files that instruct coding agents.

---

## Plan doc

[`docs/plan/SH-069-protect-agent-instructions-plan.md`](../plan/SH-069-protect-agent-instructions-plan.md).
