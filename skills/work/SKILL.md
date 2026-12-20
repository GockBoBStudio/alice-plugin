---
name: work
description: Take one plan row from kickoff to submission when delegated by autopilot or invoked with "/alice:work <row>". Leave verdicts and merges to review.
---

# Work

Prepare one row for submission and finish with a submission report. [Review](../review/SKILL.md) issues a separate verdict.
Write reports and questions in the user's language. If unknown, match the plan rows.

- Start on delegation, FAIL findings requiring rework, or recovery of an interrupted attempt.
- Read the brief, including the row and its sublines, required reading, guardrails, cautions, procedure and principles.
- When the project has `qa setup`, every row that changes what users see must include `— verify: <scenario>` with concrete steps and an observable expected result.
- Leave changes in the row worktree and submit the report. The main agent commits after checks.
- Hand off to review. Refer T1 decisions and discrepancies between the row and the restated goal to a human.

## Executor procedure

[executor.md](executor.md) is authoritative. Classify the start (new, resumed or recovered), restate the task, split it, implement, self-review, rehearse review in your own worktree and submit. Stop at T1.
`brief.sh` embeds the procedure verbatim and includes the selected principles.

## Principle bundles

[principles.tsv](principles.tsv) maps `kind:` values to [principles](principles/README.md). The common bundle (`공통`) always includes laziness-protocol, sequence-verifiable-units and prove-it-works. Missing kinds use the default bundle.

## Self-review and independent review

- Self-review covers Spec and Standards. Use fresh subagents when available or two checklists otherwise.
- Leave expensive independent reviews (adversarial review by another model family and comment audit) and merge preview checks to review.
