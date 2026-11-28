#!/bin/sh
# test_SH_059_verify_secret_scan.sh — SH-059 fleet gitleaks secret-scan gate
# Story:  docs/stories/SH-059-secret-scan-hooks.md
# Plan:   docs/plan/SH-059-secret-scan-hooks-plan.md
# CAPs:   supply-chain.secret-scan-hooks
#
# Exercises `shepherd-bump --verify-secret-scan` against fixtures (config-only,
# no gitleaks binary needed) + dogfoods on shepherd itself.

set -u
pass=0; fail=0

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo" || exit 1

BUMP="$repo/bin/shepherd-bump"

rc_of() { "$@" >/dev/null 2>&1; echo $?; }
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

# ----- Scenario 1 — binary built ----------------------------------------
[ -x "$BUMP" ] && ok || { no "shepherd-bump not built at $BUMP"; echo "pass=$pass fail=$fail"; exit 1; }

# ----- Scenario 2 — shepherd dogfood passes -----------------------------
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$repo")" = 0 ] && ok || no "dogfood: expected exit 0"
if "$BUMP" --verify-secret-scan --root "$repo" 2>&1 | grep -Fq "wired at pre-commit AND pre-push"; then ok; else no "dogfood: ok message"; fi

# ----- Scenario 3 — shepherd config wires both stages -------------------
cfg="$repo/.pre-commit-config.yaml"
if grep -Fq "secret-scan" "$cfg" && grep -Fq "pre-commit, pre-push" "$cfg"; then ok; else no "shepherd config missing secret-scan both-stages hook"; fi

# ----- Scenario 4 — Makefile target + tier membership -------------------
grep -qE '^secret-scan:' Makefile && ok || no "Makefile missing secret-scan target"
grep -qE '^COMMIT_STEPS .*secret-scan' Makefile && ok || no "secret-scan not in COMMIT_STEPS"
grep -qE '^PUSH_STEPS .*secret-scan' Makefile && ok || no "secret-scan not in PUSH_STEPS"
if grep -A3 '^secret-scan:' Makefile | grep -Fq gitleaks; then ok; else no "secret-scan recipe doesn't call gitleaks"; fi

# ----- fixture helper ----------------------------------------------------
mk() { d=$(mktemp -d); mkdir -p "$d"; printf '%s' "$2" > "$d/.pre-commit-config.yaml"; [ "$2" = "__NONE__" ] && rm -f "$d/.pre-commit-config.yaml"; echo "$d"; }

# ----- Scenario 5 — gitleaks only at pre-commit → exit 4 ----------------
d=$(mktemp -d)
cat > "$d/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: secret-scan
        entry: make secret-scan
        stages: [pre-commit]
EOF
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 4 ] && ok || no "pre-commit-only should be exit 4"
rm -rf "$d"

# ----- Scenario 6 — no gitleaks/secret-scan hook → exit 4 ---------------
d=$(mktemp -d)
cat > "$d/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: yamllint
        entry: yamllint
        stages: [pre-commit]
      - id: make-check
        entry: make check
        stages: [pre-push]
EOF
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 4 ] && ok || no "no-gitleaks should be exit 4"
rm -rf "$d"

# ----- Scenario 7 — no config at all → exit 3 (migration driver) --------
d=$(mktemp -d)
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 3 ] && ok || no "no-config should be exit 3"
rm -rf "$d"

# ----- Scenario 8 — both stages on one hook → exit 0 --------------------
d=$(mktemp -d)
cat > "$d/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: secret-scan
        name: gitleaks secret scan
        entry: make secret-scan
        stages: [pre-commit, pre-push]
EOF
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 0 ] && ok || no "both-stages should be exit 0"
rm -rf "$d"

# ----- Scenario 9 — two separate hooks, one per stage → exit 0 ----------
d=$(mktemp -d)
cat > "$d/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: gitleaks-commit
        entry: gitleaks dir .
        stages: [pre-commit]
      - id: gitleaks-push
        entry: gitleaks dir .
        stages: [pre-push]
EOF
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 0 ] && ok || no "split hooks should be exit 0"
rm -rf "$d"

# ----- Scenario 10 — Makefile exposes secret-scan in .PHONY -------------
phony=$(awk '/^\.PHONY:/{flag=1} flag{printf "%s ", $0; if ($0 !~ /\\$/) {print ""; flag=0}}' Makefile)
printf '%s' "$phony" | grep -Fq "secret-scan" && ok || no ".PHONY missing secret-scan"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
