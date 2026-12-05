#!/bin/sh
# test_SH_068_script_naming.sh — SH-068 fleet script-naming convention
# Story: docs/stories/SH-068-script-naming-convention.md
# Plan:  docs/plan/SH-068-script-naming-convention-plan.md
# CAPs:  contract.script-naming
#
# Offline-only (CI-safe). The live `gh`-dependent script-naming column is
# operator-exercised at `make fleet-audit` time (SH-057 §7 posture). Here we
# assert: (1) the offline report renders the column + appendix note + the
# warn-first wording, with the contract-check count unchanged; (2) the probe is
# wired via add_info (warn-first — cannot move the verdict); (3) the shipped
# gate template enforces the rule, the lint-* allowance, and all exemptions.

set -u
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }
has() { grep -Fq -- "$2" "$1" && ok || no "$1 missing '$2'"; }

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo" || exit 1

SCRIPT="$repo/scripts/fleet-audit.sh"
GATE="$repo/templates/scripts/verify-script-naming.sh"

# ----- Scenario 1 — offline report renders the column + method note --------
OUT=$(mktemp)
trap 'rm -f "$OUT"' EXIT
if "$SCRIPT" --offline --out "$OUT" >/dev/null 2>&1; then ok
else no "fleet-audit --offline exited non-zero"; fi
has "$OUT" "script-naming"
has "$OUT" "SH-068"
has "$OUT" "warn-first"
has "$OUT" "verify-*"
# Contract-check count unchanged — script-naming is informational at R1, not a
# counted contract check.
has "$OUT" "16 fleet-contract checks"

# ----- Scenario 2 — the probe exists and is wired warn-first (add_info) -----
if grep -Eq '^probe_script_naming\(\)' "$SCRIPT"; then ok
else no "probe_script_naming() missing from fleet-audit.sh"; fi
if grep -Eq 'add_info[[:space:]]+"script-naming"' "$SCRIPT"; then ok
else no "script-naming column not wired via add_info (must be warn-first)"; fi

# ----- Scenario 3 — the shipped gate template exists + is executable --------
test -f "$GATE" && ok || no "template gate missing: $GATE"
test -x "$GATE" && ok || no "template gate not executable"

# ----- Scenario 4 — gate passes a fully-conforming tree (exit 0) ------------
fx=$(mktemp -d)
mkdir -p "$fx/scripts/lib"
: > "$fx/scripts/verify-docs.sh"          # verify-*      OK
: > "$fx/scripts/nextcloud-status.sh"     # *-status      OK
: > "$fx/scripts/crash-verify.sh"         # *-verify      OK
: > "$fx/scripts/credential-check.sh"     # *-check       OK
: > "$fx/scripts/lint-updates.sh"         # lint-*        OK (handoff-bug fix)
: > "$fx/scripts/fleet-audit.sh"          # no trigger word -> not subject
: > "$fx/scripts/grafana-verify.py"       # *-verify.py   OK (.py subject)
: > "$fx/scripts/lib/internal-check.sh"   # scripts/lib   exempt
: > "$fx/scripts/_helper-check.sh"        # underscore    exempt
if "$GATE" --root "$fx" >/dev/null 2>&1; then ok
else no "gate wrongly failed a fully-conforming tree"; fi

# ----- Scenario 5 — .naming-allowlist exempts an externally-fixed name ------
: > "$fx/scripts/vendored-check-thing.sh" # would violate (check-, not -check)
if "$GATE" --root "$fx" >/dev/null 2>&1; then no "gate should fail before allowlist"; else ok; fi
printf '%s\n' "vendored-check-thing.sh  # upstream name" > "$fx/scripts/.naming-allowlist"
if "$GATE" --root "$fx" >/dev/null 2>&1; then ok; else no "allowlist did not exempt the name"; fi

# ----- Scenario 6 — gate fails violating names, .sh and .py (exit 1) --------
fx2=$(mktemp -d)
mkdir -p "$fx2/scripts"
: > "$fx2/scripts/check-docs.sh"          # check- prefix, should be verify-docs.sh
if "$GATE" --root "$fx2" >/dev/null 2>&1; then no "gate passed a violating .sh name"; else ok; fi
rm -f "$fx2/scripts/check-docs.sh"
: > "$fx2/scripts/status-report.py"       # status word, no valid form
if "$GATE" --root "$fx2" >/dev/null 2>&1; then no "gate passed a violating .py name"; else ok; fi

rm -rf "$fx" "$fx2"
echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
