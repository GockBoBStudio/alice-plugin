# Plan: make alice ready for the Claude Code plugin marketplace

Source: two /alice:consult reviews and a dependency audit (2026-12-17). Decisions came from the user the same day.
Order: m5 (red gate removal) first, because every command-accept row needs a red record until it lands. Then m1-m4, m6-m9, and the English conversion last (it touches every file).

## Rows
- [ ] m12 스크립트 메시지를 영어로: 셸·perl·python 스크립트의 오류·안내 메시지와 주석을 영어로 — accept: bash skills/autopilot/scripts/selftest.sh — depends: none — area: skills/**, hooks/** — grade: mid
