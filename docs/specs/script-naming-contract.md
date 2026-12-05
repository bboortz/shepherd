# Script-naming contract (SH-068)

Authoritative definition of the fleet's `scripts/` naming convention. A spoke
conforms when every standalone script under `scripts/` names its operational
category in the filename. The convention is **orthogonal** to the dev-cycle
contract (`dev-cycle-contract.md`): that one governs CI tiers and `make`
targets; this one governs the *operational* scripts that sit beside them.

Origin: the `shepherd-script-naming-convention` handoff from `bb-claw/homelab`
(HL-026, 2026-12-05), which found 67 `verify-*`/`*-verify`/`*-check`/
`*-status`/`lint-*` scripts across the 7 fleet repos with no convention tying
a script's name to what it does.

## The four categories (plus `lint-*`)

| Form | Category | When it runs | Example |
|---|---|---|---|
| `verify-*` | Dev-cycle gate | pre-push / CI (`make verify-*`); checks docs/code integrity, no network | `verify-traceability.sh` |
| `*-status` | Interactive service probe | user-invoked (`make <svc>-status`); may hit a live service | `nextcloud-status.sh` |
| `*-verify` | Post-deploy assertion | from an Ansible `verify.yml` task or `/usr/local/bin/<svc>-verify`; asserts a deployed service is healthy | `crash-verify.sh` |
| `*-check` | Pre-change gate / timer | before a destructive op, or on a systemd timer; often writes a Prometheus textfile | `credential-check.sh` |
| `lint-*` | Formatter / linter runner | a de-facto fifth category; runs a formatter or linter, distinct from the integrity-checking `verify-*` | `lint-trivy.sh` |

Timer-fired alert generators fold under `*-check` — the handoff's evidence did
not justify a separate `*-alert` prefix.

## The rule

For every file under `scripts/` whose name ends in `.sh` or `.py`:

1. If its basename contains **none** of `verify`, `check`, `status`, `lint`, it
   is **not subject** to the rule (e.g. `fleet-audit.sh`, `gate-diff-size.sh`).
2. Otherwise it must match one of: `verify-*`, `lint-*`, `*-status`,
   `*-verify`, `*-check`. Anything else is a violation (e.g. `check-docs.sh`
   should be `verify-docs.sh`).

The rule is basename-only and applies identically to `.sh` and `.py` — a
`*-check.py` is the semantic sibling of a `*-check.sh`.

## Exemptions

- `scripts/lib/**` — library files, not standalone entry points.
- Underscore-prefixed helpers `**/_*.{sh,py}` — called by other scripts, not
  entry points.
- Any basename listed in the repo's `scripts/.naming-allowlist` (one per line,
  `#` comments and blanks ignored) — for names fixed by an upstream tool or a
  vendored copy. Each entry should carry a one-line reason.

## Enforcement

- **Hub detector.** `scripts/fleet-audit.sh` carries a `script-naming` column
  (best-practice matrix) that probes every managed repo's default branch.
- **Per-spoke gate.** `templates/scripts/verify-script-naming.sh` is the
  reference gate a spoke copies into its own `scripts/` and wires into
  `check-docs`, so pre-push + CI catch violations before the fleet audit sees
  them.

## Rollout — warn-first

Fleet enforcement that reddens 67 scripts overnight is hostile, so the column
lands warn-first and tightens over the release line:

| Stage | Behaviour |
|---|---|
| **R1** (this story) | Informational only (`add_info`): renders in the report, does **not** feed the arming verdict. |
| **R2** | Feeds the independent `HEALTH` axis (`add_health`). |
| **R3** | Verdict-affecting (`add`): a violation is a gap. Spokes land their rename PRs before the first R3 audit. |

Each promotion is its own small story at the matching release cutover. Per-spoke
rename PRs (e.g. homelab HL-027) are tracked separately from the detector.
