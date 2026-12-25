#!/bin/bash
# scan-covers.sh — did Trivy read every package of the PR's lockfiles? (SH-074)
#
# Trivy leaves out a lockfile it cannot decode and exits 0, which looks the same
# as "no findings". The scan must run with --list-all-pkgs --include-dev-deps.
#
# Usage:  scan-covers.sh <head-dir> <changed-files-list> <head-findings.json>
#
# Exit codes:
#   0  every locked name@version is in the scan's package list
#   2  at least one is missing, or a file is unreadable; details on stderr
#   4  usage / IO error

set -euo pipefail

if [ $# -ne 3 ] || [ ! -d "$1" ] || [ ! -f "$2" ] || [ ! -f "$3" ]; then
  echo "usage: $0 <head-dir> <changed-files-list> <head-findings.json>" >&2
  exit 4
fi
head=$1 files=$2 scan=$3

while IFS= read -r f; do
  case "$f" in package-lock.json|*/package-lock.json) ;; *) continue ;; esac
  # Matched per lockfile: the same package elsewhere in the repo does not count.
  missing=$(jq -rn --arg f "$f" --slurpfile l "$head/$f" --slurpfile s "$scan" '
    [$s[0].Results[]? | select(.Target == $f) | .Packages[]? | "\(.Name)@\(.Version)"] as $seen
    | [$l[0].packages | to_entries[] | select((.key | contains("node_modules/")) and .value.link != true)
       | "\(.value.name // (.key | sub("^.*node_modules/"; "")))@\(.value.version)"]
    | unique - $seen | .[]' 2>/dev/null) || { echo "$f or the scan result is unreadable" >&2; exit 2; }
  if [ -n "$missing" ]; then
    printf 'not in the scan of %s:\n%s\n' "$f" "$(printf '%s\n' "$missing" | head -10)" >&2
    exit 2
  fi
done < "$files"
