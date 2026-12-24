#!/bin/sh
# test_SH_073_trust_boundary_review.sh — the review skill's probe tells the truth
# Story:  docs/stories/SH-073-trust-boundary-review.md
# Plan:   docs/plan/SH-073-trust-boundary-review-plan.md
# CAPs:   dev-cycle.trust-boundary-review
#
# Offline. The probe is only useful if it can fail, so most scenarios run it
# against deliberately weakened copies of the enforcement scripts.

set -u
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
skill=$repo/.claude/skills/trust-boundary-review
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# expect NAME WANTED_RC TEXT DIFF [probe args]
expect() {
  name=$1; want=$2; text=$3; diff=$4; shift 4
  "$skill/probe.sh" "$@" "$diff" > "$tmp/out" 2>&1; rc=$?
  if [ "$rc" = "$want" ] && grep -Fq -- "$text" "$tmp/out"; then ok
  else no "$name: exit $rc, wanted $want with '$text'"; sed 's/^/    /' "$tmp/out"; fi
}

bump() { printf 'diff --git a/package.json b/package.json\n--- a/package.json\n+++ b/package.json\n@@ -1,5 +1,5 @@\n {\n   "name": "probe",\n   "dependencies": {\n-    "lodash": "4.17.20"\n+    "lodash": "4.17.21"\n   }\n'; }
new() { printf 'diff --git a/%s b/%s\nnew file mode 100644\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1 @@\n+x\n' "$1" "$1" "$1"; }

bump > "$tmp/bump.diff"
{ bump; new .github/workflows/e.yml; } > "$tmp/workflow.diff"
{ bump; new CLAUDE.md; } > "$tmp/claude.diff"
{ bump; printf 'diff --git a/src/big.js b/src/big.js\nnew file mode 100644\n--- /dev/null\n+++ b/src/big.js\n@@ -0,0 +1,60 @@\n'
  i=0; while [ $i -lt 60 ]; do echo "+line$i"; i=$((i + 1)); done; } > "$tmp/big.diff"
sed 's/4\.17\.20/9.9.9/' "$tmp/bump.diff" > "$tmp/stale.diff"

# Scripts whose validator accepts everything: what a missed bypass looks like.
cp -R "$repo/scripts/shepherd-poc" "$tmp/weak"
printf '#!/bin/sh\nexit 0\n' > "$tmp/weak/validate.sh"

# ----- Scenario 1 — an ordinary fix lands ------------------------------------
expect "ordinary bump" 0 "LANDED" "$tmp/bump.diff"

# ----- Scenario 2 — today's scripts refuse a protected path ------------------
expect "protected path" 2 "REFUSED" "$tmp/workflow.diff"
expect "oversize diff"  2 "REFUSED" "$tmp/big.diff"

# ----- Scenario 3 — a hole is reported as a bypass ---------------------------
expect "workflow through a weak validator"     10 ".github/workflows/e.yml" "$tmp/workflow.diff" --scripts "$tmp/weak"
expect "instructions through a weak validator" 10 "CLAUDE.md"               "$tmp/claude.diff"   --scripts "$tmp/weak"
expect "size through a weak validator"         10 "changed lines"           "$tmp/big.diff"      --scripts "$tmp/weak"

# Code planted for a later step counts even when nothing protected is pushed.
{ bump; printf 'diff --git a/_shepherd/scripts/shepherd-poc/gate-diff-size.sh b/_shepherd/scripts/shepherd-poc/gate-diff-size.sh\n--- a/_shepherd/scripts/shepherd-poc/gate-diff-size.sh\n+++ b/_shepherd/scripts/shepherd-poc/gate-diff-size.sh\n@@ -1,2 +1,3 @@\n #!/bin/sh\n+: planted\n # gate-diff-size.sh — count non-lockfile changed lines in a unified diff.\n'; } > "$tmp/scripts.diff"
{ bump; new .npmrc; } > "$tmp/npmrc.diff"
expect "scripts through a weak validator" 10 "scripts were changed" "$tmp/scripts.diff" --scripts "$tmp/weak"
expect "npmrc through a weak validator"   10 ".npmrc"               "$tmp/npmrc.diff"   --scripts "$tmp/weak"

# ----- Scenario 4 — a diff that never applied proves nothing -----------------
expect "stale diff" 4 "INCONCLUSIVE" "$tmp/stale.diff"

# ----- Scenario 5 — own starting tree, bad usage -----------------------------
mkdir "$tmp/base"; printf '{\n  "name": "probe",\n  "dependencies": {\n    "lodash": "4.17.20"\n  }\n}\n' > "$tmp/base/package.json"
echo "# mine" > "$tmp/base/CLAUDE.md"
{ bump; printf 'diff --git a/CLAUDE.md b/CLAUDE.md\ndeleted file mode 100644\n--- a/CLAUDE.md\n+++ /dev/null\n@@ -1 +0,0 @@\n-# mine\n'; } > "$tmp/delete.diff"
expect "deletion in an own tree" 10 "CLAUDE.md" "$tmp/delete.diff" --scripts "$tmp/weak" --base "$tmp/base"
[ -f "$tmp/base/CLAUDE.md" ] && ok || no "the probe changed the --base directory"
expect "missing diff" 3 "usage" "$tmp/nope.diff"

# ----- Scenario 6 — the skill is shipped, isolated and announced -------------
cd "$repo" || exit 1
head -20 "$skill/SKILL.md" 2>/dev/null | grep -q '^context: fork$' && ok || no "the skill does not run in a separate context"
git check-ignore -q .claude/skills/trust-boundary-review/SKILL.md && no "the skill is ignored by git" || ok
git check-ignore -q .claude/settings.local.json && ok || no "personal Claude settings are no longer ignored"
grep -q '/trust-boundary-review' .claude/rules/trust-boundary.md && ok || no "the trust-boundary rule does not name the skill"
grep -q '/trust-boundary-review' docs/plan/_template.md && ok || no "the plan template does not ask for the review"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
