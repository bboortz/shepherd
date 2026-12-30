#!/bin/sh
# test_SH_075_secret_gate.sh — SH-075 the secret gate stops committed secrets
# Story:  docs/stories/SH-075-secret-gate-that-blocks.md
# Plan:   docs/plan/SH-075-secret-gate-that-blocks-plan.md
# CAPs:   supply-chain.secret-scan-hooks, supply-chain.secret-scan-ci,
#         supply-chain.secret-scan-trusted-rules, fleet.audit.push-protection,
#         blocklist.protected-files
#
# Every scan runs in throwaway repos. Fake tokens are generated at run time and
# never stored. Needs git and gitleaks, and fails without them.

set -u
# A git hook that runs this test sets GIT_DIR and friends for the outer repo.
# shellcheck disable=SC2046  # one name per word is wanted
unset $(git rev-parse --local-env-vars) PRE_COMMIT_FROM_REF PRE_COMMIT_TO_REF PRE_COMMIT_LOCAL_BRANCH

pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
SCAN="$repo/scripts/secret-scan.sh"
BUMP="$repo/bin/shepherd-bump"
CI="$repo/.github/workflows/ci-branch.yml"

for tool in git gitleaks; do
  command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: $tool not installed"; echo "pass=0 fail=1"; exit 1; }
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_SYSTEM=/dev/null
git config --file "$tmp/gitconfig" user.name t
git config --file "$tmp/gitconfig" user.email t@example.invalid
git config --file "$tmp/gitconfig" init.defaultBranch main

token() { printf 'ghp_%s' "$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 36)"; }
commit() { git add -A && git commit -q --allow-empty -m "$1" && git rev-parse HEAD; }

# want RC TEXT NAME CMD…  — exit code, text in the output, and never the token
want() {
  w_rc=$1; w_text=$2; w_name=$3; shift 3
  out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$w_rc" ]; then ok; else no "$w_name: want exit $w_rc, got $rc: $out"; fi
  case $out in *"$w_text"*) ok ;; *) no "$w_name: output lacks '$w_text': $out" ;; esac
  case $out in *"$TOK"*) no "$w_name: the token was printed" ;; esac
}

TOK=$(token)
[ -x "$SCAN" ] && ok || no "scripts/secret-scan.sh missing or not executable"

# ----- The base repo: one clean commit --------------------------------------
new_repo() { rm -rf "$tmp/r"; git init -q "$tmp/r"; cd "$tmp/r" || exit 1; echo clean > a; BASE=$(commit base); }

# ----- Scenario: the old hook let a committed secret pass -------------------
new_repo; echo "t=$TOK" > config.env; ONE=$(commit secret)
gitleaks git --staged --redact --no-banner >/dev/null 2>&1 && ok || no "old hook unexpectedly blocks; SH-075 has no point"

# ----- Scenario: a committed secret blocks the push -------------------------
want 1 "github-pat" "push range" env PRE_COMMIT_FROM_REF="$BASE" PRE_COMMIT_TO_REF="$ONE" "$SCAN" push
case $out in *'"config.env":1'*) ok ;; *) no "finding names file and line: $out" ;; esac
case $out in *"$(printf %.7s "$ONE")"*) ok ;; *) no "finding names the commit: $out" ;; esac
want 0 "clean" "push without secret" env PRE_COMMIT_FROM_REF="$BASE" PRE_COMMIT_TO_REF="$BASE" "$SCAN" push

# ----- Scenario: a new branch is scanned ------------------------------------
git branch other; git checkout -q --detach "$BASE"
want 1 "github-pat" "first push of a branch that is not HEAD" env PRE_COMMIT_LOCAL_BRANCH=refs/heads/other "$SCAN" push
want 0 "clean" "push of HEAD without refs" "$SCAN" push
want 2 "cannot resolve" "push of an unknown branch" env PRE_COMMIT_LOCAL_BRANCH=refs/heads/nope "$SCAN" push
want 2 "only one of" "push with half a range" env PRE_COMMIT_FROM_REF="$BASE" "$SCAN" push
git checkout -q main

# ----- Scenario: history inside the range counts ----------------------------
rm config.env; TWO=$(commit remove)
want 1 "github-pat" "secret removed again" "$SCAN" range "$BASE" "$TWO"
want 1 "github-pat" "full history" "$SCAN" full

new_repo; git checkout -q -b side; echo s > s; commit side >/dev/null; git checkout -q main; echo m > m; commit main >/dev/null
git merge -q --no-commit side >/dev/null 2>&1; echo "t=$TOK" > evil.env; M=$(commit merge)
[ "$(git rev-list --parents -n1 "$M" | wc -w)" = 3 ] && ok || no "fixture is not a merge"
want 1 "evil.env" "secret only in a merge commit" "$SCAN" range "$BASE" "$M"

# ----- Scenario: a file cannot hide its content -----------------------------
new_repo; echo '*.env binary' > .gitattributes; echo "t=$TOK" > x.env; H=$(commit attr)
want 1 "x.env" "secret behind a binary attribute" "$SCAN" range "$BASE" "$H"
new_repo; printf 'x\0y\nt=%s\n' "$TOK" > nul.env; H=$(commit nul)
want 1 "nul.env" "secret behind a NUL byte" "$SCAN" range "$BASE" "$H"
new_repo; f=$(printf 'a\n::error::x'); echo "t=$TOK" > "$f"; H=$(commit name)
want 1 'a\n::error::x' "file name is quoted" "$SCAN" range "$BASE" "$H"

# gitleaks skips these by name, whatever they contain.
for f in p.svg package-lock.json vendor/github.com/a/b.go node_modules/a.js gitleaks.toml sub/x.pdf; do
  new_repo; mkdir -p "$(dirname "$f")"; echo "t=$TOK" > "$f"; H=$(commit name)
  want 1 "\"$f\":1" "secret in $f" "$SCAN" range "$BASE" "$H"
done
new_repo; printf 'a\nb\n' > p.svg; H=$(commit svg); printf 'a\nb\n++ c\nt=%s\n' "$TOK" > p.svg; H=$(commit svg2)
want 1 "\"p.svg\":4, commit $(printf %.12s "$H")" "second pass names line and commit" "$SCAN" range "$BASE" "$H"
new_repo; printf 't=%s\n' "$TOK" | iconv -t UTF-16LE > u.txt; H=$(commit utf16)
want 1 "u.txt" "UTF-16 file" "$SCAN" range "$BASE" "$H"
new_repo; H=$(commit "use $TOK")
want 1 "(commit message)" "secret in the commit message" "$SCAN" range "$BASE" "$H"
new_repo; echo "t=$TOK" > p.svg; H=$(commit add); rm p.svg; H2=$(commit rm)
want 0 "clean" "removing an old secret is not a finding" "$SCAN" range "$H" "$H2"

# The scanner must not take the added lines for a binary file, or lose any where it cuts them.
for m in 'MZ x' 'BZh x' 'SQLite format 3' '{\rtf1'; do
  new_repo; echo "t=$TOK" > p.svg; H=$(commit "$m")
  want 1 "p.svg" "message '$m' cannot hide a secret" "$SCAN" range "$BASE" "$H"
done
new_repo; echo MZ > a.txt; echo "t=$TOK" > p.svg; git add -A
want 1 "p.svg" "first staged line looks binary" "$SCAN" staged
new_repo; LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom 2>/dev/null | head -c 180000 | fold -w 36 | sed 's/^/t=ghp_/' > p.svg; echo >> p.svg
cp p.svg p.txt; H=$(commit many); "$SCAN" range "$BASE" "$H" > "$tmp/many" 2>&1
svg=$(grep -c '"p.svg"' "$tmp/many"); txt=$(grep -c '"p.txt"' "$tmp/many")
[ "$svg" = "$txt" ] && [ "$svg" -gt 4900 ] && ok || no "secrets lost in the second pass: p.svg $svg, p.txt $txt"

# A NUL next to the secret, as between the strings of a binary file.
KEEP=$TOK; TOK=AKIA$(LC_ALL=C tr -dc 'A-Z2-7' </dev/urandom 2>/dev/null | head -c 16)
new_repo; printf 'name\0%s\0value\0' "$TOK" > p.svg; H=$(commit nul)
want 1 "p.svg" "NUL next to a secret" "$SCAN" range "$BASE" "$H"; TOK=$KEEP

# No match may run from one file into the next. The key markers are put together here,
# because this file goes through the gate as well.
D=-----; begin() { echo "${D}BEGIN $1PRIVATE KEY$D"; }
pem() { begin "RSA "; LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 1200 | fold -w 64; echo; echo "${D}END RSA PRIVATE KEY$D"; }
new_repo; echo 'doc.md:private-key:1' > .gitleaksignore; begin "" > doc.md; B2=$(commit i)
echo "$(begin "") " > doc.md; pem > k.svg; H=$(commit k)
want 1 "k.svg" "an ignored line cannot swallow a key" "$SCAN" range "$B2" "$H"
new_repo; echo "grep -- '$(begin "")' f" > a.sh; mkdir z; { seq 40; echo "'END PRIVATE KEY$D'"; } > z/p.py; H=$(commit two)
want 0 "clean" "no match across files" "$SCAN" range "$BASE" "$H"

# ----- Scenario: honest work passes -----------------------------------------
new_repo; seq 50 > f; seq 9 > g; echo d > d; B2=$(commit files)
git mv f f2; chmod +x g; rm d; ln -s g link; printf 'no newline' > e; printf 'a\r\n' > crlf; H=$(commit "$(printf 'diff --git a/x b/x\n\n@@ -1 +1 @@\n+++ b/x\ncommit 1234')")
git commit -q --allow-empty --allow-empty-message -m ''; git checkout -q -b topic "$B2"; echo t > t; commit t >/dev/null; git merge -q -m m main; H=$(git rev-parse HEAD)
want 0 "clean" "rename, mode, delete, link, merge, empty commit" "$SCAN" range "$BASE" "$H"
# git sets GIT_DIR for hooks in a linked worktree.
git worktree add -q "$tmp/wt" -b wt; cd "$tmp/wt" || exit 1; G=$(git rev-parse --git-dir); echo n > n; git add -A
want 0 "clean" "worktree, staged" env GIT_DIR="$G" GIT_INDEX_FILE="$G/index" "$SCAN" staged
want 0 "clean" "worktree, push" env GIT_DIR="$G" "$SCAN" push
echo "t=$TOK" > p.svg; git add -A
want 1 "p.svg" "worktree, staged secret" env GIT_DIR="$G" GIT_INDEX_FILE="$G/index" "$SCAN" staged

# ----- Scenario: the user's git config cannot blind the scan ----------------
new_repo; echo "t=$TOK" > x.env; H=$(commit s)
for kv in color.ui=always color.diff=always log.showRoot=false diff.interHunkContext=5 diff.noprefix=true diff.mnemonicPrefix=true format.pretty=oneline; do
  git config --file "$tmp/gitconfig" "${kv%%=*}" "${kv#*=}"
  want 1 "x.env" "$kv, range" "$SCAN" range "$BASE" "$H"
  want 1 "x.env" "$kv, push" env PRE_COMMIT_FROM_REF="$BASE" PRE_COMMIT_TO_REF="$H" "$SCAN" push
  git rm -q --cached x.env; git commit -q -m rm; git add x.env
  want 1 "x.env" "$kv, staged" "$SCAN" staged
  git reset -q --hard "$H"
  [ "$kv" != color.ui=always ] || want 0 "fake secret blocked" "$kv, self-test" "$SCAN" self-test
  git config --file "$tmp/gitconfig" --unset "${kv%%=*}"
done
want 1 "x.env" "git -c color.diff=always" env PRE_COMMIT_FROM_REF="$BASE" PRE_COMMIT_TO_REF="$H" git -c color.diff=always -c "alias.z=!$SCAN push" z
git config --file "$tmp/gitconfig" log.showRoot false
git checkout -q --orphan root; git commit -q -m root
want 1 "x.env" "secret in a root commit" "$SCAN" push
git config --file "$tmp/gitconfig" --unset log.showRoot

# ----- Scenario: staged content ---------------------------------------------
new_repo; echo '*.env binary' > .gitattributes; echo "t=$TOK" > x.env; git add -A
want 1 "x.env" "staged secret" "$SCAN" staged
git rm -q --cached x.env; want 0 "clean" "nothing staged" "$SCAN" staged

# ----- Scenario: what cannot be scanned does not pass -----------------------
new_repo; echo "t=$TOK" > x.env; H=$(commit s)
want 2 "cannot resolve" "unknown base" "$SCAN" range 1234567890123456789012345678901234567890 "$H"
want 2 "cannot resolve" "unknown head" "$SCAN" range "$BASE" nope
want 2 "Usage" "no mode" "$SCAN"
want 2 "Usage" "option instead of a commit" "$SCAN" range --all "$H"
mkdir "$tmp/none"; (cd "$tmp/none" && "$SCAN" full >/dev/null 2>&1); [ $? = 2 ] && ok || no "outside a repo must exit 2"

mkdir "$tmp/bin"; for t in git sh env mktemp rm cat grep sed wc dirname mkdir cp head tr awk sort od; do ln -s "$(command -v $t)" "$tmp/bin/$t"; done
want 2 "gitleaks not installed" "scanner missing" env PATH="$tmp/bin" "$SCAN" range "$BASE" "$H"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/gitleaks"; chmod +x "$tmp/bin/gitleaks"
want 2 "could not scan" "scanner error" env PATH="$tmp/bin" "$SCAN" range "$BASE" "$H"

echo 'broken = [' > .gitleaks.toml; B2=$(commit broken); echo x > x; H=$(commit x)
want 2 "could not scan" "broken config" "$SCAN" range "$B2" "$H"

# gitleaks exits 0 when git dies half way, so a damaged history must be noticed.
new_repo; echo "t=$TOK" > x.env; H=$(commit s); blob=$(git rev-parse "$H:x.env")
rm -f ".git/objects/$(printf %.2s "$blob")/$(printf %s "$blob" | cut -c3-)"
want 2 "could not scan" "missing object" "$SCAN" range "$BASE" "$H"

new_repo; echo x > x; commit x >/dev/null; git clone -q --depth 1 "file://$tmp/r" "$tmp/shallow"; cd "$tmp/shallow" || exit 1
want 2 "shallow" "full scan of a shallow clone" "$SCAN" full
want 2 "shallow" "range in a shallow clone" "$SCAN" range HEAD HEAD

# ----- Scenario: a PR cannot excuse its own secret --------------------------
allow() { printf '[extend]\nuseDefault = true\n[[allowlists]]\ndescription = "t"\nregexes = ["""ghp_.*"""]\n'; }
new_repo; allow > .gitleaks.toml; echo "t=$TOK" > x.env; H=$(commit s)
want 1 "x.env" "PR brings its own allowlist" "$SCAN" range "$BASE" "$H"
new_repo; echo "t=$TOK" > x.env; H=$(commit s); echo "$H:x.env:github-pat:1" > .gitleaksignore; H=$(commit ign)
want 1 "x.env" "PR brings its own ignore file" "$SCAN" range "$BASE" "$H"
new_repo; echo "t=$TOK # gitleaks:allow" > x.env; H=$(commit s)
want 1 "x.env" "inline allow comment" "$SCAN" range "$BASE" "$H"
new_repo; echo "t=$TOK" > x.env; H=$(commit s); allow > "$tmp/env.toml"
want 1 "x.env" "config from the environment" env GITLEAKS_CONFIG="$tmp/env.toml" "$SCAN" range "$BASE" "$H"

# ----- Scenario: an exception on the base branch works ----------------------
new_repo; allow > .gitleaks.toml; B2=$(commit allow); echo "t=$TOK" > x.env; H=$(commit s)
want 0 "clean" "allowlist on the base branch" "$SCAN" range "$B2" "$H"
new_repo; echo "x.env:github-pat:1" > .gitleaksignore; B2=$(commit ign); echo "t=$TOK" > x.env; H=$(commit s)
want 0 "clean" "ignore file on the base branch" "$SCAN" range "$B2" "$H"

# ----- Scenario: a config without rules cannot switch the scan off ----------
# Without `useDefault = true` gitleaks has no rules and calls everything clean.
all_forms='[extend]\nuseDefault = true\n[allowlist]\nregexes = [""".*"""]\n'
n=0
for toml in 'title = "x"\n' '[extend]\nuseDefault = false\n' '[[rules]]\nid = "own"\nregex = """own[0-9]{9}"""\n' "$all_forms" 'not toml\n'; do
  n=$((n + 1))
  # shellcheck disable=SC2059  # the escapes are wanted
  put() { printf "$toml" > .gitleaks.toml; }
  new_repo; echo x > x; put; git add -A
  want 2 ".gitleaks.toml" "no rules $n: staged" "$SCAN" staged
  [ $n = 1 ] || continue   # the other modes call the same check, so one config is enough there
  H=$(commit bad)
  want 2 ".gitleaks.toml" "no rules $n: push" env PRE_COMMIT_FROM_REF="$BASE" PRE_COMMIT_TO_REF="$H" "$SCAN" push
  want 2 ".gitleaks.toml" "no rules $n: full" "$SCAN" full
  want 2 ".gitleaks.toml" "no rules $n: PR that brings it" "$SCAN" range "$BASE" "$H"
  echo y > y; H2=$(commit other)
  want 2 ".gitleaks.toml" "no rules $n: PR that keeps it" "$SCAN" range "$H" "$H2"
  # Once it is on the base branch, a PR can still repair it, but not with a secret inside.
  allow > .gitleaks.toml; H2=$(commit repair)
  want 0 "built-in rules" "no rules $n: PR that repairs it" "$SCAN" range "$H" "$H2"
  echo "t=$TOK" > x.env; H2=$(commit s)
  want 1 "x.env" "no rules $n: repair with a secret" "$SCAN" range "$H" "$H2"
done
# One matching rule of its own is not enough, and the exception may not depend on the form.
new_repo; printf '[[rules]]\nid = "gitlab-pat"\nregex = """glpat-[a-zA-Z0-9]{20}"""\n' > .gitleaks.toml; H=$(commit one-rule)
want 2 ".gitleaks.toml" "own rule without the built-in ones" "$SCAN" range "$BASE" "$H"
new_repo; printf '[extend]\nuseDefault = true\n[allowlist]\nregexTarget = "line"\nregexes = ["""^[^=]*$"""]\n' > .gitleaks.toml; H=$(commit form)
want 2 ".gitleaks.toml" "allows every line without =" "$SCAN" range "$BASE" "$H"
# The PR's ignore file cannot make the base branch's own rules look useless.
new_repo; printf '[extend]\nuseDefault = true\n[[rules]]\nid = "own"\nregex = """own[0-9]{9}"""\n' > .gitleaks.toml; B2=$(commit rules)
git rm -q .gitleaks.toml; echo 'k: own123456789' > x.env
for f in fake 1; do for l in 1 2 3 4 5 6; do for r in github-pat aws-access-token gitlab-pat; do echo "$f:$r:$l"; done; done; done > .gitleaksignore; H=$(commit s)
want 1 "x.env" "PR ignore file cannot switch off the base rules" "$SCAN" range "$B2" "$H"
new_repo; printf '[extend]\nuseDefault = true\ndisabledRules = ["github-pat"]\n' > .gitleaks.toml; H=$(commit one)
want 0 "clean" "one disabled rule is fine" "$SCAN" range "$BASE" "$H"

# ----- Scenario: the PR check, as the workflow runs it ----------------------
# Takes the step's own script out of ci-branch.yml and runs it on a repo in which
# the PR replaces the scan script with one that always passes.
step() { awk '
  /^      - name: / { on = ($0 ~ /Secret scan of the PR/); body = 0; next }
  /^      - / { on = 0 }
  on && /^        run: \|/ { body = 1; next }
  on && body { if ($0 != "" && $0 !~ /^          /) { body = 0; next } sub(/^          /, ""); print }' "$1"; }
for wf in "$CI" "$repo/templates/ci-branch.yml"; do
  n=$(basename "$(dirname "$wf")")/$(basename "$wf")
  step "$wf" > "$tmp/step.sh"; [ -s "$tmp/step.sh" ] && ok || no "$n has no 'Secret scan of the PR' step"
  new_repo; mkdir scripts; cp "$SCAN" scripts/; B2=$(commit script)
  git update-ref refs/remotes/origin/dev "$B2"
  printf '#!/bin/sh\nexit 0\n' > scripts/secret-scan.sh; echo "t=$TOK" > x.env; H=$(commit evil)
  mkdir -p "$tmp/rt"
  want 1 "x.env" "$n: PR replaces the scan script" env RUNNER_TEMP="$tmp/rt" DEFAULT_BRANCH=dev HEAD_SHA="$H" sh "$tmp/step.sh"
  want 0 "clean" "$n: clean PR" env RUNNER_TEMP="$tmp/rt" DEFAULT_BRANCH=dev HEAD_SHA="$B2" sh "$tmp/step.sh"
  git update-ref refs/remotes/origin/dev "$BASE"
  git checkout -q "$B2"
  want 0 "PR's own copy" "$n: script not on the default branch yet" env RUNNER_TEMP="$tmp/rt" DEFAULT_BRANCH=dev HEAD_SHA="$B2" sh "$tmp/step.sh"
  out=$(env RUNNER_TEMP="$tmp/rt" DEFAULT_BRANCH=gone HEAD_SHA="$B2" sh "$tmp/step.sh" 2>&1) && no "$n: unknown default branch must fail" || ok
  # The scan comes before anything that runs the PR's code, on a full clone.
  awk '/fetch-depth: 0/ { d = NR } /Secret scan of the PR/ { s = NR } /run: make/ && !m { m = NR } END { exit !(d && s && d < s && s < m) }' "$wf" \
    && ok || no "$n: needs fetch-depth 0 and the scan before make"
done
cd "$repo" || exit 1
for wf in .github/workflows/ci-nightly.yml templates/ci-nightly.yml; do
  grep -q 'fetch-depth: 0' $wf && grep -q 'gitleaks_' $wf && ok || no "$wf: full clone and gitleaks"
done
grep -qE '^NIGHTLY_STEPS *= *secret-scan\b' Makefile && ok || no "NIGHTLY_STEPS must start with secret-scan, or a red test hides it"
calls=$(git grep -nE '(^|[^-_[:alnum:]])gitleaks (git|detect|dir|protect|stdin)' -- Makefile scripts mk templates .pre-commit-config.yaml .github | grep -v '^scripts/secret-scan.sh:' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)
[ -z "$calls" ] && ok || no "gitleaks is called outside secret-scan.sh: $calls"

# ----- Scenario: the verifier wants proof -----------------------------------
managed() { # a repo wired the SH-075 way
  rm -rf "$tmp/m"; mkdir -p "$tmp/m/scripts"; cp "$SCAN" "$tmp/m/scripts/"
  echo 'COMMIT_STEPS = lint secret-scan-staged' > "$tmp/m/Makefile"
  cat > "$tmp/m/.pre-commit-config.yaml" <<'Y'
repos:
  - repo: local
    hooks:
      - id: secret-scan-push
        name: secret scan (pushed commits)
        language: system
        entry: scripts/secret-scan.sh push
        pass_filenames: false
        always_run: true
        stages: [pre-push]
Y
}
verify() { want "$1" "$2" "verifier: $3" "$BUMP" --verify-secret-scan --root "$tmp/m"; }
managed; verify 0 "fake secret blocked" "good repo"
want 0 "fake secret blocked" "verifier: shepherd itself" "$BUMP" --verify-secret-scan --root "$repo"
managed; cat > "$tmp/m/.pre-commit-config.yaml" <<'Y'
repos:
  - repo: https://github.com/gitleaks/gitleaks
    rev: v8.30.1
    hooks:
      - id: gitleaks-system
        stages: [pre-push]
        pass_filenames: false
Y
verify 4 "secret-scan-push" "old staged-only hook"
for edit in 's/secret-scan.sh push/secret-scan.sh push || true/' 's/\[pre-push\]/[pre-commit]/' '/always_run/d' '/pass_filenames/d' \
            's/^        stages: .*/&\n        files: ^nothing$/' 's/^        stages: .*/&\n        args: [staged]/'; do
  managed; sed -i "$edit" "$tmp/m/.pre-commit-config.yaml"; verify 4 "secret-scan-push" "hook edited: $edit"
done
# The right lines in a place where pre-commit does not run them, or overruled later.
broken() { # N — write broken config N, fail when there is none
  managed; c="$tmp/m/.pre-commit-config.yaml"
  case $1 in
    1) sed 's/^/  /; 1i x: |' "$c" > "$tmp/y"; echo 'repos: []' >> "$tmp/y"; cp "$tmp/y" "$c" ;;
    2) sed -i 's/^repos:/ci_disabled:/' "$c"; echo 'repos: []' >> "$c" ;;
    3) echo 'repos: []' >> "$c" ;;
    4) echo '    hooks: []' >> "$c" ;;
    5) printf '%s\n' '"\u0072epos": []' >> "$c" ;;
    6) sed -i 's/^        stages: .*//; s/^        name: .*/        name: |\n          stages: [pre-push]/; 1i default_stages: [manual]' "$c" ;;
    7) printf '    repo: meta\n' >> "$c" ;;
    8) printf '        stages: [manual]\n' >> "$c" ;;
    9) sed -i 's/^        always_run: .*/        always_run: false/' "$c" ;;
    10) { echo 'x: "'; cat "$c"; echo '"'; } > "$tmp/y"; cp "$tmp/y" "$c" ;;
    11) printf '? repos\n: []\n' >> "$c" ;;
    12) sed -i 's/^  - repo: local/  - repo: local\n    hooks:\n      - id: other\n        entry: |\n          x\n          - repo: local/; ' "$c"; sed -i '7,$s/^/      /' "$c" ;;
    13) { printf ' {repos: [], x: "\n'; sed '$s/$/ # "}/' "$c"; } > "$tmp/y"; cp "$tmp/y" "$c" ;;
    14) printf 'fail_fast: false #\rrepos: []\n' >> "$c" ;;
    15) printf 'fail_fast: false #\302\205repos: []\n' >> "$c" ;;
    16) { printf 'repos:\n  - {repo: meta, hooks: [{id: identity}], x: "\n'; sed '1d; $s/$/ # "}/' "$c"; } > "$tmp/y"; cp "$tmp/y" "$c" ;;
    17) sed -i '$s/$/ #\r        stages: [manual]/' "$c" ;;
    *) return 1 ;;
  esac
}
# Only pre-commit itself can tell that this hook is part of a quoted string.
if command -v pre-commit >/dev/null 2>&1; then
  managed; { printf 'repos:\n  - repo: meta\n    hooks:\n      - id: identity\n        name: "\n'; sed 1d "$tmp/m/.pre-commit-config.yaml"; printf '  - repo: x"\n'; } > "$tmp/y"
  cp "$tmp/y" "$tmp/m/.pre-commit-config.yaml"
  "$BUMP" --verify-secret-scan --root "$tmp/m" >/dev/null 2>&1 && no "verifier: hook inside a quoted string passes" || ok
fi
n=1; while broken $n; do verify 4 "secret-scan-push" "broken config $n"; n=$((n + 1)); done
managed; { printf 'default_stages: [pre-push]\nrepos:\n  - repo: local\n    hooks:\n      - id: lint\n        name: lint\n        language: system\n        entry: make lint\n'; sed 1d "$tmp/m/.pre-commit-config.yaml"; printf '  # more\n  - repo: local\n    hooks:\n      - id: b\n        name: b\n        language: system\n        entry: b\n'; } > "$tmp/y"
cp "$tmp/y" "$tmp/m/.pre-commit-config.yaml"; cp "$tmp/y" "$tmp/between.yaml"; verify 0 "fake secret blocked" "hook between other items"
managed; sed -i 's/^  //' "$tmp/m/.pre-commit-config.yaml"; sed -i '1s/^/default_stages: [pre-push]\n/' "$tmp/m/.pre-commit-config.yaml"
verify 0 "fake secret blocked" "list in the column of its key"
managed; echo '# changed' >> "$tmp/m/scripts/secret-scan.sh"; verify 4 "differs" "changed script"
managed; chmod -x "$tmp/m/scripts/secret-scan.sh"; verify 4 "not executable" "script without x bit"
managed; rm "$tmp/m/scripts/secret-scan.sh"; verify 4 "secret-scan.sh" "script missing"
managed; allow > "$tmp/m/.gitleaks.toml"; verify 4 "not blocked" "allow-everything config"
managed; echo 'COMMIT_STEPS = lint' > "$tmp/m/Makefile"; verify 4 "secret-scan-staged" "no staged scan"
managed; rm "$tmp/m/.pre-commit-config.yaml"; verify 3 ".pre-commit-config.yaml" "no hook config"
rm "$tmp/bin/gitleaks"; managed
want 5 "not proven" "verifier: gitleaks missing" env PATH="$tmp/bin" "$BUMP" --verify-secret-scan --root "$tmp/m"

# ----- Scenario: the audit shows drift --------------------------------------
# A stand-in gh serves files from a directory, so the live probes run offline.
mkdir -p "$tmp/gh" "$tmp/hub/docs" "$tmp/hub/scripts" "$tmp/hub/policy"
cat > "$tmp/gh/gh" <<'G'
#!/bin/sh
case "$1 $2" in
  "auth status") exit 0 ;;
  "repo view") echo dev; exit 0 ;;
  "api "*) ;;
  *) exit 1 ;;
esac
p=$2
case $p in
  repos/*/contents/*) f=${p#*/contents/}; f=${f%%\?*}; [ -f "$FIX/$f" ] || exit 1
    case "$*" in *.content*) base64 < "$FIX/$f" ;; *) echo x ;; esac ;;
  repos/acme/widget) printf '%s' "$REPO_JSON" | jq -r "$4" ;;
  *) exit 1 ;;
esac
G
chmod +x "$tmp/gh/gh"
printf '# Fleet\n\n## Active\n\n| Repo |\n|---|\n| [`acme/widget`](https://x) |\n\n## Archived\n' > "$tmp/hub/docs/FLEET.md"
cp "$SCAN" "$tmp/hub/scripts/"; cp "$repo/policy/default.yml" "$tmp/hub/policy/"
audit() { # STATE -> the finding lines and the best-practice row
  REPO_JSON='{"default_branch":"dev","topics":[],"security_and_analysis":{"secret_scanning_push_protection":{"status":"'$1'"}}}'
  [ "$1" = none ] && REPO_JSON='{"default_branch":"dev","topics":[]}'
  FIX="$tmp/m" REPO_JSON=$REPO_JSON PATH="$tmp/gh:$PATH" sh "$repo/scripts/fleet-audit.sh" --quiet --root "$tmp/hub" --out "$tmp/audit.md" 2>&1
  grep -E 'secret-scan\*\*|push-prot\*\*' "$tmp/audit.md" | grep -v SH-0
}
managed; mkdir -p "$tmp/m/.github/workflows"; cp "$CI" "$tmp/m/.github/workflows/"
out=$(audit enabled); [ -z "$out" ] && ok || no "audit: good repo has findings: $out"
grep -q '| push-prot |' "$tmp/audit.md" && ok || no "audit: no push-prot column"
cp "$tmp/m/.pre-commit-config.yaml" "$tmp/good.yaml"
sed 's/^  //' "$tmp/good.yaml" > "$tmp/m/.pre-commit-config.yaml"; out=$(audit enabled); [ -z "$out" ] && ok || no "audit: compact list style: $out"
cp "$tmp/between.yaml" "$tmp/m/.pre-commit-config.yaml"; out=$(audit enabled); [ -z "$out" ] && ok || no "audit: hook between other items: $out"
n=1; while broken $n; do
  mkdir -p "$tmp/m/.github/workflows"; cp "$CI" "$tmp/m/.github/workflows/"
  out=$(audit enabled); case $out in *secret-scan-push*) ok ;; *) no "audit: broken config $n is not a gap: $out" ;; esac
  n=$((n + 1))
done
managed; mkdir -p "$tmp/m/.github/workflows"; cp "$CI" "$tmp/m/.github/workflows/"
cp "$tmp/good.yaml" "$tmp/m/.pre-commit-config.yaml"
echo '# drift' >> "$tmp/m/scripts/secret-scan.sh"; out=$(audit enabled)
case $out in *secret-scan*differs*) ok ;; *) no "audit: changed script not a gap: $out" ;; esac
managed; mkdir -p "$tmp/m/.github/workflows"; echo 'name: ci-branch' > "$tmp/m/.github/workflows/ci-branch.yml"; out=$(audit enabled)
case $out in *secret-scan*ci-branch*) ok ;; *) no "audit: missing PR scan not a gap: $out" ;; esac
cp "$CI" "$tmp/m/.github/workflows/"
out=$(audit disabled); case $out in *❌*push-prot*) ok ;; *) no "audit: push protection off is not a gap: $out" ;; esac
printf 'push_protection_exceptions:\n  - repo: acme/widget\n    reason: private, no plan\n' > "$tmp/hub/policy/default.yml"
out=$(audit disabled); case $out in *❌*push-prot*) no "audit: exception shown as a gap" ;; *exception*"private, no plan"*) ok ;; *) no "audit: exception not shown: $out" ;; esac
out=$(audit none); case $out in *exception*) ok ;; *) no "audit: exception with no API field: $out" ;; esac

# ----- Scenario: the agent cannot weaken the gate ---------------------------
for p in scripts/secret-scan.sh .gitleaks.toml sub/.gitleaks.toml .gitleaksignore .pre-commit-config.yaml .husky/pre-push .githooks/pre-push; do
  printf 'diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1 +1 @@\n-a\n+b\n' "$p" "$p" "$p" "$p" > "$tmp/d.patch"
  want 2 "$p" "validate.sh refuses $p" "$repo/scripts/shepherd-poc/validate.sh" --agent "$tmp/d.patch"
  printf 'auto_revert:\n  enabled: true\n' > "$tmp/s.yml"; echo "$p" > "$tmp/files"
  want 0 "SKIP:touches-blocklist" "auto-revert skips $p" "$repo/scripts/shepherd-poc/auto-revert.sh" decide "$tmp/s.yml" "$tmp/files"
done

# ----- A caller that ignores SIGPIPE (CI, some hooks) gets no "Broken pipe" noise -----
new_repo; printf '[extend]\nuseDefault = true\n' > .gitleaks.toml; git add .gitleaks.toml
for m in staged self-test; do
  if (trap '' PIPE; "$SCAN" $m) > "$tmp/pipe" 2>&1; then ok; else no "SIGPIPE ignored: $m fails"; fi
  if grep -q 'write error' "$tmp/pipe"; then no "SIGPIPE ignored: $m prints a write error"; else ok; fi
done

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
