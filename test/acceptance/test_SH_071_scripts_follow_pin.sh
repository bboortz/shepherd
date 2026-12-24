#!/bin/sh
# test_SH_071_scripts_follow_pin.sh — the caller's pin selects shepherd's scripts
# Story:  docs/stories/SH-071-scripts-follow-pin.md
# Plan:   docs/plan/SH-071-scripts-follow-pin-plan.md
# CAPs:   supply-chain.scripts-follow-pin
#
# Offline: reads the reusable workflows and runs their guard step locally.

set -u
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../.." || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sha=0123456789abcdef0123456789abcdef01234567

# ----- Scenario 1 — no workflow uses the property that is always empty -------
# shellcheck disable=SC2016
if grep -rnE '\$\{\{[^}]*github\.job_workflow_sha' .github/workflows templates; then
  no "github.job_workflow_sha is still used"
else ok; fi

for name in reusable-shepherd reusable-shepherd-gates; do
  wf=.github/workflows/$name.yml

  # ----- Scenario 2 — every checkout of shepherd follows the pin -------------
  n=$(grep -c 'repository: bboortz/shepherd$' "$wf")
  # shellcheck disable=SC2016
  p=$(grep -A1 'repository: bboortz/shepherd$' "$wf" | grep -cF 'ref: ${{ job.workflow_sha }}')
  { [ "$n" -ge 1 ] && [ "$n" = "$p" ]; } && ok || no "$name: $p of $n shepherd checkouts follow the pin"

  # ----- Scenario 3 — the guard runs first -----------------------------------
  g=$(grep -n 'name: Require the pinned shepherd commit' "$wf" | cut -d: -f1)
  c=$(grep -n 'name: Checkout shepherd scripts' "$wf" | cut -d: -f1)
  { [ -n "$g" ] && [ "$g" -lt "$c" ]; } && ok || no "$name: no guard before the checkout"
  # shellcheck disable=SC2016
  grep -qF 'SHEPHERD_SHA: ${{ job.workflow_sha }}' "$wf" && ok || no "$name: guard does not read job.workflow_sha"

  # ----- Scenario 4 — the guard stops on anything but a full commit ----------
  awk '/name: Require the pinned shepherd commit/ {on=1; next}
       on && /^      - / {exit}
       on && /run: \|/   {body=1; next}
       body              {sub(/^          /, ""); print}' "$wf" > "$tmp/$name.sh"
  [ -s "$tmp/$name.sh" ] && ok || no "$name: guard script not found"
  for v in "" main 0123abc "${sha}0" "$(printf '%s\nx' "$sha")"; do
    if SHEPHERD_SHA="$v" bash -e "$tmp/$name.sh" >/dev/null 2>&1 && [ -s "$tmp/$name.sh" ]; then
      no "$name: guard accepted '$v'"
    elif [ -s "$tmp/$name.sh" ]; then ok; else no "$name: no guard to reject '$v'"; fi
  done
  SHEPHERD_SHA=$sha bash -e "$tmp/$name.sh" >/dev/null 2>&1 && ok || no "$name: guard rejected a full commit"
done

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
