#!/bin/sh
# verify-script-naming.sh — SH-068 fleet script-naming convention gate.
#
# Fail if any scripts/**/*.{sh,py} violates the operational naming rule:
#   verify-*   dev-cycle gate (pre-push/CI; checks docs/code integrity)
#   lint-*     formatter / linter runner
#   *-status   interactive service probe (user-invoked; may hit a live service)
#   *-verify   post-deploy assertion (asserts a deployed service is healthy)
#   *-check    pre-change gate / timer (before a destructive op, or on a timer)
#
# A script whose basename contains none of verify/check/status/lint is not
# subject to the rule. Exempt: scripts/lib/**, underscore helpers
# (**/_*.{sh,py}), and basenames listed (one per line, # comments ok) in
# scripts/.naming-allowlist. Full contract: docs/specs/script-naming-contract.md.
#
# Usage: verify-script-naming.sh [--root DIR]   (default: the repo this lives in)
# Exit 0 = clean; 1 = one or more violations (listed on stderr).

set -eu

root=""
case "${1:-}" in
    --root) root=${2:?--root needs a dir} ;;
    -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
if [ -z "$root" ]; then
    here=$(cd "$(dirname "$0")" && pwd)
    root=$(cd "$here/.." && pwd)
fi
cd "$root"

[ -d scripts ] || { echo "verify-script-naming: no scripts/ — ok"; exit 0; }

allowlist=""
[ -f scripts/.naming-allowlist ] && \
    allowlist=$(awk 'NF && $1 !~ /^#/ { print $1 }' scripts/.naming-allowlist)

fail=0
for f in $(find scripts -type f \( -name '*.sh' -o -name '*.py' \) \
            | grep -Ev '^\./' \
            | grep -Ev '/lib/' \
            | grep -Ev '/_[^/]+\.(sh|py)$' \
            | sort); do
    base=${f##*/}
    printf '%s\n' "$allowlist" | grep -Fxq "$base" && continue
    case "$base" in
        verify-*.sh|verify-*.py)   continue ;;
        lint-*.sh|lint-*.py)       continue ;;
        *-status.sh|*-status.py)   continue ;;
        *-verify.sh|*-verify.py)   continue ;;
        *-check.sh|*-check.py)     continue ;;
        *verify*|*check*|*status*|*lint*)
            echo "verify-script-naming: $f — must be verify-*/lint-* or end -status/-verify/-check (.sh|.py)" >&2
            fail=1 ;;
    esac
done

if [ "$fail" = 0 ]; then
    echo "verify-script-naming: ok"
    exit 0
fi
echo "verify-script-naming: rename the above, or add the basename to scripts/.naming-allowlist with a reason" >&2
exit 1
