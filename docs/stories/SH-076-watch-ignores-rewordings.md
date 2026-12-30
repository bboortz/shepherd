---
id: SH-076
slug: watch-ignores-rewordings
status: in-progress        # draft → ready → in-progress → shipped
created: 2026-12-30
owner: @benni
---

# SH-076 — the best-practice watch stays quiet when only a command description changes

## 1. Who is the consumer?

The **operator** of the fleet, who gets the `best-practice` issue of SH-070 and has to review it.

## 2. When does the story fire?

At the daily run of the watch, when upstream edits `best-practice/claude-commands.md`, its numbered copy of the official
Claude Code command list. Issue #101 was such a case: one new sentence about `/fast`, no advice, but an issue and two
follow-up comments in three days. The review before it (SH-072) was two wording fixes in the same list.

## 3. What does success look like?

A command whose description or number changed raises no issue. An added, removed or renamed command still does, and so
does every other change. `make best-practice-diff` says how many reworded descriptions it left out.

## 4. How urgent?

- [ ] Security-critical
- [ ] Correctness
- [x] Quality-of-life (an issue that is usually empty stops being read)
- [ ] Onboarding

## 5. Happy path

```
$ make best-practice-diff      # upstream rewrote the text of /fast
best-practice-watch: left out 1 reworded command descriptions
best-practice-watch: nothing to review
next run: the open issue closes itself
```

## 6. Edge cases / failure modes that matter

- **A new command in the middle** renumbers all rows below it (29 rows in one upstream commit). Only the new one shows.
- **A renamed command** shows as one removed and one added row.
- **Other text in the same file**, or the same kind of row in another file, still counts.
- **A command listed twice**: it is left out only if it appears equally often before and after.
- **What gets lost:** a description that announces changed behaviour raises no issue any more. The official changelog covers
  that, and watching it is out of scope since SH-070. The full comparison linked in the issue still shows it.

## 7. Out of scope

- Filtering other upstream files, such as settings or subagents. Their text holds advice.
- Judging whether a change matters. The rule stays mechanical.
- Changing the workflow or its permissions.

## 8. Acceptance (Gherkin → test assertions)

```gherkin
Scenario: a reworded command description
  Given upstream changed only the text of a command that was already listed
  Then --diff exits 0 and says how many it left out, and --issue opens nothing

Scenario: a command is added, removed or renamed
  Then --diff exits 10 and shows that command, but not the rows that were only renumbered

Scenario: other text changes
  Given prose in the command file, or a table row in another file, changed
  Then --diff exits 10 and shows it
```

The acceptance test is scenario 8 of `test/acceptance/test_SH_070_best_practice_watch.sh`.

## 9. Capabilities delivered or extended

- `best-practice.upstream-watch` — extended: reworded or renumbered command descriptions no longer raise an issue.

---

## Plan doc

[`docs/plan/SH-076-watch-ignores-rewordings-plan.md`](../plan/SH-076-watch-ignores-rewordings-plan.md).
