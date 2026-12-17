# Plan: trim comments that restate code

Source: comment audit (2026-12-17). Scripts outside selftest have 1,159 comment lines in 8,656; 729 are file-header usage docs, which SKILL.md names as the source for usage and exit codes.

## Rows
- [ ] c1 Remove inline comments that restate code: step-number headings (e.g. "# 1. Target settings", "# ⑥ Update row state."), function descriptions that repeat the name and body, and comments that narrate the next line. Keep file-header usage and exit-code comments, and comments giving a reason the code cannot show (workarounds, security, Git or Bash version quirks, ordering constraints). No behavior change — accept: bash skills/autopilot/scripts/selftest.sh — depends: none — area: skills/**, hooks/** — grade: mid
