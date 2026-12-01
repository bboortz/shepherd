#!/bin/sh
# test_SH_059_verify_secret_scan.sh — SH-059 fleet gitleaks secret-scan gate,
# reconciled to the SH-065 split model.
# Story:  docs/stories/SH-059-secret-scan-hooks.md
# Plan:   docs/plan/SH-059-secret-scan-hooks-plan.md
# CAPs:   supply-chain.secret-scan-hooks
#
# Split secret gate (SH-065): commit-stage coverage comes from
# COMMIT_STEPS/secret-scan-staged (fast staged scan inside `make hook-commit`),
# and a gitleaks framework hook at `stages: [pre-push]` is the
# `git commit --no-verify` safety net. `--verify-secret-scan` requires BOTH
# halves: exit 0 both present, exit 4 either missing, exit 3 no config at all.
# Config-only fixtures (no gitleaks binary needed) + dogfoods on shepherd.

set -u
pass=0; fail=0

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo" || exit 1

BUMP="$repo/bin/shepherd-bump"

rc_of() { "$@" >/dev/null 2>&1; echo $?; }
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

# Fixture writers ----------------------------------------------------------
mk_makefile() { printf 'COMMIT_STEPS = yaml-lint md-lint verify-memory-size %s\n' "$2" > "$1/Makefile"; }
cfg_push_gitleaks() { # a gitleaks hook at pre-push
  cat > "$1/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: https://github.com/gitleaks/gitleaks
    rev: v8.30.1
    hooks:
      - id: gitleaks-system
        stages: [pre-push]
        pass_filenames: false
EOF
}

# ----- Scenario 1 — binary built ----------------------------------------
[ -x "$BUMP" ] && ok || { no "shepherd-bump not built at $BUMP"; echo "pass=$pass fail=$fail"; exit 1; }

# ----- Scenario 2 — shepherd dogfood passes -----------------------------
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$repo")" = 0 ] && ok || no "dogfood: expected exit 0"
if "$BUMP" --verify-secret-scan --root "$repo" 2>&1 | grep -Fq "COMMIT_STEPS/secret-scan-staged"; then ok; else no "dogfood: ok message"; fi

# ----- Scenario 3 — shepherd config: gitleaks at pre-push ---------------
cfg="$repo/.pre-commit-config.yaml"
if grep -Fq "gitleaks" "$cfg" && awk '/gitleaks/{g=1} g&&/stages:.*pre-push/{print; exit}' "$cfg" | grep -Fq "pre-push"; then ok; else no "shepherd config missing gitleaks pre-push hook"; fi

# ----- Scenario 4 — Makefile secret-scan + secret-scan-staged targets ---
grep -qE '^secret-scan:' Makefile && grep -qE '^secret-scan-staged:' Makefile && ok || no "Makefile missing secret-scan / secret-scan-staged targets"
if grep -A3 '^secret-scan-staged:' Makefile | grep -Fq -- '--staged'; then ok; else no "secret-scan-staged recipe doesn't scan --staged"; fi

# ----- Scenario 5 — commit covered but no pre-push hook → exit 4 --------
d=$(mktemp -d); mk_makefile "$d" "secret-scan-staged"
cat > "$d/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: https://github.com/gitleaks/gitleaks
    rev: v8.30.1
    hooks:
      - id: gitleaks-system
        stages: [pre-commit]
        pass_filenames: false
EOF
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 4 ] && ok || no "no pre-push safety net should be exit 4"
rm -rf "$d"

# ----- Scenario 6 — pre-push hook but COMMIT_STEPS missing token → 4 ----
d=$(mktemp -d); cfg_push_gitleaks "$d"; mk_makefile "$d" ""
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 4 ] && ok || no "missing commit-stage token should be exit 4"
"$BUMP" --verify-secret-scan --root "$d" 2>&1 | grep -Fq "secret-scan-staged" && ok || no "msg names secret-scan-staged"
rm -rf "$d"

# ----- Scenario 7 — no config at all → exit 3 (migration driver) --------
d=$(mktemp -d); mk_makefile "$d" "secret-scan-staged"
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 3 ] && ok || no "no-config should be exit 3"
rm -rf "$d"

# ----- Scenario 8 — both halves present → exit 0 ------------------------
d=$(mktemp -d); cfg_push_gitleaks "$d"; mk_makefile "$d" "secret-scan-staged"
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 0 ] && ok || no "both halves should be exit 0"
rm -rf "$d"

# ----- Scenario 9 — pre-push via combined-stage hook → exit 0 -----------
d=$(mktemp -d); mk_makefile "$d" "secret-scan-staged"
cat > "$d/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: gitleaks
        name: gitleaks secret scan
        entry: gitleaks dir .
        stages: [pre-commit, pre-push]
EOF
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 0 ] && ok || no "combined-stage hook should be exit 0"
rm -rf "$d"

# ----- Scenario 10 — .PHONY exposes secret-scan-staged ------------------
phony=$(awk '/^\.PHONY:/{flag=1} flag{printf "%s ", $0; if ($0 !~ /\\$/) {print ""; flag=0}}' Makefile)
printf '%s' "$phony" | grep -Fq "secret-scan-staged" && ok || no ".PHONY missing secret-scan-staged"

# ----- Scenario 11 — pre-push hook present but Makefile missing → exit 4 -
d=$(mktemp -d); cfg_push_gitleaks "$d"
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 4 ] && ok || no "missing Makefile (no commit coverage) should be exit 4"
rm -rf "$d"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
