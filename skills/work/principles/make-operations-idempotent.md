---
name: make-operations-idempotent
description: When designing commands, lifecycle steps or loops subject to interruption, restart or retry
---

# Make operations idempotent

- Make mutations converge to the same correct state regardless of run count or where a previous run stopped.
- Derive each step from current state. Read it, compare it with the goal and apply only the difference.
- Ensure the next run can identify stale locks, temporary files, partial records and claimed work regardless of where execution stopped.
- Write to a temporary path and rename into place.
- Deliver one result even if a command or event arrives twice.
- Test two runs and crashes at every possible point in the first run. If leftovers affect the outcome, add reconciliation.
