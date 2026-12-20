---
name: laziness-protocol
description: When choosing the smallest diff or considering abstractions, layers or settings
---

# Minimal changes

- Submit the smallest diff meeting the goal and acceptance criteria. Prefer fewer lines over elaborate scaffolding.
- Decide once in one place. Pass only the result (a value or flag) elsewhere.
- Leave generalizations, options and extension points to the row that requires them.
- Leave out-of-area files untouched. Report potential improvements.
- Before submitting, inspect the diff and undo unrelated formatting, renaming and comment edits.
