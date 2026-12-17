# Plan: make alice ready for the Claude Code plugin marketplace

Source: two /alice:consult reviews and a dependency audit (2026-12-17). Decisions came from the user the same day.
Order: m5 (red gate removal) first, because every command-accept row needs a red record until it lands. Then m1-m4, m6-m9, and the English conversion last (it touches every file).

## Rows
- [ ] m11 스킬·지시문·문서를 영어로: SKILL.md·executor·reviewer·verdict 등 지시문, README·SETUP·review/github README를 영어로. 검수 보고·판정 코멘트·최종 보고는 사용자 언어로 쓰라고 지시 — accept: bash skills/autopilot/scripts/selftest.sh — depends: m10 — area: skills/**, README.md, docs/** — grade: high
  decision: 내부는 영어, 검수·보고 출력은 사용자 언어 (2026-12-17 사용자)
- [ ] m12 스크립트 메시지를 영어로: 셸·perl·python 스크립트의 오류·안내 메시지와 주석을 영어로 — accept: bash skills/autopilot/scripts/selftest.sh — depends: m11 — area: skills/**, hooks/** — grade: mid
