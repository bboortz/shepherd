---
id: SH-059
slug: secret-scan-hooks
story: docs/stories/SH-059-secret-scan-hooks.md
branch: feat/SH-059-secret-scan-hooks
status: shipped    # in-progress → shipped
---

# SH-059 plan — fleet gitleaks secret-scan at commit + push

**Story:** [SH-059](../stories/SH-059-secret-scan-hooks.md)

## Design delta

**Mechanism decision (2026-11-28, user):** the fleet converges on the
**pre-commit framework** (`.pre-commit-config.yaml`) as its single git-hook
mechanism. Chosen over `.githooks/` (no tool auto-install) and husky (Node-only)
because 4/7 repos already use it and it supports both stages + first-party
`repo: local` hooks natively.

New in shepherd (this PR — mechanism + enforcement + dogfood):

- `bump.zig`: new `--verify-secret-scan` subcommand → `cmdVerifySecretScan` +
  `preCommitSecretScanBothStages` helper. Modeled on `cmdVerifyPrepush`. Reads
  `.pre-commit-config.yaml`; exit 0 if a secret-scan/gitleaks hook covers
  pre-commit AND pre-push; exit 4 if present-but-uncovered; exit 3 if no config
  (not on the aligned mechanism).
- `Makefile`: `secret-scan` target (`gitleaks dir . --redact --no-banner`,
  fails closed if gitleaks absent); added to `.PHONY`, `COMMIT_STEPS`,
  `PUSH_STEPS`.
- `.pre-commit-config.yaml`: first-party `repo: local` `secret-scan` hook at
  `stages: [pre-commit, pre-push]` → `make secret-scan`.
- `templates/pre-commit-secret-scan.snippet`: the copyable hook + target block
  for the fleet rollout.
- `test/acceptance/test_SH_059_verify_secret_scan.sh` (14 assertions, 10
  scenarios).

Fleet rollout (follow-on, same story): migrate homelab + kernel-test off
`.githooks/` and HRC off husky onto `.pre-commit-config.yaml`, each with the
secret-scan hook + `make secret-scan` target; healthy/beaconry/forge already on
pre-commit, add the hook + target. Tracked per-repo; each verified with
`shepherd-bump --verify-secret-scan --root <repo>` → 0.

## Alternatives rejected

| Alternative | Why not |
|---|---|
| Native `gitleaks/gitleaks` pre-commit hook (`repo: <url> rev:`) | Auto-installs gitleaks, but pulls a third-party pre-commit repo into shepherd's own config (which is pure `repo: local`). `repo: local` + `make secret-scan` keeps shepherd first-party and is uniform across CI + manual runs. |
| Keep three hook mechanisms, just add gitleaks to each | User directive: the mechanism itself must be aligned. Divergence is why coverage was inconsistent. |
| `.githooks/` as the fleet standard | No tool auto-install, and it's the mechanism fewest repos use; pre-commit framework is already the plurality + what `--verify-prepush` prefers. |
| Scan full git history in the hook (`gitleaks git`) | Too slow per-commit; working-tree scan (`gitleaks dir`) catches the real risk. History scanning stays in CI/nightly. |
| New Zig only, no Makefile target | The hook + CI both need a runnable `make secret-scan`; the verifier checks the config wiring. Both are needed. |

## Breaking changes

- [x] No (additive for shepherd) — new subcommand, target, hook, CAP, test.
      Shepherd's own gate is green (gitleaks clean). **Note for the fleet:**
      once a repo adopts this, committers must have `gitleaks` installed
      (fails closed) — documented in the template + each rollout PR body.

## Rollout

- [ ] README — not required (internal dev-gate; may note gitleaks as a dev dep in R2 quickstart).
- [ ] `memory/*` — unchanged.
- [ ] `docs/specs/DESIGN.md` — no §12 decision moved (this strengthens, doesn't change, the trust boundary).
- [x] Per-repo rollout PRs: healthy, beaconry, ham-radio-compass, homelab, kernel-test, forge (+ mechanism migration for the last three / HRC).

### Fleet rollout status (2026-11-28)

Shepherd core shipped the gate + `--verify-secret-scan` + the `make fleet-audit`
`secret-scan` column across PRs #64/#65/#66/#67 (`v0.13.0→0.13.3-rc1`). The
`secret-scan` column in `make fleet-audit` reflects each repo's live `dev` state.

| Repo | PR | Merged | Promoted (`dev→main`) | `fleet-audit` secret-scan |
|---|---|:--:|:--:|:--:|
| `bboortz/shepherd` | #64/65/66/67 | ✅ | ✅ | ✅ (dogfood) |
| `bboortz/healthy` | #48 | ✅ | ✅ | ✅ |
| `bboortz/beaconry` | #119 | ✅ | ✅ | ✅ |
| `bboortz/ham-radio-compass` | #116 | ✅ | ✅ | ✅ (new `.pre-commit-config.yaml`; husky retirement = follow-up) |
| `bb-claw/kernel-test` | #133 | ✅ | ✅ | ✅ |
| `bboortz/forge` | #199 | ✅ | ✅ | ✅ |
| `bb-claw/homelab` | #287 | ❌ blocked | — | ❌ |

**5 of 6 managed repos enforce gitleaks at pre-commit + pre-push.** homelab #287
is blocked by a pre-existing, unrelated "Documentation currency check" failure
(4 stale `docker/*` READMEs — commit-timestamp heuristic), not the gitleaks
change; `shepherd-bump --verify-secret-scan --root homelab` passes. Unblock via
homelab's own docs-check fix or an admin-merge.

## Shipping evidence (filled at 6a)

### Lens 1 — Gherkin coverage

| Scenario (story §8) | Test pointer | Status |
|---|---|---|
| shepherd dogfoods the gate | `test_SH_059…` S2 | ✅ |
| hook only at pre-commit → 4 | S5 | ✅ |
| no gitleaks hook → 4 | S6 | ✅ |
| not on pre-commit framework → 3 | S7 | ✅ |
| both stages (one hook / two) → 0 | S8, S9 | ✅ |
| shepherd wired end to end | S3, S4, S10 | ✅ |

### Lens 2 — Behaviour symmetry

| CAP delivered | ≥1 test? | Exit/failure paths tested? | Status |
|---|---|---|---|
| `supply-chain.secret-scan-hooks` | yes | exit 0 / 3 / 4 all covered | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story obeys §7 (no history scan, no allowlist, no provider change) | ✅ |
| New CAP in §9 appears in CAPABILITIES.md | ✅ |
| Protected-files invariant intact (DESIGN §12) — strengthens it | ✅ |
| Budget caps unchanged | n/a |
| `make verify-traceability` green | ✅ |
| `make check` green | ✅ |

## Post-merge notes

Born from the 2026-11-28 question "is gitleaks enforced at commit across the
fleet?" — answer was no, and three hook mechanisms were in use. This story adds
the gate and converges the mechanism. Per-repo rollout status tracked here as
PRs land.
