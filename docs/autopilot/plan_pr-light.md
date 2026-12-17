# Plan: PR mode leaves full checks to the PR

Source: user direction (2026-12-17). With `review env: github-pr`, the work machine runs only tests for the change; the PR side (`check runs` CI or the gate) runs the full check. Running `check` locally before submit duplicates it.

## Rows
- [ ] p1 In PR mode do not run `check` or `full check` on the work machine. row-check.sh confirms changes (and runs plan-lint when plans changed) but skips env setup, doctor and check, and says the PR runs them; row-commit.sh accepts that result. The executor brief tells executors to run locally only the tests they wrote or changed and related tests the test tool scopes from changed paths (`executor tests`, e.g. go test on changed packages, vitest related); never search for related tests; leave the rest, including acceptance identical to `check`, to the PR. SKILL §3b and §6 drop the local check and the final full check in PR mode; plan-lint's duplicate-acceptance warning says the PR runs it. Local (non-PR) mode is unchanged. Keep skill text to steps and principles only — accept: bash skills/autopilot/scripts/selftest.sh — depends: r1 — area: skills/autopilot/** — grade: mid
