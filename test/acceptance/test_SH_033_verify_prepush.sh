#!/bin/sh
# test_SH_033_verify_prepush.sh — shepherd-bump --verify-prepush (SH-033, SH-064)
# Story:  docs/stories/SH-033-fleet-prepush-convergence.md
#         docs/stories/SH-064-fleet-push-tier-alignment.md
# Plan:   docs/plan/SH-033-fleet-prepush-convergence-plan.md
# CAPs:   dev-cycle.prepush.verify
#
# Verifier enforces, in two steps, that a repo's pre-push gate runs the
# fleet-canonical fast tier:
#   Step 1 — a pre-push config wires `make hook-push`. Three shapes accepted:
#     - .pre-commit-config.yaml hook: entry (contains) `make hook-push` +
#       stages: [pre-push]
#     - .husky/pre-push script containing `make hook-push`
#     - .githooks/pre-push script containing `make hook-push`
#   Step 2 (SH-064, amended by hook-tier-alignment handoff §2b/§4.1) —
#     PUSH_STEPS resolves to the canonical fast tier, shape
#       <fast-lint-token> [test-updates] check-docs
#     fast-lint token ∈ {lint, lint-updates, lint-staged, check}; check-docs is
#     MANDATORY for every repo (incl. npm); test-updates is the only test token
#     allowed. Any other token (full test/build/type/check-smart*/smoke/ci-*/
#     standalone verify-*) → off-contract.
# Exit 0 pass; 3 nothing wired / Makefile missing; 4 wired-but-off-contract;
# 1 bad root. Opt-out: `.shepherd.yml → dev_cycle.prepush_enforce: false`.

set -u
pass=0; fail=0

assert_rc() { want=$1; shift; "$@" >/dev/null 2>&1; rc=$?
  if [ "$rc" = "$want" ]; then pass=$((pass + 1))
  else fail=$((fail + 1)); echo "FAIL want=$want got=$rc: $*"; fi; }

assert_stdout_contains() { needle=$1; shift
  out=$("$@" 2>&1 || true)
  if printf '%s' "$out" | grep -Fq -- "$needle"; then pass=$((pass + 1))
  else fail=$((fail + 1)); echo "FAIL output missing '$needle' from $*"; fi; }

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo" || exit 1

BUMP="$repo/bin/shepherd-bump"
[ -x "$BUMP" ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: $BUMP not executable"; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Canonical fast-tier Makefile a passing fixture must carry (SH-064 Step 2).
mk_canon() { printf 'PUSH_STEPS = lint check-docs\ncheck-docs:\n\t@true\n' > "$1/Makefile"; }

# ----- Scenario 1 — shepherd itself passes (dogfood) ----------------------
assert_rc 0 "$BUMP" --verify-prepush
assert_stdout_contains "ok" "$BUMP" --verify-prepush

# ----- Scenario 2 — clean pre-commit config + canonical tier passes -------
mkdir -p "$tmp/good"
cat > "$tmp/good/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: make hook-push
        pass_filenames: false
        stages: [pre-push]
EOF
mk_canon "$tmp/good"
assert_rc 0 "$BUMP" --verify-prepush --root "$tmp/good"

# ----- Scenario 3 — pre-commit with wrapped entry (bash -c) passes --------
mkdir -p "$tmp/wrap"
cat > "$tmp/wrap/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: bash -c 'source .venv/bin/activate && make hook-push'
        pass_filenames: false
        stages: [pre-push]
EOF
mk_canon "$tmp/wrap"
assert_rc 0 "$BUMP" --verify-prepush --root "$tmp/wrap"

# ----- Scenario 4 — pre-commit present but no pre-push hook fails ---------
mkdir -p "$tmp/no-pp"
cat > "$tmp/no-pp/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: lint
        name: lint only
        language: system
        entry: make lint
        pass_filenames: false
EOF
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/no-pp"
assert_stdout_contains "no hook with" "$BUMP" --verify-prepush --root "$tmp/no-pp"

# ----- Scenario 5 — pre-push wired to the OLD `make check` now FAILS -------
# Regression guard for the SH-033 contract flip: the heavy `make check` is no
# longer accepted at pre-push; only the fast `make hook-push` tier is.
mkdir -p "$tmp/wrong"
cat > "$tmp/wrong/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: make-check
        name: make check pre-push
        language: system
        entry: make check
        pass_filenames: false
        stages: [pre-push]
EOF
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/wrong"

# ----- Scenario 6 — husky pre-push with make hook-push passes -------------
mkdir -p "$tmp/husky/.husky"
cat > "$tmp/husky/.husky/pre-push" <<'EOF'
#!/bin/sh
. "$(dirname "$0")/_/husky.sh"
make hook-push
EOF
chmod +x "$tmp/husky/.husky/pre-push"
mk_canon "$tmp/husky"
assert_rc 0 "$BUMP" --verify-prepush --root "$tmp/husky"
assert_stdout_contains ".husky/pre-push" "$BUMP" --verify-prepush --root "$tmp/husky"

# ----- Scenario 7 — husky pre-push without make hook-push fails -----------
mkdir -p "$tmp/husky-bad/.husky"
cat > "$tmp/husky-bad/.husky/pre-push" <<'EOF'
#!/bin/sh
npm test
EOF
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/husky-bad"

# ----- Scenario 7b — .githooks/pre-push with make hook-push passes (SH-043) --
mkdir -p "$tmp/githooks/.githooks"
cat > "$tmp/githooks/.githooks/pre-push" <<'EOF'
#!/bin/bash
set -euo pipefail
make hook-push
EOF
chmod +x "$tmp/githooks/.githooks/pre-push"
mk_canon "$tmp/githooks"
assert_rc 0 "$BUMP" --verify-prepush --root "$tmp/githooks"
assert_stdout_contains ".githooks/pre-push" "$BUMP" --verify-prepush --root "$tmp/githooks"

# ----- Scenario 7c — .githooks/pre-push without make hook-push fails ------
mkdir -p "$tmp/githooks-bad/.githooks"
cat > "$tmp/githooks-bad/.githooks/pre-push" <<'EOF'
#!/bin/bash
echo only-prints
EOF
chmod +x "$tmp/githooks-bad/.githooks/pre-push"
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/githooks-bad"

# ----- Scenario 8 — no config at all → exit 3 -----------------------------
mkdir -p "$tmp/nothing"
assert_rc 3 "$BUMP" --verify-prepush --root "$tmp/nothing"
assert_stdout_contains "no pre-push config found" "$BUMP" --verify-prepush --root "$tmp/nothing"
assert_stdout_contains ".githooks/pre-push" "$BUMP" --verify-prepush --root "$tmp/nothing"

# ----- Scenario 9 — opt-out via .shepherd.yml → exit 0 --------------------
mkdir -p "$tmp/optout"
cat > "$tmp/optout/.shepherd.yml" <<'EOF'
version: 1
dev_cycle:
  prepush_enforce: false
EOF
assert_rc 0 "$BUMP" --verify-prepush --root "$tmp/optout"
assert_stdout_contains "opted out" "$BUMP" --verify-prepush --root "$tmp/optout"

# ----- Scenario 10 — opt-out only honoured inside dev_cycle: block --------
# A bare `prepush_enforce: false` outside dev_cycle: must NOT opt out.
mkdir -p "$tmp/fakeopt"
cat > "$tmp/fakeopt/.shepherd.yml" <<'EOF'
version: 1
dependabot:
  prepush_enforce: false
EOF
assert_rc 3 "$BUMP" --verify-prepush --root "$tmp/fakeopt"

# ----- Scenario 11 — bad root exits 1 ------------------------------------
assert_rc 1 "$BUMP" --verify-prepush --root "$tmp/no-such-dir"

# ===== SH-064 — PUSH_STEPS fast-tier content enforcement (Step 2) =========

# ----- Scenario 12 — hook wired but PUSH_STEPS carries a HEAVY target -----
# (a check-docs repo must resolve to EXACTLY `lint check-docs`.)
mkdir -p "$tmp/heavy"
cat > "$tmp/heavy/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: make hook-push
        pass_filenames: false
        stages: [pre-push]
EOF
printf 'PUSH_STEPS = lint check-docs check-smart-strict\ncheck-docs:\n\t@true\n' > "$tmp/heavy/Makefile"
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/heavy"
assert_stdout_contains "off-contract" "$BUMP" --verify-prepush --root "$tmp/heavy"

# ----- Scenario 13 — npm shape `check check-docs` passes ------------------
# (package.json present; check-docs mandatory for npm too — handoff §4.1.)
mkdir -p "$tmp/npm/.husky"
cat > "$tmp/npm/.husky/pre-push" <<'EOF'
#!/bin/sh
make hook-push
EOF
chmod +x "$tmp/npm/.husky/pre-push"
printf 'PUSH_STEPS = check check-docs\ncheck-docs:\n\t@true\n' > "$tmp/npm/Makefile"
printf '{"name":"x","version":"1.0.0"}\n' > "$tmp/npm/package.json"
assert_rc 0 "$BUMP" --verify-prepush --root "$tmp/npm"

# ----- Scenario 14 — npm repo with a heavy target fails -------------------
mkdir -p "$tmp/npm-bad/.husky"
cat > "$tmp/npm-bad/.husky/pre-push" <<'EOF'
#!/bin/sh
make hook-push
EOF
chmod +x "$tmp/npm-bad/.husky/pre-push"
printf 'PUSH_STEPS = check check-docs test-acceptance\ncheck-docs:\n\t@true\n' > "$tmp/npm-bad/Makefile"
printf '{"name":"x","version":"1.0.0"}\n' > "$tmp/npm-bad/package.json"
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/npm-bad"

# ----- Scenario 15 — hook wired but Makefile has no PUSH_STEPS → exit 4 ---
mkdir -p "$tmp/nosteps"
cat > "$tmp/nosteps/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: make hook-push
        pass_filenames: false
        stages: [pre-push]
EOF
printf 'all:\n\t@true\n' > "$tmp/nosteps/Makefile"
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/nosteps"

# ----- Scenario 16 — hook wired but Makefile missing entirely → exit 3 ----
mkdir -p "$tmp/nomk"
cat > "$tmp/nomk/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: make hook-push
        pass_filenames: false
        stages: [pre-push]
EOF
assert_rc 3 "$BUMP" --verify-prepush --root "$tmp/nomk"

# ----- Scenario 17 — big/affected shape `lint-updates test-updates check-docs` passes
# (homelab shape — now legal under the widened allowlist, handoff §2b.)
mkdir -p "$tmp/affected/.githooks"
cat > "$tmp/affected/.githooks/pre-push" <<'EOF'
#!/bin/bash
make hook-push
EOF
chmod +x "$tmp/affected/.githooks/pre-push"
printf 'PUSH_STEPS = lint-updates test-updates check-docs\ncheck-docs:\n\t@true\n' > "$tmp/affected/Makefile"
assert_rc 0 "$BUMP" --verify-prepush --root "$tmp/affected"

# ----- Scenario 18 — bare `test` in PUSH_STEPS is off-contract → exit 4 ----
mkdir -p "$tmp/baretest"
cat > "$tmp/baretest/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: make hook-push
        pass_filenames: false
        stages: [pre-push]
EOF
printf 'PUSH_STEPS = lint test check-docs\ncheck-docs:\n\t@true\n' > "$tmp/baretest/Makefile"
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/baretest"
assert_stdout_contains "off-contract" "$BUMP" --verify-prepush --root "$tmp/baretest"

# ----- Scenario 19 — PUSH_STEPS without check-docs → exit 4 ---------------
mkdir -p "$tmp/nocd"
cat > "$tmp/nocd/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: make hook-push
        pass_filenames: false
        stages: [pre-push]
EOF
printf 'PUSH_STEPS = lint\nlint:\n\t@true\n' > "$tmp/nocd/Makefile"
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/nocd"
assert_stdout_contains "must include check-docs" "$BUMP" --verify-prepush --root "$tmp/nocd"

# ----- Scenario 20 — `lint-staged check-docs` passes (allowlist member) ----
mkdir -p "$tmp/lintstaged"
cat > "$tmp/lintstaged/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: make hook-push
        pass_filenames: false
        stages: [pre-push]
EOF
printf 'PUSH_STEPS = lint-staged check-docs\ncheck-docs:\n\t@true\n' > "$tmp/lintstaged/Makefile"
assert_rc 0 "$BUMP" --verify-prepush --root "$tmp/lintstaged"

# ----- Scenario 21 — non-stub check-docs firing all three → exit 0 --------
mkdir -p "$tmp/members-ok"
cat > "$tmp/members-ok/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: make hook-push
        pass_filenames: false
        stages: [pre-push]
EOF
printf 'PUSH_STEPS = lint check-docs\ncheck-docs: verify-traceability verify-index-status verify-changelog\n\t@true\n' > "$tmp/members-ok/Makefile"
assert_rc 0 "$BUMP" --verify-prepush --root "$tmp/members-ok"

# ----- Scenario 22 — non-stub check-docs missing verify-changelog → exit 4 -
mkdir -p "$tmp/members-bad"
cat > "$tmp/members-bad/.pre-commit-config.yaml" <<'EOF'
repos:
  - repo: local
    hooks:
      - id: hook-push
        name: make hook-push pre-push
        language: system
        entry: make hook-push
        pass_filenames: false
        stages: [pre-push]
EOF
printf 'PUSH_STEPS = lint check-docs\ncheck-docs: verify-traceability verify-index-status\n\t@true\n' > "$tmp/members-bad/Makefile"
assert_rc 4 "$BUMP" --verify-prepush --root "$tmp/members-bad"
assert_stdout_contains "verify-changelog" "$BUMP" --verify-prepush --root "$tmp/members-bad"

# ---------------------------------------------------------------------------
echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
