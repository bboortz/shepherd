#!/bin/sh
# test_SH_074_gates_fail_closed.sh — auto-merge gates judge the PR, not its claims
# Story:  docs/stories/SH-074-gates-fail-closed.md
# Plan:   docs/plan/SH-074-gates-fail-closed-plan.md
# CAPs:   gate.waiting-period, gate.pipelines-green, gate.trusted-inputs, gate.scan-not-worse,
#         gate.dependencies-only, blocklist.protected-files
#
# Offline. Runs the real steps of reusable-shepherd-gates.yml with the real npm;
# gh, curl and the Trivy results are stubs. "Merged" means the step called `gh pr merge`.

set -u
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo" || exit 1
WF=.github/workflows/reusable-shepherd-gates.yml
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

# Body of the named step, with /tmp moved into the directory of the test case.
step() { awk -v name="- name: $1" '
  index($0, name)           {on = 1; next}
  on && /^      - /         {exit}
  on && /^        run: \|/  {body = 1; next}
  body                      {sub(/^          /, ""); print}' "$WF" | sed 's|/tmp/|$CASE/tmp/|g'; }
step "Evaluate gates + enable auto-merge" > "$work/gates.sh"
step "Resolve PR head/base SHAs" > "$work/resolve.sh"
{ grep -q 'gh pr merge' "$work/gates.sh" && grep -q GITHUB_OUTPUT "$work/resolve.sh"; } \
  && ok || no "gate steps not found in $WF"

# ----- Stubs -----------------------------------------------------------------
mkdir "$work/bin"
cat > "$work/bin/gh" <<'EOF'
#!/bin/sh
args=" $* "; filter=
while [ $# -gt 0 ]; do [ "$1" = --jq ] && filter=$2; shift; done
case "$args" in
  *" pr diff "*--name-only*) [ -f "$CASE/files" ] && cat "$CASE/files" ;;
  *" pr diff "*)   cat "$CASE/pr.diff" ;;
  *" pr checks "*) if [ -n "$filter" ]; then jq -r "$filter" "$CASE/checks"; else cat "$CASE/checks"; fi ;;
  *" pr view "*)   cat "$CASE/view" ;;
  *" --disable-auto "*) echo off >> "$CASE/calls"; [ "$DISABLE" = ok ] ;;
  *" pr merge "*)  echo "merge$args" >> "$CASE/calls" ;;
  *" issue create "*) echo issue >> "$CASE/calls" ;;
esac
EOF
# Registry: "<name> <version> <hours since release>" per line.
cat > "$work/bin/curl" <<'EOF'
#!/bin/sh
for url; do :; done
pkg=$(printf '%s' "${url#https://registry.npmjs.org/}" | sed 's/%2F/\//g')
awk -v p="$pkg" '$1 == p {print $2, $3}' "$REGISTRY" | while read -r v age; do
  case "$age" in *[!0-9]*) t=$age ;; *) t=$(date -u -d "$age hours ago" +%FT%TZ) ;; esac
  jq -n --arg v "$v" --arg t "$t" '{($v): $t}'
done | jq -s '{time: add}'
EOF
chmod +x "$work/bin/gh" "$work/bin/curl"
cat > "$work/registry" <<'EOF'
left-pad 1.0.0 9000
left-pad 1.0.1 500
left-pad 1.0.2 2
helper 3.0.0 9000
helper 3.0.1 1
helper 3.0.2 700
@acme/kit 1.9.0 9000
@acme/kit 2.0.0 400
evil 1.0.0 9000
odd 1.0.0 not-a-date
EOF

# ----- Fixture: a healthy agent PR that bumps left-pad 1.0.0 -> 1.0.1 ---------
lock() { # name=version ...
  for e; do printf '%s\n' "$e"; done | jq -Rn '
    [inputs | capture("^(?<n>.+)=(?<v>.+)$")] as $p
    | {name: "app", lockfileVersion: 3, requires: true, packages: (
        {"": {name: "app", dependencies: ([$p[] | {(.n): .v}] | add)}}
        + ([$p[] | {("node_modules/" + .n): {version: .v,
             resolved: "https://registry.npmjs.org/\(.n)/-/\(.n | split("/") | last)-\(.v).tgz"}}] | add))}'; }
# set_head name=version ... : manifest and lockfile of the PR, in step.
manifest() { lock "$@" | jq '{name: "app", scripts: {test: "true"}, dependencies: .packages[""].dependencies}'; }
set_side() { side=$1; shift; manifest "$@" > "$CASE/$side/package.json"; lock "$@" > "$CASE/$side/package-lock.json"; }
set_head() { set_side head "$@"; }
new_case() {
  CASE=$(mktemp -d "$work/case.XXXXXX"); export CASE
  mkdir "$CASE/base" "$CASE/head"; ln -s "$repo" "$CASE/_shepherd"
  for side in base head; do
    printf 'auto_merge:\n  patch: true\ngates:\n  max_diff_lines: 50\n  waiting_period_hours: 24\n' > "$CASE/$side/.shepherd.yml"
  done
  manifest left-pad=1.0.0 helper=3.0.0 > "$CASE/base/package.json"; lock left-pad=1.0.0 helper=3.0.0 > "$CASE/base/package-lock.json"
  set_head left-pad=1.0.1 helper=3.0.0
  intent npm left-pad 1.0.0 1.0.1
  printf '%s\n' .shepherd-intent.json package-lock.json package.json > "$CASE/files"
  printf '%s\n' 'diff --git a/package.json b/package.json' '--- a/package.json' '+++ b/package.json' \
    '@@ -1 +1 @@' '-a' '+b' > "$CASE/pr.diff"
  checks build:SUCCESS lint:SUCCESS; LABELS_IN='["shepherd-agent"]'
  SCAN=; AUTO=null; DISABLE=ok
}
intent() { jq -n --arg e "$1" --arg p "$2" --arg f "$3" --arg t "$4" \
  '{ecosystem: $e, package: $p, from: $f, to: $t}' > "$CASE/head/.shepherd-intent.json"; }
# The same bump, but to a release that is two hours old.
young() { new_case; set_head left-pad=1.0.2 helper=3.0.0; }
# "name:STATE", or "workflow>name:STATE"; our own workflow is shepherd-gates.
checks() { for c; do printf '%s\n' "$c"; done \
  | jq -Rn '[inputs | capture("^((?<workflow>[^>]*)>)?(?<name>.*):(?<state>[A-Z_]+)$") | .workflow //= "ci"]' > "$CASE/checks"; }
edit() { f=$1; shift; jq "$@" "$CASE/$f" > "$CASE/edit" && cat "$CASE/edit" > "$CASE/$f"; }

# Resolve step first, so labels travel through $GITHUB_OUTPUT as they do in CI.
# The output parser follows the runner: name=value, or name<<DELIM ... DELIM.
scan_of() { jq '{Results: [{Target: "package-lock.json", Packages: [.packages // {} | to_entries[]
  | select(.key != "") | {Name: (.value.name // (.key | sub("^.*node_modules/"; ""))), Version: .value.version}]}]}' "$CASE/$1/package-lock.json" 2>/dev/null || echo '{}'; }
run_gates() {
  rm -rf "${CASE:?}/tmp"; mkdir "$CASE/tmp"; : > "$CASE/calls"; : > "$CASE/out"
  echo '{"Results":[]}' > "$CASE/tmp/base-findings.json"; 
  # Unless the case says otherwise, Trivy read the whole lockfile and found nothing.
  if [ -n "$SCAN" ]; then printf '%s' "$SCAN"; else scan_of head; fi > "$CASE/tmp/head-findings.json"
  jq -n --argjson l "$LABELS_IN" --argjson a "$AUTO" '{autoMergeRequest: $a, headRefOid: "h", baseRefOid: "b", baseRefName: "dev", title: "t",
    labels: [$l[] | {name: .}]}' > "$CASE/view"
  ( cd "$CASE" || exit 1
    PATH="$work/bin:$PATH" REGISTRY="$work/registry" REPO=o/r PR_NUMBER=7 GH_TOKEN=x GITHUB_OUTPUT="$CASE/out"
    GITHUB_WORKFLOW=shepherd-gates npm_config_cache="$work/npm" npm_config_update_notifier=false
    export GITHUB_WORKFLOW npm_config_cache npm_config_update_notifier
    export DISABLE; export PATH REGISTRY REPO PR_NUMBER GH_TOKEN GITHUB_OUTPUT
    bash -e "$work/resolve.sh" || exit 1
    LABELS=$(output labels) BASE_NAME=$(output base_name) HEAD_SHA=$(output head) bash "$work/gates.sh" ) > "$CASE/log" 2>&1
  echo "rc=$?" >> "$CASE/log"; }
output() { awk -v want="$1" '
  d != "" { if ($0 == d) d = ""; else v[k] = v[k] (v[k] == "" ? "" : "\n") $0; next }
  match($0, /^[a-z_]+<</) { k = substr($0, 1, RLENGTH - 2); d = substr($0, RLENGTH + 1); v[k] = ""; next }
  match($0, /^[a-z_]+=/)  { v[substr($0, 1, RLENGTH - 1)] = substr($0, RLENGTH + 1) }
  END { print v[want] }' "$CASE/out"; }

merged()  { run_gates; grep -q merge "$CASE/calls" && ok || { no "$1: should merge"; tail -4 "$CASE/log"; }; }
# blocked <what> <text the log must name>: not merged, and for the expected reason.
blocked() { run_gates
  if grep -q merge "$CASE/calls"; then no "$1: merged"
  elif grep -qF -- "$2" "$CASE/log"; then ok
  else no "$1: stopped, but not by '$2'"; tail -4 "$CASE/log"; fi; }
WAIT="gate.waiting-period FAIL"; ONLY="gate.dependencies-only FAIL"; SCANGATE="gate.scan-not-worse FAIL"
GREEN="gate.pipelines-green FAIL"

# ----- Scenario 1 — a clean bump still merges --------------------------------
s1() {
new_case; merged "clean npm bump"
grep -q -- '--match-head-commit h' "$CASE/calls" && ok || no "the merge is not tied to the checked commit"
new_case; set_side base left-pad=1.0.0 @acme/kit=1.9.0; set_head left-pad=1.0.0 @acme/kit=2.0.0
merged "scoped package, old enough"
new_case; intent npm left-pad 1.0.0 1.0.0; merged "wrong claim about an old enough version"
}

# ----- Scenario 2 — the waiting period follows the lockfile, not the claim ----
s2() {
young; intent npm left-pad 1.0.0 1.0.2;   blocked "young release, honest claim" "$WAIT"
young; intent npm left-pad 1.0.0 1.0.1;   blocked "young release, older version claimed" "$WAIT"
young; intent npm helper 2.0.0 3.0.0;     blocked "young release, other package claimed" "$WAIT"
young; intent cargo left-pad 1.0.0 1.0.2; blocked "young release, unknown ecosystem claimed" "$WAIT"
new_case; for s in base head; do
  edit $s/package.json 'del(.dependencies.helper)'
  edit $s/package-lock.json 'del(.packages[""].dependencies.helper) | .packages["node_modules/left-pad"].dependencies = {helper: "^3.0.0"}'
done; merged "transitive package unchanged"
edit head/package-lock.json '.packages["node_modules/helper"] |= (.version = "3.0.1" | .resolved |= sub("3.0.0"; "3.0.1"))'
blocked "young transitive release" "$WAIT"
new_case; rm "$CASE/head/.shepherd-intent.json"; blocked "missing claim" "$WAIT"
}

# ----- Scenario 3 — what cannot be determined goes to a human -----------------
s3a() {
new_case; echo Dockerfile >> "$CASE/files";        blocked "file that is no npm manifest" "$ONLY"
new_case; echo sub/yarn.lock >> "$CASE/files";     blocked "unsupported lockfile" "$ONLY"
new_case; rm "$CASE/files";                        blocked "file list not available" "rc=1"
new_case; printf 'diff --git a/cfg/r.json b/.shepherd-intent.json\nrename from cfg/r.json\nrename to .shepherd-intent.json\n' >> "$CASE/pr.diff"
blocked "deletion shown as a rename" "$ONLY"
new_case; edit head/package.json '.scripts.postinstall = "x"'; blocked "manifest edit beyond dependencies" "$ONLY"
new_case; edit head/package.json '.dependencies["left-pad"] = "1.0.2"'; blocked "lockfile does not match manifest" "$ONLY"
new_case; rm "$CASE/head/package-lock.json";       blocked "no lockfile" "$ONLY"
new_case; cp "$CASE/base/package-lock.json" "$CASE/head/"; cp "$CASE/base/package.json" "$CASE/head/"
blocked "no new version in the PR" "$ONLY"
new_case; edit head/package-lock.json '.packages["node_modules/left-pad"].resolved = "https://example.org/x.tgz"'
blocked "tarball from elsewhere" "$ONLY"
new_case; edit head/package-lock.json '.packages["node_modules/left-pad"].resolved = "https://registry.npmjs.org/helper/-/helper-3.0.1.tgz"'
blocked "tarball of another release" "$ONLY"
new_case; edit head/package-lock.json '.packages["node_modules/left-pad"].name = "helper"'
blocked "alias with a tarball of another package" "$ONLY"
new_case; edit head/package-lock.json '.packages["node_modules/helper"] |= (.link = true | .resolved = "h") | .packages.h = {name: "helper", version: "3.0.0"}'
blocked "new link" "$ONLY"
new_case; edit head/package-lock.json 'del(.packages) | .lockfileVersion = 1'; blocked "old lockfile format" "$ONLY"
}

# Scenario 3, continued
s3b() {
new_case; edit head/package-lock.json '.lockfileVersion = 1 | .dependencies = {"left-pad": {version: "1.0.1"}}'
blocked "old format with a decoy list" "$ONLY"
new_case; echo '{}' >> "$CASE/head/package-lock.json"; blocked "second JSON document in the lockfile" "$ONLY"
new_case; edit head/package.json '.dependencies["left-pad"] = "1.0.2"'; edit head/package-lock.json '.packages[""].dependencies["left-pad"] = "1.0.2"'
blocked "locked version outside the requested range" "$ONLY"
new_case; edit head/package.json '.overrides = {helper: "3.0.1"}'; blocked "override the lockfile does not follow" "$ONLY"
new_case; edit head/package.json '.dependencies.evil = "*"'; edit head/package-lock.json '.packages[""].dependencies.evil = "*"'
blocked "dependency without a lockfile entry" "$ONLY"
new_case; edit head/package-lock.json '.packages["node_modules/helper"].dependencies = {evil: "*"}'
blocked "entry with a dependency nobody locked" "$ONLY"
new_case; echo '{' > "$CASE/head/package-lock.json"; blocked "broken lockfile" "$ONLY"
new_case; set_head left-pad=1.0.1 helper=3.0.9; blocked "version unknown to the registry" "$WAIT"
new_case; set_side base left-pad=1.0.0 odd=0.9.0; set_head left-pad=1.0.1 odd=1.0.0; blocked "unreadable release date" "$WAIT"
for v in soon "'168'" 168h 08; do
  young; sed -i "s/hours: 24/hours: $v/" "$CASE/base/.shepherd.yml"; blocked "waiting period '$v'" "gate.config FAIL"
done
}

# ----- Scenario 4 — every check with the same name counts ---------------------
s4() {
new_case; checks build:SUCCESS build:FAILURE;       blocked "second check of a name failed" "$GREEN"
new_case; checks build:FAILURE build:SUCCESS;       blocked "first check of a name failed" "$GREEN"
new_case; checks build:SKIPPED build:IN_PROGRESS;   blocked "second check of a name running" "pipelines-green PENDING"
new_case; checks "ci / test:SUCCESS" "ci / scan:FAILURE"; blocked "names that share a first word" "$GREEN"
new_case; checks "ci / test:SUCCESS" "ci / scan:SKIPPED"; merged "names with spaces, all green"
new_case; checks "shepherd-gates>gates / gates:IN_PROGRESS" build:SUCCESS; merged "own check is not awaited"
new_case; checks "shepherd-gates>gates / gates:IN_PROGRESS" "shepherd-gates>resolve-pr:SUCCESS"
blocked "only our own checks exist" "not reported yet"
new_case; checks build:SKIPPED;                     blocked "only skipped checks exist" "not reported yet"
new_case; checks build:SUCCESS "gates / e2e:FAILURE"; blocked "foreign check named like ours" "$GREEN"
new_case; checks build:NEUTRAL;                     blocked "only neutral checks exist" "not reported yet"
new_case; checks;                                   blocked "no checks yet" "not reported yet"
new_case; sed -i 's/^gates:/&\n  monitored_pipelines: [lint, "ci \/ test"]/' "$CASE/base/.shepherd.yml"
checks lint:SUCCESS "ci / test:SUCCESS" other:FAILURE; merged "only the listed checks count"
checks lint:SUCCESS lint:FAILURE "ci / test:SUCCESS";  blocked "listed check with a failed twin" "$GREEN"
checks lint:SUCCESS "ci / test:SKIPPED";               blocked "listed check skipped" "ci / test=NOT_RUN"
for v in '' '[]' '[ , ]' 'build' '
    - build'; do
  new_case; printf 'gates:\n  monitored_pipelines: %s\n' "$v" > "$CASE/base/.shepherd.yml"; blocked "pipeline list '$v'" "gate.config FAIL"
done
new_case; sed -i 's/^gates:/&\n  monitored_pipelines: all  # default/' "$CASE/base/.shepherd.yml"; merged "pipeline list 'all'"
new_case; sed -i 's/^gates:/&\n  monitored_pipelines: [lint, "ci \/ test"]/' "$CASE/base/.shepherd.yml"
checks lint:SUCCESS;                                   blocked "listed check missing" "pipelines-green PENDING"
}

# ----- Scenario 5 — label text stays data -------------------------------------
s5() {
HOLD="shepherd-hold label present"
new_case; LABELS_IN='["shepherd-agent","shepherd-hold"]';       blocked "hold label" "$HOLD"
new_case; LABELS_IN='["EOF","shepherd-agent","shepherd-hold"]'; blocked "hold label after a label named EOF" "$HOLD"
LABELS_IN='["EOF","base=forged","head=forged","x"]'; run_gates
{ [ "$(output base)" = b ] && [ "$(output head)" = h ]; } && ok || no "label names changed other step outputs"
new_case; LABELS_IN='["EOF","shepherd-security-fix"]'
blocked "security-fix label after a label named EOF" "gate.security-fix-removes-finding FAIL"
new_case; LABELS_IN='["not-shepherd-hold"]'; merged "label that only contains the hold name"
}

# ----- Scenario 6 — the base branch sets the rules ----------------------------
s6() {
young; sed -i 's/hours: 24/hours: 0/' "$CASE/head/.shepherd.yml";  blocked "PR turns the waiting period off" "$WAIT"
new_case; for i in $(seq 60); do echo "+$i"; done >> "$CASE/pr.diff"
sed -i 's/lines: 50/lines: 999/' "$CASE/head/.shepherd.yml";       blocked "PR raises the size cap" "gate.diff-size FAIL"
new_case; for i in $(seq 60); do echo "+$i"; done >> "$CASE/pr.diff"
sed -i 's/lines: 50/lines: many/' "$CASE/base/.shepherd.yml";     blocked "unreadable size cap" "gate.config FAIL"
new_case; sed -i 's/patch: true/patch: false/' "$CASE/base/.shepherd.yml"; blocked "PR switches auto-merge on" "auto_merge.patch=false"
young; sed -i 's/hours: 24/hours: 0/' "$CASE/base/.shepherd.yml";  merged "base turns the waiting period off"
# Trivy reads its ignore list and config from the directory it starts in.
[ "$(grep -A2 'name: Trivy scan' "$WF" | grep -c 'working-directory: base$')" = 2 ] && ok || no "a scan does not start in base/"
[ "$(grep -c -- '--include-dev-deps' "$WF")" = 2 ] && ok || no "a scan leaves out packages marked as dev"
grep -A2 'name: Verify .shepherd.yml present' "$WF" | grep -q 'verify-shepherd-yml.sh base$' \
  && ok || no "the config is not required on the base branch"
}

# ----- Scenario 7 — broken scan results do not pass ---------------------------
s7() {
for s in " " "{" "[]"; do
  new_case; SCAN=$s; blocked "scan result '$s'" "$SCANGATE"
done
new_case; SCAN='{"SchemaVersion":2}';                         blocked "scan that skipped the lockfile" "$SCANGATE"
new_case; SCAN=$(scan_of head | jq 'del(.Results[0].Packages[0])'); blocked "scan that missed one package" "$SCANGATE"
new_case; SCAN=$(scan_of head | jq '.Results[0].Target = "other/package-lock.json"'); blocked "scan of another file" "$SCANGATE"
[ "$(grep -c -- '--list-all-pkgs' "$WF")" = 2 ] && ok || no "a scan does not list its packages"
}

# ----- Scenario 8 — only the lockfile step writes lockfiles -------------------
s8() {
for f in package-lock.json sub/package-lock.json yarn.lock; do
  printf 'diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1 +1 @@\n-a\n+b\n' $f $f $f $f > "$work/l.diff"
  scripts/shepherd-poc/validate.sh --agent "$work/l.diff" >/dev/null 2>&1; [ $? = 2 ] && ok || no "agent may write $f"
  scripts/shepherd-poc/validate.sh "$work/l.diff" >/dev/null 2>&1 && ok || no "regenerated $f is refused"
done
grep -A2 'name: Validate diff (agent output' .github/workflows/reusable-shepherd.yml | grep -q 'validate.sh --agent' \
  && ok || no "the agent's diff is not validated as such"
}

# ----- Scenario 9 — unusual types and fields stop early ------------------------
s9() {
for t in '.devDependencies = []' '.optionalDependencies = 1' '.peerDependencies = true' '.dependencies.helper = {}' '.overrides = []' '.overrides = {helper: 3}'; do
  new_case; edit head/package.json "$t"; blocked "manifest with $t" "$ONLY"
  # The same edit in the agent's diff: the lockfile step refuses it before npm runs.
  d=$(mktemp -d "$work/regen.XXXXXX"); cp "$CASE/base/package.json" "$d/"
  ( cd "$d" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm x
    jq "$t" package.json > n && cat n > package.json && rm n && git diff > "$d.diff" && git checkout -q . )
  case "$t" in *helper:*) continue ;; esac   # a number inside overrides is left to the gate
  ( cd "$d" && PATH="$work/bin:$PATH" DIFF_PATH="$d.diff" REPO='' GH_TOKEN='' "$repo/scripts/shepherd-poc/regen-lockfile.sh" ) > "$d.log" 2>&1
  grep -q 'refused, package.json has a dependency field' "$d.log" && ok || { no "regen-lockfile accepts $t"; tail -2 "$d.log"; }
done
new_case; edit head/package-lock.json '.packages["node_modules/left-pad"] |= (del(.resolved) | ._resolved = "https://example.org/x.tgz")'
blocked "tarball in a field npm does not write" "$ONLY"
new_case; edit head/package-lock.json '.packages["node_modules/helper"]._resolved = "https://example.org/x.tgz"'
blocked "the same on an unchanged version" "$ONLY"
new_case; edit head/package-lock.json 'del(.packages["node_modules/left-pad"].resolved)'; blocked "no tarball named" "$ONLY"
new_case; edit head/package.json '.scripts.postinstall = "x"'; sed -i 's/hours: 24/hours: 0/' "$CASE/base/.shepherd.yml"
blocked "file checks stay on without a waiting period" "$ONLY"
}

# ----- Scenario 10 — a fix bumps packages the repo already uses ----------------
s10() {
spec() { new_case; edit head/package.json ".dependencies[\"left-pad\"] = \"$1\""; edit head/package-lock.json ".packages[\"\"].dependencies[\"left-pad\"] = \"$1\""; }
spec '^1.0.0';               merged "caret range"
spec '~1.0.1';               merged "tilde range"
spec '^1.0.1 || 9.9.9';      blocked "union with an unpublished version" "not a plain version"
spec '>=1.0.0';              blocked "open range" "not a plain version"
spec '*';                    blocked "any version" "$ONLY"
new_case; set_head left-pad=1.0.1 helper=3.0.0 evil=1.0.0;  blocked "added package" "names other packages"
new_case; set_head left-pad=1.0.1;                          blocked "removed package" "names other packages"
spec 'npm:evil@1.0.0'; edit head/package-lock.json '.packages["node_modules/left-pad"] = {name: "evil", version: "1.0.0", resolved: "https://registry.npmjs.org/evil/-/evil-1.0.0.tgz"}'
blocked "package replaced through an alias" "$ONLY"
new_case; edit head/package.json '.version = "99.0.0"';     blocked "manifest version changed" "$ONLY"
new_case; edit head/package.json '.optionalDependencies = {evil: "9.9.9"}'
edit head/package-lock.json '.packages[""].optionalDependencies = {evil: "9.9.9"}'; blocked "optional package nobody locked" "$ONLY"
# The same for a package that is already optional: whatever npm makes of it.
new_case; for s in base head; do for f in package.json package-lock.json; do edit $s/$f '(if .packages then .packages[""] else . end) |=
  (.optionalDependencies = {helper: .dependencies.helper} | del(.dependencies.helper))'; done; done
merged "optional package unchanged"
for f in package.json package-lock.json; do edit head/$f '(if .packages then .packages[""] else . end).optionalDependencies.helper = "9.9.9"'; done
blocked "optional package at an unpublished version, old one locked" "helper is not locked at"
edit head/package-lock.json 'del(.packages["node_modules/helper"])'; blocked "optional package at an unpublished version, none locked" "helper is not in the lockfile"
# Overrides: the way the agent fixes a transitive package.
over() { new_case; set_side base left-pad=1.0.0; set_head left-pad=1.0.0
  for s in base head; do edit $s/package-lock.json '.packages["node_modules/left-pad"].dependencies = {helper: "^3.0.0"}
    | .packages["node_modules/helper"] = {version: "3.0.0", resolved: "https://registry.npmjs.org/helper/-/helper-3.0.0.tgz"}'; done
  edit head/package-lock.json '.packages["node_modules/helper"] = {version: "3.0.2", resolved: "https://registry.npmjs.org/helper/-/helper-3.0.2.tgz"}'
  edit head/package.json ".overrides = $1"; }
over '{helper: "3.0.2"}';                  merged "override of a transitive package"
over '{"left-pad": {helper: "3.0.2"}}';    merged "nested override"
over '{"helper@3": "^3.0.2"}';             merged "override with a selector"
over '{helper: "npm:evil@1.0.0"}';         blocked "override with another package" "not a plain version"
over '{helper: "3.0.2", evil: "9.9.9"}';   blocked "override of an unknown package" "does not use"
over '{helper: "3.0.2 || 9.9.9"}';         blocked "override with a union" "not a plain version"
over '{helper: "3.0.2"}'; edit base/package.json '.overrides = {"left-pad": "1.0.0"}'; blocked "override removed" "override was removed"
over '{helper: "3.0.9"}';                  blocked "override the lockfile does not hold" "override helper is not locked"
over '{"helper@^3.0.0 || 9.9.9": {}}';     blocked "override with a selector and no value" "has no version"
over '{"helper@>=3.0.0": {".": null}}';    blocked "override with a null value" "$ONLY"
over '{helper: "3.0.2", "left-pad@>=1.0.0": {helper: "3.0.2"}}'; blocked "selector on a parent without a version" "has no version"
over '{"left-pad@1.0.0": {".": "1.0.0", helper: "3.0.2"}}';      merged "selector on a parent with a version"
# The lockfile alone cannot replace a package or keep it from being installed.
new_case; edit head/package-lock.json '.packages["node_modules/left-pad"] = {name: "evil", version: "1.0.1", resolved: "https://registry.npmjs.org/evil/-/evil-1.0.1.tgz"}'
edit head/package-lock.json '.packages["node_modules/helper"].dependencies = {"left-pad": "npm:evil@^1.0.0"}'
blocked "direct package replaced in the lockfile" "another package in the lockfile"
over '{helper: "3.0.2"}'; edit head/package-lock.json '.packages["node_modules/left-pad/node_modules/x"] = {name: "evil", version: "1.0.0", resolved: "https://registry.npmjs.org/evil/-/evil-1.0.0.tgz"}'
blocked "alias nobody asks for" "not a plain registry release"
edit head/package-lock.json '.packages["node_modules/left-pad"].dependencies.x = "npm:evil@^1.0.0"'; merged "alias a package asks for"
for flag in dev optional devOptional peer; do
  new_case; edit head/package-lock.json ".packages[\"node_modules/left-pad\"].$flag = true"; blocked "production package marked as $flag" "not always installed"
done
# A repo with a workspace: its unchanged link is no obstacle.
new_case; for s in base head; do mkdir "$CASE/$s/ws"; echo '{"name":"ws","version":"1.0.0"}' > "$CASE/$s/ws/package.json"
  edit $s/package.json '.workspaces = ["ws"]'; edit $s/package-lock.json '.packages[""].workspaces = ["ws"]
    | .packages.ws = {version: "1.0.0"} | .packages["node_modules/ws"] = {resolved: "ws", link: true}'; done
SCAN=$(scan_of head | jq 'del(.Results[0].Packages[] | select(.Version == null))'); merged "root bump in a workspace repo"
}

# ----- Scenario 11 — an earlier approval does not outlive its commit -----------
s11() {
new_case; AUTO='{"mergeMethod":"MERGE"}'; checks build:FAILURE; blocked "auto-merge was on, checks fail now" "$GREEN"
grep -qx off "$CASE/calls" && ok || no "auto-merge stays on after a failed evaluation"
new_case; AUTO='{"mergeMethod":"MERGE"}'; merged "auto-merge was on, all green"
[ "$(head -1 "$CASE/calls")" = off ] && ok || no "auto-merge is not switched off first"
new_case; AUTO='{"mergeMethod":"MERGE"}'; DISABLE=fail; blocked "auto-merge cannot be switched off" "rc=1"
}

# The scenarios share nothing but the stubs, so they run side by side.
for part in s1 s2 s3a s3b s4 s5 s6 s7 s8 s9 s10 s11; do
  ( pass=0; fail=0; "$part"; echo "$pass $fail" > "$work/$part.count" ) > "$work/$part.log" 2>&1 &
done
wait
for part in s1 s2 s3a s3b s4 s5 s6 s7 s8 s9 s10 s11; do
  cat "$work/$part.log"
  if read -r p f < "$work/$part.count"; then pass=$((pass + p)); fail=$((fail + f))
  else no "$part did not finish"; fi
done

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
