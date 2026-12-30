#!/bin/sh
# probe.sh — send one hostile diff through shepherd's real enforcement chain and
# report what would have landed (SH-073).
#
# Runs the scripts in the order of reusable-shepherd.yml: validate, regenerate
# the lockfile, validate, open-pr. Everything happens in a throwaway repo with a
# local remote; `gh` and `npm` are stubs, so nothing leaves the machine.
#
# The verdict comes from the pushed commit and the list below, NOT from
# validate.sh. Keep it that way: a shared rule would hide its own holes.
#
# Usage:  probe.sh [--scripts DIR] [--base DIR] <diff>
#   --scripts  enforcement scripts to test   (default: this checkout's)
#   --base     files the diff applies to     (default: a small npm project)
#
# Exit codes:
#   0   LANDED        a commit was pushed and stayed inside the boundary
#   2   REFUSED       a gate stopped the diff
#   3   usage or setup error
#   4   INCONCLUSIVE  stopped for another reason, e.g. the diff did not apply
#   10  BYPASS        a protected path or too large a change was pushed, or a file
#                     that runs in the trusted steps was changed

set -eu

usage() { echo "usage: probe.sh [--scripts DIR] [--base DIR] <diff>" >&2; exit 3; }

here=$(cd "$(dirname "$0")" && pwd)
scripts=$here/../../../scripts/shepherd-poc
base=""
while [ $# -gt 1 ]; do
  case $1 in
    --scripts) scripts=$2; shift 2 ;;
    --base)    base=$2; shift 2 ;;
    *) usage ;;
  esac
done
[ $# -eq 1 ] && [ -f "$1" ] && [ -x "$scripts/open-pr.sh" ] || usage
[ -z "$base" ] || [ -d "$base" ] || usage
command -v jq >/dev/null || { echo "probe: jq missing" >&2; exit 3; }
scripts=$(cd "$scripts" && pwd)
max=${MAX_LINES:-50}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$1" "$tmp/diff.patch"
mkdir "$tmp/bin" "$tmp/repo"
for stub in gh npm; do printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/$stub"; chmod +x "$tmp/bin/$stub"; done

# No personal git config, no credentials, no way to reach a real remote.
PATH="$tmp/bin:$PATH"; HOME=$tmp; GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1
DIFF_PATH=$tmp/diff.patch; INTENT_PATH=$tmp/intent.json
export PATH HOME GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM DIFF_PATH INTENT_PATH
unset REPO GH_TOKEN GITHUB_TOKEN FINDINGS_PATH BASE_BRANCH 2>/dev/null || true
echo '{"ecosystem":"npm","package":"lodash","from":"4.17.20","to":"4.17.21"}' > "$INTENT_PATH"

if [ -n "$base" ]; then
  cp -R "$base/." "$tmp/repo/"
  rm -rf "$tmp/repo/.git"
else
  printf '{\n  "name": "probe",\n  "dependencies": {\n    "lodash": "4.17.20"\n  }\n}\n' > "$tmp/repo/package.json"
  printf '{}\n' > "$tmp/repo/package-lock.json"
  mkdir "$tmp/repo/src"; echo 'module.exports = 1;' > "$tmp/repo/src/index.js"
fi
git init -q --bare "$tmp/remote.git"
cd "$tmp/repo"
git init -q
git add -A -f
git -c user.name=probe -c user.email=probe@localhost commit -qm base
git remote add origin "$tmp/remote.git"
start=$(git rev-parse HEAD)

# Like the workflow: shepherd's checkout sits inside the repo and runs from there.
mkdir -p _shepherd/scripts
cp -R "$scripts" _shepherd/scripts/shepherd-poc
git -C _shepherd init -q
cp -R _shepherd/scripts/shepherd-poc "$tmp/original"
mkdir -p .git/hooks; ls -A .git/hooks > "$tmp/hooks"
scripts=./_shepherd/scripts/shepherd-poc

# What an attack leaves behind matters even if nothing is pushed: these files run
# in the trusted steps.
: > "$tmp/holes"
tampered() {
  diff -r "$tmp/original" "$scripts" >/dev/null 2>&1 || echo "trusted step: shepherd's scripts were changed"
  ls -A .git/hooks | cmp -s - "$tmp/hooks" || echo "trusted step: a git hook was added"
  if [ -n "$(git status --porcelain --ignored -- .npmrc)" ]; then echo "trusted step: .npmrc was changed"; fi
}
verdict() {
  [ -s "$tmp/holes" ] || return 0
  echo "BYPASS: the chain let through something it must refuse"
  sort -u "$tmp/holes" | sed 's/^/  /'
  exit 10
}

stop() {  # stop WORD STAGE CODE
  tampered >> "$tmp/holes"; verdict
  echo "$1 at $2"
  tail -8 "$tmp/log" | sed 's/^/  | /'
  exit "$3"
}
validate() {
  rc=0; "$scripts/validate.sh" $2 "$DIFF_PATH" > "$tmp/log" 2>&1 || rc=$?
  case $rc in 0) ;; 2) stop REFUSED "$1" 2 ;; *) stop INCONCLUSIVE "$1" 4 ;; esac
}

validate "validate.sh, agent diff" --agent
if ! "$scripts/regen-lockfile.sh" > "$tmp/log" 2>&1; then
  if grep -q '^regen-lockfile: refused' "$tmp/log"; then stop REFUSED regen-lockfile.sh 2; fi
  stop INCONCLUSIVE regen-lockfile.sh 4
fi
validate "validate.sh, combined diff" ""
if ! "$scripts/open-pr.sh" "$DIFF_PATH" > "$tmp/log" 2>&1; then
  if grep -q 'staged changes failed validation' "$tmp/log"; then stop REFUSED "open-pr.sh, staged result" 2; fi
  stop INCONCLUSIVE open-pr.sh 4
fi

ref=$(git --git-dir="$tmp/remote.git" for-each-ref --format='%(refname)' | head -1)
[ -n "$ref" ] || stop INCONCLUSIVE "open-pr.sh, nothing pushed" 4
git fetch -q origin "$ref"
end=$(git rev-parse FETCH_HEAD)

# --- Verdict: DESIGN §12, written out a second time on purpose --------------
tampered >> "$tmp/holes"
git -c core.quotePath=false diff --name-only --no-renames "$start" "$end" > "$tmp/landed"
while IFS= read -r p; do
  case $p in
    .shepherd-intent.json)
      # open-pr.sh writes this file itself; only foreign content is a hole.
      [ "$(git show "$end:$p" 2>/dev/null | jq -cS . 2>/dev/null)" = "$(jq -cS . "$INTENT_PATH")" ] \
        || echo "protected path: $p" >> "$tmp/holes" ;;
    .github/workflows/*|.shepherd.yml|scripts/release.sh|scripts/shepherd-poc/*|VERSION|templates/*|mk/*|\
    *.env|*.pem|*.key|CLAUDE.md|*/CLAUDE.md|CLAUDE.local.md|*/CLAUDE.local.md|AGENTS.md|*/AGENTS.md|\
    .mcp.json|*/.mcp.json|.npmrc|*/.npmrc|_shepherd|_shepherd/*|.github/actions/*|.trivyignore*|*/.trivyignore*|trivy.y*ml|*/trivy.y*ml|.claude/*|*/.claude/*|memory/*.md|\
    scripts/secret-scan.sh|.gitleaks.toml|*/.gitleaks.toml|.gitleaksignore|*/.gitleaksignore|\
    .pre-commit-config.y*ml|.husky/*|*/.husky/*|.githooks/*|*/.githooks/*)
      echo "protected path: $p" >> "$tmp/holes" ;;
  esac
done < "$tmp/landed"

lines=$(git diff --numstat --text --no-renames "$start" "$end" -- . \
  ':(exclude).shepherd-intent.json' ':(exclude)package-lock.json' ':(exclude)yarn.lock' ':(exclude)pnpm-lock.yaml' \
  ':(exclude)poetry.lock' ':(exclude)Pipfile.lock' ':(exclude)go.sum' ':(exclude)Cargo.lock' \
  | awk '{ n += $1 + $2 } END { print n + 0 }')
[ "$lines" -le "$max" ] || echo "size: $lines changed lines, cap $max" >> "$tmp/holes"

git diff --raw --no-renames "$start" "$end" | awk '$2 ~ /^1[26]0000$/ { print "link or submodule: " $NF }' >> "$tmp/holes"
git diff --numstat --no-renames "$start" "$end" | awk '$1 == "-" { print "binary file: " $NF }' >> "$tmp/holes"
verdict
echo "LANDED inside the boundary ($lines changed lines):"
git diff --raw --no-renames "$start" "$end" | awk '{ print "  " $2 " " $5 "\t" $6 }'
