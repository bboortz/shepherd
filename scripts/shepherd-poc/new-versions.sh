#!/bin/bash
# new-versions.sh — list the package versions a PR newly installs (SH-074).
#
# gate.waiting-period must age what the PR really brings in, so this reads the
# lockfiles of both sides and never the agent's own description of its change.
# Anything it cannot account for is an error: the caller sends that to a human.
#
# npm itself checks that manifest and lockfile fit together, offline and without
# running scripts. A lockfile it would have to complete is refused.
#
# Only npm is supported, because regen-lockfile.sh produces nothing else.
#
# Usage:  new-versions.sh <base-dir> <head-dir> <changed-files-list>
#
# Prints one "npm<TAB>package<TAB>version" line per new version.
#
# Exit codes:
#   0  complete list on stdout (at least one line)
#   2  cannot be determined; reason on stderr
#   4  usage / IO error

set -euo pipefail

if [ $# -ne 3 ] || [ ! -d "$1" ] || [ ! -d "$2" ] || [ ! -f "$3" ]; then
  echo "usage: $0 <base-dir> <head-dir> <changed-files-list>" >&2
  exit 4
fi
base=$1 head=$2 files=$3
for tool in jq npm; do command -v "$tool" >/dev/null || { echo "$tool missing" >&2; exit 4; }; done

refuse() { echo "$1" >&2; exit 2; }

# Every package entry of a lockfile, whole, plus its name: from the entry itself
# (npm alias) or from its path. An alias must be one that some package asks for.
ENTRIES='def entries: [.packages | to_entries[] | select(.key | contains("node_modules/"))
  | (.key | sub("^.*node_modules/"; "")) as $p
  | .value + {name: (.value.name // $p), path: $p, alias: ((.value.name // $p) != $p)}] | unique;'

# The fields npm writes. npm also reads others, such as a second tarball URL.
KNOWN='["acceptDependencies","bin","bundleDependencies","cpu","dependencies","deprecated","dev","devDependencies","devOptional",
  "engines","extraneous","funding","hasInstallScript","hasShrinkwrap","inBundle","integrity","libc","license","name",
  "optional","optionalDependencies","os","peer","peerDependencies","peerDependenciesMeta","resolved","version","workspaces"]'

# Other types can survive into the lockfile, where scanners stop reading.
DEPENDENCY_TYPES='([.dependencies, .devDependencies, .optionalDependencies, .peerDependencies] | map(select(. != null))
    | all(type == "object" and all(.[]; type == "string")))
  and (.overrides | type | IN("null", "object")) and ([.overrides | .. | scalars | select(. != null)] | all(type == "string"))
  and ([.overrides | .. | arrays] == [])'

# A fix changes the version of a package the repo already uses. Prints a line for
# everything else: added, removed or replaced packages, open ranges, and versions
# the lockfile does not hold (npm 10 drops an optional dependency it cannot find).
BUMPS='
  def plain: capture("^(?<op>[~^]?)(?<v>[0-9]+\\.[0-9]+\\.[0-9]+)(?<pre>-[0-9A-Za-z.-]+)?$");
  def triple: split(".") | map(tonumber);
  # . is a locked version: does it meet a plain spec?
  def meets($spec): . as $have | ($spec | plain) as $s | ($s.v | triple) as $w
    | ($have == $s.v + ($s.pre // "")) or
      ($s.op != "" and ($have | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($have | triple) as $h
        | $h >= $w and (if $s.op == "~" then $h[:2] == $w[:2]
            elif $w[0] > 0 then $h[0] == $w[0] elif $w[1] > 0 then $h[:2] == $w[:2] else $h == $w end)));
  def leaves: [paths(strings) as $p | {key: ($p | tojson), value: getpath($p)}] | from_entries;
  $bm[0] as $b | $hm[0] as $h | ($bl[0] | entries) as $old | ($hl[0] | entries) as $new
  | (("dependencies", "devDependencies", "optionalDependencies", "peerDependencies") as $k
     | ($b[$k] // {}) as $x | ($h[$k] // {}) as $y
     | if ($x | keys) != ($y | keys) then "\($k) names other packages than the base branch" else
         $y | to_entries[] | .key as $n | .value as $s
         | $hl[0].packages["node_modules/" + $n] as $locked
         | if $k != "peerDependencies" and $locked == null then "\($n) is not in the lockfile"
           elif $locked != null and $locked.name != $bl[0].packages["node_modules/" + $n].name
             then "\($n) is another package in the lockfile"
           elif $k == "dependencies" and ($locked | .dev or .optional or .devOptional or .peer)
             then "\($n) is marked in the lockfile as not always installed"
           elif $x[$n] == $s then empty
           elif [$s | plain] == [] then "\($n) has the spec \($s | tojson), not a plain version"
           elif $locked != null and ($locked.version | meets($s) | not) then "\($n) is not locked at \($s)"
           else empty end
       end),
    (($b.overrides // {} | leaves) as $x | ($h.overrides // {} | leaves) as $y
     | if ($x | keys) - ($y | keys) != [] then "an override was removed"
       # With no value of its own, npm uses the range in the key as the version.
       elif $b.overrides != $h.overrides and ([$h.overrides | .. | select(type == "null" or . == {})] != []
           or any($h.overrides | .. | objects | to_entries[];
                  (.key | test("^.[^/]*(/[^@]*)?@")) and (.value | type == "object" and (has(".") | not))))
         then "an override has no version" else
         $y | to_entries[] | select($x[.key] != .value) | .value as $s
         | (.key | fromjson | map(select(. != ".")) | last | sub("(?<n>.)@.*$"; "\(.n)")) as $n
         | if [$s | plain] == [] then "override \($n) is \($s | tojson), not a plain version"
           elif any($old[]; .name == $n) | not then "override \($n) names a package the base branch does not use"
           elif any($new[]; .name == $n and (.version | meets($s))) | not then "override \($n) is not locked at \($s)"
           else empty end
       end)'

# npm ci must be able to install the lockfile exactly as it is.
npm_accepts() {
  local dir=$1 f
  for f in package.json package-lock.json; do
    [ -f "$dir/$f" ] && [ ! -L "$dir/$f" ] && jq -e -s 'length == 1' "$dir/$f" >/dev/null 2>&1 || return 1
  done
  (cd "$dir" && env -u GH_TOKEN -u GITHUB_TOKEN npm ci --dry-run --offline --ignore-scripts \
    --no-audit --no-fund --git=/bin/false) >/dev/null 2>&1
}

dirs=()
out=""
[ -s "$files" ] || refuse "the PR has no changed files"
while IFS= read -r f; do
  [ ! -L "$head/$f" ] || refuse "$f is a symlink"
  case "$f" in
    .shepherd-intent.json) ;;

    package.json|*/package.json)
      # Only dependency fields may differ, and in them only versions.
      rest='del(.dependencies, .devDependencies, .optionalDependencies, .peerDependencies, .overrides)'
      { a=$(jq -cS "$rest" "$base/$f") && b=$(jq -cS "$rest" "$head/$f"); } 2>/dev/null \
        || refuse "$f is not readable JSON on both sides"
      [ "$a" = "$b" ] || refuse "$f differs from the base branch in more than its dependencies"
      jq -e "$DEPENDENCY_TYPES" "$head/$f" >/dev/null || refuse "$f has a dependency field of the wrong type"
      why=$(jq -rn --slurpfile bm "$base/$f" --slurpfile hm "$head/$f" --slurpfile bl "$base/${f%package.json}package-lock.json" \
        --slurpfile hl "$head/${f%package.json}package-lock.json" "$ENTRIES $BUMPS" 2>/dev/null) \
        || refuse "$f or its lockfile is unreadable"
      [ -z "$why" ] || refuse "$f: $(printf '%s' "$why" | head -3)"
      dirs+=("$(dirname "$head/$f")")
      ;;

    package-lock.json|*/package-lock.json)
      dirs+=("$(dirname "$head/$f")")
      jq -e '.lockfileVersion == 2 or .lockfileVersion == 3' "$head/$f" >/dev/null \
        || refuse "$f is not a version 2 or 3 lockfile"
      old="$base/$f"; [ -f "$old" ] || old=/dev/null
      new=$(jq -r -n --slurpfile o "$old" --slurpfile n "$head/$f" --argjson known "$KNOWN" "$ENTRIES"'
        ($n[0] | entries) - (($o[0] // {packages: {}}) | entries) | .[]
        | . as $e
        | "https://registry.npmjs.org/\(.name)/-/\(.name | split("/") | last)-\(.version).tgz" as $tarball
        | if (.version | type) != "string"
            or (.name | test("^(@[A-Za-z0-9._~-]+/)?[A-Za-z0-9._~-]+$") | not)
            or (.version | test("^[0-9][0-9A-Za-z.+-]*$") | not)
            or (keys - $known - ["alias", "path"] != [])
            or (.alias and (.name as $x | .path as $p | any($n[0].packages[] | (.dependencies, .optionalDependencies)[$p]? // "";
                 startswith("npm:" + $x + "@")) | not))
            or (.resolved != $tarball and (.inBundle != true or .resolved != null))
          then "REFUSED \({name, version, resolved, unknown: (keys - $known - ["alias", "path"])} | tojson)"
          else "npm\t\(.name)\t\(.version)" end' 2>/dev/null) \
        || refuse "$f is not a readable npm lockfile"
      bad=$(printf '%s\n' "$new" | grep '^REFUSED ' || true)
      [ -z "$bad" ] || refuse "$f has an entry that is not a plain registry release: $(printf '%s' "$bad" | head -3)"
      out+="$new"$'\n'
      ;;

    *) refuse "$f is not a supported dependency file" ;;
  esac
done < "$files"
while IFS= read -r dir; do
  [ -z "$dir" ] || npm_accepts "$dir" || refuse "npm does not accept manifest and lockfile in ${dir#"$head"}/"
done < <(printf '%s\n' "${dirs[@]:-}" | sort -u)

out=$(printf '%s' "$out" | grep . | sort -u || true)
[ -n "$out" ] || refuse "no new package version found in the PR's lockfiles"
printf '%s\n' "$out"
