---
name: model-the-domain
description: When writing stateful logic or seeing branches multiply or assumptions spread across files
---

# Model the domain

- Express domain rules in data structures that eliminate branches and make invalid states unrepresentable.
- Consider state machines or transition tables for scattered booleans and phase checks, typed models for loose arguments, maps, registries or discriminated unions for distributed branching, and one update function for scattered mutations.
- Keep rules in data wherever repository guardrails require it.
- Keep clear, local, stable logic simple. Question abstractions that add indirection without reducing branches or invalid states.
- Watch for one more branch per feature or a second boolean that must stay in sync.
