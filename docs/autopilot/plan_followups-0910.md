# Plan: 0.9.10 follow-ups

Source: user decision 2026-12-26 to keep Codex advisory requests inside the sandbox, plus small items left open by the 0.9.9 plan.

Measured on 2026-12-26 with codex-cli 0.180.0 on macOS, using ps as a command the sandbox blocks
- With -s read-only (the advisory template) codex exec reported approval on-request and a human reviewer, and rejected the approval request at once. The command did not run outside the sandbox. A trusted and an untrusted directory gave the same result.
- With -s read-only and approval_policy="never" codex made no approval request, and answered.
- With -s workspace-write the approval request was granted and the command ran outside the sandbox.
- So the advisory template is confined today only because of a default that a user's configuration or a later Codex version can change.
- With -s read-only and approval_policy="never", a command matching an allow rule in a Codex .rules file still ran outside the sandbox. The rule was in a trusted project's .codex/rules. Adding --ignore-rules blocked the same command.

Rules for every row
- The runners pull main within 30 minutes, so a merged script takes effect before a release.
- This repository is public. Do not name private repositories, their rows or their pull requests.
- Leave CHANGELOG.md to the release row.

## Rows
- [x] ad1 Keep Codex advisory requests inside the sandbox whatever the user's Codex configuration says. Set approval_policy to never in the Codex advisory template of executors.tsv, and leave the start and resume templates as they are. Correct the header, which gives the automatic reviewer as the default of codex exec in general. It was seen with workspace-write, while read-only requests were rejected. Test that the advisory template carries the option and the executor templates do not. In selftest/part1.sh also delete the comment that says both Codex templates are checked for network access and the row cache, because the expect labels below it say the same. — accept: bash plugin/skills/autopilot/scripts/selftest.sh ask-model exec-tests skill-text — depends: none — area: plugin/skills/autopilot/executors.tsv, plugin/skills/autopilot/executors.md, plugin/skills/autopilot/scripts/selftest/ — grade: low
  decision: Codex executors keep running blocked commands outside the sandbox when Codex's reviewer approves them, and advisory requests never do / user, 2026-12-26
- [x] hp2 Move the default plugin commit in alice-review-hosted.yml to the v0.9.9 commit cc2db949156658c1a0f749ef8b41b16c370d458c, so that hosted reviews get the 0.9.9 review scripts. — accept: grep -q cc2db949156658c1a0f749ef8b41b16c370d458c plugin/skills/review/github/alice-review-hosted.yml && bash plugin/skills/autopilot/scripts/selftest.sh gh-hosted gh-split — depends: none — area: plugin/skills/review/github/alice-review-hosted.yml, plugin/skills/autopilot/scripts/selftest/ — grade: low
- [x] ad2 Close the remaining way out of the sandbox for Codex advisory requests. A command that matches an allow rule in the user's or a trusted project's .rules files still runs outside it. Add --ignore-rules to the Codex advisory template of executors.tsv, leave the start and resume templates as they are, and say in the header why the advisory template needs both options. Test that the advisory command carries the option and the executor commands do not. — accept: bash plugin/skills/autopilot/scripts/selftest.sh ask-model dispatch skill-text — depends: none — area: plugin/skills/autopilot/executors.tsv, plugin/skills/autopilot/executors.md, plugin/skills/autopilot/scripts/selftest/ — grade: low
- [ ] pc1 Delete the six finished work plans in docs/plans: plan_doc-only-check.md, plan_field-fixes.md, plan_generality.md, plan_generalize.md, plan_pr-mode-fixes.md and plan_skill-docs-concise.md. Their work is on main, and git history keeps the text. The unchecked lines in two of them only name the commit and pull request that delivered them. Keep plan_review-split.md, which has a held item. — accept: test "$(ls docs/plans)" = plan_review-split.md — depends: none — area: docs/plans/ — grade: low
  decision: remove finished plan documents / user, 2026-12-26
- [ ] rel310 Prepare version 0.9.10. Set the version in every manifest and write the CHANGELOG section from the finished rows of this plan. Do not create a tag. — accept: bash plugin/skills/autopilot/scripts/selftest.sh manifests skill-text && grep -q '^## \[0.9.10\]' CHANGELOG.md — depends: none — area: CHANGELOG.md, plugin/.claude-plugin/plugin.json, .claude-plugin/marketplace.json — grade: low
