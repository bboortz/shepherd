#!/bin/sh
# test_SH_065_verify_precommit.sh — SH-065 fleet commit-stage tier gate.
# Story:  docs/stories/SH-065-fleet-commit-tier-alignment.md
# Plan:   docs/plan/SH-065-fleet-commit-tier-alignment-plan.md
# CAPs:   dev-cycle.commit-tier
#
# Exercises `shepherd-bump --verify-precommit`: a pre-commit mechanism must
# wire `make hook-commit`, and COMMIT_STEPS must resolve to the fleet-canonical
# thin+fast commit tier — mandatory `secret-scan-staged`, no heavy
# type/test*/build/check-docs/standalone-verify-chain tokens. Mirrors SH-033's
# --verify-prepush. Config-only fixtures; dogfoods on shepherd itself.

set -u
pass=0; fail=0

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo" || exit 1
BUMP="$repo/bin/shepherd-bump"

rc_of() { "$@" >/dev/null 2>&1; echo $?; }
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

assert_rc() { want=$1; shift; got=$(rc_of "$@"); [ "$got" = "$want" ] && ok || no "want rc=$want got=$got: $*"; }

# ----- Scenario 1 — binary built ----------------------------------------
[ -x "$BUMP" ] || { echo "FAIL: shepherd-bump not built at $BUMP"; echo "pass=$pass fail=$fail"; exit 1; }
ok

# ----- Scenario 2 — shepherd dogfood passes -----------------------------
assert_rc 0 "$BUMP" --verify-precommit --root "$repo"
if "$BUMP" --verify-precommit --root "$repo" 2>&1 | grep -Fq "ok"; then ok; else no "dogfood: ok message"; fi

# ----- fixture helpers ---------------------------------------------------
precommit_cfg() { # $1=dir — a valid pre-commit stage wiring `make hook-commit`
  cat > "$1/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-commit
        name: make hook-commit
        language: system
        entry: make hook-commit
        pass_filenames: false
        stages: [pre-commit]
EOF
}

# ----- Scenario 3 — no pre-commit config → exit 3 -----------------------
d=$(mktemp -d); printf 'COMMIT_STEPS = lint secret-scan-staged\n' > "$d/Makefile"
assert_rc 3 "$BUMP" --verify-precommit --root "$d"; rm -rf "$d"

# ----- Scenario 4 — config without hook-commit wiring → exit 4 ----------
d=$(mktemp -d)
cat > "$d/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: yamllint
        entry: yamllint
        stages: [pre-commit]
EOF
printf 'COMMIT_STEPS = lint secret-scan-staged\n' > "$d/Makefile"
assert_rc 4 "$BUMP" --verify-precommit --root "$d"; rm -rf "$d"

# ----- Scenario 5 — wired but COMMIT_STEPS missing secret-scan-staged → 4 -
d=$(mktemp -d); precommit_cfg "$d"
printf 'COMMIT_STEPS = yaml-lint md-lint verify-memory-size\n' > "$d/Makefile"
assert_rc 4 "$BUMP" --verify-precommit --root "$d"
"$BUMP" --verify-precommit --root "$d" 2>&1 | grep -Fq "secret-scan-staged" && ok || no "missing-token msg names secret-scan-staged"
rm -rf "$d"

# ----- Scenario 6 — wired but COMMIT_STEPS carries heavy token → exit 4 --
d=$(mktemp -d); precommit_cfg "$d"
printf 'COMMIT_STEPS = lint type secret-scan-staged\n' > "$d/Makefile"
assert_rc 4 "$BUMP" --verify-precommit --root "$d"; rm -rf "$d"

# ----- Scenario 7 — wired + clean COMMIT_STEPS + secret-scan-staged → 0 --
d=$(mktemp -d); precommit_cfg "$d"
printf 'COMMIT_STEPS = yaml-lint md-lint verify-memory-size secret-scan-staged\n' > "$d/Makefile"
assert_rc 0 "$BUMP" --verify-precommit --root "$d"; rm -rf "$d"

# ----- Scenario 8 — wired but Makefile missing → exit 3 -----------------
d=$(mktemp -d); precommit_cfg "$d"
assert_rc 3 "$BUMP" --verify-precommit --root "$d"; rm -rf "$d"

# ----- Scenario 9 — .githooks/pre-commit mechanism → exit 0 -------------
d=$(mktemp -d); mkdir -p "$d/.githooks"
printf '#!/bin/sh\nmake hook-commit\n' > "$d/.githooks/pre-commit"
printf 'COMMIT_STEPS = lint secret-scan-staged\n' > "$d/Makefile"
assert_rc 0 "$BUMP" --verify-precommit --root "$d"; rm -rf "$d"

# ----- Scenario 10 — standalone verify-* chain token rejected -----------
d=$(mktemp -d); precommit_cfg "$d"
printf 'COMMIT_STEPS = lint verify-traceability secret-scan-staged\n' > "$d/Makefile"
assert_rc 4 "$BUMP" --verify-precommit --root "$d"; rm -rf "$d"

# ---------------------------------------------------------------------------
echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
