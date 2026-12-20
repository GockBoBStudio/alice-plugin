---
name: foundational-thinking
description: When choosing core types, data structures and work order before writing logic
---

# Start with the foundations

- Design data before logic. Define core types early, trace every read and write and choose a structure for the most common path.
- Deduplicate structure. Similar lines alone need no shared function.
- For state shared across threads, processes or services, ask what happens if another actor changes it concurrently. Isolate the state if anything would happen.
- Within a row, remove dead code first, lay foundations such as shared types and test helpers, then build features on them.
