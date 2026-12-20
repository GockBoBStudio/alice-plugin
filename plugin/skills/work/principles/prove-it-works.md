---
name: prove-it-works
description: When verifying results before reporting completion
---

# Prove it works

- Claim completion only after observing the result directly. Run acceptance, inspect exit and output, read changed values and open the diff.
- Compilation, timestamps, cached output, memory and subagent reports alone prove too little.
- When verification fails, check the directory, build freshness and command before blaming the system.
- Prefer repeatable evidence. Capture checks as tests or commands when possible.
- Report exact commands and exit codes. Identify any checks you could not run.
