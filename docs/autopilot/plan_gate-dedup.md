# Plan: review gate reuses CI for acceptance equal to check

Source: PR #59 review (2026-12-17). With `check runs` set, CI already ran `check`; the gate then ran the identical acceptance command again on the review machine.

## Rows
- [ ] g1 When `check runs` is set and a row's acceptance command equals `check`, the review gate does not run acceptance again; it takes the result of the `check runs` CI jobs as the acceptance result (pending CI waits as the check gate already does, failure fails the gate). Other acceptance commands still run. Local review is unchanged — accept: bash skills/autopilot/scripts/selftest.sh — depends: none — area: skills/review/**, skills/autopilot/scripts/selftest.sh — grade: mid
