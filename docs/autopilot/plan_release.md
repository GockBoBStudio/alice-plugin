# Plan: alice is fit for a public plugin marketplace release

## Rows
- [ ] rel23 First release notes: fold the CHANGELOG `[Unreleased]` section into `[0.9.0] - 2026-12-20` (the 0.9.0 tag has not been created yet, so the plugin/ move and the compatibility links ship in 0.9.0), leave an empty `[Unreleased]` heading, and keep plugin.json and marketplace.json at 0.9.0. The manifests selftest stays green. — accept: grep -q '^## \[0.9.0\]' CHANGELOG.md && bash plugin/skills/autopilot/scripts/selftest.sh manifests — depends: none — area: CHANGELOG.md — grade: low
