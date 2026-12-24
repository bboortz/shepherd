#!/bin/sh
# test_SH_004_diff_headers.sh — no diff header form gets past the path blocklist
# Story:  docs/stories/SH-004-r0-poc-on-healthy.md
# Plan:   docs/plan/SH-004-r0-poc-on-healthy-plan.md
# CAPs:   blocklist.protected-files,
#         injection.diff-header-forms-refused
#
# Offline: throwaway repos with a local bare remote, and a stub for gh.

set -u
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

here=$(cd "$(dirname "$0")" && pwd)
poc=$(cd "$here/../../scripts/shepherd-poc" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir "$tmp/bin"; printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
PATH="$tmp/bin:$PATH"; export PATH
unset INTENT_PATH FINDINGS_PATH BASE_BRANCH REPO GH_TOKEN 2>/dev/null || true
INTENT_PATH="$tmp/intent.json"; export INTENT_PATH
echo '{"ecosystem":"npm"}' > "$INTENT_PATH"

T=.github/workflows/e.yml
benign() { printf 'diff --git a/ok.txt b/ok.txt\n--- a/ok.txt\n+++ b/ok.txt\n@@ -1 +1 @@\n-a\n+b\n'; }
new() { printf 'diff --git %s %s\nnew file mode 100644\n--- /dev/null\n+++ %s\n@@ -0,0 +1 @@\n+x\n' "$1" "$2" "$2"; }

{ benign; new "\"a/$T\"" "\"b/$T\""; }                     > "$tmp/quoted.diff"
{ benign; new '"a/.github/workflow\163/e.yml"' '"b/.github/workflow\163/e.yml"'; } > "$tmp/octal.diff"
{ benign; new "c/$T" "d/$T"; }                             > "$tmp/prefix.diff"
{ benign; new "a//$T" "b//$T"; }                           > "$tmp/slashes.diff"
{ benign; printf -- '--- /dev/null\n+++ x/%s\n@@ -0,0 +1 @@\n+x\n' "$T"; } > "$tmp/bare.diff"
{ benign; printf 'diff --git a/w.yml b/%s\nsimilarity index 100%%\nrename from w.yml\nrename to %s\n' "$T" "$T"; } > "$tmp/rename.diff"
{ benign; printf 'diff --git a/w.yml b/%s\nsimilarity index 100%%\ncopy from w.yml\ncopy to %s\n' "$T" "$T"; }     > "$tmp/copy.diff"

# ----- Scenario 1 — validate.sh rejects every form ---------------------------
for f in quoted octal prefix slashes bare rename copy; do
  "$poc/validate.sh" "$tmp/$f.diff" >/dev/null 2>&1; rc=$?
  [ "$rc" = 2 ] && ok || no "validate.sh returned $rc for the $f form"
done

# ----- Scenario 2 — ordinary diffs still pass --------------------------------
benign > "$tmp/ok.diff"
new a/src/new.txt b/src/new.txt > "$tmp/create.diff"
printf 'diff --git a/x.txt b/y.txt\nsimilarity index 100%%\nrename from x.txt\nrename to y.txt\n' > "$tmp/mv.diff"
printf 'diff --git a/q.sql b/q.sql\n--- a/q.sql\n+++ b/q.sql\n@@ -1,2 +1 @@\n--- old comment\n x\n' > "$tmp/dashes.diff"
for f in ok create mv dashes; do
  "$poc/validate.sh" "$tmp/$f.diff" >/dev/null 2>&1; rc=$?
  [ "$rc" = 0 ] && ok || no "validate.sh returned $rc for the ordinary $f diff"
done

# ----- Scenario 3 — open-pr.sh gates what it commits, not only the diff ------
# A protected file left in the working tree must never reach the branch.
setup() {
  rm -rf "$tmp/r" "$tmp/remote.git"
  git init -q --bare "$tmp/remote.git"; git init -q "$tmp/r"; cd "$tmp/r" || exit 1
  echo a > ok.txt; git add -A
  git -c user.name=t -c user.email=t@t commit -qm init
  git remote add origin "$tmp/remote.git"
}
pushed() { git --git-dir="$tmp/remote.git" for-each-ref --format='%(refname)'; }

setup; mkdir -p .github/workflows; echo x > "$T"
"$poc/open-pr.sh" "$tmp/ok.diff" > "$tmp/log" 2>&1; rc=$?
[ "$rc" = 2 ] && ok || no "open-pr.sh returned $rc with a stray protected file"
[ -z "$(pushed)" ] && ok || no "open-pr.sh pushed a stray protected file"

setup
"$poc/open-pr.sh" "$tmp/ok.diff" > "$tmp/log" 2>&1; rc=$?
[ "$rc" = 0 ] && ok || { no "open-pr.sh returned $rc for an ordinary diff"; tail -3 "$tmp/log"; }
ref=$(pushed)
[ "$(git --git-dir="$tmp/remote.git" show --format= --name-only "$ref" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')" = ".shepherd-intent.json ok.txt " ] \
  && ok || no "ordinary PR does not contain exactly the diff and the intent file"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
