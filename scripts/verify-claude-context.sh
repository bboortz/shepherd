#!/bin/sh
# verify-claude-context.sh — keep Claude Code's launch context small (SH-072).
#
# `@imports` in CLAUDE.md load in full in every session, so limits per file do
# not limit the total. Fails when:
#   - CLAUDE.md plus everything it imports exceeds the budget
#   - an import is missing or points outside the repo, so nobody can measure it
#   - a .claude/rules/ file has no `paths:` (it would load in every session), or
#     a path that matches no tracked file (it would never load)
#
# Usage:  verify-claude-context.sh        (from anywhere inside the repo)
# Env:    CLAUDE_CONTEXT_MAX_BYTES        budget, default 20000
#
# Exit codes: 0 ok, 1 violation, 3 not a git repo

set -eu

BUDGET=${CLAUDE_CONTEXT_MAX_BYTES:-20000}
root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "verify-claude-context: not a git repo" >&2; exit 3; }
cd "$root"
root=$(pwd -P)
[ -f CLAUDE.md ] || { echo "verify-claude-context: ok (no CLAUDE.md)"; exit 0; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/errors"
err() { echo "  $1" >> "$tmp/errors"; }

# imports FILE — @paths outside fenced blocks and code spans
imports() {
  awk '
    /^[ \t]*(```|~~~)/ { fence = !fence; next }
    fence { next }
    { gsub(/`[^`]*`/, ""); for (i = 1; i <= NF; i++) if ($i ~ /^@./) print substr($i, 2) }
  ' "$1" | sed 's/[,;:)]*$//'
}

# --- Launch context: CLAUDE.md and its imports, each file once -------------
echo CLAUDE.md > "$tmp/queue"
total=0
i=1
while file=$(sed -n "${i}p" "$tmp/queue"); [ -n "$file" ]; do
  i=$((i + 1))
  size=$(wc -c < "$file" | tr -d ' ')
  total=$((total + size))
  echo "$size $file" >> "$tmp/sizes"
  imports "$file" > "$tmp/imports"
  while IFS= read -r ref; do
    case $ref in
      /*|"~"*) err "$file imports $ref from outside the repo; personal files belong in ~/.claude/CLAUDE.md"; continue ;;
    esac
    path=$(dirname "$file")/$ref
    if [ ! -f "$path" ]; then
      # `@name` without a file behind it is a mention, not an import.
      case $ref in *.md) err "$file imports $ref, which does not exist" ;; esac
      continue
    fi
    path=$(cd "$(dirname "$path")" && pwd -P)/$(basename "$path")
    case $path in
      "$root"/*) path=${path#"$root"/} ;;
      *) err "$file imports $ref from outside the repo"; continue ;;
    esac
    grep -Fxq -- "$path" "$tmp/queue" || echo "$path" >> "$tmp/queue"
  done < "$tmp/imports"
done
if [ "$total" -gt "$BUDGET" ]; then
  err "launch context is $total bytes, budget $BUDGET. Import less and name the file in CLAUDE.md or a rule instead:"
  sort -rn "$tmp/sizes" | sed 's/^/    /' >> "$tmp/errors"
fi

# --- Rules: scoped, and scoped to something that exists --------------------
git ls-files -- .claude/rules | grep '\.md$' > "$tmp/rules" || true
while IFS= read -r rule; do
  [ -f "$rule" ] || continue
  awk '
    NR == 1 { if ($0 != "---") exit; next }
    /^---$/ { exit }
    /^paths:/ { on = 1; next }
    on && /^[ \t]*- / { sub(/^[ \t]*- */, ""); gsub(/^["\047]|["\047][ \t]*$/, ""); print; next }
    { on = 0 }
  ' "$rule" > "$tmp/globs"
  [ -s "$tmp/globs" ] || err "$rule has no paths: list, so it loads in every session"
  while IFS= read -r glob; do
    [ -n "$(git ls-files -- ":(glob)$glob" | head -1)" ] || err "$rule: path '$glob' matches no tracked file"
  done < "$tmp/globs"
done < "$tmp/rules"

if [ -s "$tmp/errors" ]; then
  { echo "verify-claude-context: failed"; cat "$tmp/errors"; } >&2
  exit 1
fi
echo "verify-claude-context: ok ($total of $BUDGET bytes at launch)"
