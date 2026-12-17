---
name: fix-root-causes
description: When a bug may originate elsewhere than its symptoms
---

# Fix root causes

- Fix the first place the system acted incorrectly or failed to handle a required state.
- Reproduce cheaply when possible before fixing. If you write a reproducer, check its results before and after.
- Ask why until you isolate one wrong decision in code. If stuck, add logging or read actual state before drawing conclusions.
- Is the triggering state valid? Handle valid states where the code breaks. Trace invalid states to their producer. Guards, retries, swallowed errors, clamping and discarded state often hide bugs.
- Find and fix every occurrence of the same mistake. Report locations outside the area.
- If diagnosis required deep investigation, suggest a cheap signal (error message, log or check) in the report to expose it immediately next time.
