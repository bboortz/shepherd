---
paths:
  - "scripts/shepherd-poc/**"
  - "tests/injection/**"
  - ".github/workflows/**"
  - "templates/**"
  - "mk/**"
  - "policy/**"
---

These files enforce or distribute the trust boundary. Read `docs/specs/DESIGN.md` §12 before editing. A change here
needs a story, and `make injection-drill` must stay green. Before opening the PR, run
`/trust-boundary-review`; a bypass goes to the user first, not into a public PR or issue.
