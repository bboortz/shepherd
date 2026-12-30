#!/bin/sh
# fleet-audit.sh — SH-057 repeatable fleet arming + health audit.
#
# One command, one fixed-structure Markdown report, every time. Folds the two
# hand-written precursors into a single procedure:
#   - arming matrix            (docs/specs/fleet-consistency-audit-2026-11-28.md)
#   - best-practice matrix     (docs/specs/fleet-consistency-audit-2026-11-22.md)
#   - pipeline health          (the "all pipelines green" requirement)
#   - fleet health             (open escalations + security backlog, SH-062)
#   - a mechanically-derived verdict (FULLY ARMED / DRIFT DETECTED / INCONCLUSIVE)
#     plus an independent HEALTH verdict (HEALTHY / BACKLOG PENDING / UNHEALTHY)
#
# The repo list is parsed from docs/FLEET.md's Active table — nothing is
# hardcoded. Live cells need `gh` (authenticated); `--offline` renders the same
# structure with every live cell marked ⏭ so CI can prove the procedure is
# well-formed without the network.
#
# Read-only against managed repos. Never edits a repo, adds a topic, or flips
# dry_run — remediation stays a human action (DESIGN §12 posture).
#
# Usage:
#   scripts/fleet-audit.sh [--offline] [--out PATH] [--fleet PATH] [--root DIR] [--quiet]
#
# Exit 0 whenever the audit ran (the verdict lives in the report, not $?).
# Exit 2 only on a bad argument.
#
# CAPs: fleet.audit.repeatable, fleet.audit.health
# Story: docs/stories/SH-057-fleet-audit.md, docs/stories/SH-062-fleet-health.md

set -u

OK="✅"; WARN="⚠️"; BAD="❌"; SKIP="⏭"; NA="❔"
# SH-067: N/A-by-design glyph — a hub cell that cannot structurally apply
# (e.g. the hub has no caller workflow to pin or secret to check). Tallied
# identically to $NA by record()/add()/add_info()/add_health(): neither symbol
# matches a $BAD/$WARN/$SKIP case arm, so neither is ever counted as a gap or
# a warning.
NAD="—"

offline=0
quiet=0
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
fleet=""
out=""

while [ $# -gt 0 ]; do
    case "$1" in
        --offline)   offline=1 ;;
        --quiet)     quiet=1 ;;
        --out)       out=${2:?--out needs a path}; shift ;;
        --out=*)     out=${1#--out=} ;;
        --fleet)     fleet=${2:?--fleet needs a path}; shift ;;
        --fleet=*)   fleet=${1#--fleet=} ;;
        --root)      root=${2:?--root needs a dir}; shift ;;
        --root=*)    root=${1#--root=} ;;
        -h|--help)
            sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) echo "fleet-audit: unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
done

[ -n "$fleet" ] || fleet="$root/docs/FLEET.md"
today=$(date +%Y-%m-%d)
[ -n "$out" ] || out="$root/docs/specs/fleet-audit-$today.md"

say() { [ "$quiet" = 1 ] || printf 'fleet-audit: %s\n' "$*" >&2; }

# ---- gh availability --------------------------------------------------------
GH=0
if [ "$offline" = 0 ] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    GH=1
fi

# ---- latest shepherd tag (for caller-pin freshness) -------------------------
latest_tag=""; latest_tag_sha=""
if command -v git >/dev/null 2>&1 && [ -d "$root/.git" ]; then
    latest_tag=$(git -C "$root" tag --sort=-creatordate 2>/dev/null | head -1)
    [ -n "$latest_tag" ] && latest_tag_sha=$(git -C "$root" rev-list -n1 "$latest_tag" 2>/dev/null || true)
fi

# ---- parse the FLEET.md Active table ---------------------------------------
# Only rows whose first cell is a markdown-linked backtick repo (`| [`o/r`]…`);
# take the FIRST backtick token so later-column `app/github-actions`-style
# mentions are not mistaken for fleet members.
parse_repos() {
    awk '
        /^## Active/  { act=1; next }
        /^## /        { act=0 }
        act && /^\|[[:space:]]*\[`/ {
            if (match($0, /`[^`]+`/)) {
                tok=substr($0, RSTART+1, RLENGTH-2)
                if (tok ~ /\//) print tok
            }
        }
    ' "$1"
}

repos=""
if [ -f "$fleet" ]; then
    repos=$(parse_repos "$fleet" | awk '!seen[$0]++')
fi

# ---- hub self-audit (SH-060) ------------------------------------------------
# Shepherd is the fleet HUB and now audits itself. A few checks are N/A for the
# hub because it *is* the reusable workflow: it has no shepherd.yml/-gates.yml
# caller, no caller pin to verify, and no managed-repo ANTHROPIC secret. Detect
# the hub from $root's own origin remote so its self-row renders those cells
# ❔ (N/A — hub), never ❌.
hub=""
if command -v git >/dev/null 2>&1 && [ -d "$root/.git" ]; then
    hub=$(git -C "$root" remote get-url origin 2>/dev/null \
        | sed -E 's#\.git$##; s#^git@[^:]+:##; s#^https?://[^/]+/##')
fi

# ---- scratch buffers + tallies ---------------------------------------------
armbuf=$(mktemp); bpbuf=$(mktemp); pipebuf=$(mktemp); healthbuf=$(mktemp); findbuf=$(mktemp)
# shellcheck disable=SC2329  # invoked indirectly via trap
cleanup() { rm -f "$armbuf" "$bpbuf" "$pipebuf" "$healthbuf" "$findbuf"; }
trap cleanup EXIT

total=0; n_fully=0; n_bad=0; n_warn=0; n_skip=0
# SH-062: fleet-health counters, kept SEPARATE from the arming tallies above so
# the backlog (open needs-human / alerts) can never flip the arming VERDICT.
h_bad=0; h_warn=0
TAB=$(printf '\t')

record() { # symbol colname note  -> tally + findings row
    _sym=$1; _col=$2; _note=$3
    case "$_sym" in
        "$BAD")  n_bad=$((n_bad + 1));  rbad=$((rbad + 1));   printf '1%s%s%s%s%s%s\n' "$TAB" "$r" "$TAB" "$_col" "$TAB" "$_note" >>"$findbuf" ;;
        "$WARN") n_warn=$((n_warn + 1)); rwarn=$((rwarn + 1)); printf '2%s%s%s%s%s%s\n' "$TAB" "$r" "$TAB" "$_col" "$TAB" "$_note" >>"$findbuf" ;;
        "$SKIP") n_skip=$((n_skip + 1)) ;;
    esac
}

add() { # colname "SYM|NOTE"  -> record + append cell to $ROW
    _col=$1; _pair=$2
    _sym=${_pair%%|*}; _note=${_pair#*|}
    record "$_sym" "$_col" "$_note"
    ROW="$ROW $_sym |"
}

# Append a cell WITHOUT feeding the verdict counters — for informational
# criteria where a non-OK value is normal (e.g. dev legitimately ahead of main
# between releases). Still emits an info finding line (severity 3, sorts last).
add_info() { # colname "SYM|NOTE"
    _col=$1; _pair=$2
    _sym=${_pair%%|*}; _note=${_pair#*|}
    case "$_sym" in
        "$WARN"|"$BAD") printf '3%s%s%s%s%s%s\n' "$TAB" "$r" "$TAB" "$_col" "$TAB" "$_note" >>"$findbuf" ;;
    esac
    ROW="$ROW $_sym |"
}

# SH-062: like add(), but feeds the SEPARATE health tally (h_bad/h_warn) instead
# of the arming counters — health is an independent axis with its own verdict.
# Findings still land in the one ranked list (severity 1 = ❌, 2 = ⚠️).
add_health() { # colname "SYM|NOTE"
    _col=$1; _pair=$2
    _sym=${_pair%%|*}; _note=${_pair#*|}
    case "$_sym" in
        "$BAD")  h_bad=$((h_bad + 1));  rhbad=$((rhbad + 1));   printf '1%s%s%s%s%s%s\n' "$TAB" "$r" "$TAB" "$_col" "$TAB" "$_note" >>"$findbuf" ;;
        "$WARN") h_warn=$((h_warn + 1)); rhwarn=$((rhwarn + 1)); printf '2%s%s%s%s%s%s\n' "$TAB" "$r" "$TAB" "$_col" "$TAB" "$_note" >>"$findbuf" ;;
    esac
    ROW="$ROW $_sym |"
}

# ---- gh helpers (current repo is $r, branch is $ref) ------------------------
get_content() { gh api "repos/$r/contents/$1?ref=$ref" --jq '.content' 2>/dev/null | base64 -d 2>/dev/null; }

# ---- probes -----------------------------------------------------------------
probe_topic() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    if printf '%s\n' "$topics" | grep -Fxq "shepherd-managed"; then echo "$OK|"
    else echo "$BAD|no shepherd-managed topic (opt-in needs listing AND topic)"; fi
}

probe_file() { # path
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    if gh api "repos/$r/contents/$1?ref=$ref" --jq '.name' >/dev/null 2>&1; then echo "$OK|"
    else echo "$BAD|$1 missing"; fi
}

# SH-060: the hub is the reusable workflow itself, so it has no caller/gates
# workflow of its own — those cells are N/A for the hub, not gaps.
probe_caller() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    # SH-067: the hub asserts its own authoritative artifact instead of a
    # blanket N/A — it has no shepherd.yml caller, but IS the reusable
    # workflow, so a real ✅/❌ on reusable-shepherd.yml's presence is honest.
    [ "$r" = "$hub" ] && { probe_file .github/workflows/reusable-shepherd.yml; return; }
    probe_file .github/workflows/shepherd.yml
}
probe_gates() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    # SH-067: same reasoning as probe_caller — assert the reusable gates
    # workflow the hub defines, not a blanket N/A.
    [ "$r" = "$hub" ] && { probe_file .github/workflows/reusable-shepherd-gates.yml; return; }
    probe_file .github/workflows/shepherd-gates.yml
}

probe_secret() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    # SH-067: the hub is structurally not a managed target (no caller secret
    # to check) — N/A-by-design, rendered with $NAD, never a bare $NA.
    [ "$r" = "$hub" ] && { echo "$NAD|hub — not a managed target (N/A by design)"; return; }
    names=$(gh secret list -R "$r" --json name --jq '.[].name' 2>/dev/null); rc=$?
    [ "$rc" = 0 ] || { echo "$NA|secret list not accessible"; return; }
    if printf '%s\n' "$names" | grep -Fxq "ANTHROPIC_API_KEY"; then echo "$OK|"
    else echo "$BAD|ANTHROPIC_API_KEY not set"; fi
}

probe_dry_run() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    c=$(get_content .shepherd.yml)
    [ -n "$c" ] || { echo "$BAD|.shepherd.yml missing"; return; }
    if printf '%s\n' "$c" | grep -Eq '^[[:space:]]*dry_run:[[:space:]]*true'; then echo "$WARN|dry_run:true (reporting-only; flip after first clean cycle)"
    else echo "$OK|live"; fi
}

probe_pin() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    # SH-067: the hub structurally has no caller to pin — N/A-by-design via
    # $NAD, never a bare $NA (which would read as "can't tell").
    [ "$r" = "$hub" ] && { echo "$NAD|hub — no caller to pin (N/A by design)"; return; }
    c=$(get_content .github/workflows/shepherd.yml)
    [ -n "$c" ] || { echo "$BAD|no shepherd caller workflow"; return; }
    sha=$(printf '%s\n' "$c" | grep -oE 'reusable-shepherd\.yml@[A-Za-z0-9._-]+' | head -1 | sed 's/.*@//')
    [ -n "$sha" ] || { echo "$WARN|caller not pinned to reusable-shepherd.yml"; return; }
    len=$(printf '%s' "$sha" | wc -c | tr -d ' ')
    [ "$len" = 40 ] || { echo "$BAD|mutable ref @$sha (not a 40-hex SHA)"; return; }
    if [ -n "$latest_tag_sha" ]; then
        if [ "$sha" = "$latest_tag_sha" ]; then echo "$OK|$latest_tag"
        else
            behind=$(git -C "$root" rev-list --count "$sha..$latest_tag_sha" 2>/dev/null || echo "?")
            echo "$WARN|behind $latest_tag by $behind commits"
        fi
    else echo "$OK|pinned (no local tag to compare)"; fi
}

probe_default_dev() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    if [ "$def" = "dev" ]; then echo "$OK|"; else echo "$BAD|default branch is '$def', not dev"; fi
}

probe_branches() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    d=$(gh api "repos/$r/branches/dev"  --jq '.name' 2>/dev/null)
    m=$(gh api "repos/$r/branches/main" --jq '.name' 2>/dev/null)
    if [ "$d" = "dev" ] && [ "$m" = "main" ]; then echo "$OK|"
    elif [ "$d" = "dev" ]; then echo "$WARN|main branch missing"
    elif [ "$m" = "main" ]; then echo "$WARN|dev branch missing"
    else echo "$BAD|neither dev nor main present"; fi
}

makefile_blob() { # echoes Makefile (+ mk/ci.mk if included) once; cached in $mkblob
    [ -n "${mkblob+x}" ] && { printf '%s' "$mkblob"; return; }
    mkblob=$(get_content Makefile)
    if printf '%s' "$mkblob" | grep -q 'include mk/ci.mk'; then
        mkblob="$mkblob
$(get_content mk/ci.mk)"
    fi
    printf '%s' "$mkblob"
}

probe_make_targets() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    c=$(makefile_blob)
    [ -n "$c" ] || { echo "$BAD|Makefile missing"; return; }
    n=0; miss=""
    for t in build test test-affected smoke release-artifacts ci-branch ci-patch ci-release ci-nightly; do
        if printf '%s\n' "$c" | grep -qE "^$t:"; then n=$((n + 1)); else miss="$miss $t"; fi
    done
    if [ "$n" = 9 ]; then echo "$OK|9/9"
    elif [ "$n" -gt 0 ]; then echo "$WARN|$n/9 (missing:$miss)"
    else echo "$BAD|0/9 contract targets"; fi
}

probe_schema_v1() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    c=$(get_content .shepherd.yml)
    [ -n "$c" ] || { echo "$BAD|.shepherd.yml missing"; return; }
    miss=""
    for k in version risk build test auto_merge; do
        printf '%s\n' "$c" | grep -qE "^$k:" || miss="$miss $k"
    done
    [ -z "$miss" ] && echo "$OK|" || echo "$WARN|missing field(s):$miss"
}

probe_ci_tiered() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    miss=""
    for w in ci-branch.yml ci-patch.yml ci-release.yml; do
        case " $wfs " in *" $w "*) : ;; *) miss="$miss $w" ;; esac
    done
    if [ -z "$miss" ]; then echo "$OK|"
    elif [ "$miss" = " ci-branch.yml ci-patch.yml ci-release.yml" ]; then echo "$BAD|no ci-tiered workflows"
    else echo "$WARN|missing:$miss"; fi
}

probe_sha_pin() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    [ -n "$wfs" ] || { echo "$NA|no workflows"; return; }
    blob=""
    for w in $wfs; do blob="$blob
$(get_content ".github/workflows/$w")"; done
    unpinned=$(printf '%s\n' "$blob" | awk '
        /^[[:space:]]*uses:/ {
            if ($0 ~ /\.\//)                 next   # local ref
            if ($0 ~ /@[0-9a-fA-F]{40}/)     next   # sha-pinned
            print
        }' | head -3)
    if [ -z "$unpinned" ]; then echo "$OK|workflows SHA-pinned"
    else
        ex=$(printf '%s' "$unpinned" | sed 's/^[[:space:]]*uses:[[:space:]]*//' | tr '\n' ';' )
        echo "$BAD|mutable uses: $ex (workflows only — composite actions via --verify-sha-pin)"
    fi
}

# SH-060: the push-tier gate MUST run the fast `make hook-push` tier. A hook
# still bound to the heavy `make check`/`check-smart*` is now a GAP (❌), not a
# warning — hook-push is mandatory.
probe_prepush() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    gh2=$(get_content .githooks/pre-push)
    hk=$(get_content .husky/pre-push)
    pc=$(get_content .pre-commit-config.yaml)
    # Step 1: pre-push must be wired to the fast hook-push tier (like homelab).
    mech=""
    if printf '%s\n' "$gh2" | grep -q 'hook-push'; then mech=".githooks/pre-push"
    elif printf '%s\n' "$hk" | grep -q 'hook-push'; then mech=".husky/pre-push"
    elif printf '%s\n' "$pc" | grep -q 'pre-push' && printf '%s\n' "$pc" | grep -q 'hook-push'; then mech=".pre-commit-config.yaml"
    fi
    if [ -z "$mech" ]; then
        # Present but on the heavy tier — a GAP (hook-push is mandatory).
        if printf '%s\n' "$gh2$hk$pc" | grep -E '^[[:space:]]*entry:' | grep -qE 'make[[:space:]]+check(-smart(-strict)?|-full)?\b'; then
            echo "$BAD|pre-push runs heavy 'make check*' — hook-push is mandatory (not the fast tier)"; return
        fi
        echo "$BAD|no pre-push hook on the mandatory 'make hook-push' tier (homelab model)"; return
    fi
    # Step 2 (SH-064, amended by hook-tier-alignment handoff §2b/§4.1):
    # PUSH_STEPS shape `<fast-lint-token> [test-updates] check-docs`. check-docs
    # is mandatory for every repo (incl. npm); fast-lint token ∈
    # {lint,lint-updates,lint-staged,check}; test-updates is the only test token
    # allowed. Any other token (full test/build/type/check-smart*/smoke/ci-*/
    # standalone verify-*) is a GAP.
    mk=$(makefile_blob)
    ps=$(printf '%s\n' "$mk" | sed -n 's/^PUSH_STEPS[[:space:]]*[:?+]*=[[:space:]]*//p' | head -1 | sed 's/#.*//')
    if [ -z "$ps" ]; then echo "$BAD|$mech -> hook-push but Makefile has no PUSH_STEPS"; return; fi
    toks=$(printf '%s' "$ps" | tr ' \t' '\n\n' | grep -v '^$')
    if ! printf '%s\n' "$toks" | grep -qxE 'check-docs'; then
        echo "$BAD|$mech -> hook-push but PUSH_STEPS missing mandatory check-docs"; return
    fi
    if ! printf '%s\n' "$toks" | grep -qxE 'lint|lint-updates|lint-staged|check'; then
        echo "$BAD|$mech -> hook-push but PUSH_STEPS has no fast-lint token"; return
    fi
    bad=$(printf '%s\n' "$toks" | grep -vxE 'lint|lint-updates|lint-staged|check|test-updates|check-docs' | tr '\n' ' ')
    if [ -n "$bad" ]; then echo "$BAD|$mech -> hook-push but PUSH_STEPS off-tier: ${bad%% } (allowed: <fast-lint> [test-updates] check-docs)"; return; fi
    echo "$OK|$mech -> hook-push (PUSH_STEPS: $ps)"
}

# SH-065: commit tier must wire `make hook-commit`, and COMMIT_STEPS must be the
# thin+fast tier — mandatory secret-scan-staged; no heavy type, test*, build,
# check-docs, smoke, check-smart*, ci-*, standalone verify-* (except the cheap
# verify-memory-size size guard). Mirrors `shepherd-bump --verify-precommit`.
probe_precommit() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    gh2=$(get_content .githooks/pre-commit)
    hk=$(get_content .husky/pre-commit)
    pc=$(get_content .pre-commit-config.yaml)
    mech=""
    if printf '%s\n' "$gh2" | grep -q 'hook-commit'; then mech=".githooks/pre-commit"
    elif printf '%s\n' "$hk" | grep -q 'hook-commit'; then mech=".husky/pre-commit"
    elif printf '%s\n' "$pc" | grep -q 'pre-commit' && printf '%s\n' "$pc" | grep -q 'hook-commit'; then mech=".pre-commit-config.yaml"
    fi
    if [ -z "$mech" ]; then
        echo "$BAD|no pre-commit hook on the mandatory 'make hook-commit' tier"; return
    fi
    mk=$(makefile_blob)
    cs=$(printf '%s\n' "$mk" | sed -n 's/^COMMIT_STEPS[[:space:]]*[:?+]*=[[:space:]]*//p' | head -1 | sed 's/#.*//')
    if [ -z "$cs" ]; then echo "$BAD|$mech -> hook-commit but Makefile has no COMMIT_STEPS"; return; fi
    toks=$(printf '%s' "$cs" | tr ' \t' '\n\n' | grep -v '^$')
    if ! printf '%s\n' "$toks" | grep -qxF 'secret-scan-staged'; then
        echo "$BAD|$mech -> hook-commit but COMMIT_STEPS missing mandatory secret-scan-staged"; return
    fi
    bad=$(printf '%s\n' "$toks" | grep -vxF 'verify-memory-size' | grep -xE 'type|test|test-.*|build|check-docs|smoke|check-smart.*|ci-.*|verify-.*' | tr '\n' ' ')
    if [ -n "$bad" ]; then echo "$BAD|$mech -> hook-commit but COMMIT_STEPS off-tier: ${bad%% } (heavy tokens belong in ci-branch/push)"; return; fi
    echo "$OK|$mech -> hook-commit (COMMIT_STEPS: $cs)"
}

# SH-059, SH-065, SH-075: the fleet secret gate. secret-scan-staged in COMMIT_STEPS,
# the secret-scan-push hook, the PR scan in ci-branch.yml, and an unchanged copy of
# scripts/secret-scan.sh. The hook rule is that of `shepherd-bump --verify-secret-scan`:
# exactly the lines of the template, because other keys can disable the scan.
SECRET_ITEM='- repo: local|hooks:|- id: secret-scan-push|name: secret scan (pushed commits)|language: system|entry: scripts/secret-scan.sh push|pass_filenames: false|always_run: true|stages: [pre-push]'
secret_hook_ok() { # config on stdin; see secretScanHookOk in bump.zig for the reasons
    LC_ALL=C awk -v want="$SECRET_ITEM" '
        BEGIN { len = split(want, w, "|"); list = -1; i = 0 }
        { sub(/\r$/, "") }
        index($0, "\r") || index($0, "\302\205") || index($0, "\342\200\250") || index($0, "\342\200\251") { bad = 1; exit }
        { note = sub(/[[:space:]]+#.*$/, ""); sub(/[[:space:]]+$/, "") }
        /^[[:space:]]*(#|$)/ { next }
        { match($0, /[^ ]/); col = RSTART - 1; t = substr($0, RSTART); item = (t ~ /^- /) }
        note && i > 0 && i < len { bad = 1; exit }
        t ~ /secret-scan-push/ { ids++ }
        i == len { if (col > list) { bad = 1; exit } found++; i = 0 }
        col == 0 && !item {
            if (i) { bad = 1; exit }
            if (t == "---") next
            keyed = 1
            if (t !~ /^[A-Za-z_]+:( |$)/) { bad = 1; exit }
            on = (t == "repos:"); if (t ~ /^repos:/) keys++
            next
        }
        !keyed { bad = 1; exit }
        !on { next }
        list < 0 { list = col }
        col < list || (col == list && t !~ /^- repo: /) { bad = 1; exit }
        i {
            if (i == 2) { if (col != list + 2 && col != list + 4) { bad = 1; exit } id = col }
            at = (i == 1) ? list + 2 : (i == 2) ? col : id + 2
            if (t == w[i + 1] && col == at) { i++; next }
            if (i > 2) { bad = 1; exit }
            i = 0
        }
        col == list && t == w[1] && !note { i = 1 }
        END { if (i == len) found++; exit !(!bad && found == 1 && ids == 1 && keys == 1) }'
}
probe_secret_scan() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    pc=$(get_content .pre-commit-config.yaml)
    [ -n "$pc" ] || { echo "$BAD|no .pre-commit-config.yaml (not on the aligned mechanism)"; return; }
    gaps=""
    printf '%s\n' "$pc" | secret_hook_ok || gaps="$gaps; pre-push hook secret-scan-push missing or changed"
    mk=$(makefile_blob)
    cs=$(printf '%s\n' "$mk" | sed -n 's/^COMMIT_STEPS[[:space:]]*[:?+]*=[[:space:]]*//p' | head -1 | sed 's/#.*//')
    printf '%s' "$cs" | tr ' \t' '\n\n' | grep -qxF 'secret-scan-staged' || gaps="$gaps; COMMIT_STEPS missing secret-scan-staged (commit gate)"
    copy=$(get_content scripts/secret-scan.sh)
    if [ -z "$copy" ]; then gaps="$gaps; no scripts/secret-scan.sh"
    elif [ "$copy" != "$(cat "$root/scripts/secret-scan.sh")" ]; then gaps="$gaps; scripts/secret-scan.sh differs from shepherd's"; fi
    get_content .github/workflows/ci-branch.yml | grep -qE '^[^#]*secret-scan\.sh"? range ' || gaps="$gaps; ci-branch.yml has no PR scan"
    [ -z "$gaps" ] && echo "$OK|staged, push and PR scan" || echo "$BAD|${gaps#; }"
}

# SH-075: GitHub push protection, the only stop for `git push --no-verify`. A repo whose
# plan does not offer it is listed with a reason in policy/default.yml.
probe_push_protection() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    st=$(gh api "repos/$r" --jq '.security_and_analysis.secret_scanning_push_protection.status // "unknown"' 2>/dev/null)
    [ "$st" = enabled ] && { echo "$OK|"; return; }
    why=$(awk -v r="$r" '
        /^push_protection_exceptions:/ { on = 1; next }
        /^[^[:space:]#]/ { on = 0 }
        on && /^[[:space:]]*- repo:/ { hit = ($3 == r); next }
        on && hit && /^[[:space:]]*reason:/ { sub(/^[[:space:]]*reason:[[:space:]]*/, ""); print; exit }' "$root/policy/default.yml" 2>/dev/null)
    if [ -n "$why" ]; then echo "$WARN|exception: $why"
    elif [ "$st" = disabled ]; then echo "$BAD|GitHub push protection is off"
    else echo "$NA|push protection state not visible (needs admin)"; fi
}

probe_test_affected() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    c=$(makefile_blob)
    [ -n "$c" ] || { echo "$BAD|Makefile missing"; return; }
    rec=$(printf '%s\n' "$c" | awk '/^test-affected:/{f=1; print; next} f&&/^\t/{print; next} f&&/^[^\t]/{f=0}')
    [ -n "$rec" ] || { echo "$BAD|no test-affected target"; return; }
    if printf '%s\n' "$rec" | grep -qE 'scripts/|\.sh'; then echo "$OK|diff-aware (script)"
    elif printf '%s\n' "$rec" | grep -qiE 'test-updates|affected|changed'; then echo "$OK|diff-aware"
    else
        dep=$(printf '%s\n' "$rec" | head -1 | sed 's/test-affected:[[:space:]]*//')
        echo "$WARN|identity alias → ${dep:-none} (contract-permitted when no module graph)"
    fi
}

# SH-063: the Makefile exposes a REAL (non-stub) verify-changelog target AND
# CHANGELOG.md documents the current version per semantics A — a stamped
# `## [v<VERSION>]` (or `## [<VERSION>]`) heading OR a non-empty
# `## [Unreleased]` section. Version from ./VERSION, falling back to
# package.json's .version.
probe_changelog() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    c=$(makefile_blob)
    [ -n "$c" ] || { echo "$BAD|Makefile missing"; return; }
    if ! printf '%s\n' "$c" | grep -qE '^verify-changelog:'; then
        echo "$BAD|no real verify-changelog target"; return
    fi
    rec=$(printf '%s\n' "$c" | awk '/^verify-changelog:/{f=1; print; next} f&&/^\t/{print; next} f&&/^[^\t]/{f=0}')
    if printf '%s\n' "$rec" | grep -qi 'stub'; then
        echo "$BAD|no real verify-changelog target"; return
    fi
    version=$(get_content VERSION | tr -d '[:space:]')
    if [ -z "$version" ]; then
        pkg=$(get_content package.json)
        version=$(printf '%s\n' "$pkg" | sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
    fi
    [ -n "$version" ] || { echo "$NA|no version source"; return; }
    cl=$(get_content CHANGELOG.md)
    [ -n "$cl" ] || { echo "$BAD|CHANGELOG.md missing"; return; }
    if printf '%s\n' "$cl" | grep -Fq "## [v${version}]" || printf '%s\n' "$cl" | grep -Fq "## [${version}]"; then
        echo "$OK|up to date ($version)"; return
    fi
    unreleased_body=$(printf '%s\n' "$cl" | awk '
        /^## \[Unreleased\]/ { in_block = 1; next }
        in_block && /^## / { exit }
        in_block { print }
    ')
    has_content=$(printf '%s\n' "$unreleased_body" | awk '
        /^[[:space:]]*$/ { next }
        /^#{1,3}[[:space:]]/ { next }
        { found = 1 }
        END { print found + 0 }
    ')
    if [ "$has_content" = "1" ]; then
        echo "$OK|up to date ($version)"
    else
        echo "$BAD|CHANGELOG has no entry for $version (no stamped heading, empty Unreleased)"
    fi
}

# SH-059 follow-up: is main in sync with dev (i.e. promoted)? Informational —
# dev legitimately leads main between releases (main is CI-promoted-only), so a
# lag is ⚠️, never ❌, and does NOT feed the verdict (see add_info).
probe_main_sync() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    cmp=$(gh api "repos/$r/compare/main...dev" --jq '.status + " " + (.ahead_by|tostring) + " " + (.behind_by|tostring)' 2>/dev/null)
    [ -n "$cmp" ] || { echo "$NA|no main/dev to compare"; return; }
    set -- $cmp
    status=$1; ahead=$2; behind=$3
    case "$status" in
        identical)          echo "$OK|dev == main (promoted)" ;;
        ahead)              echo "$WARN|dev +$ahead unpromoted (normal between releases)" ;;
        behind)             echo "$WARN|main +$behind ahead of dev" ;;
        diverged)           echo "$WARN|diverged (dev +$ahead / main +$behind)" ;;
        *)                  echo "$NA|$status" ;;
    esac
}

# SH-061: open Dependabot / automated dependency-fix PRs. Dependabot auto-merges
# dependency bumps into dev on its own schedule, and a stale or failing one left
# open (e.g. a breaking major bump) silently blocks convergence and re-drifts
# dev==main. Surface any open dependency PR as a ⚠️ (verdict-affecting) so
# "FULLY ARMED" stays an honest "nothing dependency-related is pending review".
# Matches Dependabot by author or head branch, and automated dependency-fix bots
# by title.
probe_dep_prs() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    nums=$(gh pr list -R "$r" --state open --limit 100 \
        --json number,author,headRefName,title \
        --jq '.[]
          | select(
              ((.author.login // "") == "dependabot[bot]")
              or ((.headRefName // "") | test("^dependabot/"))
              or ((.title // "") | test("automated dependency fix"; "i"))
            )
          | .number' 2>/dev/null)
    rc=$?
    [ "$rc" = 0 ] || { echo "$NA|pr list not accessible"; return; }
    [ -n "$nums" ] || { echo "$OK|none open"; return; }
    n=$(printf '%s\n' "$nums" | grep -c .)
    list=$(printf '%s\n' "$nums" | sed 's/^/#/' | tr '\n' ',' | sed 's/,$//')
    echo "$WARN|$n open dependency PR(s): $list (review/merge or close)"
}

run_concl() { # workflow-file
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    case " $wfs " in *" $1 "*) : ;; *) echo "$NA|absent"; return ;; esac
    # SH-067: distinguish an API failure (rc!=0 — scope/rate-limit/transient)
    # from a genuine "no runs yet" (rc=0, empty). A failure is never retried
    # into looking like "no runs"; an empty-with-rc-0 result gets ONE retry to
    # absorb an eventual-consistency blip before concluding "no runs".
    c=$(gh run list -R "$r" --workflow "$1" -L 1 --json conclusion,status --jq '.[0].conclusion // .[0].status' 2>/dev/null); rc=$?
    if [ "$rc" != 0 ]; then echo "$NA|run list not accessible"; return; fi
    if [ -z "$c" ]; then
        c=$(gh run list -R "$r" --workflow "$1" -L 1 --json conclusion,status --jq '.[0].conclusion // .[0].status' 2>/dev/null)
    fi
    case "$c" in
        success)                                      echo "$OK|" ;;
        "")                                           echo "$NA|no runs" ;;
        failure|cancelled|timed_out|startup_failure)  echo "$BAD|last run: $c" ;;
        *)                                            echo "$WARN|$c" ;;
    esac
}

# SH-060: negative test for stale/legacy wiring. A repo is RED if it still
# carries an approach the fleet has retired: the monolithic `release.yml`
# promote workflow (superseded by ci-release.yml), or a pre-push hook still
# bound to the heavy `make check*` tier (superseded by `make hook-push`). This
# catches configs that LOOK armed (hook-push present) but left dead legacy
# wiring behind.
probe_legacy() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    bad=""
    case " $wfs " in *" release.yml "*) bad="$bad legacy-release.yml" ;; esac
    pc=$(get_content .pre-commit-config.yaml)
    gh2=$(get_content .githooks/pre-push)
    hk=$(get_content .husky/pre-push)
    # An `entry:`/script line invoking the heavy `make check*` tier as a hook —
    # not a comment (comments start with #, not `entry:`). hook-push is the only
    # permitted push-tier invocation.
    if printf '%s\n' "$pc" | grep -E '^[[:space:]]*entry:' | grep -qE 'make[[:space:]]+check(-smart(-strict)?|-full)?\b'; then
        bad="$bad make-check-prepush-hook"
    fi
    if printf '%s\n' "$gh2$hk" | grep -E '^[[:space:]]*[^#]*make[[:space:]]+check' | grep -qvE 'hook-push'; then
        bad="$bad make-check-in-hook-script"
    fi
    [ -z "$bad" ] && echo "$OK|no stale wiring" || echo "$BAD|stale:$bad"
}

# SH-060: actual secret scan — "0 secrets in the codebase". Runs shepherd's
# secret-scan.sh over the repo's local checkout (full history, honoring the repo's
# .gitleaks.toml allowlist). Local-only: needs the sibling checkout and the scanner, so
# it SKIPs in offline/CI mode. Documentation placeholders must be sanitized AND
# allowlisted so this stays clean and honest (never masks a real leak wholesale).
probe_gitleaks_clean() {
    [ "$offline" = 0 ] || { echo "$SKIP|"; return; }
    _name=${r#*/}; _dir="$root/../$_name"
    [ -d "$_dir/.git" ] || { echo "$NA|no local checkout ($_name)"; return; }
    _log=$(cd "$_dir" && "$root/scripts/secret-scan.sh" full 2>&1); _rc=$?
    case "$_rc" in
        0) echo "$OK|0 secrets (history; honors .gitleaks.toml)" ;;
        1) echo "$BAD|$(printf '%s\n' "$_log" | sed -n 's/^secret-scan: \([0-9]* finding(s)\).*/\1/p') — run scripts/secret-scan.sh full in $_dir" ;;
        *) echo "$NA|$(printf '%s\n' "$_log" | tail -1)" ;;
    esac
}

# SH-060: branch-protection governance via GitHub **rulesets** (the fleet uses
# rulesets, not classic branch protection). Baseline: BOTH dev and main have an
# active branch ruleset blocking deletion + non-fast-forward (force-push) and
# requiring a status check; dev additionally has a pull_request rule. main stays
# push-able by promote because the promoted commit already carries the green
# required check. Needs repo-admin to read rulesets; degrades to ❔ otherwise.
probe_branch_protection() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    command -v jq >/dev/null 2>&1 || { echo "$NA|jq not installed"; return; }
    rs=$(gh api "repos/$r/rulesets" 2>/dev/null)
    [ -n "$rs" ] || { echo "$NA|rulesets API not accessible (needs admin)"; return; }
    ids=$(printf '%s' "$rs" | jq -r '.[] | select(.target=="branch" and .enforcement=="active") | .id' 2>/dev/null)
    [ -n "$ids" ] || { echo "$BAD|no active branch rulesets"; return; }
    dev_rules=""; main_rules=""
    for _id in $ids; do
        one=$(gh api "repos/$r/rulesets/$_id" 2>/dev/null)
        inc=$(printf '%s' "$one" | jq -r '.conditions.ref_name.include[]?' 2>/dev/null | tr '\n' ' ')
        types=$(printf '%s' "$one" | jq -r '.rules[].type' 2>/dev/null | tr '\n' ' ')
        # default branch is dev across the fleet, so ~DEFAULT covers dev.
        case " $inc " in *" refs/heads/dev "*|*" ~DEFAULT "*) dev_rules="$dev_rules $types" ;; esac
        case " $inc " in *" refs/heads/main "*|*" ~ALL "*)     main_rules="$main_rules $types" ;; esac
    done
    bad=""
    for _need in deletion non_fast_forward required_status_checks; do
        case " $dev_rules "  in *" $_need "*) : ;; *) bad="$bad dev:$_need" ;; esac
        case " $main_rules " in *" $_need "*) : ;; *) bad="$bad main:$_need" ;; esac
    done
    case " $dev_rules " in *" pull_request "*) : ;; *) bad="$bad dev:pull_request" ;; esac
    [ -z "$bad" ] && echo "$OK|dev+main rulesets (del/ff/checks; dev PR)" || echo "$BAD|missing:$bad"
}

# SH-068: fleet script-naming convention. Every scripts/**/*.{sh,py} must name
# its operational category: verify-* / lint-* / *-status / *-verify / *-check
# (a basename carrying none of verify/check/status/lint is not subject). Exempt:
# scripts/lib/**, underscore helpers, and scripts/.naming-allowlist entries.
# WARN-FIRST (R1): wired via add_info at the call site, so a violation is
# informational — it renders ⚠️/ℹ️ but never feeds the verdict. Full contract:
# docs/specs/script-naming-contract.md.
probe_script_naming() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    # No scripts/ directory → nothing to violate (not an unknown).
    gh api "repos/$r/contents/scripts?ref=$ref" --jq '.[].name' >/dev/null 2>&1 \
        || { echo "$OK|no scripts/"; return; }
    allow=$(get_content scripts/.naming-allowlist | awk 'NF && $1 !~ /^#/ { print $1 }')
    files=$(gh api "repos/$r/git/trees/$ref?recursive=1" \
        --jq '.tree[]? | select(.type=="blob") | .path' 2>/dev/null \
        | grep -E '^scripts/.*\.(sh|py)$' \
        | grep -Ev '/lib/' \
        | grep -Ev '/_[^/]+\.(sh|py)$')
    violations=""
    for f in $files; do
        base=${f##*/}
        printf '%s\n' "$allow" | grep -Fxq "$base" && continue
        case "$base" in
            verify-*.sh|verify-*.py)   continue ;;
            lint-*.sh|lint-*.py)       continue ;;
            *-status.sh|*-status.py)   continue ;;
            *-verify.sh|*-verify.py)   continue ;;
            *-check.sh|*-check.py)     continue ;;
            *verify*|*check*|*status*|*lint*) violations="$violations $f" ;;
            *) continue ;;
        esac
    done
    if [ -z "$violations" ]; then echo "$OK|"
    else
        n=$(printf '%s' "$violations" | wc -w | tr -d ' ')
        echo "$WARN|$n script(s) violate naming:$violations"
    fi
}

# ---- fleet-health probes (SH-062) -------------------------------------------
# A repo can be fully armed yet carry an unaddressed backlog: open needs-human
# escalations, or open dependency / secret / code-scanning alerts. These probes
# surface that backlog and feed the SEPARATE HEALTH verdict (via add_health), so
# "FULLY ARMED" can't mask an unhealthy fleet. All read-only. The alert APIs
# 403 without the right token scope and 404 when a scanner is disabled — both
# render ❔ (can't tell ≠ a gap), never a false ❌.

# Open needs-human issues. An open escalation is the bot working correctly (⚠️,
# pending human); only a STALE one (open > 7 days) is a real problem (❌ — the
# human stopped triaging). Staleness uses a GNU `date` cutoff + lexical ISO-8601
# compare; if `date -d` is unavailable the cutoff is empty and nothing is flagged
# stale (safe degrade to ⚠️).
probe_needs_human() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    lines=$(gh issue list -R "$r" --label needs-human --state open --limit 100 \
        --json number,createdAt --jq '.[] | "\(.number) \(.createdAt)"' 2>/dev/null); rc=$?
    [ "$rc" = 0 ] || { echo "$NA|issue list not accessible"; return; }
    [ -n "$lines" ] || { echo "$OK|none open"; return; }
    count=$(printf '%s\n' "$lines" | grep -c .)
    all=$(printf '%s\n' "$lines" | awk '{printf "#%s,", $1}' | sed 's/,$//')
    cutoff=$(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)
    stale=$(printf '%s\n' "$lines" | awk -v c="$cutoff" 'c!="" && $2<c {printf "#%s,", $1}' | sed 's/,$//')
    if [ -n "$stale" ]; then echo "$BAD|$count open, stale >7d: $stale (triage)"
    else echo "$WARN|$count open: $all (pending human)"; fi
}

# Open Dependabot alerts by severity. HIGH/CRITICAL ⇒ ❌ (mirrors the §12 default
# scan scope); MEDIUM/LOW only ⇒ ⚠️.
probe_dep_alerts() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    sev=$(gh api "repos/$r/dependabot/alerts?state=open&per_page=100" \
        --jq '.[].security_advisory.severity' 2>/dev/null); rc=$?
    [ "$rc" = 0 ] || { echo "$NA|alerts API not accessible (scope or disabled)"; return; }
    [ -n "$sev" ] || { echo "$OK|0 open"; return; }
    total=$(printf '%s\n' "$sev" | grep -c .)
    crit=$(printf '%s\n' "$sev" | grep -icE '^(critical|high)$')
    if [ "$crit" -gt 0 ]; then echo "$BAD|$total open ($crit HIGH+CRITICAL)"
    else echo "$WARN|$total open (MEDIUM/LOW)"; fi
}

# Open secret-scanning alerts. A committed credential is worst-case regardless of
# any nominal severity, so ANY open alert ⇒ ❌ (drives HEALTH → UNHEALTHY).
probe_secret_alerts() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    nums=$(gh api "repos/$r/secret-scanning/alerts?state=open&per_page=100" \
        --jq '.[].number' 2>/dev/null); rc=$?
    [ "$rc" = 0 ] || { echo "$NA|secret scanning not accessible (scope or disabled)"; return; }
    [ -n "$nums" ] || { echo "$OK|0 open"; return; }
    n=$(printf '%s\n' "$nums" | grep -c .)
    echo "$BAD|$n open secret alert(s) — rotate + revoke"
}

# Open code-scanning (CodeQL/SAST) alerts by security severity. HIGH/CRITICAL ⇒
# ❌; other (medium/low/unrated) ⇒ ⚠️.
probe_code_alerts() {
    [ "$GH" = 1 ] || { echo "$SKIP|"; return; }
    [ "$reachable" = 1 ] || { echo "$NA|unreachable"; return; }
    lvl=$(gh api "repos/$r/code-scanning/alerts?state=open&per_page=100" \
        --jq '.[].rule.security_severity_level' 2>/dev/null); rc=$?
    [ "$rc" = 0 ] || { echo "$NA|code scanning not accessible (scope or disabled)"; return; }
    [ -n "$lvl" ] || { echo "$OK|0 open"; return; }
    total=$(printf '%s\n' "$lvl" | grep -c .)
    crit=$(printf '%s\n' "$lvl" | grep -icE '^(critical|high)$')
    if [ "$crit" -gt 0 ]; then echo "$BAD|$total open ($crit high/critical)"
    else echo "$WARN|$total open (medium/low/unrated)"; fi
}

# ---- per-repo loop ----------------------------------------------------------
for r in $repos; do
    total=$((total + 1))
    rbad=0; rwarn=0; rhbad=0; rhwarn=0
    unset mkblob 2>/dev/null || true

    def="dev"; topics=""; reachable=1; wfs=""
    if [ "$GH" = 1 ]; then
        def=$(gh repo view "$r" --json defaultBranchRef --jq '.defaultBranchRef.name' 2>/dev/null)
        if [ -z "$def" ]; then reachable=0; def=""; fi
        topics=$(gh repo view "$r" --json repositoryTopics --jq '.repositoryTopics[].name' 2>/dev/null)
        ref=${def:-dev}
        # Space-separated so `case " $wfs " in *" name "*` membership tests work.
        [ "$reachable" = 1 ] && wfs=$(gh api "repos/$r/contents/.github/workflows?ref=$ref" --jq '.[].name' 2>/dev/null | tr '\n' ' ')
    else
        ref="dev"
    fi

    # Arming matrix row
    ROW="| \`$r\` |"
    add "Topic"        "$(probe_topic)"
    add "Config"       "$(probe_file .shepherd.yml)"
    add "Dependabot"   "$(probe_file .github/dependabot.yml)"
    add "Makefile"     "$(probe_file Makefile)"
    add "Caller"       "$(probe_caller)"
    add "Gates"        "$(probe_gates)"
    add "Secret"       "$(probe_secret)"
    add "dry_run"      "$(probe_dry_run)"
    add "Pin"          "$(probe_pin)"
    printf '%s\n' "$ROW" >>"$armbuf"

    # Best-practice matrix row
    ROW="| \`$r\` |"
    add "default=dev"   "$(probe_default_dev)"
    add "dev+main"      "$(probe_branches)"
    add "9 targets"     "$(probe_make_targets)"
    add "schema v1"     "$(probe_schema_v1)"
    add "dependabot"    "$(probe_file .github/dependabot.yml)"
    add "ci-tiered"     "$(probe_ci_tiered)"
    add "shepherd"      "$(probe_caller)"
    add "gates"         "$(probe_gates)"
    add "SHA-pin"       "$(probe_sha_pin)"
    add "pre-commit"    "$(probe_precommit)"
    add "pre-push"      "$(probe_prepush)"
    add "test-affected" "$(probe_test_affected)"
    add "secret-scan"   "$(probe_secret_scan)"
    add "changelog"     "$(probe_changelog)"
    add "no-legacy"     "$(probe_legacy)"
    add "gitleaks=0"    "$(probe_gitleaks_clean)"
    add "branch-prot"   "$(probe_branch_protection)"
    # SH-075: a documented exception is shown but does not feed the verdict.
    pushprot=$(probe_push_protection)
    case "$pushprot" in
        *"|exception: "*) add_info "push-prot" "$pushprot" ;;
        *)                add      "push-prot" "$pushprot" ;;
    esac
    # SH-068: warn-first — add_info, so a naming violation is informational and
    # never feeds the arming verdict (R1). Promotion is a later story.
    add_info "script-naming" "$(probe_script_naming)"
    printf '%s\n' "$ROW" >>"$bpbuf"

    # Pipeline-health row
    ROW="| \`$r\` |"
    # SH-067: the hub dogfoods via bump.yml — it has no shepherd.yml caller
    # (404). Managed repos keep probing their shepherd.yml caller.
    if [ "$r" = "$hub" ]; then add "shepherd cron" "$(run_concl bump.yml)"
    else                       add "shepherd cron" "$(run_concl shepherd.yml)"; fi
    add "ci-branch"     "$(run_concl ci-branch.yml)"
    add "ci-patch"      "$(run_concl ci-patch.yml)"
    add "ci-release"    "$(run_concl ci-release.yml)"
    add "ci-nightly"    "$(run_concl ci-nightly.yml)"
    add "dep-prs"       "$(probe_dep_prs)"
    add_info "dev==main" "$(probe_main_sync)"
    printf '%s\n' "$ROW" >>"$pipebuf"

    # Fleet-health row (SH-062) — separate axis, separate tally.
    ROW="| \`$r\` |"
    add_health "needs-human"   "$(probe_needs_human)"
    add_health "dep-alerts"    "$(probe_dep_alerts)"
    add_health "secret-alerts" "$(probe_secret_alerts)"
    add_health "code-alerts"   "$(probe_code_alerts)"
    printf '%s\n' "$ROW" >>"$healthbuf"

    if [ "$GH" = 1 ]; then
        if [ "$rbad" = 0 ] && [ "$rwarn" = 0 ]; then
            n_fully=$((n_fully + 1)); say "  $r  armed $OK  pipelines $OK"
        else
            say "  $r  DRIFT ($rbad gaps, $rwarn warnings)"
        fi
        if [ "$rhbad" = 0 ] && [ "$rhwarn" = 0 ]; then say "  $r  health $OK"
        else say "  $r  health: $rhbad critical, $rhwarn pending"; fi
    else
        say "  $r  (offline — skipped)"
    fi
done

# ---- verdict ----------------------------------------------------------------
if [ "$GH" = 0 ]; then
    verdict="INCONCLUSIVE — offline mode, live checks skipped ($n_skip cells)"
elif [ "$total" = 0 ]; then
    verdict="INCONCLUSIVE — no repositories parsed"
elif [ "$n_bad" = 0 ] && [ "$n_warn" = 0 ]; then
    verdict="FULLY ARMED — all $total repos armed, all pipelines green"
else
    verdict="DRIFT DETECTED — $n_fully of $total fully armed ($n_bad gaps, $n_warn warnings)"
fi
say "VERDICT — $verdict"

# ---- health verdict (SH-062) — independent of the arming verdict above ------
if [ "$GH" = 0 ]; then
    health_verdict="INCONCLUSIVE — offline mode, live health checks skipped"
elif [ "$total" = 0 ]; then
    health_verdict="INCONCLUSIVE — no repositories parsed"
elif [ "$h_bad" = 0 ] && [ "$h_warn" = 0 ]; then
    health_verdict="HEALTHY — no open escalations, alerts, or secrets across $total repos"
elif [ "$h_bad" = 0 ]; then
    health_verdict="BACKLOG PENDING — $h_warn item(s) awaiting review (open needs-human / MEDIUM+LOW alerts)"
else
    health_verdict="UNHEALTHY — $h_bad critical ($h_warn more pending): HIGH/CRITICAL alert, open secret, or stale escalation"
fi
say "HEALTH  — $health_verdict"

# ---- render report ----------------------------------------------------------
mkdir -p "$(dirname "$out")" 2>/dev/null || true
{
    echo "# Fleet audit — $today"
    echo
    echo "Generated by \`scripts/fleet-audit.sh\` (SH-057). Registry: \`$(printf '%s' "$fleet" | sed "s#^$root/##")\`."
    if [ "$GH" = 1 ]; then echo "Mode: **live** (\`gh\` authenticated)."; else echo "Mode: **offline** — live cells skipped; run with \`gh\` authenticated for a real verdict."; fi
    echo
    echo "## Verdict"
    echo
    echo "**VERDICT:** $verdict"
    echo
    echo "**HEALTH:** $health_verdict"
    echo
    echo "Legend: ✅ conformant · ⚠️ partial / contract-permitted alias · ❌ missing or violating · ⏭ not checked (offline) · ❔ unreachable / no access · — N/A by design (hub cell that cannot structurally apply)."
    echo

    if [ "$total" = 0 ]; then
        echo "_No repositories parsed from the Active table of \`$fleet\`._"
        echo
    fi

    echo "## Arming matrix"
    echo
    echo "Is every listed repo actually armed? (2026-11-28 workflow.)"
    echo
    echo "| Repo | Topic | Config | Dependabot | Makefile | Caller | Gates | Secret | dry_run | Pin |"
    echo "|---|---|---|---|---|---|---|---|---|---|"
    cat "$armbuf"
    echo

    echo "## Best-practice conformance matrix"
    echo
    echo "The 17 fleet-contract checks (SH-060 workflow; incl. hub self-audit, negative legacy test, gitleaks=0, branch protection, push protection, changelog), plus a warn-first \`script-naming\` column (SH-068, informational — does not feed the verdict)."
    echo
    echo "| Repo | default=dev | dev+main | 9 targets | schema v1 | dependabot | ci-tiered | shepherd | gates | SHA-pin | pre-commit | pre-push | test-affected | secret-scan | changelog | no-legacy | gitleaks=0 | branch-prot | push-prot | script-naming |"
    echo "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"
    cat "$bpbuf"
    echo

    echo "## Pipeline health"
    echo
    echo "Last conclusion of each repo's shepherd cron and ci-* tiers, plus any open dependency PRs. All green with no open dependency PRs is the bar."
    echo
    echo "| Repo | shepherd cron | ci-branch | ci-patch | ci-release | ci-nightly | dep-prs | dev==main |"
    echo "|---|---|---|---|---|---|---|---|"
    cat "$pipebuf"
    echo

    echo "## Fleet health"
    echo
    echo "Open escalations and the security backlog — the fleet's health in its own"
    echo "terms (SH-062), an axis independent of arming. Feeds the \`HEALTH\` verdict, not"
    echo "\`VERDICT\`. \`HEALTHY\` only when every cell is ✅."
    echo
    echo "| Repo | needs-human | dep-alerts | secret-alerts | code-alerts |"
    echo "|---|---|---|---|---|"
    cat "$healthbuf"
    echo

    echo "## Findings"
    echo
    if [ -s "$findbuf" ]; then
        echo "Ranked most-severe first. ❌ = gap, ⚠️ = warning, ℹ️ = informational (does not affect the verdict)."
        echo
        sort -t"$TAB" -k1,1 "$findbuf" | while IFS="$TAB" read -r sev repo col note; do
            mark="❌"; [ "$sev" = 2 ] && mark="⚠️"; [ "$sev" = 3 ] && mark="ℹ️"
            # shellcheck disable=SC2016  # literal backticks + %s format, not expansion
            printf -- '- %s **%s** · `%s` — %s\n' "$mark" "$col" "$repo" "$note"
        done
    elif [ "$GH" = 0 ]; then
        echo "_None recorded — offline run (procedure validated, no live state inspected)._"
    else
        echo "_None — every checked cell is conformant._"
    fi
    echo

    echo "## Appendix — method"
    echo
    echo "Each check and how it is probed (all read-only):"
    echo
    echo "- **Topic** — \`gh repo view --json repositoryTopics\`; opt-in requires the repo be listed here AND carry \`shepherd-managed\` (DESIGN §2)."
    echo "- **Config / Dependabot / Makefile / Caller / Gates** — \`gh api repos/<r>/contents/<path>?ref=<default>\`."
    echo "- **Secret** — \`gh secret list\`; needs admin on the repo, else ❔."
    echo "- **dry_run** — \`dry_run: true\` in \`.shepherd.yml\` ⇒ ⚠️ (reporting-only)."
    echo "- **Pin** — \`reusable-shepherd.yml@<sha>\` in the caller; compared to the newest local shepherd tag ($latest_tag). Mutable (non-40-hex) ref ⇒ ❌; behind-latest ⇒ ⚠️."
    echo "- **Hub row (SH-067)** — \`bboortz/shepherd\` *is* the reusable workflow, not a caller: **Caller**/**Gates** assert the hub's own authoritative artifacts (\`reusable-shepherd.yml\`/\`reusable-shepherd-gates.yml\` presence, ✅/❌ — never a blanket unknown); **Pin**/**Secret** render \`—\` (N/A by design — the hub structurally has no caller to pin and no managed-repo secret to check), tallied exactly like ❔ (never a gap)."
    echo "- **default=dev / dev+main** — \`gh repo view --json defaultBranchRef\` + \`gh api .../branches/{dev,main}\`."
    echo "- **9 targets** — Makefile (+ \`mk/ci.mk\` when included) exposes build, test, test-affected, smoke, release-artifacts, ci-branch, ci-patch, ci-release, ci-nightly."
    echo "- **schema v1** — \`.shepherd.yml\` has version, risk, build, test, auto_merge."
    echo "- **ci-tiered** — ci-branch.yml + ci-patch.yml + ci-release.yml present."
    echo "- **SHA-pin** — every \`uses:\` in \`.github/workflows/*\` is a 40-hex SHA or a local \`./\` ref. Composite actions under \`.github/actions/**\` are NOT deep-scanned here — \`shepherd-bump --verify-sha-pin\` is the authoritative check."
    echo "- **pre-commit** (SH-065) — a pre-commit hook on the thin \`make hook-commit\` tier (<=15s) via \`.githooks/pre-commit\`, \`.husky/pre-commit\`, or \`.pre-commit-config.yaml\`, with COMMIT_STEPS carrying mandatory \`secret-scan-staged\` and no heavy type/test*/build/check-docs/verify-chain tokens. Mirrors \`shepherd-bump --verify-precommit\`."
    echo "- **pre-push** — a pre-push hook on the fast \`make hook-push\` tier (<=20s; homelab/HL-004 model) via \`.githooks/pre-push\`, \`.husky/pre-push\`, or \`.pre-commit-config.yaml\`. A hook still on heavy \`make check\`/\`check-smart*\` is flagged (over the push-tier budget)."
    echo "- **secret-scan** (SH-059, SH-065, SH-075) — \`secret-scan-staged\` in COMMIT_STEPS, the pre-push hook \`secret-scan-push\` exactly as in the template, a \`secret-scan.sh range\` step in \`ci-branch.yml\`, and \`scripts/secret-scan.sh\` identical to shepherd's. \`shepherd-bump --verify-secret-scan\` additionally proves the push gate with a fake secret."
    echo "- **push-prot** (SH-075) — GitHub push protection from \`security_and_analysis\`. ❌ when off. A repo listed under \`push_protection_exceptions\` in \`policy/default.yml\` renders ⚠️ with its reason and does not feed the verdict."
    echo "- **changelog** (SH-063) — Makefile exposes a non-stub \`verify-changelog\` target AND \`CHANGELOG.md\` documents the current version (stamped \`## [v<VERSION>]\`/\`## [<VERSION>]\` heading OR a non-empty \`## [Unreleased]\` section). Version from \`VERSION\` or \`package.json\`. ❌ on a stub/missing target, a missing CHANGELOG, or an undocumented version."
    echo "- **test-affected** — the Makefile recipe is diff-aware (script / changed-file selection) vs an identity alias (⚠️, contract-permitted when a repo has no module graph)."
    echo "- **no-legacy** (SH-060) — NEGATIVE test: ❌ if the repo still carries a retired approach — a monolithic \`release.yml\` promote workflow, or a pre-push hook still bound to the heavy \`make check*\` tier (dead or live). hook-push is the only permitted push-tier invocation."
    echo "- **gitleaks=0** (SH-060) — \`scripts/secret-scan.sh full\` over the local checkout (all history, honoring the repo's \`.gitleaks.toml\` allowlist). ❌ on any finding. Local-only: ⏭ offline / ❔ when no sibling checkout or gitleaks is absent."
    echo "- **branch-prot** (SH-060) — \`gh api repos/<r>/rulesets\` (the fleet uses rulesets, not classic protection). Baseline: active \`dev\` + \`main\` branch rulesets each blocking deletion + non-fast-forward and requiring a status check; \`dev\` also has a pull_request rule. main stays push-able by promote (the promoted commit already carries the green check). ❔ without repo-admin."
    echo "- **script-naming** (SH-068) — \`gh api repos/<r>/git/trees/<default>?recursive=1\` lists every \`scripts/**/*.{sh,py}\`; each basename must be \`verify-*\` / \`lint-*\` or end \`-status\`/\`-verify\`/\`-check\` (a name carrying none of those words is not subject). Exempt: \`scripts/lib/**\`, underscore helpers, and \`scripts/.naming-allowlist\` entries; no \`scripts/\` dir ⇒ ✅. **Warn-first (R1):** appended via \`add_info\`, so a violation renders ⚠️ in the matrix and ℹ️ under Findings but does NOT feed the verdict — promotion to a gap is a later story. Authoritative rule: \`docs/specs/script-naming-contract.md\`. Per-spoke gate: \`templates/scripts/verify-script-naming.sh\`."
    echo "- **Pipeline health** — \`gh run list --workflow <wf> -L 1\` conclusion. SH-067: an API failure (rc!=0 — scope/rate-limit/transient) renders ❔ \`run list not accessible\`, distinct from a genuine empty result (which gets one retry before concluding ❔ \`no runs\`) — a transient blip never reads as a permanent gap."
    echo "- **shepherd cron (SH-067)** — managed repos probe the \`shepherd.yml\` caller's last run; the hub has no such caller and instead probes its own dogfood workflow, \`bump.yml\`."
    echo "- **needs-human** (SH-062) — \`gh issue list --label needs-human --state open\`. An open escalation is the bot working correctly ⇒ ⚠️ (pending human, lists issue numbers); one open > 7 days ⇒ ❌ (un-triaged). ✅ when none open."
    echo "- **dep-alerts** (SH-062) — \`gh api repos/<r>/dependabot/alerts?state=open\` by \`security_advisory.severity\`. ≥1 HIGH/CRITICAL ⇒ ❌ (mirrors the §12 default scan scope); MEDIUM/LOW only ⇒ ⚠️; ✅ when 0."
    echo "- **secret-alerts** (SH-062) — \`gh api repos/<r>/secret-scanning/alerts?state=open\`. ANY open ⇒ ❌ (a committed credential is worst-case); ✅ when 0. Complements \`gitleaks=0\` (which is local history + the repo's own allowlist)."
    echo "- **code-alerts** (SH-062) — \`gh api repos/<r>/code-scanning/alerts?state=open\` by \`rule.security_severity_level\`. ≥1 high/critical ⇒ ❌; other ⇒ ⚠️; ✅ when 0."
    echo "- **Health degradation** (SH-062) — the three alert APIs \`403\` without the right token scope and \`404\` when the scanner is disabled; BOTH render ❔ \`(scope or disabled)\`, never a false ❌. The \`HEALTH\` verdict (\`HEALTHY\` / \`BACKLOG PENDING\` / \`UNHEALTHY\`) is derived from the health cells ONLY and never alters \`VERDICT\`."
    echo "- **dep-prs** (SH-061) — \`gh pr list --state open\` filtered to Dependabot (author \`dependabot[bot]\` or a \`dependabot/*\` head branch) and automated dependency-fix PRs (title matching \`automated dependency fix\`). ⚠️ (verdict-affecting) when any are open, listing the PR numbers — Dependabot auto-merges into \`dev\` on its own schedule and a stale/failing one left open blocks convergence; ✅ when none open."
    echo "- **dev==main** — \`gh api repos/<r>/compare/main...dev\`. ✅ identical (promoted); ⚠️ \`dev +N\` unpromoted (normal between releases — informational, does NOT affect the verdict)."
    echo
    echo "Overlap: Dependabot / shepherd caller / gates caller appear in both the arming"
    echo "and best-practice matrices by design — the two matrices are distinct lenses"
    echo "(is-it-armed vs does-it-follow-the-contract) folded from the two precursor audits."
    echo
    echo "**Not inspected:** managed repos' own non-shepherd CI (e.g. a repo's \`ci-nightly\`"
    echo "failing for its own reasons) is reported under pipeline health but triaging it"
    echo "belongs to that repo's owner / the SH-020 digest."
} > "$out"

say "wrote $out"
exit 0
