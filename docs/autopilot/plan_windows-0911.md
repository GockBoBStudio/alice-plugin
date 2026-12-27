# Plan: 0.9.11 Windows gate

Source: user decision 2026-12-27 to add a Windows gate in the same form as the macOS gate. Only rows that need Windows run there.

Shape, copied from the macOS gate
- A row opts in with `caps: windows`. Without it nothing runs on Windows.
- For such a row the Linux gate keeps the normal check and leaves acceptance to the Windows gate. With "check runs" set, CI owns the check as before.
- Route, AI review and judge stay on Linux.
- The self-hosted runner label is alice-review-windows-gate. Its account is separate from the CI account.
- Hands-on QA on Windows is out of scope. Windows 11 Pro has one active desktop session, and the CI account uses it.

Measured on 2026-12-27 on the Windows 11 Pro runner machine with Git for Windows 2.56.1
- bash, perl, timeout, sha256sum, mkfifo and ps come with Git Bash. jq, flock and setsid are missing.
- python3 resolves to the Microsoft Store placeholder, not to Python.
- core.autocrlf is true and core.symlinks is false in the system Git configuration, so a checkout can give bash scripts CRLF line endings.

Rules for every row
- The runners pull main within 30 minutes, so a merged script takes effect before a release.
- This repository is public. Do not name private repositories, their rows, machine addresses or account names.
- Leave CHANGELOG.md to the release row.

## Rows
- [x] wg1 Add the windows capability and its gate. caps.sh accepts windows and lists the windows platform for it. It rejects windows together with a macOS capability, because acceptance runs on one platform, and plan-lint reports that too. gh-review.sh route writes windows=true or false, gate accepts --platform windows, the Linux gate leaves acceptance of windows rows to it, and judge returns ERROR when the Windows results are missing. A windows row with a verify field ends in ERROR with the reason that Windows QA is unavailable, and never passes with QA skipped. Add a gate-windows job, its place in judge's needs and its artifact download to alice-review-split.yml (label alice-review-windows-gate), alice-review-hosted.yml (windows-latest) and this repository's alice-review.yml. Cover each of these in the self-tests next to the macOS ones. — accept: bash plugin/skills/autopilot/scripts/selftest.sh gh-split gh-hosted plan-row skill-text — depends: none — area: plugin/skills/autopilot/scripts/, plugin/skills/review/github/, .github/workflows/alice-review.yml, plugin/skills/init/scripts/init.sh — grade: high
  decision: same form as the macOS gate, chosen per row by caps / user, 2026-12-27
  decision: add init.sh to the area / its check for the hosted template knows only ubuntu and macos runners, so windows-latest made the template unknown / drop the job from the hosted template to undo
- [ ] wg2 Make the gate scripts run in Git Bash on Windows. Add a selftest-windows job on [self-hosted, alice-windows] to selftest.yml that installs jq and Python in the workflow and runs the self-test groups for the code the Windows gate uses (configuration, plan status, capabilities, setup, acceptance, artifacts and redaction). Fix what fails there, including line endings in checkouts and in jq output, paths, and stopping child processes on timeout. Do not skip a failing case without giving the reason in the pull request. Add selftest-windows to "check runs" in CLAUDE.md, so that judge requires it. — accept: grep -q 'selftest-windows' CLAUDE.md && grep -q 'alice-windows' .github/workflows/selftest.yml && bash plugin/skills/autopilot/scripts/selftest.sh ap-config gh-split — depends: none — area: plugin/skills/autopilot/scripts/, plugin/skills/review/github/, .github/workflows/selftest.yml, .gitattributes, CLAUDE.md — grade: high
- [ ] wg3 Document the Windows gate and prove it on a real pull request. In the review README and the init skill describe caps: windows, the runner label, the separate account, the tools the runner needs and that hands-on QA is unavailable. Tell init to suggest the capability only for rows that need Windows. This row's own acceptance runs on the Windows gate. Its caps field must read windows before the row starts. The field is added in a plan pull request once wg1 is merged, because plan-lint and the judge reject the value until then. — accept: uname -s | grep -q MINGW && grep -q 'alice-review-windows-gate' plugin/skills/review/github/README.md && bash plugin/skills/autopilot/scripts/selftest.sh ap-config — depends: wg2 — area: plugin/skills/review/github/README.md, plugin/skills/init/SKILL.md — grade: mid
- [ ] rel311 Prepare version 0.9.11. Set the version in every manifest and write the CHANGELOG section from the finished rows of this plan. Do not create a tag. — accept: bash plugin/skills/autopilot/scripts/selftest.sh manifests skill-text && grep -q '^## \[0.9.11\]' CHANGELOG.md — depends: wg3 — area: CHANGELOG.md, plugin/.claude-plugin/plugin.json, .claude-plugin/marketplace.json — grade: low
