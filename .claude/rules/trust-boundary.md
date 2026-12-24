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
needs a story, and `make injection-drill` must stay green.
