#!/bin/sh
# test_SH_059_verify_secret_scan.sh — SH-059 fleet gitleaks secret-scan gate,
# reconciled to the SH-065 split model.
# Story:  docs/stories/SH-059-secret-scan-hooks.md
# Plan:   docs/plan/SH-059-secret-scan-hooks-plan.md
# CAPs:   supply-chain.secret-scan-hooks
#
# Split secret gate: commit-stage coverage from COMMIT_STEPS/secret-scan-staged, and
# the pre-push hook as the `git commit --no-verify` safety net. Since SH-075 that hook
# is secret-scan-push and the verifier proves it with a fake secret; the old
# `gitleaks git --staged` hook, which this test used to accept, now fails.
# Covers the wiring; test_SH_075_secret_gate.sh covers the proof. Needs gitleaks.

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
cfg_push() { # the SH-075 hook and the script it calls; $2 replaces the stage
  mkdir -p "$1/scripts"; cp "$repo/scripts/secret-scan.sh" "$1/scripts/"
  cat > "$1/.pre-commit-config.yaml" <<EOF
repos:
  - repo: local
    hooks:
      - id: secret-scan-push
        name: secret scan (pushed commits)
        language: system
        entry: scripts/secret-scan.sh push
        pass_filenames: false
        always_run: true
        stages: [${2:-pre-push}]
EOF
}
cfg_push_gitleaks() { # the hook from before SH-075: it scans staged content at push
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
if "$BUMP" --verify-secret-scan --root "$repo" 2>&1 | grep -Fq "fake secret blocked"; then ok; else no "dogfood: ok message"; fi

# ----- Scenario 3 — shepherd config: push scan at pre-push --------------
cfg="$repo/.pre-commit-config.yaml"
if awk '/- id: secret-scan-push/{g=1} g&&/stages:/{print; exit}' "$cfg" | grep -Fq "[pre-push]"; then ok; else no "shepherd config missing the secret-scan-push hook"; fi

# ----- Scenario 4 — Makefile secret-scan + secret-scan-staged targets ---
grep -qE '^secret-scan:' Makefile && grep -qE '^secret-scan-staged:' Makefile && ok || no "Makefile missing secret-scan / secret-scan-staged targets"
if grep -A3 '^secret-scan-staged:' Makefile | grep -Fq 'secret-scan.sh staged'; then ok; else no "secret-scan-staged recipe doesn't scan staged content"; fi

# ----- Scenario 5 — commit covered but the hook runs at commit → exit 4 -
d=$(mktemp -d); mk_makefile "$d" "secret-scan-staged"; cfg_push "$d" pre-commit
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 4 ] && ok || no "no pre-push safety net should be exit 4"
rm -rf "$d"

# ----- Scenario 6 — pre-push hook but COMMIT_STEPS missing token → 4 ----
d=$(mktemp -d); cfg_push "$d"; mk_makefile "$d" ""
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 4 ] && ok || no "missing commit-stage token should be exit 4"
"$BUMP" --verify-secret-scan --root "$d" 2>&1 | grep -Fq "secret-scan-staged" && ok || no "msg names secret-scan-staged"
rm -rf "$d"

# ----- Scenario 7 — no config at all → exit 3 (migration driver) --------
d=$(mktemp -d); mk_makefile "$d" "secret-scan-staged"
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 3 ] && ok || no "no-config should be exit 3"
rm -rf "$d"

# ----- Scenario 8 — both halves present → exit 0 ------------------------
d=$(mktemp -d); cfg_push "$d"; mk_makefile "$d" "secret-scan-staged"
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 0 ] && ok || no "both halves should be exit 0"
rm -rf "$d"

# ----- Scenario 9 — the staged-only hook from before SH-075 → exit 4 ----
d=$(mktemp -d); mk_makefile "$d" "secret-scan-staged"; cfg_push_gitleaks "$d"
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 4 ] && ok || no "the staged-only push hook should be exit 4"
rm -rf "$d"

# ----- Scenario 10 — .PHONY exposes secret-scan-staged ------------------
phony=$(awk '/^\.PHONY:/{flag=1} flag{printf "%s ", $0; if ($0 !~ /\\$/) {print ""; flag=0}}' Makefile)
printf '%s' "$phony" | grep -Fq "secret-scan-staged" && ok || no ".PHONY missing secret-scan-staged"

# ----- Scenario 11 — pre-push hook present but Makefile missing → exit 4 -
d=$(mktemp -d); cfg_push "$d"
[ "$(rc_of "$BUMP" --verify-secret-scan --root "$d")" = 4 ] && ok || no "missing Makefile (no commit coverage) should be exit 4"
rm -rf "$d"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
