# Plan: remove report collection and retro

Source: report review (2026-12-17). 104 events in alice-reports surfaced no plugin design defect; the defects fixed in this period were all found during work. User decision: remove report collection, the retro skill, and the alice-reports repository.

## Rows
- [ ] r1 Remove report collection and the retro skill: delete skills/autopilot/scripts/ap-report.sh, ap-report.py and skills/retro/; remove the `reports` config key (ap-config.sh table and validation, migrate-en.sh mapping), the ap-report calls in dispatch.sh, row-check.sh and pr-row.sh, the report sections in autopilot SKILL.md and SETUP.md, the init question about report collection, the README retro paragraph, and the selftest cases for reports and retro. A config that still sets `reports` then fails as an unknown key; that is intended (alice and BMA drop the line first). No other behavior change — accept: bash skills/autopilot/scripts/selftest.sh — depends: none — area: skills/**, README.md — grade: mid
