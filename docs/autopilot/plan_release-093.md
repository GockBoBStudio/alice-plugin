# Plan: release 0.9.3

Source: user request 2026-12-22. Ship the model check (mod1–mod3).

## Rows
- [ ] rel33 Release 0.9.3: move the current Unreleased entries under `## [0.9.3] - 2026-12-22` in CHANGELOG.md, leave an empty `[Unreleased]` heading, and set version 0.9.3 in plugin/.claude-plugin/plugin.json and .claude-plugin/marketplace.json. — accept: grep -q '^## \[0.9.3\]' CHANGELOG.md && bash plugin/skills/autopilot/scripts/selftest.sh manifests && claude plugin validate --strict ./plugin — depends: none — area: CHANGELOG.md, plugin/.claude-plugin/plugin.json, .claude-plugin/marketplace.json — grade: low
