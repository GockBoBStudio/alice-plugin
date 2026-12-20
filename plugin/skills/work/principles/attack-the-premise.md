---
name: attack-the-premise
description: When fixes based on the same assumption fail the same test or acceptance command at least twice
---

# Challenge the premise

- After two such failures, question the shared assumption.
- State what all failed fixes assumed in one sentence.
- Test it directly before another fix. Make an observation that would differ if the assumption were false. Examine where failures cluster as well as their magnitude.
- If evidence contradicts the assumption, find what the failures share that it failed to predict. If one side always loses, change what puts it in that position instead of adding cleanup.
- Do not try another fix until you state and test the assumption. If results conflict with the goal or decisions, stop and report them.
