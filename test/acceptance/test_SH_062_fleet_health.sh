#!/bin/sh
# test_SH_062_fleet_health.sh — SH-062 fleet-health matrix + HEALTH verdict
# Story:  docs/stories/SH-062-fleet-health.md
# Plan:   docs/plan/SH-062-fleet-health-plan.md
# CAPs:   fleet.audit.health
#
# Runs the audit --offline only. The live `gh` path (needs-human issues +
# Dependabot / secret-scanning / code-scanning alerts) is exercised by the
# operator at `make fleet-audit` time, never in CI (needs network + auth).

set -u
pass=0; fail=0

assert_rc() { want=$1; shift; "$@" >/dev/null 2>&1; rc=$?
  if [ "$rc" = "$want" ]; then pass=$((pass + 1))
  else fail=$((fail + 1)); echo "FAIL want=$want got=$rc: $*"; fi; }

assert_file_has() { f=$1; pat=$2
  if grep -Fq -- "$pat" "$f"; then pass=$((pass + 1))
  else fail=$((fail + 1)); echo "FAIL '$f' missing '$pat'"; fi; }

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo" || exit 1

SCRIPT="$repo/scripts/fleet-audit.sh"
FLEET="$repo/docs/FLEET.md"

OUT=$(mktemp)
trap 'rm -f "$OUT"' EXIT

# ----- Scenario 1 — fleet-health section + HEALTH verdict render --------
assert_rc 0 "$SCRIPT" --offline --out "$OUT"
assert_file_has "$OUT" "## Fleet health"
assert_file_has "$OUT" "**HEALTH:**"
# All four health columns present in the table header.
assert_file_has "$OUT" "| needs-human | dep-alerts | secret-alerts | code-alerts |"

# ----- Scenario 2 — a health row for every FLEET.md repo ----------------
repos=$(awk '
  /^## Active/        {inactive=1; next}
  /^## /              {inactive=0}
  inactive && /^\| *\[`/ {
    if (match($0, /`[^`]+`/)) { s=substr($0, RSTART+1, RLENGTH-2); print s }
  }' "$FLEET")
if [ -z "$repos" ]; then
  fail=$((fail + 1)); echo "FAIL could not parse any repo from FLEET.md Active table"
else
  # Each repo must appear as a data row inside the Fleet-health section.
  section=$(awk '/^## Fleet health/{f=1} /^## Findings/{f=0} f' "$OUT")
  for r in $repos; do
    if printf '%s\n' "$section" | grep -Fq -- "$r"; then pass=$((pass + 1))
    else fail=$((fail + 1)); echo "FAIL Fleet-health section missing row for $r"; fi
  done
fi

# ----- Scenario 3 — offline: HEALTH INCONCLUSIVE, cells ⏭ never ❌ -------
"$SCRIPT" --offline --out "$OUT" >/dev/null 2>&1
if grep -Fq "**HEALTH:**" "$OUT" && grep "HEALTH:" "$OUT" | grep -q "INCONCLUSIVE"; then
  pass=$((pass + 1))
else fail=$((fail + 1)); echo "FAIL HEALTH verdict not INCONCLUSIVE offline"; fi
# No health data row may carry ❌ offline (every live cell is ⏭).
healthrows=$(awk '/^## Fleet health/{f=1} /^## Findings/{f=0} f' "$OUT" \
  | grep -E '^\|.*(bboortz|bb-claw)/')
if printf '%s\n' "$healthrows" | grep -q '❌'; then
  fail=$((fail + 1)); echo "FAIL offline health row carries ❌ (should be ⏭)"
else pass=$((pass + 1)); fi

# ----- Scenario 4 — method appendix documents each health probe ---------
assert_file_has "$OUT" "**needs-human** (SH-062)"
assert_file_has "$OUT" "**dep-alerts** (SH-062)"
assert_file_has "$OUT" "**secret-alerts** (SH-062)"
assert_file_has "$OUT" "**code-alerts** (SH-062)"
# Degradation + verdict-isolation documented.
assert_file_has "$OUT" "(scope or disabled)"
assert_file_has "$OUT" "never alters \`VERDICT\`"

# ----- Scenario 5 — HEALTH is a SEPARATE axis from the arming VERDICT ----
# The arming verdict wording is still one of the SH-057 states, unchanged.
if grep "VERDICT:" "$OUT" | grep -qE "FULLY ARMED|DRIFT DETECTED|INCONCLUSIVE"; then
  pass=$((pass + 1))
else fail=$((fail + 1)); echo "FAIL arming VERDICT wording changed"; fi
# VERDICT and HEALTH are two distinct lines.
if [ "$(grep -c -E '^\*\*(VERDICT|HEALTH):\*\*' "$OUT")" = 2 ]; then pass=$((pass + 1))
else fail=$((fail + 1)); echo "FAIL expected distinct VERDICT + HEALTH lines"; fi

# ------------------------------------------------------------------------
echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
