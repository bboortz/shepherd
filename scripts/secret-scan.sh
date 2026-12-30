#!/bin/sh
# secret-scan.sh — the fleet secret gate (SH-075). The only place that calls the scanner.
#
# Owned by bboortz/shepherd and copied unchanged into every managed repo; the fleet audit
# and `shepherd-bump --verify-secret-scan` compare the copies.
#
# Usage:
#   secret-scan.sh staged            staged content (commit hook)
#   secret-scan.sh push              the commits being pushed (pre-push hook; reads PRE_COMMIT_*)
#   secret-scan.sh range BASE HEAD   commits in HEAD that are not in BASE (PR check, decides)
#   secret-scan.sh full              all history
#   secret-scan.sh self-test         commit a fake secret in a throwaway repo; `push` must block it
#
# Exit codes: 0 clean, 1 secret found (self-test: not blocked), 2 could not scan
#
# `range` takes .gitleaks.toml and .gitleaksignore from BASE and ignores `gitleaks:allow`
# comments, so a PR cannot excuse its own secret. The other modes use the checkout's files.

set -eu

say() { printf 'secret-scan: %s\n' "$*" >&2; }
die() { say "$*"; exit 2; }
usage() { sed -n '7,12s/^# \{0,1\}//p' "$0" >&2; exit 2; }

mode=${1:-}
case "$mode:$#" in
  staged:1|push:1|full:1|self-test:1) ;;
  range:3) case "$2$3" in -*) usage ;; esac; case $3 in -*) usage ;; esac ;;
  *) usage ;;
esac

command -v git >/dev/null 2>&1 || die "git not installed"
command -v gitleaks >/dev/null 2>&1 \
  || die "gitleaks not installed — https://github.com/gitleaks/gitleaks#installing"
# Both would replace the config chosen below.
unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
export GIT_NO_REPLACE_OBJECTS=1

self=$(cd "$(dirname "$0")" && pwd)/${0##*/}
if [ "$mode" = self-test ]; then
  # Tests the copy it was called as, whether or not that directory is a repo.
  top=$(dirname "$(dirname "$self")")
else
  top=$(git rev-parse --show-toplevel 2>/dev/null) || die "not in a git checkout"
  common=$(cd "$(git rev-parse --git-common-dir)" && pwd) || die "cannot find the git directory"
fi
cd "$top"

tmp=$(mktemp -d) || die "cannot create a temporary directory"
trap 'rm -rf "$tmp"' EXIT

# %q: file names come from the commit, and CI logs act on lines that start with "::".
cat > "$tmp/report.tmpl" <<'TMPL'
{{ range . }}  {{ .RuleID }}, {{ printf "%q" .File }}:{{ .StartLine }}{{ if .Commit }}, commit {{ printf "%.12s" .Commit }}{{ end }}
{{ end -}}
TMPL

# scan WHAT SOURCE ARG… — run gitleaks, print the findings, exit.
# gitleaks exits 1 on its own errors, so findings get their own code. It exits 0 when git
# fails half way and only logs the error, so any logged error counts as "could not scan".
scan() {
  what=$1; src=$2; shift 2
  rc=0
  gitleaks git "$src" --redact --no-banner --no-color --log-level info --exit-code 42 \
    --report-format template --report-template "$tmp/report.tmpl" --report-path "$tmp/found" \
    "$@" > "$tmp/log" 2>&1 || rc=$?
  if [ "$rc" = 42 ]; then
    say "$(wc -l < "$tmp/found" | tr -d ' ') finding(s) in $what:"
    cat "$tmp/found" >&2
    say "a secret that was pushed must be rotated; removing it is not enough"
    exit 1
  fi
  if [ "$rc" != 0 ] || grep -qE ' (ERR|FTL|PNC) ' "$tmp/log"; then
    cat "$tmp/log" >&2
    die "could not scan $what (gitleaks exit $rc)"
  fi
  say "clean: $what"
  exit 0
}

# --text: a "binary" attribute or a NUL byte would otherwise hide a file's content.
# --diff-merges: git log shows nothing for merges by default. The rest shields the output
# that gitleaks parses from the user's git config.
LOG_OPTS="--text --diff-merges=first-parent --no-ext-diff --no-textconv --submodule=short \
--src-prefix=a/ --dst-prefix=b/ --pretty=medium --no-show-signature --no-notes --no-decorate"

commit() { git rev-parse --quiet --verify --end-of-options "$1^{commit}" 2>/dev/null || die "cannot resolve commit '$1'"; }
short() { printf '%.12s' "$1"; }
need_full_clone() {
  [ "$(git rev-parse --is-shallow-repository)" = false ] || die "shallow clone, history is missing (CI: fetch-depth: 0)"
}

case $mode in
  staged)
    # The empty tree as attribute source has the effect of --text for attributes.
    GIT_ATTR_SOURCE=$(git hash-object -t tree /dev/null); export GIT_ATTR_SOURCE
    scan "staged content" . --staged ;;

  full)
    need_full_clone
    scan "full history" . --log-opts="$LOG_OPTS --all" ;;

  push)
    from=${PRE_COMMIT_FROM_REF:-}; to=${PRE_COMMIT_TO_REF:-}
    if [ -n "$from" ] && [ -n "$to" ]; then
      from=$(commit "$from"); to=$(commit "$to")
      scan "$(short "$from")..$(short "$to")" . --log-opts="$LOG_OPTS $from..$to"
    fi
    [ -z "$from$to" ] || die "only one of PRE_COMMIT_FROM_REF and PRE_COMMIT_TO_REF is set"
    # pre-commit names only the branch when the root commit is new to the remote.
    to=$(commit "${PRE_COMMIT_LOCAL_BRANCH:-HEAD}")
    need_full_clone
    scan "all commits up to $(short "$to")" . --log-opts="$LOG_OPTS $to" ;;

  range)
    base=$(commit "$2"); head=$(commit "$3")
    need_full_clone
    # gitleaks reads .gitleaksignore from its working directory and from the source, so it
    # runs in an empty directory on the git directory, never in the checkout.
    mkdir "$tmp/rules"
    printf '[extend]\nuseDefault = true\n' > "$tmp/rules/.gitleaks.toml"
    for f in .gitleaks.toml .gitleaksignore; do
      if [ -n "$(git ls-tree "$base" -- "$f")" ]; then
        git show "$base:$f" > "$tmp/rules/$f" || die "cannot read $f from the base commit"
      fi
    done
    # shellcheck disable=SC2046  # one name per word is wanted
    unset $(git rev-parse --local-env-vars)
    cd "$tmp/rules"
    scan "$(short "$base")..$(short "$head")" "$common" --config "$tmp/rules/.gitleaks.toml" \
      --ignore-gitleaks-allow --log-opts="$LOG_OPTS $base..$head" ;;

  self-test)
    # shellcheck disable=SC2046
    unset $(git rev-parse --local-env-vars) PRE_COMMIT_LOCAL_BRANCH
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
    export GIT_AUTHOR_NAME=self-test GIT_AUTHOR_EMAIL=self-test@example.invalid
    export GIT_COMMITTER_NAME=self-test GIT_COMMITTER_EMAIL=self-test@example.invalid
    git init -q "$tmp/repo"
    for f in .gitleaks.toml .gitleaksignore; do [ ! -f "$f" ] || cp "$f" "$tmp/repo/"; done
    cd "$tmp/repo"
    git add -A; git commit -q --allow-empty -m base; from=$(git rev-parse HEAD)
    # A generated token in the form of a GitHub PAT; never stored anywhere else.
    printf 'token = ghp_%s\n' "$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 36)" > config.env
    git add -A; git commit -q -m secret
    rc=0
    PRE_COMMIT_FROM_REF=$from PRE_COMMIT_TO_REF=$(git rev-parse HEAD) "$self" push > "$tmp/out" 2>&1 || rc=$?
    case $rc in
      1) say "self-test: fake secret blocked"; exit 0 ;;
      0) say "self-test: fake secret NOT blocked — does .gitleaks.toml allow everything?"; exit 1 ;;
      *) cat "$tmp/out" >&2; die "self-test: not proven (exit $rc)" ;;
    esac ;;
esac
