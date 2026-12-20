# Plan: checked plan rows, plan tree and progress pane

Source: user direction (2026-12-18). Keep finished rows as checked lines; delete a sub-plan only when all its rows are done and check its roadmap item; show the roadmap → plan → row tree with progress in a side pane shipped with the plugin.

## Rows
- [ ] t2 `ap-status.sh --json` prints the tree for a pane: roadmap items (checked or not) with their plan file, each plan's rows with done/open state and the live row status (in-progress, pr-pending, hold-…), and done/total counts per plan and per roadmap item. Plans with no roadmap item appear at top level — accept: bash skills/autopilot/scripts/selftest.sh — depends: none — area: skills/autopilot/** — grade: mid
- [ ] t3 Ship a progress pane as the plugin's hooks module : in an autopilot repo it draws the tree from `ap-status.sh --json`, the plan with the current row expanded and other items folded, [+]/[-] buttons to fold and unfold (no [+] for an item without a plan), progress bars per plan and item, and redraws when plan or row-state files change. Autopilot plans only: no view for other plan files (the local mod is removed). Keep /planpane — accept: bash skills/autopilot/scripts/selftest.sh — depends: t2 — area: hooks/**, .claude-plugin/**, skills/autopilot/** — grade: high
