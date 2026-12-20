---
name: minimize-reader-load
description: When writing code or revising hard-to-follow logic
---

# Reduce reader effort

- Reduce both the layers between question and answer and the hidden or mutable state readers must track.
- Inline pass-through layers such as single-caller wrappers, adapters without a second implementation and forwarding methods. Preserve interfaces required by guardrails, including adapters for fakes.
- Narrow scope. Prefer returning to mutating, locals to fields, fields to module state and module state to globals. Derive values instead of synchronizing them.
- Name and check each invariant once at the boundary.
- Can a newcomer identify where X comes from and what changes it within 30 seconds? If necessary, reduce layers or state.
