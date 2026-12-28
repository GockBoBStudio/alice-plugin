# Plan: 0.9.12 separate executor grades

Source: user decision 2026-12-29 to use a tool for advisory votes and lighter rows without giving it high-grade rows.

Today models.sh rejects a tool that has some grades enabled and others set to `-`, and dispatch.sh and ap-start.sh list executors by the high column whatever the row's grade is.

Rules for every row
- The table format stays the same: tool, high, mid, advisory and optional low. An omitted low column still falls back to mid.
- This repository is public. Do not name private repositories, machine addresses or account names.
- Leave CHANGELOG.md to the release row.

## Rows
- [x] gr1 Let each executor grade be turned off separately. models.sh accepts `-` in any of high, mid and low, and check and outdated require at least one tool with an enabled grade. dispatch.sh chooses only among tools whose cell for the row's grade is enabled, and applies the same test to the recorded executor on resume and fix. When no tool has the row's grade enabled, it exits 2 and names the grade and the model table instead of reporting a quota wait. ap-start.sh lists the quota of every tool with at least one enabled grade and says when a grade has no tool. Update the script headers, SETUP.md, executors.md and the init skill where they describe disabling. Replace the self-test that rejects mixed grades with cases for a tool with only high off, a tool with only low on, a grade no tool offers, and resuming a row whose grade was turned off for its executor. — accept: bash plugin/skills/autopilot/scripts/selftest.sh — depends: none — area: plugin/skills/autopilot/, plugin/skills/init/SKILL.md — grade: mid
  decision: turn grades off one at a time / user, 2026-12-29
- [ ] rel312 Prepare version 0.9.12. Set the version in every manifest and write the CHANGELOG section from the finished rows of this plan. Do not create a tag. — accept: bash plugin/skills/autopilot/scripts/selftest.sh manifests skill-text && grep -q '^## \[0.9.12\]' CHANGELOG.md — depends: none — area: CHANGELOG.md, plugin/.claude-plugin/plugin.json, .claude-plugin/marketplace.json — grade: low
