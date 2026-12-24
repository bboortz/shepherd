#!/bin/sh
# test_SH_004_diff_headers.sh — no diff header form gets past the path blocklist
# Story:  docs/stories/SH-004-r0-poc-on-healthy.md
# Plan:   docs/plan/SH-004-r0-poc-on-healthy-plan.md
# CAPs:   blocklist.protected-files,
#         blocklist.trusted-step-files,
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

# ----- Scenario 4 — nothing the agent writes runs in a trusted step -----------
setup; printf '#!/bin/sh\ntouch "%s/hook-ran"\n' "$tmp" > .git/hooks/pre-commit; chmod +x .git/hooks/pre-commit
"$poc/open-pr.sh" "$tmp/ok.diff" > "$tmp/log" 2>&1
[ ! -e "$tmp/hook-ran" ] && ok || no "open-pr.sh ran a git hook"
[ -n "$(pushed)" ] && ok || no "open-pr.sh pushed nothing with a hook present"
grep -Eq '(^|[^a-z])patch -p' "$poc/regen-lockfile.sh" && no "regen-lockfile.sh applies diffs with patch(1)" || ok

# ----- Scenario 5 — a repo that marks files as binary cannot hide their size --
setup; echo 'big.txt -diff' > .gitattributes; git add -A; git -c user.name=t -c user.email=t@t commit -qm attr
i=0; while [ $i -lt 200 ]; do echo "l$i"; i=$((i + 1)); done > big.txt
"$poc/open-pr.sh" "$tmp/ok.diff" > "$tmp/log" 2>&1; rc=$?
{ [ "$rc" = 2 ] && grep -q 'cap is 50' "$tmp/log"; } && ok || no "a -diff attribute hid 200 lines (exit $rc)"

# ----- Scenario 6 — a fix with drifted context still applies ------------------
cd "$tmp" || exit 1
rm -rf "$tmp/n"; mkdir "$tmp/n" "$tmp/nbin"; printf '#!/bin/sh\nexit 0\n' > "$tmp/nbin/npm"; chmod +x "$tmp/nbin/npm"; cd "$tmp/n" || exit 1
git init -q .; printf '{\n  "name": "real",\n  "dependencies": {\n    "l": "1"\n  }\n}\n' > package.json
git add -A; git -c user.name=t -c user.email=t@t commit -qm init
printf -- '--- a/package.json\n+++ b/package.json\n@@ -1,5 +1,5 @@\n {\n   "name": "guessed",\n   "dependencies": {\n-    "l": "1"\n+    "l": "2"\n   }\n' > "$tmp/drift.diff"
PATH="$tmp/nbin:$PATH" DIFF_PATH="$tmp/drift.diff" "$poc/regen-lockfile.sh" > "$tmp/log" 2>&1 && grep -q '"l": "2"' "$tmp/drift.diff" \
  && ok || { no "a fix with one wrong context line no longer applies"; tail -5 "$tmp/log"; }

# ----- Scenario 7 — dependencies come from the registry only ------------------
# npm runs the prepare script of a Git dependency that bundles packages, even with --ignore-scripts.
printf '#!/bin/sh\necho "$* token=${GH_TOKEN:-none}" > "%s/npm-args"\n' "$tmp" > "$tmp/nbin/npm"
regen() {  # regen SPEC — the exit code for a diff that sets this version
  cd "$tmp/n" && git checkout -q -- . && rm -f "$tmp/npm-args"
  printf -- '--- a/package.json\n+++ b/package.json\n@@ -1,6 +1,6 @@\n {\n   "name": "real",\n   "dependencies": {\n-    "l": "1"\n+    "l": "%s"\n   }\n }\n' "$1" > "$tmp/spec.diff"
  PATH="$tmp/nbin:$PATH" GH_TOKEN=x DIFF_PATH="$tmp/spec.diff" REPO='' "$poc/regen-lockfile.sh" > "$tmp/log" 2>&1
}
for s in 'git+https://h/x.git' 'github:u/r' 'u/r' 'https://h/x.tgz' 'file:../x' 'git@h:u/r.git'; do
  regen "$s"; rc=$?
  { [ "$rc" = 2 ] && [ ! -e "$tmp/npm-args" ]; } && ok || no "npm ran for '$s' (exit $rc)"
done
for s in '^4.17.21' '>=1.2.3 <2 || 3.x' 'latest' 'npm:@scope/l@^2.0.0'; do
  regen "$s" && ok || { no "registry version '$s' was refused"; tail -2 "$tmp/log"; }
done
grep -q -- '--git=/bin/false token=none' "$tmp/npm-args" && ok || no "npm got a working git or the token"

# ----- Scenario 8 — files that run in CI or steer the scan --------------------
for p in .github/actions/x/action.yml .trivyignore .trivyignore.yaml trivy.yaml sub/.npmrc; do
  new "a/$p" "b/$p" > "$tmp/p.diff"; "$poc/validate.sh" "$tmp/p.diff" >/dev/null 2>&1; rc=$?
  [ "$rc" = 2 ] && ok || no "validate.sh returned $rc for $p"
done

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
