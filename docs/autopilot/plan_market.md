# Plan: make alice ready for the Claude Code plugin marketplace

Source: two /alice:consult reviews and a dependency audit (2026-12-17). Decisions came from the user the same day.
Order: m5 (red gate removal) first, because every command-accept row needs a red record until it lands. Then m1-m4, m6-m9, and the English conversion last (it touches every file).

## Rows
- [ ] m10 설정 키·행 칸을 영어로: 설정 키(plan files·check 등), 행 칸(accept·depends·area·grade high/mid/low·caps·verify), 보류 접두, "## 행" 절 이름을 영어로 바꾸고 모든 스크립트·시험을 맞춘다. 저장소의 설정·계획 파일을 옮기는 스크립트(migrate-en)를 두고 이 저장소에 적용한다 — accept: bash skills/autopilot/scripts/selftest.sh — depends: none — area: skills/**, CLAUDE.md, docs/autopilot/**, .github/** — grade: high
  decision: 영어로 통일, 한국어 이름은 받지 않는다(옮기는 스크립트로 바꾼다) (2026-12-17 사용자)
- [ ] m11 스킬·지시문·문서를 영어로: SKILL.md·executor·reviewer·verdict 등 지시문, README·SETUP·review/github README를 영어로. 검수 보고·판정 코멘트·최종 보고는 사용자 언어로 쓰라고 지시 — accept: bash skills/autopilot/scripts/selftest.sh — depends: m10 — area: skills/**, README.md, docs/** — grade: high
  decision: 내부는 영어, 검수·보고 출력은 사용자 언어 (2026-12-17 사용자)
- [ ] m12 스크립트 메시지를 영어로: 셸·perl·python 스크립트의 오류·안내 메시지와 주석을 영어로 — accept: bash skills/autopilot/scripts/selftest.sh — depends: m11 — area: skills/**, hooks/** — grade: mid
