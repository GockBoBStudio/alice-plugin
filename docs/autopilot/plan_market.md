# Plan: make alice ready for the Claude Code plugin marketplace

Source: two /alice:consult reviews and a dependency audit (2026-12-17). Decisions came from the user the same day.
Order: m5 (red gate removal) first, because every command-accept row needs a red record until it lands. Then m1-m4, m6-m9, and the English conversion last (it touches every file).

## 행
- [ ] m1 라이선스·출처·마켓 파일: LICENSE(MIT), skills/work/principles 출처와 pstack MIT 고지, plugin.json(license·repository, version 제거), .claude-plugin/marketplace.json, README 설치 줄 — 인수: claude plugin validate . — 의존: 없음 — 영역: LICENSE, .claude-plugin/**, skills/work/principles/**, skills/work/principles.tsv, README.md — 등급: 하
  결정: 라이선스 MIT / version은 빼고 커밋을 따라간다 (2026-12-17 사용자)
- [ ] m2 설치 경로 일반화: ~/.claude/skills/alice 전제를 ${CLAUDE_PLUGIN_ROOT}·실제 설치 경로로(SETUP 상태줄·허용 목록, ap-start의 alice@skills-dir 문구, review/github README의 runner 안내). init이 실제 플러그인 경로를 출력해 허용 목록을 제안 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m1 — 영역: README.md, skills/autopilot/SETUP.md, skills/autopilot/scripts/ap-start.sh, skills/init/**, skills/review/github/README.md, skills/autopilot/scripts/selftest.sh — 등급: 중
- [ ] m3 조용한 실패 없애기: claude-hook의 hook-seen 표지는 판정이 끝난 뒤 쓴다, ap-start가 perl·python3 점검(column은 없애거나 대체), agent-quota는 rate_limits가 없으면 통과(API 키 사용자 무한 대기), hook이 막는 범위를 SETUP에 정직하게 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m2 — 영역: skills/autopilot/scripts/claude-hook.sh, skills/autopilot/scripts/ap-start.sh, skills/autopilot/scripts/agent-quota.py, skills/autopilot/scripts/ap-status.sh, skills/autopilot/scripts/models.sh, skills/autopilot/SETUP.md, skills/autopilot/scripts/selftest.sh — 등급: 중
- [ ] m4 codex 전역 규칙 격리: ~/.codex/rules 쓰기는 설정으로 켤 때만(기본 끔), 쓸 때도 검사 명령만 넣고 계획의 인수 명령은 넣지 않는다 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m3 — 영역: skills/autopilot/scripts/exec-tests.sh, skills/autopilot/scripts/dispatch.sh, skills/autopilot/scripts/ap-config.sh, skills/autopilot/SETUP.md, skills/autopilot/executors.md, skills/autopilot/scripts/selftest.sh — 등급: 상
  결정: 명시적 선택 + 범위 좁히기 (2026-12-17 사용자)
- [ ] m6 판정 자기 신고 막기: 로컬 판정의 가역성은 검수자 JSON에서만 읽고(verdict.sh --reversible 호출 인자 대신), T1 통과는 사람이 대상 브랜치에 적은 승인 줄로만, PASS 판정 파일에 근거 필드 필수 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m4 — 영역: skills/autopilot/scripts/verdict.sh, skills/autopilot/scripts/merge-row.sh, skills/review/**, skills/autopilot/SKILL.md, skills/autopilot/scripts/selftest.sh — 등급: 상
- [ ] m7 영역·인수 형식 강화: plan-lint가 영역 없는 행을 거부, 영역에 문서가 아닌 파일이 있는 행의 인수가 true·:·설정 검사 명령과 같으면 거부, 영역 밖 변경은 --note만으로 통과하지 않고 행 줄에 그 경로가 있어야 통과 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m6 — 영역: skills/autopilot/scripts/plan-lint.sh, skills/autopilot/scripts/changeset.sh, skills/autopilot/scripts/verdict.sh, skills/autopilot/SKILL.md, skills/init/**, skills/autopilot/scripts/selftest.sh — 등급: 상
  결정: 코드 행의 빈 인수는 거부 (2026-12-17 사용자)
- [ ] m8 가벼운 검수 입구: 계획 행·행 상태 없이 현재 브랜치(대상 대비 diff)나 커밋 범위를 문맥을 나눠 검수하는 /alice:review 경로. 판정은 보고만 하고 병합하지 않는다 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m7 — 영역: skills/review/**, skills/autopilot/scripts/review-check.sh, skills/autopilot/scripts/review-gates.sh, skills/autopilot/scripts/selftest.sh, README.md — 등급: 상
- [ ] m9 GitHub 호스팅 runner 틀: 호스팅 runner용 나눈 job 틀(job마다 새 VM, 게이트는 토큰 없음, judge만 토큰, 플러그인은 job이 받는다)을 기본으로, self-hosted 틀은 강화 옵션. init이 고르게 하고 init SKILL의 개인 CI 방침 문구를 뺀다 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m8 — 영역: skills/review/github/**, skills/init/**, skills/autopilot/scripts/selftest.sh — 등급: 중
  결정: 호스팅 기본 + self-hosted 옵션 (2026-12-17 사용자)
- [ ] m10 설정 키·행 칸을 영어로: 설정 키(plan files·check 등), 행 칸(accept·depends·area·grade high/mid/low·caps·verify), 보류 접두, "## 행" 절 이름을 영어로 바꾸고 모든 스크립트·시험을 맞춘다. 저장소의 설정·계획 파일을 옮기는 스크립트(migrate-en)를 두고 이 저장소에 적용한다 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m9 — 영역: skills/**, CLAUDE.md, docs/autopilot/**, .github/** — 등급: 상
  결정: 영어로 통일, 한국어 이름은 받지 않는다(옮기는 스크립트로 바꾼다) (2026-12-17 사용자)
- [ ] m11 스킬·지시문·문서를 영어로: SKILL.md·executor·reviewer·verdict 등 지시문, README·SETUP·review/github README를 영어로. 검수 보고·판정 코멘트·최종 보고는 사용자 언어로 쓰라고 지시 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m10 — 영역: skills/**, README.md, docs/** — 등급: 상
  결정: 내부는 영어, 검수·보고 출력은 사용자 언어 (2026-12-17 사용자)
- [ ] m12 스크립트 메시지를 영어로: 셸·perl·python 스크립트의 오류·안내 메시지와 주석을 영어로 — 인수: bash skills/autopilot/scripts/selftest.sh — 의존: m11 — 영역: skills/**, hooks/** — 등급: 중
