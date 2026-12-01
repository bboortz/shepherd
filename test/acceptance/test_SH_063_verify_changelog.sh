#!/bin/sh
# test_SH_063_verify_changelog.sh — SH-063 verify-changelog contract target
# Story:  docs/stories/SH-063-verify-changelog.md
# Plan:   docs/plan/SH-063-verify-changelog-plan.md
# CAPs:   contract.changelog-current
#
# Exercises scripts/verify-changelog.sh directly against temp fixtures
# (never the real repo's CHANGELOG.md/VERSION) so the pass/fail boundary is
# asserted precisely under semantics A: documented = stamped heading OR a
# non-empty Unreleased section.

set -u
pass=0; fail=0

assert_rc() { want=$1; shift; "$@" >/dev/null 2>&1; rc=$?
  if [ "$rc" = "$want" ]; then pass=$((pass + 1))
  else fail=$((fail + 1)); echo "FAIL want=$want got=$rc: $*"; fi; }

# assert_dir_rc DIR WANT [ENV=VAL ...] — runs $SCRIPT with cwd=DIR in a
# subshell (so our own cwd is untouched), captures its exit code via a
# trailing `echo`, then asserts it in THIS shell (assert_rc itself must
# never run inside the subshell, or its pass/fail increments are lost).
assert_dir_rc() {
  dir=$1; want=$2; shift 2
  rc=$(cd "$dir" && env "$@" sh "$SCRIPT" >/dev/null 2>&1; echo $?)
  if [ "$rc" = "$want" ]; then pass=$((pass + 1))
  else fail=$((fail + 1)); echo "FAIL want=$want got=$rc: (cd $dir && $* sh \$SCRIPT)"; fi
}

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo" || exit 1

SCRIPT="$repo/scripts/verify-changelog.sh"

# ----- Scenario 0 — script exists + executable --------------------------
assert_rc 0 test -f "$SCRIPT"
assert_rc 0 test -x "$SCRIPT"

# ----- Scenario (a) — stamped "## [vVERSION]" heading => exit 0 ---------
tmp=$(mktemp -d)
printf '1.2.3\n' > "$tmp/VERSION"
cat > "$tmp/CHANGELOG.md" <<'EOF'
# Changelog

## [Unreleased]

## [v1.2.3] — 2026-12-01

- stamped release notes.
EOF
assert_dir_rc "$tmp" 0

# ----- Scenario (b) — non-empty Unreleased only => exit 0 ---------------
cat > "$tmp/CHANGELOG.md" <<'EOF'
# Changelog

## [Unreleased]

### Added

- work in progress notes for 1.2.3.
EOF
assert_dir_rc "$tmp" 0

# ----- Scenario (c) — empty Unreleased + no stamped heading => exit 1 ---
cat > "$tmp/CHANGELOG.md" <<'EOF'
# Changelog

## [Unreleased]

## [v1.2.2] — 2026-11-01

- an older release.
EOF
assert_dir_rc "$tmp" 1

# ----- Scenario (d) — missing CHANGELOG.md => exit 1 --------------------
tmp2=$(mktemp -d)
printf '1.2.3\n' > "$tmp2/VERSION"
assert_dir_rc "$tmp2" 1

# ----- Scenario (e) — SKIP_CHANGELOG=1 bypass => exit 0 -----------------
assert_dir_rc "$tmp2" 0 SKIP_CHANGELOG=1

# ----- Scenario (f) — version from package.json (no VERSION file) -------
tmp3=$(mktemp -d)
cat > "$tmp3/package.json" <<'EOF'
{
  "name": "example",
  "version": "9.9.9"
}
EOF
cat > "$tmp3/CHANGELOG.md" <<'EOF'
# Changelog

## [Unreleased]

## [v9.9.9] — 2026-12-01

- stamped release notes from package.json version.
EOF
assert_dir_rc "$tmp3" 0

# package.json-sourced version also fails correctly when undocumented.
cat > "$tmp3/CHANGELOG.md" <<'EOF'
# Changelog

## [Unreleased]

## [v8.0.0] — 2026-01-01

- unrelated older release.
EOF
assert_dir_rc "$tmp3" 1

rm -rf "$tmp" "$tmp2" "$tmp3"

# ------------------------------------------------------------------------
echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
