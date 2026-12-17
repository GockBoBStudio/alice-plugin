---
name: sequence-verifiable-units
description: When a row involves repeated edits, migration or changes across files
---

# Sequence verifiable units

- Split work into small units with verifiable end states. Proceed only once each passes.
- Start green, make one change, run relevant tests and continue on success. Test each unit even after bulk edits.
- Delete first, then reshape.
- Resolve or revert failures within the current unit before moving on.
- Report commands and results by unit so reviewers can follow the sequence.
