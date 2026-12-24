#!/bin/sh
# test_SH_069_protect_agent_instructions.sh — blocklist covers what it documents
# Story:  docs/stories/SH-069-protect-agent-instructions.md
# Plan:   docs/plan/SH-069-protect-agent-instructions-plan.md
# CAPs:   blocklist.protected-files,
#         blocklist.agent-instructions

set -u
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo" || exit 1

VALIDATE=scripts/shepherd-poc/validate.sh
REVERT=scripts/shepherd-poc/auto-revert.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# validate.sh exit code for a one-line edit of $1
edit_rc() {
  printf 'diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1 +1 @@\n-a\n+b\n' "$1" "$1" "$1" "$1" > "$tmp/d"
  "$VALIDATE" "$tmp/d" >/dev/null 2>&1; echo $?
}

# ----- Scenario 1 — paths DESIGN §12 / CAPABILITIES already promised --------
for p in templates/shepherd.yml templates/scripts/x.sh mk/ci.mk .github/workflows/x.yml .shepherd.yml; do
  [ "$(edit_rc "$p")" = 2 ] && ok || no "validate.sh accepted documented protected path $p"
done

# ----- Scenario 2 — agent instruction files, at any depth -------------------
for p in CLAUDE.md CLAUDE.local.md AGENTS.md pkg/CLAUDE.md .claude/settings.json \
         .claude/rules/x.md pkg/.claude/skills/x/SKILL.md .mcp.json memory/project.md; do
  [ "$(edit_rc "$p")" = 2 ] && ok || no "validate.sh accepted agent instruction file $p"
done

# ----- Scenario 3 — ordinary paths stay allowed (no over-blocking) ----------
for p in package.json requirements.txt src/templates/index.html src/memory/pool.py \
         memory/pool.c src/claude.md lib/mk/x.py; do
  [ "$(edit_rc "$p")" = 0 ] && ok || no "validate.sh blocked ordinary path $p"
done

# ----- Scenario 4 — the auto-revert default list agrees ---------------------
printf 'version: 1\nauto_revert:\n  enabled: true\n' > "$tmp/cfg.yml"
for p in templates/shepherd.yml mk/ci.mk CLAUDE.md AGENTS.md .claude/settings.json .mcp.json memory/project.md; do
  printf 'README.md\n%s\n' "$p" > "$tmp/files"
  got=$("$REVERT" decide "$tmp/cfg.yml" "$tmp/files" 2>/dev/null | head -1)
  [ "$got" = "SKIP:touches-blocklist" ] && ok || no "auto-revert decided '$got' for $p"
done

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
