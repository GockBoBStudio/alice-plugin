---
name: subtract-before-you-add
description: When ordering feature work, refactoring or rewrites
---

# Subtract before adding

- Remove dead code, redundant validation and unused references before building on the simpler base.
- Cut to the minimum before polishing.
- Design for actual usage. Add speculative validation, parsers or guards only if the row requires them.
- Delete references that add nothing, leaving no empty shells.
- Leave a simpler, more useful surface of equal or smaller size. Keep deletions within the row area.
