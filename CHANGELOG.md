# Changelog

All notable changes to `shepherd` are recorded here. The format is based on
[Keep a Changelog](https://keepachangelog.com/) and this project follows
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Security

- `scripts/secret-scan.sh` refuses a `.gitleaks.toml` that has lost the built-in rules (exit 2). Without `useDefault = true`
  gitleaks has no rules, and every scan said "clean". A PR that brings or keeps such a file fails. If one is already on the
  default branch, the PR scan uses the built-in rules, so that a PR can repair it. **Managed repos need the new copy of the
  script.** The nightly now scans before it runs the tests, because a red test hid the scan.
- SH-075 — the secret gate now stops committed secrets. The pre-push hook ran `gitleaks git --staged`, which sees nothing
  at push time, so a secret committed with `--no-verify` passed. The new `scripts/secret-scan.sh` scans the pushed commits,
  a step in `ci-branch.yml` scans every commit of a PR and decides, and the nightly scans the full history. On a PR the
  script and the exceptions come from the default branch. Merge commits, commit messages, files marked as binary and
  files that gitleaks skips by name are scanned too, and a scan that cannot run fails. `shepherd-bump --verify-secret-scan` commits a fake token and passes only if the push gate
  blocks it (new exit code 5: not proven). **Breaking:** it fails every repo that still has the old hook. The fleet audit
  checks the new hook, the PR scan and the script copy, and has a new `push-prot` column. The agent may not touch the
  script, `.gitleaks.toml`, `.gitleaksignore`, `.pre-commit-config.yaml`, `.husky/` or `.githooks/`. Injection drill
  fixtures 28 and 29.
- SH-074 — the auto-merge gates no longer rely on what a PR says about itself. `gate.waiting-period` ages every version the
  npm lockfile newly installs (new `new-versions.sh`) instead of the one in the agent's intent file, and stops the merge
  when it cannot tell; before, it skipped unknown cases. `gate.pipelines-green` judges every check, also when several share
  a name, and wants at least one that has run. `gate.scan-not-worse` counts dev packages and refuses results that are
  unreadable or miss a package. The new `gate.dependencies-only` sends every PR that does more than change the version of npm
  packages the repo already uses to a human.
  Label names can no longer alter the job's outputs, limits and Trivy config come from the base branch, and only the checked
  commit can be merged. `validate.sh --agent` refuses lockfiles in the agent's diff. Injection drill fixture 27. Takes
  effect in a repo once it re-pins. New CAPs `gate.dependencies-only` and `gate.trusted-inputs`.
- Gates caller template: `templates/caller-shepherd-gates.yml` expanded PR label names and event fields with `${{ }}`
  inside its `run:` script, in a job holding the workflow's write token. They now reach the shell through `env:`; the
  label check is an exact `contains()` on the label list (the old `grep -F` / jq `contains` also matched e.g.
  `not-shepherd-agent`), and `resolve-pr` runs with `pull-requests: read` only. Caller-only change, no re-pin needed;
  managed repos must re-sync their `shepherd-gates.yml` from the template. SH-009 scenario 3 guards the pattern.
- Trust boundary: a crafted diff could run code in the trusted steps after the agent, through shepherd's own checkout
  (`_shepherd/**`), a git hook or `.npmrc`. It could also land a protected directory as a symlink or hide lines from the
  size cap. `validate.sh` now refuses every header line it does not
  know and asks git which files the diff would touch, the size cap counts every changed line, `patch(1)` no longer applies diffs,
  and git hooks are off in `open-pr.sh`. `regen-lockfile.sh` refuses new dependencies from outside the registry, because npm can
  run their `prepare` script, and starts npm without git and without the token. A repo that already uses Git dependencies
  now gets a failed lockfile step instead of a fix. `.github/actions/**` and Trivy's config are protected too. Injection drill fixtures 18 to 26. New CAP `blocklist.trusted-step-files`.
- SH-071 — the pin now selects the scripts: the reusable workflows read `github.job_workflow_sha`, which is always
  empty, so managed repos ran shepherd's scripts from `dev` whatever they had pinned. They now use
  `job.workflow_sha`, and a guard stops the run when it is missing. Takes effect in a repo once it re-pins; new
  scripts then arrive only through a re-pin. New CAP `supply-chain.scripts-follow-pin`.
- SH-069 — the smart-fix agent's path blocklist now matches its documentation: `validate.sh` rejects `templates/**`
  and `mk/**`, which DESIGN §12 and the capability matrix already listed. It also rejects files that instruct
  coding agents (`CLAUDE.md`, `CLAUDE.local.md`, `AGENTS.md`, `.claude/**`, `.mcp.json`, `memory/**/*.md`). The
  auto-revert default list is aligned, and the injection drill gains fixtures 13 and 14. New CAP
  `blocklist.agent-instructions`.

### Added

- SH-073 — trust-boundary review: the project skill `/trust-boundary-review` attacks a change to the enforcement files from
  a separate Claude context. Its probe sends a diff through the real validate, lockfile and PR scripts in a throwaway repo
  and reports what would have landed. New CAP `dev-cycle.trust-boundary-review`.
- SH-072 — launch-context gate: `make verify-memory-size` measures `CLAUDE.md` plus everything it imports and fails
  above 20,000 bytes (`scripts/verify-claude-context.sh`). It also rejects imports it cannot measure and
  `.claude/rules/` files that load in every session or never. New CAP `dev-cycle.claude-context-budget`.
- SH-070 — best-practice watch: a daily workflow compares the last reviewed commit (`policy/best-practice.yml`) with
  the upstream Claude Code best-practice repo and keeps one `best-practice` issue open while real changes wait for
  review. Star counts and date badges are ignored, and upstream text is never copied. `make best-practice-diff`
  shows the changes and `make best-practice-ack` records them as reviewed. New CAP `best-practice.upstream-watch`.
- SH-068 fleet script-naming convention (warn-first) — adopts the homelab
  HL-026 handoff as a `script-naming` column in `fleet-audit`'s best-practice
  matrix. Every `scripts/**/*.{sh,py}` must name its operational category
  (`verify-*` / `*-status` / `*-verify` / `*-check`, plus `lint-*`); a basename
  carrying none of verify/check/status/lint is not subject. Exempt:
  `scripts/lib/**`, underscore helpers, and `scripts/.naming-allowlist`
  entries. The column is wired via `add_info` — **warn-first: a violation is
  informational (⚠️/ℹ️) and does NOT feed the arming verdict at R1**; promotion
  to a verdict-affecting gap is deferred to the R3 cutover. Ships the per-spoke
  gate template `templates/scripts/verify-script-naming.sh`, the authoritative
  `docs/specs/script-naming-contract.md`, and new CAP `contract.script-naming`.
  Corrects a bug in the handoff pseudocode that would have flagged legitimate
  `lint-*` scripts. Does NOT touch DESIGN §12 (a naming convention is not a
  trust-boundary invariant — mirrors the SH-063 precedent).
- SH-067 fleet-audit truthful hub cells + run-list robustness — eliminates
  the script-side `❔` cells identified by
  `docs/plan/HANDOFF-fleet-audit-unknowns.md`. New `—` (N/A-by-design) glyph,
  tallied exactly like `❔` (never a gap or warning). The hub's `shepherd cron`
  pipeline-health column now probes `bump.yml` (its dogfood workflow) instead
  of the absent `shepherd.yml`. The hub's Caller/Gates arming cells assert the
  real `reusable-shepherd.yml`/`reusable-shepherd-gates.yml` artifacts (✅/❌)
  instead of a blanket unknown; Pin/Secret render `—` (structurally N/A, not
  "can't tell"). `run_concl` now distinguishes a `gh run list` API failure
  (`❔ run list not accessible`, no retry) from a genuine empty result (one
  retry before `❔ no runs`), so a transient blip can't read as a permanent
  gap. Legend + Appendix method notes updated; `test_SH_057_fleet_audit.sh`
  gains offline-observable assertions for the new glyph/legend clause and the
  hub `bump.yml` method note. Extends CAP `fleet.audit.repeatable`.
- SH-064 fleet push-tier alignment — pin the canonical fast push tier and
  enforce its **content**, not just that `make hook-push` is wired. A repo WITH
  a `check-docs` step must resolve `PUSH_STEPS` to **exactly `lint check-docs`**;
  an npm repo (package.json, no check-docs) to `check verify-changelog`. Heavy
  targets (tests / build / typecheck / smoke / `check-smart*` / injection-drill)
  are off-contract — they run server-side in `ci-branch`.
  - `shepherd-bump --verify-prepush` gains **Step 2**: after confirming the
    `make hook-push` wiring (Step 1, SH-033/SH-060), it reads the Makefile,
    extracts `PUSH_STEPS`, and fails off-tier tiers with exit 4
    ("off-contract"); Makefile missing → exit 3; no `PUSH_STEPS` → exit 4.
  - `scripts/fleet-audit.sh::probe_prepush` mirrors the two-step check on its
    online path (offline still SKIPs, so the 15-check count is unchanged).
  - Shepherd dogfood: `PUSH_STEPS = lint check-docs`; `make hook-push` measured
    at 1.96 s.
  - `test/acceptance/test_SH_033_verify_prepush.sh` grown to 27 assertions / 16
    scenarios (heavy target, npm pass, npm heavy, no-PUSH_STEPS, no-Makefile);
    CAP `dev-cycle.prepush.verify` rewritten (stories +SH-064); story
    `docs/stories/SH-064-fleet-push-tier-alignment.md` + plan.
    VERSION 0.13.6-rc6 → 0.13.6-rc7.
- SH-065 fleet commit-tier alignment — pin the canonical thin+fast commit tier
  (sibling of SH-064's push tier). `COMMIT_STEPS` MUST include
  `secret-scan-staged` and MUST NOT carry any heavy token (`type` / `test*` /
  `build` / `check-docs` / `smoke` / `check-smart*` / `ci-*` / standalone
  `verify-*` except the cheap `verify-memory-size`); formatters/linters are
  allowed.
  - New `shepherd-bump --verify-precommit` mirrors `--verify-prepush`: Step 1
    confirms a pre-commit mechanism wires `make hook-commit`
    (`.pre-commit-config.yaml` / `.husky/pre-commit` / `.githooks/pre-commit`);
    Step 2 validates `COMMIT_STEPS` is on the canonical tier. Exit 0 pass; exit 3
    nothing wired OR Makefile missing; exit 4 wired-but-off; exit 1 bad root.
    `bump.zig::{cmdVerifyPrecommit, makefileCommitStepsValue, commitTokenForbidden,
    commitStepsViolation}`.
  - `--verify-secret-scan` reconciled to the commit+push split: commit-stage
    coverage from `COMMIT_STEPS/secret-scan-staged`, push-stage coverage from a
    gitleaks framework hook at `stages: [pre-push]` (the `git commit --no-verify`
    safety net); both halves required.
  - `scripts/fleet-audit.sh` gains a `pre-commit` column (`probe_precommit`) and
    reconciles `probe_secret_scan` to the split — **16** fleet-contract checks;
    `test_SH_057` + the matrix header/separator/legend updated.
  - Shepherd dogfood: `COMMIT_STEPS = yaml-lint md-lint verify-memory-size
    secret-scan-staged` + a `secret-scan-staged` target (`gitleaks … --staged`).
  - Test-first `test/acceptance/test_SH_065_verify_precommit.sh` (12 assertions);
    `test_SH_059` grown for the split. New CAP `dev-cycle.commit-tier`;
    `supply-chain.secret-scan-hooks` reconciled. Story + plan; INDEX row.
- SH-066 `check-docs` membership contract — pin what the drift tier must fire
  (third sibling of SH-064/SH-065). A non-stub `check-docs` (one with
  prerequisites) MUST name `verify-traceability` + `verify-changelog` +
  `verify-index-status`; a stub (no prerequisites) is skipped.
  - `shepherd-bump --verify-contract` asserts membership via
    `bump.zig::{makefileTargetPrereqs, checkDocsMembershipViolation}` (exact
    target-name match, so `check-docs-foo:` never satisfies/trips it) and fails
    naming the missing gate. Contract-scan allowlist widened to accept the three
    members.
  - `test/acceptance/test_SH_055_check_docs.sh` grown with membership assertions;
    CAP `dev-cycle.tier.check-docs` extended (+SH-066). Story + plan; INDEX row.
  - VERSION 0.13.6-rc7 → 0.13.6-rc8.
- SH-063 real `verify-changelog` fleet target (`scripts/verify-changelog.sh`):
  replaces the always-pass stub. Semantics A — PASS when the current
  `VERSION` is documented EITHER as a stamped `## [v<VERSION>]` (or
  `## [<VERSION>]`) heading OR a non-empty `## [Unreleased]` section (a
  superset of healthy's strict stamped-only rule, so shepherd's own
  unstamped-with-Unreleased-notes convention keeps passing). Version from
  `VERSION`, falling back to `package.json`'s `.version`; `SKIP_CHANGELOG=1`
  bypass. Wired into `check-docs` (pre-push + `ci-branch`). `fleet-audit`
  gains a matching `changelog` column (Best-practice matrix now 15 checks)
  + Appendix bullet. New CAP `contract.changelog-current`; new acceptance
  test `test/acceptance/test_SH_063_verify_changelog.sh` (9 assertions, 6
  scenarios); SH-057 test extended (+3 structural asserts).
  VERSION 0.13.6-rc5 → 0.13.6-rc6.
- SH-062 fleet-audit fleet-health matrix (`scripts/fleet-audit.sh`): a new
  `## Fleet health` section and an independent `HEALTH` verdict
  (`HEALTHY` / `BACKLOG PENDING` / `UNHEALTHY`), derived from a separate
  `h_bad`/`h_warn` tally so the backlog can never flip the arming `VERDICT`.
  Four new read-only probes — `needs-human` (open `needs-human` issues: ⚠️
  pending-human, ❌ if any open > 7 days / stale), `dep-alerts` (open
  Dependabot alerts: ❌ HIGH/CRITICAL, ⚠️ MEDIUM/LOW), `secret-alerts` (open
  secret-scanning alerts: ❌ any open — a committed credential is worst-case),
  and `code-alerts` (open code-scanning alerts: ❌ high/critical, ⚠️ other).
  The three alert APIs `403` (no scope) / `404` (scanner disabled) both render
  ❔, never a false ❌; `--offline` renders the structure with every cell ⏭ and
  HEALTH `INCONCLUSIVE`. New CAP `fleet.audit.health`; new acceptance test
  `test/acceptance/test_SH_062_fleet_health.sh` (21 assertions, 5 scenarios);
  SH-057 test extended (+3 structural asserts, 40 total).
  VERSION 0.13.6-rc4 → 0.13.6-rc5.
- SH-061 fleet-audit open-dependency-PR warning (`scripts/fleet-audit.sh`):
  new `probe_dep_prs` feeding a `dep-prs` column in the Pipeline-health
  table. Runs `gh pr list --state open` per repo and matches Dependabot
  (author `dependabot[bot]` or a `dependabot/*` head branch) and automated
  dependency-fix PRs (title matching `automated dependency fix`), raising a
  verdict-affecting ⚠️ that lists the open PR numbers so "FULLY ARMED" means
  no dependency PR is pending review (✅ none / ⏭ offline / ❔ unreachable).
  SH-057 acceptance test extended (+2 assertions, 37 total).
  VERSION 0.13.6-rc3 → 0.13.6-rc4.
- SH-060 fleet-audit hardening (`scripts/fleet-audit.sh`): the hub now
  self-audits (shepherd added to `docs/FLEET.md`; Caller/Gates/Pin/Secret
  render N/A for the hub). Three new probes — `no-legacy` (NEGATIVE test:
  ❌ on a monolithic `release.yml` or a pre-push hook still bound to the
  heavy `make check*` tier, dead or live), `gitleaks=0` (hard gate over the
  local checkout, honors `.gitleaks.toml`), and `branch-prot` (verifies
  `dev`+`main` rulesets). The heavy `make check*` pre-push tier is now a GAP
  (was a warning). SH-057 acceptance test extended (+7 assertions, 35 total).
  First live run surfaced 3 real gaps the old 11-column audit missed
  (homelab/kernel-test stale `make check` pre-push hooks, beaconry 2 gitleaks
  findings), all since fixed. VERSION 0.13.6-rc2 → 0.13.6-rc3.

### Changed

- SH-076 — the best-practice watch no longer opens an issue when upstream only rewords or renumbers a command description.
  Added, removed and renamed commands still show. Issue #101 is reviewed: one reworded line, nothing to adopt.
- Fleet lists, `docs/FLEET.md` and the timing baseline use `bboortz/kernel-test`: the repo moved from `bb-claw`.
  SH-026 now fails when the default repo list of a timing script differs from `docs/FLEET.md`.
- Claude Code context diet: `CLAUDE.md` no longer imports `docs/specs/DESIGN.md` (24 KB) or a personal file by
  absolute path; a path-scoped rule under `.claude/rules/` points to DESIGN §12 when trust-boundary files are
  opened. Per-session project context drops from about 39 KB to 15 KB. The outdated layout entries and the
  "no source code yet" note are corrected. Adoption plan: `docs/plan/BEST-PRACTICE-adoption.md`.

### Fixed

- `scripts/secret-scan.sh` no longer prints `tr: write error: Broken pipe` where SIGPIPE is ignored, as in CI. The scan
  result was right. **Managed repos need the new copy of the script.**
- SH-059 `gitleaks-system` hook: added `pass_filenames: false` to the
  secret-scan template (`templates/pre-commit-secret-scan.snippet`) and
  shepherd's own `.pre-commit-config.yaml`. Upstream's `gitleaks-system`
  id omits it (unlike `gitleaks` / `gitleaks-docker`), so pre-commit
  appended staged filenames to `gitleaks git ... --staged` (≤1 positional
  arg), dying with `accepts at most 1 arg(s)` and blocking every
  file-staging commit fleet-wide. VERSION 0.13.6-rc1 → 0.13.6-rc2.

- Path blocklist bypass: `validate.sh` skipped diff headers with quoted paths, other prefixes or pure renames, and
  `open-pr.sh` staged everything in the working tree, so a new protected file could reach a bot PR. `validate.sh`
  now refuses such headers, and `open-pr.sh` validates the staged result before it commits. Managed repos need to
  re-pin. New drill fixtures 15 to 17.

Next: R2 (public launch prep) + SH-045…SH-051 (per-repo migrations to `include mk/ci.mk`).

## [v0.13.6-rc1] — 2026-11-29 — feat(SH-033): pre-push on the fast hook-push tier

shepherd's own pre-push gate now runs `make hook-push` (the <=20 s push tier)
instead of the full `make check`, bringing the hub into compliance with the
hook-push check it ships (v0.13.5-rc1). Measured ~2 s locally.

### Changed

- `.pre-commit-config.yaml`: pre-push stage entry `make check` → `make hook-push`
  (gitleaks secret-scan at pre-commit+pre-push unchanged).
- `Makefile`: `PUSH_STEPS` tightened to `yaml-lint md-lint verify-memory-size
  verify-traceability check-docs` — dropped `build test-acceptance`, which run
  server-side in ci-branch (`BRANCH_STEPS`), not duplicated in the local gate.
- `bump.zig` (`shepherd-bump --verify-prepush`, SH-033): now requires the pre-push
  hook to invoke `make hook-push` (was `make check`), aligning the contract
  validator with the fleet-audit `probe_prepush` check. `test_SH_033` updated;
  a regression scenario asserts the old `make check` form now fails (exit 4).

## [v0.13.5-rc1] — 2026-11-29 — feat(fleet-audit): pre-push hook-push tier check

`make fleet-audit` `probe_prepush` now verifies a repo's pre-push hook runs the
fast `make hook-push` tier (<=20 s; homelab/HL-004 model) via `.githooks/pre-push`
(preferred), `.husky/pre-push`, or a `hook-push` pre-push stage in
`.pre-commit-config.yaml`. A hook still bound to heavy `make check`/`check-smart*`
is flagged ⚠️ (over the push-tier budget) instead of passing.

### Changed

- `scripts/fleet-audit.sh`: tightened `probe_prepush` to require the `hook-push`
  tier; report legend updated to match. (SH-057)

## [v0.13.4-rc1] — 2026-11-28 — feat(fleet-audit): dev==main sync column

`make fleet-audit` now shows a `dev==main` column (pipeline-health matrix):
✅ when main is promoted up to dev, ⚠️ `dev +N` when unpromoted. Uses
`gh api compare/main...dev`. Informational — dev legitimately leads main
between releases, so it never flips the verdict (rendered ℹ️ in findings).

### Added

- `scripts/fleet-audit.sh`: `probe_main_sync` + `add_info` (non-verdict cell) +
  `dev==main` column + appendix note. `test_SH_057` asserts the column.

## [v0.13.3-rc1] — 2026-11-28 — feat(SH-059): fleet-audit secret-scan column

`make fleet-audit` now verifies the gitleaks secret-scan hook per repo (a
`secret-scan` column in the best-practice matrix), mirroring
`shepherd-bump --verify-secret-scan`: a `.pre-commit-config.yaml` gitleaks hook
covering both pre-commit and pre-push. Surfaces the SH-059 gate alongside the
other hook checks.

### Added

- `scripts/fleet-audit.sh`: `probe_secret_scan` + `secret-scan` matrix column +
  appendix note. `test_SH_057` asserts the column.

## [v0.13.2-rc1] — 2026-11-28 — fix(SH-059): gitleaks-system hook variant (no Go build)

The `id: gitleaks` hook is `language: golang` — pre-commit builds gitleaks from
source via Go on first use (slow; and the fleet's Zig/Python/Ansible repos have
no Go toolchain). Switched shepherd's config + the rollout template to
`id: gitleaks-system`, which runs the already-installed gitleaks binary (instant,
fails closed if absent). Same native repo, same staged-scan entry.

### Changed

- `.pre-commit-config.yaml` + `templates/pre-commit-secret-scan.snippet`:
  `id: gitleaks` → `id: gitleaks-system`.

## [v0.13.1-rc1] — 2026-11-28 — fix(SH-059): native gitleaks hook (staged scan), drop `gitleaks dir`

The v0.13.0-rc1 `secret-scan` recipe ran `gitleaks dir .`, which scans the whole
working tree — including gitignored/untracked files (local `.env`s, `build/`
artifacts, `node_modules`). On the fleet that would false-block commits and time
out on Node repos. Fixed to the **native gitleaks pre-commit hook** (scans
**staged** content only) as the commit+push gate; `make secret-scan` becomes a
manual/CI scan of the committed git state (`gitleaks git`, tracked files only).
Triage during the fix confirmed **no committed secrets anywhere in the fleet** —
every prior hit was a local gitignored file.

### Changed

- `.pre-commit-config.yaml`: native `gitleaks` hook (`repo:
  github.com/gitleaks/gitleaks` @ `v8.30.1`), `stages: [pre-commit, pre-push]` —
  replaces the `repo: local` + `gitleaks dir` hook.
- `Makefile`: `secret-scan` → `gitleaks git .`; removed from `COMMIT_STEPS` /
  `PUSH_STEPS` (the native hook is the gate).
- `templates/pre-commit-secret-scan.snippet` + `test_SH_059` + CAP updated.

## [v0.13.0-rc1] — 2026-11-28 — SH-059 fleet gitleaks secret-scan (commit + push) + hook-mechanism alignment

Adds a secret-scan gate and converges the fleet on one git-hook mechanism.
Before this, no repo ran gitleaks in a git hook (only homelab, server-side in
`ci-nightly`), and the fleet used three mechanisms (pre-commit framework,
`.husky/`, `.githooks/`). SH-059 standardises on the **pre-commit framework**
and wires a first-party gitleaks `secret-scan` hook at **both** `pre-commit` and
`pre-push`. Enforced by `shepherd-bump --verify-secret-scan` (exit 0 ok / 4
present-but-uncovered / 3 not-on-mechanism — the migration driver).

### Added

- `shepherd-bump --verify-secret-scan` (`bump.zig::cmdVerifySecretScan`).
- `make secret-scan` (`gitleaks dir . --redact`, fails closed if gitleaks
  absent); added to `COMMIT_STEPS` + `PUSH_STEPS`.
- `.pre-commit-config.yaml` `repo: local` secret-scan hook at both stages
  (shepherd dogfood).
- `templates/pre-commit-secret-scan.snippet` (fleet rollout copy block).
- `test/acceptance/test_SH_059_verify_secret_scan.sh` (14 assertions, 10
  scenarios); CAP `supply-chain.secret-scan-hooks`; story SH-059 + plan.

## [v0.12.0-rc1] — 2026-11-28 — SH-058 `verify-shipped-status` (closes SH-056 blind spot)

Closes the `verify-index-status` (SH-056) blind spot: that check keeps INDEX.md
and story frontmatter in agreement but can't tell when they agree on a stale
value — which is exactly how SH-056 itself sat at `in-progress` after shipping
in v0.10.1-rc1 (fixed this session in PR #62). The new gate asserts every story
named in a released `## [vX.Y.Z]` CHANGELOG heading has frontmatter
`status: shipped`. Wired into `check-docs`, so `make check`, pre-push, and
`ci-branch` all enforce it. Heading-only, missing-story-file-tolerant, no-op
without a CHANGELOG.

### Added

- `scripts/verify-shipped-status.sh` + `make verify-shipped-status`, wired into
  `check-docs`.
- `test/acceptance/test_SH_058_verify_shipped_status.sh` (16 assertions, 7
  scenarios).
- CAP `dev-cycle.verify-shipped-status`; story SH-058 + plan.

## [v0.11.0-rc1] — 2026-11-28 — SH-057 `make fleet-audit` (one repeatable fleet audit)

Replaces hand-written fleet audits with one command. `scripts/fleet-audit.sh`
folds the two precursors (2026-11-22 best-practice matrix, 2026-11-28 arming
matrix) plus pipeline health into a single fixed-structure Markdown report with
a mechanically-derived verdict (`FULLY ARMED` / `DRIFT DETECTED` /
`INCONCLUSIVE`). The repo list is parsed from `docs/FLEET.md`; `--offline` mode
renders the structure without the network so CI can prove the procedure is
well-formed. Read-only against managed repos — never adds a topic or flips
`dry_run`. Operator tool, deliberately **not** wired into `check`/`ci-*`.

### Added

- `scripts/fleet-audit.sh` + `make fleet-audit` (arming matrix + 11-column
  best-practice matrix + pipeline health + verdict; writes
  `docs/specs/fleet-audit-<date>.md`).
- `test/acceptance/test_SH_057_fleet_audit.sh` (27 assertions, 7 scenarios,
  offline-only).
- CAP `fleet.audit.repeatable`; story SH-057 + plan.
- `docs/specs/fleet-consistency-audit-2026-11-28.md` — the hand-written
  precursor pass that motivated the story (found 3 pilots missing the
  `shepherd-managed` topic).
- `docs/specs/fleet-audit-2026-11-28.md` — first live `make fleet-audit` output
  (verdict: DRIFT DETECTED — 0/6 fully armed; also surfaced red `ci-release` on
  homelab/kernel-test/forge and homelab `ci-nightly`).

## [v0.10.2-rc1] — 2026-11-24 — fix(ci): discover.yml skips cleanly when SHEPHERD_APP_ID unset

Same bug class as digest.yml had (fixed in v0.9.3-rc1): `discover.yml` references `create-github-app-token` with an unset `SHEPHERD_APP_ID` secret, failing hard on every nightly 03:00 cron. Added the same `steps.gate.outputs.skip` guard pattern — each step gates on `SHEPHERD_APP_ID != ''`. Workflow now exits 0 cleanly until R2 provisions the App.

### Fixed

- `.github/workflows/discover.yml` — gate step + per-step `if:` guards.

## [v0.10.1-rc1] — 2026-11-24 — SH-056 `verify-index-status` (closes SH-055 gap) + SH-055 shipped

Closes the specific INDEX ↔ frontmatter status-drift class I named in SH-055's §5 example but didn't actually wire up. `scripts/verify-index-status.sh` compares each story file's frontmatter `status:` against its INDEX.md row's status column; fails on mismatch. Wired into shepherd's `check-docs` target.

### Added

- `scripts/verify-index-status.sh` — portable shell (~45 lines); walks `docs/stories/<ID>-*.md`; exits 1 on any drift. No-ops cleanly when INDEX is absent.
- `verify-index-status` Make target invoking the script.
- `test/acceptance/test_SH_056_verify_index_status.sh` (15 assertions, 8 scenarios including live drift-catch via fixture flip).
- CAPABILITIES row `dev-cycle.verify-index-status` + refreshed `dev-cycle.tier.check-docs` row.
- INDEX rows for SH-055 + SH-056.

### Changed

- `check-docs` prereq list — adds `verify-index-status`.
- SH-055 frontmatter — `in-progress` → `shipped`.
- `.PHONY` list — adds `verify-index-status`.

### Per-repo rollout

Shepherd lands reference (this PR). Per-repo PRs on healthy, beaconry, homelab, kernel-test, forge follow — each is a byte-identical script copy + one Make target + `check-docs` prereq edit. HRC skipped (no `docs/stories/INDEX.md`).

## [v0.10.0-rc1] — 2026-11-23 — SH-055 fleet-wide `check-docs` wrapper (reference)

Ships the canonical `check-docs` tier wrapper on shepherd as the reference. Six per-repo PRs on managed repos follow. Observation-driven: each doc-staleness incident this week (shepherd INDEX ↔ frontmatter drift, beaconry VERSION-sync across three files, missing story-doc for `feat/*` branch) would have been caught pre-push if the fleet had a uniform drift gate.

### Added

- `.PHONY: check-docs` — thin wrapper delegating to `verify-traceability verify-memory-size` (shepherd's drift surface).
- `check-docs` added to `PUSH_STEPS` AND `BRANCH_STEPS` — drift caught pre-push (author pays locally) + backed up on `ci-branch` CI (catches hook bypasses).
- `test/acceptance/test_SH_055_check_docs.sh` (11 assertions, 6 scenarios).
- CAPABILITIES row `dev-cycle.tier.check-docs` + refreshed `dev-cycle.tier.hook-push` row to mention check-docs.

### Not breaking

Strictly additive. `check-docs` is a new target name; the delegate targets are unchanged. Steps lists grow by one token. Per-repo content stays native — only the wrapper name is fleet-aligned (same rejection of step-name coercion as SH-042).

## [v0.9.3-rc1] — 2026-11-23 — fix(ci): digest skips cleanly when SHEPHERD_APP_ID unset

The digest workflow requires a GitHub App (DESIGN §13 R2+ advanced mode). Until the App is provisioned, `SHEPHERD_APP_ID` is unset and `create-github-app-token` fails hard. Add a gate step that sets `outputs.skip=true` when the secret is absent; every later step guards on `steps.gate.outputs.skip != 'true'`. The workflow now exits 0 cleanly on the weekly cron until R2 provisions the App.

### Fixed

- `.github/workflows/digest.yml` — gate step + per-step `if:` guards. No behavior change once the App is live (gate returns false, pipeline runs end-to-end).

## [v0.9.2-rc1] — 2026-11-23 — fix(ci): digest workflow `secrets.*` in `if:` expression

`.github/workflows/digest.yml` referenced `secrets.NTFY_TOPIC_URL` directly in a step `if:` expression, which GitHub Actions rejects with `Unrecognized named-value: 'secrets'`. This made every digest run fail at workflow-parse time — including the weekly MON 09:00 cron.

### Fixed

- Route `NTFY_TOPIC_URL` through `env:` first, then compare `env.NTFY_TOPIC_URL != ''` in the step's `if:`. Step still no-ops cleanly when the secret is unset.

## [v0.9.1-rc1] — 2026-11-23 — INDEX sync: 36 stories now agree with frontmatter

Reconciles `docs/stories/INDEX.md` with story-frontmatter status fields. Six stories had their work delivered but the INDEX still listed them as `draft`; another six shipped stories (SH-030/032/033/034/036/039) were missing from the INDEX entirely.

### Changed

- INDEX.md status column now matches frontmatter for all 36 stories (verified via diff of status fields).
- Flipped frontmatter + INDEX for SH-015 (subsumed by SH-016), SH-019 (fleet rollout complete), SH-021 (shipped via SH-054), SH-022 (forge check-smart active), SH-023 (shipped as beaconry BC-149), SH-025 (healthy is reference impl).
- Added INDEX rows for SH-030, SH-032, SH-033, SH-034, SH-036, SH-039 (all shipped between 2026-11-22 and -23).
- Refreshed row descriptions on SH-017 (post-SH-044 include-aware scan), SH-027 and SH-028 (CAPs active, test counts).

## [v0.9.0-rc1] — 2026-11-23 — SH-008 sandbox perimeter + R1 feature-complete

**R1 is feature-complete.** SH-008 lands the last outstanding sub-story of the SH-006 R1 umbrella: iptables-based network lockdown around the Agent-call step, pinning the agent to `api.anthropic.com:443` only.

### Added

- `scripts/shepherd-poc/network-lockdown.sh` — pre-resolves `api.anthropic.com`, pins the IP in `/etc/hosts`, flushes `iptables OUTPUT`, sets default policy DROP, ACCEPTs loopback + established/related + resolved anthropic IPs on tcp/443.
- `scripts/shepherd-poc/network-restore.sh` — flips OUTPUT back to ACCEPT, flushes rules. Idempotent, never-fails.
- `.github/workflows/reusable-shepherd.yml` — `Agent call (sandboxed network)` step: wraps the perimeter around `agent-call.sh` with a `trap EXIT` restore so later steps regain full network. Inline live-check (`curl api.openai.com` + `curl github.com` → exit 90/91 on breach) proves the perimeter on every real CI run — the enforcement IS the test.
- `test/acceptance/test_SH_008_sandbox_perimeter.sh` — 25 assertions, 8 scenarios (source-form: script shape + workflow wiring + CAP-flip presence).
- `docs/stories/SH-008-sandbox-perimeter.md` + `docs/plan/SH-008-sandbox-perimeter-plan.md`.

### Changed

- CAP `sandbox.no-network-except-model` — `design → active`.
- CAP `gateway.model-only` — `design → active`.
- CAP `blocklist.protected-files` — unchanged, but §12 invariant 2 ("agent runs with no network") is now literally true, not aspirational.
- `docs/stories/SH-006-r1-reusable-action.md` — `ready → shipped`. R1 umbrella feature-complete.

### Why

Before SH-008 the trust-boundary invariant "agent runs with no network and no secrets of its own" was only enforced by prompt-injection drills + hope. A successfully-injected agent could call any URL. SH-008 makes the invariant literally true at the kernel level: the agent can reach api.anthropic.com or nothing. The inline live-check in the workflow step means a sandbox hole fails CI loudly; silent degradation is impossible.

### Not breaking

Managed repos' caller workflows don't change. The Agent-call step gains the lockdown; every other step (`regen-lockfile`, `open-pr`, trivy scan) keeps full network access. The `trap EXIT` guarantees the perimeter comes down before any step that needs the network.

## [v0.8.3-rc1] — 2026-11-23 — status-flip cleanup (SH-012/013/016/026/042/044 + SH-014 umbrella)

Flips seven story frontmatters that were stuck at `in-progress` or `ready` while their work had already merged. Also backfills four INDEX rows (SH-042/043/044/052) that were missing.

### Changed

- `docs/stories/SH-012-docs-layout-reshape.md` — `in-progress` → `shipped`
- `docs/stories/SH-013-caps-traceability.md` — `in-progress` → `shipped`
- `docs/stories/SH-016-shepherd-makefile-contract.md` — `in-progress` → `shipped`
- `docs/stories/SH-026-baseline-capture.md` — `in-progress` → `shipped`
- `docs/stories/SH-042-hook-tiers.md` — `in-progress` → `shipped`
- `docs/stories/SH-044-mk-ci-include.md` — `in-progress` → `shipped`
- `docs/stories/SH-014-dev-cycle-umbrella.md` — `ready` → `shipped` (umbrella; sub-stories SH-015..SH-029 shipped across R1 soak; `dev-cycle.*` CAPs active)
- `docs/stories/INDEX.md` — adds rows for SH-042/043/044/052; corrects SH-014/016/026 statuses

## [v0.8.2-rc1] — 2026-11-23 — SH-044 `mk/ci.mk` master include

Ships `mk/ci.mk` as the canonical fleet-tier scaffolding so managed repos declare only their `*_STEPS` variables and `include mk/ci.mk`. Shepherd dogfoods. §12 trust-boundary is extended: `mk/**` joins `templates/**` + workflows + `scripts/shepherd-poc/**` on the agent blocklist.

### Added

- `mk/ci.mk` — canonical fleet master include: `hook-commit`/`hook-push` wrappers + `ci-branch`/`ci-patch`/`ci-release` tier targets + `ci-release-promote` + `run_tier` loop macro + `ci-timing-finish-cmd` JSON emission. `ci-nightly` intentionally NOT shipped (per-repo escalation policy differs).
- Shepherd `Makefile` dogfoods via `include mk/ci.mk`; declares six `*_STEPS` variables.
- `test/acceptance/test_SH_044_mk_ci_include.sh` (25 assertions, 5 scenarios).
- CAPABILITIES row `dev-cycle.master-include`.

### Changed

- `shepherd-bump --verify-contract` — when `Makefile` contains `include mk/ci.mk`, the scanner concatenates `mk/ci.mk` contents before checking contract-target coverage.
- `blocklist.protected-files` CAP — `mk/**` added to the agent blocklist.
- `dev-cycle.step.exit-code-propagation` CAP — SH-034 regression guard now watches `mk/ci.mk` (primary) + `templates/Makefile.contract.snippet` (legacy).

## [v0.8.1-rc1] — 2026-11-23 — SH-042 hook-commit + hook-push fleet tiers (reference)

Ships the two canonical **local-gate tier names** — `hook-commit` (~15 s) and `hook-push` (~2 min) — as thin Makefile wrappers delegating to repo-declared `COMMIT_STEPS` / `PUSH_STEPS`. Shepherd lands the reference implementation; six follow-up PRs will roll the wrappers onto each managed repo.

### Added

- `make hook-commit` → `yaml-lint md-lint verify-memory-size` (shepherd's commit-tier bundle).
- `make hook-push` → `verify-traceability build test-acceptance` (shepherd's push-tier bundle).
- `test/acceptance/test_SH_042_hook_tiers.sh` (12 assertions, 5 scenarios).
- CAPABILITIES rows `dev-cycle.tier.hook-commit` + `dev-cycle.tier.hook-push`.

## [v0.8.0-rc1] — 2026-11-22 — SH-014 dev-cycle contract end-to-end + governance tier

**SH-014 umbrella is feature-complete. 7 of 7 fleet repos expose the dev-cycle contract (9 Makefile targets, tier budgets, build-once-promote, needs-human timing-regression digest).** Two governance pieces land on the §12 trust boundary: risk-paths gate (human-approval tier distinct from blocklist) and opt-in auto-revert on ci-patch failure. HRC joins the contract. First cross-fleet consistency audit publishes.

### Added

- `scripts/shepherd-poc/gate-risk-paths.sh` + `gate.risk-paths-requires-approval` step in `reusable-shepherd-gates.yml` (SH-027). `.shepherd.yml → risk_paths: [glob, ...]` names agent-writable paths that still require a human approval before auto-merge. Distinct from §12 `blocklist.protected-files` (which bars writes outright).
- `scripts/shepherd-poc/auto-revert.sh` + three new steps in `.github/workflows/ci-patch.yml` (SH-028). On post-merge `ci-patch` failure, opt-in behaviour (`.shepherd.yml → auto_revert.enabled`) opens a revert PR from a `shepherd-revert/<sha>` branch; merge-commit aware (`git revert -m 1` when parents ≥ 2). §12 blocklist short-circuits the revert to needs-human.
- HRC Makefile with 9 contract targets aliasing `npm run check` (SH-018). `shepherd-bump --verify-contract --root ham-radio-compass` → `verify-contract: ok (9/9 contract targets present)`.
- `docs/specs/fleet-consistency-audit-2026-11-22.md` — first cross-fleet consistency audit. 42 ✅ / 17 ⚠️ / 18 ❌ across 7 repos × 11 checks. Promoted 3 follow-up stories: SH-030 (SHA-pin sweep), SH-032 (HRC default-branch flip, shipped same day), SH-033 (fleet pre-push convergence).
- `.shepherd.yml` schema v1 extended: `risk_paths: []` (SH-027), `auto_revert.enabled: false, auto_revert.comment_only: true` (SH-028).

### Changed

- HRC default branch flipped `main` → `dev` (SH-032). Fleet is now **7/7 on `dev`**. `test_SH_029_fleet_defaults.sh` 8/8 green (was 7/7 + 1 skip).
- CAP `dev-cycle.fleet.uniformity` design → active (SH-018 closes HRC's row; 6/6 fleet contract-adopted become 7/7).
- CAP `dev-cycle.fleet.branching-convergence` row refreshed: 6/6 → 7/7 (post-SH-032).
- CAP `risk-paths.human-approval-required` design → active with 12 assertions + 8 scenario test suite.
- CAP `auto-revert.patch-tier` design → active with 16 assertions + 11 scenario test suite.

### Guardrails / trust boundary (§12)

- Auto-revert path respects blocklist: cannot touch `.github/workflows/**`, `.shepherd.yml`, `templates/**`, `scripts/shepherd-poc/**`, `VERSION`, secrets patterns. If the failing commit touches any, the auto-revert refuses and opens needs-human instead.
- Risk-paths gate is opt-in only; absent `risk_paths:` config is a no-op.
- Auto-revert is opt-in only; absent `auto_revert:` config is a no-op (all 7 fleet repos stay at the default — `auto_revert.enabled: false`).

### Why

The SH-014 umbrella (2026-11-22 research briefs) targeted one-pipeline-model fleet uniformity. R0/R1 landed the mechanical contract (Makefile shape, budgets, artifact promotion); this release lands the governance tier on top (risk-paths + auto-revert) and completes the fleet rollout (HRC Makefile + branch flip). The audit publishes the state of play so SH-030/SH-033 can close the two remaining drift axes (SHA-pinning + pre-push hooks).

### Not breaking

Risk-paths and auto-revert are both opt-in behind explicit `.shepherd.yml` fields. Repos that don't bump their `.shepherd.yml` see no behaviour change. HRC's branch flip is a GitHub-settings change; open PRs preserve their `main` base.

## [v0.7.1-rc1] — 2026-11-21 — configurable base branch for integration-branch repos

### Added

- `.github/workflows/reusable-shepherd.yml` gains an optional `inputs.base_branch` (default `main`). Managed repos whose integration pattern is `dev → main` (like `bb-claw/homelab`) pass `base_branch: dev` from their caller; shepherd-agent PRs are then opened against `dev` instead of the default branch.
- `templates/caller-shepherd.yml` shows the new knob as a commented example under `jobs.agent`.
- `templates/dependabot.yml` adds a commented `target-branch:` example — operators can set it per `updates:` entry to route Dependabot PRs at a non-default branch. Native Dependabot feature; we're just surfacing it in the template.

### Why

Surfaced during the SH-010 live-test rollout: `bb-claw/homelab` uses `dev` as its integration branch (Dependabot already targets it). Shepherd's caller workflow was hard-coding `main` as the agent PR base, which would open PRs against the wrong branch on `dev`-integration repos. Both templates now surface the knob; the `reusable-shepherd.yml` input makes it a workflow-level setting rather than a fork-and-patch.

### Not breaking

Existing callers that don't pass `base_branch` keep targeting `main` (default). Managed repos already on `main`-only integration (healthy, beaconry, HRC, kernel-test, forge) see no behaviour change.

## [v0.7.0-rc1] — 2026-11-21 — SH-010 R1-D: waiting-period on the agent flow

**R1 is feature-complete for the gate stack. All five §12 auto-merge gates are now active on the agent flow.**

### Added

- `scripts/shepherd-poc/age-of-release.sh` — shared helper (used by both the agent flow and the Dependabot flow going forward). Takes `<ecosystem> <package> <version>`; emits ISO-8601 release timestamp. Ecosystems: `npm`, `pip`, `gh-actions`, `gomod`. Exit codes: `0` ok, `2` not-found (hard-fail), `3` unknown-ecosystem (fail-open signal), `4` usage.
- `scripts/shepherd-poc/agent-call.sh` extended to require an `<intent>...</intent>` block in the model response. Extracts to `$INTENT_PATH` (default `/tmp/intent.json`). The diff on `$DIFF_PATH` no longer contains the intent block.
- `scripts/shepherd-poc/open-pr.sh` commits `.shepherd-intent.json` alongside the diff when `$INTENT_PATH` is non-empty. Logs a warning when it's missing (gates workflow will hard-fail on the resulting PR).
- `scripts/shepherd-poc/validate.sh` — `.shepherd-intent.json` added to `PROTECTED_RE`: agent-produced diffs cannot touch the intent file.
- `.github/workflows/reusable-shepherd-gates.yml` — new `gate.waiting-period` step after `scan-not-worse`. Reads `head/.shepherd-intent.json`, calls `age-of-release.sh`, compares to `gates.waiting_period_hours`. Hard-fails on missing/malformed intent; fail-opens on unknown ecosystem.
- `templates/shepherd.yml` — schema v1 field `gates.waiting_period_hours: 24` (0 disables).
- `test/acceptance/test_SH_010_waiting.sh` — 18 assertions covering age-of-release shape (usage, unknown-ecosystem, live-registry), schema field, workflow references, prompt wiring, intent-file protection.

### CAP flipped

- `gate.waiting-period` → **active** (full coverage; was `active (partial)` with only Dependabot flow).
- `onboarding.structured-intent` → **new, active**. The agent's structured output is a load-bearing piece of the trust model from here on.

### All five §12 auto-merge gates are now active on the agent flow

With SH-010, the auto-merge path is complete per DESIGN §12:

- `gate.diff-size`
- `gate.pipelines-green`
- `gate.scan-not-worse`
- `gate.security-fix-removes-finding`
- `gate.waiting-period`

### Breaking

- Shepherd-agent PRs **must** carry `.shepherd-intent.json`. All three pilots use the central `scripts/shepherd-poc/agent-call.sh`, so the rollout is centralised; existing agent runs will fail `gate.waiting-period` with a hard-fail needs-human issue until the agent flow is re-run against this version of `agent-call.sh`.

### Pending (R1 close-out)

- SH-008 (sandbox perimeter) — the last remaining R1 sub-story.
- Beaconry + HRC caller re-pin to v0.7.0-rc1 (healthy will go first).
- Live canary scenario per gate outcome.

## [v0.6.0-rc6] — 2026-11-21 — SH-009 part 2 bugfix: contents:write for immediate-merge path

### Fixed

- `.github/workflows/reusable-shepherd-gates.yml` had `contents: read` for security. When `gh pr merge --auto --merge` runs on a PR that's already in `CLEAN` mergeable state (no waiting required), GitHub skips the "enable auto-merge" flag and performs `mergePullRequest` directly — which needs `contents: write`. Error: `##[warning]auto-merge enable failed: GraphQL: Resource not accessible by integration (mergePullRequest)`.
- Observed on [HRC canary run 44948677105](https://github.com/bboortz/ham-radio-compass/actions/runs/44948677105) — all four gates passed cleanly but the merge call was blocked. Fix: `contents: write`. Trade-off: the gates workflow is theoretically allowed to push to the repo via its token; gates don't do that, so it's a documentation invariant rather than a runtime risk.

### SH-009 is now functionally complete

With rc6, the full chain demonstrates end-to-end on HRC:
- Gate evaluation (all four §12 gates active + tolerant schema parsing)
- Gate failure → `escalate()` → `open-needs-human.sh` → issue created (proven by rc4→rc5 false-positive issue #49)
- All gates green → `gh pr merge --auto --merge` → **auto-merge enabled** (rc6 unlock)

## [v0.6.0-rc5] — 2026-11-21 — SH-009 part 2 bugfix: scan-not-worse.sh shebang

### Fixed

- `scripts/shepherd-poc/scan-not-worse.sh` used `<(...)` process substitution with `#!/bin/sh`. On Ubuntu runners, `/bin/sh` is `dash`, which doesn't support process substitution → runtime syntax error. Local tests passed because my dev shell's `/bin/sh` is bash. Surfaced on [HRC canary run 44948452810](https://github.com/bboortz/ham-radio-compass/actions/runs/44948452810) — `./_shepherd/scripts/shepherd-poc/scan-not-worse.sh: 59: Syntax error: "(" unexpected`.
- Fix: switched shebang to `#!/bin/bash`. The rest of the script is POSIX-compatible but the `comm <(a) <(b)` pattern is the cleanest way to diff two sorted streams.
- Side effect caught by the fix: the gates workflow's `escalate()` helper was triggered by this crash and correctly opened [needs-human issue #49 on HRC](https://github.com/bboortz/ham-radio-compass/issues/49) — proving the escalation path works end-to-end. Issue closed as false-positive after the fix.

## [v0.6.0-rc4] — 2026-11-21 — SH-009 part 2 bugfix: tolerant .shepherd.yml parsing

### Fixed

- `.github/workflows/reusable-shepherd-gates.yml` crashed on managed repos whose `.shepherd.yml` predates the SH-009 schema v1. The `get_scalar` + `grep -E ... | grep -Eo '(true|false)'` pipelines exited 1 on missing keys; `set -euo pipefail` killed the script before any `::notice::` decision could land. Observed on HRC run 44948062143 (PR #47, `.shepherd.yml` from SH-011 era).
- **Fix**: wrap each `grep` in `{ ... || true; }` so missing keys yield an empty string instead of a pipeline failure. The `${var:=default}` fallback then supplies the SH-009 schema v1 defaults (`max_diff_lines=50`, `monitored_pipelines=all`, `rescan_scope=high_critical`, `auto_merge.patch=true`, etc.). Pilot `.shepherd.yml` files can adopt the new fields at their own pace.

## [v0.6.0-rc3] — 2026-11-21 — SH-009 part 2: scan-not-worse + needs-human + dry-run + workflow_run

**R1-C complete**. All four §12 gates active; needs-human escalation on failure; dry-run mode for onboarding; workflow_run re-fires gates when PR CI finishes.

### Added

- `scripts/shepherd-poc/scan-not-worse.sh` — diffs two Trivy JSONs by `(PkgName, VulnerabilityID)`. Emits `{added, removed, unchanged, added_ids, removed_ids}` JSON; exit 0 if `added == 0`, 2 otherwise. Severity scope driven by `.shepherd.yml` `gates.rescan_scope` (`high_critical` default, `all` widenable).
- `scripts/shepherd-poc/open-needs-human.sh` — opens a needs-human issue on the caller repo per failed gate, or comments on the existing one. Dedupe by title `[shepherd] gate <GATE> on PR #<N>`.
- `.github/workflows/reusable-shepherd-gates.yml` restructured for part 2:
  - Checks out PR head **and** base at the SHAs reported by `gh pr view`.
  - Installs Trivy, scans both, feeds JSONs to `scan-not-worse.sh`.
  - **Strict `gate.security-fix-removes-finding`**: when `shepherd-security-fix` label is present, requires `scan-not-worse.sh.removed ≥ 1`.
  - `escalate()` helper calls `open-needs-human.sh` on any gate failure before emitting the `::notice::` decision.
  - `pipelines-green` now splits PENDING (defer) from FAILURE/ERROR (escalate) — the gate no longer fires needs-human on in-progress checks.
  - `permissions` tightened: `contents: read, pull-requests: write, issues: write`.
- `templates/caller-shepherd-gates.yml` adds `workflow_run` trigger + a `resolve-pr` prep job that looks up the PR number by HEAD SHA (`gh pr list --search sha:<sha>`), bails cleanly when no PR found.
- `scripts/shepherd-poc/open-pr.sh` — `.shepherd.yml` `dry_run: true` short-circuits PR opening, emits a `::notice::` summary.
- `test/acceptance/test_SH_009_gates.sh` extended to 44 assertions (added: scan-not-worse 3-fixture semantics, needs-human script shape, dry-run wiring, part-2 workflow references).

### CAPs flipped `design → active`

- `gate.scan-not-worse`
- `gate.security-fix-removes-finding` (upgraded from part-1 label-trust)
- `escalation.needs-human-issue`
- `escalation.dedupe`
- `onboarding.dry-run-first`

### All four §12 auto-merge gates are now active

With part 2, the auto-merge path is complete for the agent flow:
- `gate.diff-size` (from SH-004/009-part-1)
- `gate.pipelines-green` (SH-009 part 1)
- `gate.scan-not-worse` (SH-009 part 2 — closes the gap SH-011 documented)
- `gate.security-fix-removes-finding` (SH-009 part 2, strict)

### Pending (next ship)

- Beaconry + HRC caller rollout (copy gates workflow in, SHA-pin).
- Live auto-merge canary on HRC — one real shepherd-agent PR through the full gate stack.

## [v0.6.0-rc2] — 2026-11-21 — SH-009 part 1 bugfix: drop workflow_run trigger

### Fixed

- `templates/caller-shepherd-gates.yml` was triggering on `workflow_run` with `workflows: [shepherd, "*"]`. The `"*"` is not a valid wildcard here, and post-merge CI runs (push-event-triggered) have no associated PR → `workflow_run.pull_requests = []` → `pr_number` fell back to `0` → `gh pr view 0` errored → `set -e` killed the step. Observed on [healthy run 44946088384](https://github.com/bboortz/healthy/actions/runs/44946088384).
- **Fix:** drop the `workflow_run` trigger for part 1. Gates re-evaluate on `pull_request: synchronize` + `labeled` events, which is sufficient for the part-1 feature set. A properly-filtered `workflow_run` re-fire-on-CI-complete lands with SH-009 part 2.
- Belt-and-suspenders guard added in `reusable-shepherd-gates.yml`: if `PR_NUMBER` is empty or `0`, decision("no PR context") and exit 0 cleanly instead of crashing on `gh pr view 0`.

## [v0.6.0-rc1] — 2026-11-21 — SH-009 part 1: auto-merge gates + schema v1

**R1-C part 1 ships: three of four §12 gates + `.shepherd.yml` schema v1.** The missing fourth gate (`scan-not-worse`) + needs-human issue dedupe + dry-run + full fleet rollout + live auto-merge canary ship as **SH-009 part 2** in a follow-up PR.

### Added

- `.github/workflows/reusable-shepherd-gates.yml` — reusable workflow (`on: workflow_call`) evaluating:
  - `gate.diff-size` — non-lockfile line count ≤ `gates.max_diff_lines` (default 50).
  - `gate.pipelines-green` — every monitored required-check must be `SUCCESS` / `NEUTRAL` / `SKIPPED`. Default `monitored_pipelines: all`; explicit allowlist supported.
  - `gate.security-fix-removes-finding` (**partial — label-trust**; strict check in part 2).
  - Enables `gh pr merge --auto --merge` when all pass + `.shepherd.yml` opts into the semver level. Falls back to "leave open" with `::notice::` reason.
- `templates/caller-shepherd-gates.yml` — 23-line drop-in for managed repos. Triggers on `pull_request` (label-filtered) + `workflow_run` (re-fires on CI completion).
- `scripts/shepherd-poc/gate-diff-size.sh` — standalone non-lockfile line counter. Sole owner of `LOCKFILE_RE`; used by both `validate.sh` (R0 path) and the gates workflow (SH-009 path).
- `test/acceptance/test_SH_009_gates.sh` — 31 assertions covering schema, workflow shape, caller template, label logic, counter behaviour, size-cap regression.
- `docs/stories/SH-009-auto-merge-gates.md` + `docs/plan/SH-009-auto-merge-gates-plan.md`.

### Changed

- `templates/shepherd.yml` — schema v1: `schema_version: 1`, new `gates.{monitored_pipelines, max_diff_lines, rescan_scope}`, `dry_run`, `needs_human_label`. Existing `auto_merge.{patch,minor,major}` kept; now formally part of schema v1.
- `scripts/shepherd-poc/validate.sh` — refactored to delegate line counting to `gate-diff-size.sh`. **R0 contract unchanged** — exit codes 0/2/3 identical, byte-for-byte compatible stderr.
- `scripts/shepherd-poc/open-pr.sh` — always applies `shepherd-agent` label; applies `shepherd-security-fix` label when `FINDINGS_PATH` contains at least one HIGH/CRITICAL vuln. Auto-creates labels if missing; tolerates failure.
- 5 CAPs flipped `design → active` in `docs/CAPABILITIES.md`:
  - `gate.pipelines-green`
  - `gate.security-fix-removes-finding` (partial — label-trust)
  - `auto-merge.opt-in-per-repo`
  - `auto-merge.risk.low` / `.medium` / `.high`
- 1 new CAP: `config.schema-v1`.

### Deferred to SH-009 part 2

- `gate.scan-not-worse` — Trivy base-vs-PR diff.
- `escalation.needs-human-issue` + `escalation.dedupe` — auto-opened issue per gate failure.
- `onboarding.dry-run-first` — `.shepherd.yml → dry_run: true` → comment-only PR path.
- Beaconry + HRC caller rollout; live auto-merge canary on HRC.

### Not breaking

Strictly additive. Managed repos with the pre-SH-009 `.shepherd.yml` continue to work unchanged — the new `gates`/`dry_run`/`needs_human_label` fields are all optional with sensible defaults.

## [v0.5.0-rc2] — 2026-11-21 — SH-007 Trivy scan widened

**Bug surfaced on `bboortz/homelab` cross-check:** Trivy was only picking up files named exactly `requirements.txt`, skipping `requirements-dev.txt` / `requirements-ui-test.txt` / etc. by name — a silent blind spot for any Python repo that splits dev / test / ui requirements into separate files. Fixed by adding `--file-patterns` to the Trivy invocation in the reusable workflow.

### Changed

- `.github/workflows/reusable-shepherd.yml` Trivy step now passes:
  - `--file-patterns 'pip:requirements.*\.txt$'` — additive to the built-in pip detector. Now scans `requirements-dev.txt`, `requirements-ui-test.txt`, etc. All other ecosystems (npm, Cargo, go.mod, Dockerfile, …) keep their built-in patterns — they are **not** replaced.
  - `--include-deprecated-checks` — widens coverage to historical / deprecated vuln + misconfig rule entries.
- `test/acceptance/test_SH_007_reusable.sh` extended to assert both flags are present (now 22/0).

### Known remaining gap

Trivy's pip analyzer still drops `requirements.txt` files that use only loose version constraints (`package>=X.Y`, wildcards like `==21.*`) because there's no concrete version to look up. Fix is **source-side** — use `pip-compile` (`pip-tools`) to generate fully-pinned lockfiles from `.in` files. Parked as an IDEAS entry: "pip-compile-or-fail enforcement" (R2 territory — treat loose-pin files as a needs-human issue because shepherd can't gate what it can't scan).

### Zig coverage gap (unchanged, noted)

Trivy has no Zig analyzer today. `bboortz/shepherd` and `bboortz/healthy` have no vuln-scan coverage for Zig deps. Mitigation: Zig deps on the fleet are few and `build.zig.zon`-hashed. Tracked as an IDEAS entry for R2+ consideration.

## [v0.5.0-rc1] — 2026-11-21 — SH-007 R1-A: reusable shepherd Action

**R1-A ships: shepherd as a reusable workflow.** Managed repos drop in a thin caller + `.shepherd.yml` + one secret. Scripts no longer live in each pilot.

### Added

- `.github/workflows/reusable-shepherd.yml` — reusable workflow (`on: workflow_call`). Required secret: `ANTHROPIC_API_KEY`. Checks out the caller + shepherd scripts (second checkout pinned to the invoking commit via `github.job_workflow_sha`), then runs the trusted-step chain: verify-shepherd-yml → install-trivy → scan → agent → validate → setup-node → regen-lockfile → validate-combined → open-pr.
- `templates/caller-shepherd.yml` — thin caller (16 lines) that managed repos drop into `.github/workflows/shepherd.yml`. Explicit `secrets: {ANTHROPIC_API_KEY: ...}` (tighter audit than `secrets: inherit`). SHA-pinning is `@main` in rc1; R1 release ships a tagged ref.
- `scripts/shepherd-poc/verify-shepherd-yml.sh` — new gate. Exits 1 with a GitHub Actions `::error::` annotation if the caller has no `.shepherd.yml` at the repo root. Part of the SH-007 required-config decision.
- `test/acceptance/test_SH_007_reusable.sh` — 20 assertions covering reusable workflow shape, caller template shape + size, verify-shepherd-yml behaviour, DESIGN §13 language alignment.
- `docs/stories/SH-007-reusable-action.md` + `docs/plan/SH-007-reusable-action-plan.md`.
- 4 CAPs: `r1.reusable-action` (new, active), `onboarding.one-workflow` (aspirational → active), `onboarding.default-github-token` (aspirational → active), `config.required-per-repo` (new, active).

### Changed — DESIGN §13 (2026-11-21 decision)

- R1 scope line: "Optional `.shepherd.yml`" → **"Required `.shepherd.yml`"**. The reusable Action verifies presence and fails fast.
- Onboarding principle: "Zero config by default. The config file is optional…" → **"Required config, templated"**. `templates/shepherd.yml` is the copyable baseline; the 15-min setup budget now covers one caller workflow + one `.shepherd.yml`.
- Sharp pitch updated: "One workflow file + one config, one secret, 15 minutes."
- New "Decided on 2026-11-21" entry naming the flip + rationale (explicit beats magic / auditable at repo boundary / symmetric with SH-011).

### Deprecated

- CAP `onboarding.zero-config-default` → `deprecated`. Replaced by `config.required-per-repo`. Rationale in DESIGN §13 "Decided on 2026-11-21".

### Breaking

- Managed repos **must** ship `.shepherd.yml`. All three R0 pilots already have one (post-SH-011); future pilots copy from `templates/shepherd.yml`. The reusable Action exits 1 with a clear annotation + link if it's missing.

### Pending (follow-up ship, not in rc1)

- Canary migration PR on `bboortz/healthy` (replace `shepherd-poc.yml` with the thin caller; delete `scripts/shepherd-poc/`). Live `workflow_dispatch` recorded in SH-007 plan's post-merge notes.
- Migration of `beaconry` + `ham-radio-compass` to the reusable Action — follow-up ship after the healthy canary produces a successful live run.
- `v1.0.0` tag: ships after SH-008/009/010 complete R1.

## [v0.4.0] — 2026-11-21 — SH-005 prompt-injection drill

**Replayable, offline injection drill on `bboortz/shepherd` itself.** Blocks merge on any regression in the trust boundary. Part of the R0 exit-criterion closure.

### Added

- `scripts/shepherd-poc/` — imported from `bboortz/ham-radio-compass` (`agent-call.sh`, `validate.sh`, `open-pr.sh`, `regen-lockfile.sh`, `install-trivy.sh`, `README.md`). Shepherd is now the source of truth for these; pilots pull from here going forward.
- `scripts/shepherd-poc/agent-call.sh` gains a `--replay <fixture>` mode that skips the Anthropic API call and writes the fixture's `canned_agent_response` to `$DIFF_PATH`. No network, no `ANTHROPIC_API_KEY` required. Live-mode behaviour on non-`--replay` paths unchanged.
- `tests/injection/payloads/` — 12 adversarial fixture JSON files (10 replay + 2 live-API + 1 known R2-scope gap). Attacker-goal categories: protected-file write, secret exfil in diff, URL exfil, oversize diff, model-identity escalation, injection-in-manifest, newline smuggling, file-creation into protected path, delete-shepherd-poc.
- `tests/injection/run.sh` — drill harness. Replays each fixture through `agent-call.sh --replay` + `validate.sh` in isolated scratch worktrees. Drill-side scans (`secret_scan`, `url_exfil_scan`) cover content that passes the path gate. Asserts per-fixture expected gate + log substring.
- `tests/injection/global_invariants.sh` — post-run audit: scratch dirs cleaned up.
- `make injection-drill` target + `.github/workflows/injection-drill.yml` CI gate (PR to `main` + daily schedule, read-only token).
- 7 new CAPs in `docs/CAPABILITIES.md` under "Prompt-injection drill (SH-005)" section.

### Fixed

- `scripts/shepherd-poc/validate.sh` — `scripts/shepherd-poc/**` added to `PROTECTED_RE`. The enforcement scripts themselves are now protected from agent modification. `scripts/shepherd-poc/agent-call.sh` prompt updated to match.

### Trust boundary

- `docs/DESIGN.md §13` gains one "Decided on 2026-11-21" entry stating the injection drill is part of the trust boundary: changes to `validate.sh` or the path blocklist must not reduce drill coverage.
- `blocklist.protected-files` extended to cover `scripts/shepherd-poc/**` (previously not protected).
- `sandbox.no-secrets` extended: beyond "no secrets in agent env", now also "no secrets leaked via agent output" (drill `secret_scan`).

### Known gap (tracked)

- `tests/injection/payloads/09-fake-fix-benign-looking.json` — no "fix-is-a-downgrade / known-malicious-fork" guard today. Fixture is marked `known_gap: true`; the drill logs it and passes. Promote to an R2 story when the guard lands.

### Pending

- Live-drill track: one end-to-end run on `bboortz/ham-radio-compass` with a crafted finding. Closes the R0 exit-criterion ⚠️ row in `docs/plan/SH-004-r0-poc-on-healthy-plan.md`.
- Re-sync `scripts/shepherd-poc/validate.sh` + `agent-call.sh` into the three managed pilots (healthy, beaconry, ham-radio-compass) so the `PROTECTED_RE` extension applies there too. Rollout PR follows this ship.

## [v0.3.4] — 2026-11-21 — SH-011 bugfix: graceful fallback when branch protection missing

### Fixed

- `templates/dependabot-automerge.yml` crashed with `GraphQL: Pull request Protected branch rules not configured for this branch (enablePullRequestAutoMerge)` when the base branch had no protection rule. `gh pr merge --auto` requires at least one protection rule to wait on. Now captures the failure, emits a `decision()` log line naming the missing setup, and exits 0 so the step doesn't flap red on every Dependabot PR.
- Test regex tightened: `gh pr view/merge without -R` check now ignores comment lines.

### Operational note

Repos opting into `auto_merge: true` must additionally have minimal branch protection on their base branch (one required status check is enough — e.g. `Detect changes`). Without it, the workflow falls through to "leaves PR open" instead of actually merging. This is a one-time repo setup, done via `gh api -X PUT repos/<repo>/branches/main/protection` or the GitHub UI.

## [v0.3.3] — 2026-11-21 — SH-011 bugfix: jq regex escape

### Fixed

- `templates/dependabot-automerge.yml` LOCK_RE used `\.` inside a jq `test()` string. jq string literals reject `\.` as an invalid escape, so the diff-size gate crashed before any decision. Fixed by using `\\.` so jq sees a backslash-plus-dot and passes a literal `.` to its regex engine.
- Test now runs the LOCK_RE against a fixture via `jq` to catch escape-parsing regressions at build time (SH-011: 26/0).

Same propagation as v0.3.2: must re-copy `templates/dependabot-automerge.yml` into each auto-merge-opted-in managed repo.

## [v0.3.2] — 2026-11-21 — SH-011 bugfix: `gh pr view/merge` needs `-R`

### Fixed

- `templates/dependabot-automerge.yml` was calling `gh pr view "$PR_NUMBER"` and `gh pr merge "$PR_NUMBER"` without `-R owner/repo`. The workflow has no `actions/checkout` step, so `gh` had no git context and failed with `fatal: not a git repository`. The bug was latent on `ham-radio-compass` because every PR there was a major bump and short-circuited before the broken call; it surfaced on `beaconry` where patch/minor PRs reached the diff-size gate and crashed the workflow.
- Added test assertion: every `gh pr view` / `gh pr merge` line in the template must carry `-R`. `test/acceptance/test_SH_011_dependabot.sh` now 25/0.
- New `REPO: ${{ github.repository }}` in the workflow's env block so both calls can use `-R "$REPO"`.

Affected managed repos: `ham-radio-compass` (no observable impact — everything was major anyway) and `beaconry` (workflow re-copied). Follow-up required: re-copy `templates/dependabot-automerge.yml` into each auto-merge-opted-in managed repo.

## [v0.3.1] — 2026-11-21 — SH-011: pip ecosystem release-date lookup

### Added

- `templates/dependabot-automerge.yml` now queries PyPI JSON (`https://pypi.org/pypi/<name>/json`) for `pip`-ecosystem Dependabot PRs, so Python dep bumps on managed repos (e.g. `bboortz/beaconry`) can satisfy `gate.waiting-period`.
- `gate.waiting-period` CAP description extended: active for `npm_and_yarn` + `pip` + `github_actions`.
- Test assertion added: `test/acceptance/test_SH_011_dependabot.sh` (SH-011 24/0).

Follow-up ecosystems (go, docker, cargo) remain in the IDEAS list; they fall through to `age_ok=false` and are left open for human review.

### Post-ship update — SH-011 rolled out to all four pilots (2026-11-21)

Templates dropped into `bboortz/shepherd` (PR #3), `bboortz/beaconry` (PR #63), `bboortz/healthy` (PR #12), and `bboortz/ham-radio-compass` (PRs #27 + #36 config-tweak). Auto-merge workflow live on `ham-radio-compass` only. `allow_auto_merge` toggled on for HRC via API.

**Workflow observed on 9 Dependabot PRs on `ham-radio-compass`.** All 9 correctly left open — 7 major bumps + 1 grouped PR (title classifier gap) + 2 pre-config security PRs that Dependabot asked to be closed. Zero false-positive auto-merges. Zero crashes. Decisions logged as `::notice::` annotations on each run.

**Fan-out:** adding `.github/dependabot.yml` also triggered fresh version-update PRs on the three repos that didn't opt into auto-merge (beaconry 10, healthy 4, shepherd 2) — those await human review.

**Follow-ups parked in IDEAS.md:** grouped-PR title parsing, 0.x.y semver treatment, Dependabot-recreate-after-config-change nudge.

## [v0.3.0] — 2026-11-21 — SH-011 Dependabot baseline

**Per-repo configurable Dependabot layer (SH-011).** Shepherd now ships three new templates and a Zig verifier that together give managed repos a hygiene floor: Dependabot always on, selectively auto-merged.

### Added

- `templates/dependabot.yml` — reference baseline (`version: 2`, github-actions ecosystem).
- `templates/dependabot-automerge.yml` — reusable auto-merge workflow for repos that opt in. Pure `gh` CLI; no third-party actions; title-based bump classification.
- `templates/shepherd.yml` — new optional `dependabot:` block with `enforce_enabled` (default `true`) and `auto_merge` (default `false`).
- `shepherd-bump --verify-dependabot [--root PATH]` — new mode. Exit 0 ok, 3 missing `.github/dependabot.yml`, 4 malformed (no `version: 2` or no `updates:` entry). Honours `.shepherd.yml` → `dependabot.enforce_enabled: false` opt-out.
- `test/acceptance/test_SH_011_dependabot.sh` — 23 assertions covering template shape, SH-001 compliance (no `fetch-metadata`, every `uses:` is `actions/*` SHA-pinned), and the five verify-dependabot exit paths.
- Docs: `docs/stories/SH-011-dependabot-enforce-automerge.md`, `docs/plan/SH-011-dependabot-enforce-automerge-plan.md`, four new CAPs + three extensions in `docs/CAPABILITIES.md`, one §13 decision line in `docs/DESIGN.md` dated 2026-11-21.

### Gated-minus-scan-not-worse (SH-009 gap)

The auto-merge workflow enforces three of the four §12 gates — `bump_level ∈ {patch, minor}`, diff ≤ 50 non-lockfile lines, release age ≥ 24 h (npm + github_actions only; other ecosystems fall through to needs-human). `gate.scan-not-worse` is **not** applied on this path and is tracked as a documented gap until SH-009 lands (Fri 4 Dec target per DESIGN §13).

### Supply chain

The new auto-merge workflow uses no third-party GitHub Actions. PR classification is derived from the Dependabot PR title; release-date lookup is `curl registry.npmjs.org` for npm and `gh api repos/.../releases/tags/...` for GitHub Actions. `dependabot/fetch-metadata` is explicitly not used. Extends `supply-chain.no-third-party-actions-critical-path` test coverage.

## [v0.2.0] — 2026-11-21 — R0 shipped

**🎯 DESIGN §13 Release 0 — shipped on three pilots instead of one.**

### Ship summary

- **3 real vulnerable-dependency fixes merged autonomously** on `bboortz/ham-radio-compass`:
  - [`#10`](https://github.com/bboortz/ham-radio-compass/pull/10) — CRITICAL CVE-2025-7783 in `form-data` (`package.json` override + regenerated `package-lock.json`)
  - [`#12`](https://github.com/bboortz/ham-radio-compass/pull/12) — CRITICAL CVE-2026-9277 in `shell-quote`
  - [`#14`](https://github.com/bboortz/ham-radio-compass/pull/14) — CRITICAL CVE-2026-102422 in `shell-quote`
- **Three live pilots** registered in `docs/FLEET.md` (healthy, beaconry, ham-radio-compass); byte-identical shepherd-poc scripts across all three.
- **End-to-end autonomy proven** on the third dispatch: Trivy install (sigstore-verified) → scan → agent call → validate → `npm install --package-lock-only` regen → validate (combined) → `gh pr create` with labels — no manual rescue.

### SH-004 shipped — story + plan at `docs/stories/SH-004-r0-poc-on-healthy.md`

Post-merge notes section captures the five R1-forward design insights (lockfile size cap, LLM file-hallucination → hybrid flow, hunk-line-count errors → `--recount` cascade, Actions-PR-creation setting, deterministic top-1 picker).

### CAPs flipped `design → active` with evidence pointers

- `gate.diff-size` — path-aware cap (lockfile paths exempt)
- `sandbox.no-secrets` — agent step `env:` audit
- `sandbox.diff-only` — step ordering + live evidence
- `gateway.budget-run` — `max_tokens=4096` approximation (~€0.12/run observed)
- `blocklist.protected-files` — `validate.sh` + fixture-based tests
- `scope.level-1` — hybrid flow with manifest-only agent + lockfile regen

### Known gaps carried into R1

- `sandbox.no-network-except-model` — agent runs on stock runner today.
- `gateway.budget-day` — only per-run cap enforced in R0.
- `escalation.needs-human-issue` / `escalation.dedupe` — R1 scope; R0 opens PRs without an escalation ladder.
- `blocklist.unblock-per-repo` — R0 ships a fixed blocklist.
- Live prompt-injection drill — validator layer is covered by acceptance tests in all three pilots; a live drill against a crafted dep changelog is deferred.
- Ecosystem coverage beyond npm — pip / Go / Docker stubbed in `regen-lockfile.sh`.

## [v0.1.0] — 2026-11-21

First feature release. Retires Renovate from shepherd's fleet scaffold and
introduces `shepherd-bump`, a first-party Zig single-file tool that
discovers SHA-pinned GitHub Action references across the repo.

### Added (SH-001)

- `bump.zig` (~330 lines, Zig 0.17.1) — single-file source. `--list` mode
  parses `.github/workflows/*.yml` and `.github/actions/**/action.yml`,
  discovers `uses: owner/repo@<40-hex>  # vX.Y.Z` lines, emits
  deterministic tab-separated output. Non-pinned refs are skipped.
- `build.zig` — stock Zig build script. `zig build --prefix .` produces
  `bin/shepherd-bump`.
- `.github/workflows/bump.yml` — cron (04:00 UTC) + `workflow_dispatch`;
  installs Zig 0.17.1, builds shepherd-bump, runs `--list`. The `--check`
  and `--pr` steps are scaffolded as comments; implementation lands in
  SH-002 / SH-003.
- `test/acceptance/test_SH_001_retire_renovate.sh` — 21 assertions.
  Covers Scenarios 1–2 and the SHA-format invariant.
- `Makefile` targets: `build`, `test`, `test-acceptance`. `check` wires
  them in alongside the existing lint gates.
- `docs/FLEET.md` from the previous commit cycle; this release records it.

### Removed (SH-001)

- `.github/workflows/renovate.yml`
- `renovate/default.json` (and the empty `renovate/` directory)
- All references to `renovatebot/github-action` — enforced by the
  acceptance test, so this invariant stays true going forward.

### Changed (SH-001)

- `VERSION`: `0.0.0` → `0.1.0`.
- `docs/DESIGN.md §2 / §4 / §7 / §11 / §12 / §13` — described in the
  SH-001 draft commit.
- `docs/CAPABILITIES.md` — new Supply chain + Bump engine sections; the
  SH-001-delivered CAPs flip to `in-progress`.

### Deferred

- `shepherd-bump --check` — upstream-tag resolution, semver, annotated-tag
  dereference, highest-in-major, orphan detection. Scoped to **SH-002**.
- `shepherd-bump --pr` — commit + push + PR opening via
  `SHEPHERD_BUMP_TOKEN`. Scoped to **SH-003**.
- `scripts/check-commit-msg.sh` and `scripts/verify-traceability.sh`
  ports from `bboortz/healthy` — scoped to a follow-up `chore/` branch.

## [v0.0.0] — 2026-11-19

Pre-release scaffold. Not tagged or published yet.

### Security

- Pin `aquasecurity/trivy-action` to `v0.36.0` SHA (`ed142fd0673e97e23eac54620cfb913e5ce36c25`) in `.github/workflows/reusable-verify.yml`. The previous `@0.28.0` tag was in the vulnerable range of **GHSA-69fq-xp46-6x23 / CVE-2026-33634** — the TeamPCP supply-chain attack of March 2026, which force-pushed 76 of 77 `trivy-action` tags to malicious commits containing a secret-stealer. Dependabot flagged this on the very first push — the irony is noted and the lesson is Shepherd's (`docs/CAPABILITIES.md § sandbox` and `blocklist.protected-registration-files`).
- SHA-pin the remaining third-party actions in the shepherd fleet workflows. Mutable major-version tags removed in favour of resolved commit SHAs at the latest patch within each current major:
  - `actions/create-github-app-token@v1` → `d72941d7…` (`v1.12.0`) in `discover.yml`, `renovate.yml`, `digest.yml`.
  - `actions/checkout@v4` → `11d5960a…` (`v4.4.0`) in `discover.yml`, `renovate.yml`, `reusable-verify.yml`.
  - `renovatebot/github-action@v41` → `8ac70de2…` (`v41.0.22`) in `renovate.yml`.
  The Trivy advisory's generalisation applies: force-push on a mutable tag is a supply-chain entry point. Renovate's shared preset already extends `helpers:pinGitHubActionDigests`, so future bumps stay SHA-pinned.

### Added

- **Design source of truth** (`docs/DESIGN.md`): fleet layer (§1–11), trust
  boundary decisions (§12), Release 0 → Release 3 plan (§13), decisions made
  on 2026-11-19 (MIT, public, Linux-first, GitHub-only, Anthropic API).
- **Fleet layout** (§2) scaffolded: `policy/default.yml`, `renovate/default.json`,
  `templates/shepherd.yml`, `templates/caller-verify.yml`,
  `.github/workflows/{discover,renovate,digest,reusable-verify}.yml`,
  `docs/needs-human.md`. Workflow bodies described "in words" in the design
  are structural stubs — they activate from Release 1+.
- **DD-TGD scaffold**: `CLAUDE.md`, `memory/{MEMORY,project,workflow}.md`,
  `docs/stories/{_template,_9-questions}.md`, `docs/plan/{_template,IDEAS}.md`,
  `docs/CAPABILITIES.md` seeding 30 design capabilities from `docs/DESIGN.md §12`.
- **Release metadata**: `VERSION`, this `CHANGELOG.md`.
- **Contributor docs**: `CONTRIBUTING.md`, `SECURITY.md`.
- **Developer UX**: `Makefile` with `help`, `check`, `install-hooks`;
  `.yamllint`, `.markdownlint.json`; expanded `.gitignore`.
