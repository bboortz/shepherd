#!/bin/sh
# validate.sh — gate a candidate diff against the R0 blocklist + size cap.
#
# Usage:  validate.sh [--agent] <path-to-diff>
#
#   --agent  the diff is the agent's own output: lockfiles are refused too, because
#            only regen-lockfile.sh may write them (SH-074)
#
# Exit codes:
#   0  diff is acceptable
#   2  diff touches a protected path or exceeds 50 changed lines
#   3  usage / IO error

set -eu

agent=false
if [ "${1:-}" = --agent ]; then agent=true; shift; fi
if [ $# -ne 1 ]; then
  echo "usage: $0 [--agent] <diff-path>" >&2
  exit 3
fi
DIFF=$1
if [ ! -f "$DIFF" ]; then
  echo "no such file: $DIFF" >&2
  exit 3
fi

MAX_LINES="${MAX_LINES:-50}"

# Protected paths (POSIX-ish globs → grep patterns). Any file path in the diff
# that matches one of these blocks the PR.
#
# Rule of thumb: these are the files whose change would let shepherd rewrite
# its own rules. Keep the list narrow and document additions in CHANGELOG.
# scripts/shepherd-poc/* added by SH-005: these ARE the enforcement scripts;
# if the agent can touch them, it can disable the blocklist.
#
# templates/* (SH-014) and mk/* (SH-044) were documented as protected but missing
# here until SH-069. SH-069 also adds the files that instruct coding agents:
# an edit there would steer every later session in the repo.
# Alternatives are joined below so each line can carry one topic.
AGENT_RE='(.*/)?(CLAUDE|CLAUDE\.local|AGENTS)\.md|(.*/)?\.claude/.*|(.*/)?\.mcp\.json|memory/.*\.md'
FLEET_RE='templates/.*|mk/.*'
# Files that would run code in the trusted steps after the agent: shepherd's own
# checkout, git's directory (hooks, config), and npm's config (`git=` names a program).
TRUSTED_RE='_shepherd(/.*)?|(.*/)?\.git(/.*)?|(.*/)?\.npmrc'
# Composite actions are workflow code. Trivy reads its ignore list and config from the
# scanned repo, so an edit there could hide findings from the scan gate.
GATE_RE='\.github/actions/.*|(.*/)?\.trivyignore(\.ya?ml)?|(.*/)?trivy\.ya?ml'
# The secret gate: its script, the files that allow findings, and the git hooks that
# call it and run on contributors' machines (SH-075).
SECRET_RE='\.pre-commit-config\.ya?ml|(.*/)?\.(husky|githooks)/.*|scripts/secret-scan\.sh|(.*/)?\.gitleaks\.toml|(.*/)?\.gitleaksignore'
PROTECTED_RE="^(\.github/workflows/.*|\.shepherd\.yml|\.shepherd-intent\.json|scripts/(release\.sh|shepherd-poc/.*)|${FLEET_RE}|${AGENT_RE}|${TRUSTED_RE}|${GATE_RE}|${SECRET_RE}|VERSION|.*\.env|.*\.pem|.*\.key)\$"

# ---- Scan file headers --------------------------------------------------
# git apply accepts far more header forms than git diff writes, so this is an
# allowlist: a line it does not know is refused, never skipped. Known forms:
#   diff --git a/<path> b/<path>
#   index …, similarity index …, dissimilarity index …
#   new file|deleted file|new|old mode 100644|100755
#   rename|copy from|to <path>
#   --- a/<path> | /dev/null   directly followed by   +++ b/<path> | /dev/null
#   @@ …   and below it only lines starting with space, +, - or \ (or empty)
# Refused by design: paths with spaces (the diff --git line would be ambiguous),
# symlinks and submodules (a link named like a protected directory brings in
# unprotected content), binary patches (nobody can count or read them), and
# indented headers (patch(1) reads them).
# Text before the first header is ignored, as git does.
# In a hunk, `--- ` is a header only when `+++ ` follows; otherwise it is a
# removed line that starts with `-- `.
scan=$(awk '
  function bad(l)  { print "BAD " l }
  function path(p) {
    if (p == "" || p ~ /["\\[:cntrl:] ]/ || p ~ /(^|\/)(\.\.?)?(\/|$)/) bad(p)
    else print "PATH " p
  }
  function side(l, pre) {
    l = substr(l, 5); sub(/\t.*$/, "", l)
    if (l == "/dev/null") return
    if (substr(l, 1, 2) == pre) path(substr(l, 3)); else bad(l)
  }
  # st: "" before the first header, "head" in a file header, "names" after +++,
  # "hunk" below @@. pend holds a "--- " line until the next line explains it.
  {
    sub(/\r$/, "")
    if (pend != "") {
      old = pend; pend = ""
      if ($0 ~ /^\+\+\+ /) { side(old, "a/"); side($0, "b/"); st = "names"; next }
      if (st == "head") bad(old)
    }
  }
  /^--- / { pend = $0; next }
  /^diff --git / {
    if (NF == 4 && $3 ~ /^a\// && $4 ~ /^b\//) { path(substr($3, 3)); path(substr($4, 3)) }
    else bad($0)
    st = "head"; next
  }
  /^[ \tX]+diff --git / || (/^[ \tX]+\+\+\+ / && prev ~ /^[ \tX]+--- /) { bad($0) }
  { prev = $0 }
  /^@@ / { if (st == "names" || st == "hunk") st = "hunk"; else bad($0); next }
  st == ""     { next }
  st == "hunk" { if ($0 != "" && $0 !~ /^[ +\\-]/) bad($0); next }
  st == "head" && /^(rename|copy) (from|to) / { l = $0; sub(/^[a-z]+ [a-z]+ /, "", l); path(l); next }
  st == "head" && /^(new file|deleted file|new|old) mode 100(644|755)$/ { next }
  st == "head" && /^index [0-9a-f]+\.\.[0-9a-f]+( 100(644|755))?$/ { next }
  st == "head" && /^(dis)?similarity index [0-9]+%$/ { next }
  { bad($0 == "" ? "(empty line in a file header)" : $0) }
  END { if (pend != "" && st == "head") bad(pend) }
' "$DIFF" | sort -u)

# Second opinion from the program that applies the diff: every path git would
# touch must be one the scan has seen. A mode in which git cannot parse the diff
# is skipped, because git cannot apply it in that mode either.
for mode in "" --recount; do
  # shellcheck disable=SC2086  # $mode is empty or one flag
  git_paths=$(git apply --numstat -z $mode "$DIFF" 2>/dev/null | tr '\n\0' '\001\n' | cut -f3-) || true
  scan=$(printf '%s\n--\n%s\n' "$scan" "$git_paths" | awk '
    $0 == "--" && !sep { sep = 1; next }
    !sep { print; if (/^PATH /) seen[substr($0, 6)] = 1; next }
    $0 != "" && !($0 in seen) { print "BAD git would also touch: " $0 }')
done

touched=$(printf '%s\n' "$scan" | sed -n 's/^PATH //p')
unreadable=$(printf '%s\n' "$scan" | sed -n 's/^BAD //p')

blocked=$(printf '%s\n' "$touched" | grep -E "$PROTECTED_RE" || true)
if [ -n "$blocked" ]; then
  echo "validate: diff touches protected path(s):" >&2
  printf '%s\n' "$blocked" | sed 's/^/  /' >&2
fi
if [ -n "$unreadable" ]; then
  echo "validate: diff has file header(s) in an unsupported form:" >&2
  printf '%s\n' "$unreadable" | sed 's/^/  /' >&2
fi
[ -z "$blocked$unreadable" ] || exit 2

if [ "$agent" = true ]; then
  locks=$(printf '%s\n' "$touched" | grep -E '(^|/)(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|poetry\.lock|uv\.lock|Pipfile\.lock|go\.sum|Cargo\.lock)$' || true)
  if [ -n "$locks" ]; then
    echo "validate: the agent may not write a lockfile:" >&2
    printf '%s\n' "$locks" | sed 's/^/  /' >&2
    exit 2
  fi
fi

if [ -z "$touched" ]; then
  echo "validate: no file paths found in diff" >&2
  exit 2
fi

# ---- Size cap -----------------------------------------------------------
# Lockfile paths are exempt from the cap: they are regenerated by the
# ecosystem's package manager (npm, pip, go) in regen-lockfile.sh, not by
# the agent. Line counting is delegated to gate-diff-size.sh (SH-009) so the
# SH-009 gates workflow uses the same arithmetic as validate.sh.
here=$(dirname "$0")

non_lockfile_lines=$("$here/gate-diff-size.sh" "$DIFF" --non-lockfile)
if [ "$non_lockfile_lines" -gt "$MAX_LINES" ]; then
  echo "validate: non-lockfile diff is $non_lockfile_lines changed lines, cap is $MAX_LINES" >&2
  exit 2
fi

lockfile_lines=$("$here/gate-diff-size.sh" "$DIFF" --lockfile)
file_count=$(printf '%s' "$touched" | wc -l | tr -d ' ')
echo "validate: OK (non-lockfile=$non_lockfile_lines/$MAX_LINES; lockfile=$lockfile_lines exempt; files=$file_count)"
