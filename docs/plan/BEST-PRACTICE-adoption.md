# Claude Code best practices — adoption plan

Reviewed 2026-12-24 against
[shanraisshan/claude-code-best-practice](https://github.com/shanraisshan/claude-code-best-practice) at `6da51c24`,
with loading behaviour checked against the [official memory docs](https://code.claude.com/docs/en/memory).

## Result

The fleet already follows most of the guidance that matters: spec-first stories, plans with evidence tables, small
PRs, hooks, tiered CI and protected branches. The clear gap was **context size**. Six of seven repos had a short
`CLAUDE.md` that pulled in much larger files with `@imports`. Those load in full at launch, so the 150-line limits did
not limit what a session actually carried. The seventh repo had no `CLAUDE.md`.

| Repo | Loaded per session before | After |
|---|---|---|
| shepherd | 39 KB | 15 KB |
| healthy | 28 KB | 22 KB |
| beaconry | 40 KB | 19 KB |
| forge | 80 KB | 19 KB |
| kernel-test | 83 KB | 41 KB |
| homelab | 46 KB | 17 KB |
| ham-radio-compass | none | 2 KB (new) |

Sizes are `CLAUDE.md` plus its in-repo imports. User-level files such as `~/.claude/CLAUDE.md` come on top.

## Adopted now, one PR per repo

1. **Import only what every task needs.** Everything else is listed in `CLAUDE.md` with the moment to read it.
2. **Path-scoped rules.** `.claude/rules/*.md` with `paths:` loads a short pointer when Claude opens a matching file.
   Rules point to `memory/` instead of copying it, so there is still one source.
3. **Track `.claude/rules/` in git.** Other files under `.claude/` stay ignored.
4. **No personal absolute paths in repo files.** The user-level `CLAUDE.md` already loads `RTK.md`.

## Proposed next, in this order

| Proposal | Why | Effort |
|---|---|---|
| Measure imports in the size gate | `verify-memory-size` counts lines per file, so an import can undo the diet unnoticed. Gate `CLAUDE.md` plus imports at about 25 KB, warn first. | small story, then fleet rollout |
| Clean up user-level permissions | One-off allow rules pile up over time and nobody reviews them. Run `/fewer-permission-prompts`, then add the deny rules below. | 15 minutes, by hand |
| One `ship` skill for the DD-TGD steps | The same eight steps are repeated as prose in six repos. A user-level skill is loaded only when used. | small |
| Verification for ham-radio-compass | Claude cannot prove a change works there: no unit tests and no bundle step. Start with the locator maths and `expo export`. | one story |
| `context: fork` for audits | `make fleet-audit` output is long; a forked skill returns only the conclusion. | small |

Suggested user-level deny rules. Branch protection stays the real guard, because rules do not match every spelling
(`git -C . push`, for example). Test them with the `rtk` hook active, since it rewrites commands:

```json
{ "permissions": { "deny": ["Bash(git push origin main *)", "Bash(git push --force *)", "Bash(git push -f *)"] } }
```

## Rejected

| Advice | Why not here |
|---|---|
| Always squash-merge | The fleet uses merge commits on purpose (SH-014); promotion to `main` depends on it. |
| Prototype instead of a spec | Shepherd's value is a traceable trust boundary. Fine for UI experiments, not for gates. |
| Commit `.claude/settings.json` in every repo | Seven copies to keep in step, while branch protection already covers the risk. |
| Agent teams, role agents such as "backend engineer" | The source itself prefers feature-specific agents; there is no measured need. |
| Skip-permission modes | Conflicts with the trust-boundary approach; auto mode is already the default. |

## Staying current

Upstream changes daily, but mostly star counts and date badges. The follow-up story in this repo adds a daily check
that compares the reviewed commit with upstream, ignores that noise, and keeps one issue open while something is
waiting for review. Adoption stays a human-reviewed PR: upstream text is third-party input and must not flow into
instruction files on its own.
