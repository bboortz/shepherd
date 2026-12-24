#!/bin/sh
# test_SH_072_claude_context_gate.sh — Claude's launch context stays small
# Story:  docs/stories/SH-072-claude-context-gate.md
# Plan:   docs/plan/SH-072-claude-context-gate-plan.md
# CAPs:   dev-cycle.claude-context-budget
#
# Offline: each scenario runs the gate in a throwaway git repo.

set -u
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
GATE=$repo/scripts/verify-claude-context.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
unset CLAUDE_CONTEXT_MAX_BYTES 2>/dev/null || true

# fresh repo: CLAUDE.md imports a.md, one scoped rule
setup() {
  rm -rf "$tmp/r"; mkdir -p "$tmp/r/memory" "$tmp/r/.claude/rules" "$tmp/r/src"
  cd "$tmp/r" || exit 1
  git init -q .
  printf '# x\n\n@memory/a.md\n' > CLAUDE.md
  echo a > memory/a.md; echo x > src/x.sh
  printf -- '---\npaths:\n  - "src/**"\n---\n\nRead memory/a.md.\n' > .claude/rules/src.md
}
pad() { head -c "$1" /dev/zero | tr '\0' x; }
gate() { git add -A; "$GATE" > "$tmp/out" 2>&1; }
accept() { gate && ok || { no "$1: rejected"; cat "$tmp/out"; }; }
reject() { if gate; then no "$1: accepted"; elif grep -Fq -- "$2" "$tmp/out"; then ok; else no "$1: message lacks '$2'"; cat "$tmp/out"; fi; }

# ----- Scenario 1 — a small context passes -----------------------------------
setup; accept "small context"

# ----- Scenario 2 — imports count, also nested ones --------------------------
setup; pad 21000 > memory/a.md;                                 reject "large import" "memory/a.md"
setup; echo '@b.md' >> memory/a.md; pad 21000 > memory/b.md;    reject "large nested import" "memory/b.md"
setup; pad 21000 > memory/b.md;                                 accept "large file that is not imported"
setup; echo '@../CLAUDE.md' >> memory/a.md;                     accept "import cycle"
setup; pad 12000 > memory/a.md; printf '@memory/a.md\n' >> CLAUDE.md; accept "same file imported twice counts once"

# ----- Scenario 3 — code and mentions are not imports ------------------------
setup; pad 21000 > memory/b.md
# shellcheck disable=SC2016
printf 'Use `@memory/b.md`.\n\n```\n@memory/b.md\n```\n\nThanks @octocat, me@example.md\n' >> CLAUDE.md
accept "code spans, fences and mentions"

# ----- Scenario 4 — imports that cannot be measured --------------------------
setup; echo '@memory/gone.md' >> CLAUDE.md;       reject "missing import" "memory/gone.md"
setup; echo '@/etc/hostname' >> CLAUDE.md;        reject "absolute import" "outside the repo"
setup; echo '@~/.claude/x.md' >> CLAUDE.md;       reject "home import" "outside the repo"
setup; echo '@../outside.md' >> CLAUDE.md; echo o > "$tmp/outside.md"; reject "import above the repo" "outside the repo"

# ----- Scenario 5 — rules load on demand and match something -----------------
setup; echo 'always loaded' > .claude/rules/all.md;                              reject "rule without frontmatter" ".claude/rules/all.md"
setup; printf -- '---\ndescription: x\n---\n\n- "src/**"\n' > .claude/rules/all.md; reject "rule without paths" ".claude/rules/all.md"
setup; printf -- '---\npaths:\n  - "gone/**"\n---\n\nx\n' > .claude/rules/old.md;  reject "glob without a match" "gone/**"

# ----- Scenario 6 — the budget is adjustable and exact -----------------------
setup; n=$(cat CLAUDE.md memory/a.md | wc -c)
CLAUDE_CONTEXT_MAX_BYTES=$((n)); export CLAUDE_CONTEXT_MAX_BYTES; accept "exactly at the budget"
CLAUDE_CONTEXT_MAX_BYTES=$((n - 1));                              reject "one byte over" "budget"
unset CLAUDE_CONTEXT_MAX_BYTES

# ----- Scenario 7 — wired into the existing gate, and shepherd passes --------
cd "$repo" || exit 1
make -n verify-memory-size 2>/dev/null | grep -q 'verify-claude-context.sh' && ok || no "verify-memory-size does not run the gate"
"$GATE" >/dev/null 2>&1 && ok || no "shepherd itself fails the gate"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
