# 계획: PR 검수 분리 (review-split)

검수를 게이트(플랫폼별)와 판정으로 나눈다. 장비 세션과의 계약은 공유 파일 ~/.local/share/alice/handoff/review-split.md §1을 따른다.
정한 것(2026-12-15 사용자 확인):
- 역할 나눔(pstack 방식 참고): 기계 검사의 정본은 CI다. 작업 쪽(row-check)은 빠른 피드백으로 검사를 돌리고, CI가 PR에서 한 번 돈다.
  alice 검수는 검사를 다시 돌리지 않는다: 게이트는 인수와 (나중에) AI 실사용 QA, 판정은 CI 결과를 읽고 AI 코드리뷰로 판정한다.
  설정에 정본 CI check가 없는 프로젝트는 지금처럼 게이트가 검사까지 돈다. 인자 없는 gh-review.sh(옛 단일 job 틀)도 그대로 돈다.
- job: route(능력 판별, PR 코드 실행 없음) · gate-linux · gate-macos(gui-macos·ios 능력일 때만) · judge.
  route·gate-linux는 [self-hosted, alice-review-linux-gate], judge는 [self-hosted, alice-review-linux], gate-macos는 [self-hosted, macOS, alice-review].
- 플랫폼 규칙: macOS에서만 되는 인수·QA는 macOS 게이트, 나머지는 Linux 게이트. Windows는 보류.
- 게이트 결과 형식: 플랫폼마다 review-gates.sh 판정 초안 + gate.json(schema·platform·head·base·rbase·row·merge·caps·exit, qa 자리: 보고·스크린샷). artifact 안 경로는 상대경로.
  판정 job은 artifact에서 인수의 exit·출력(나중에 QA)만 받고, T1·의도 diff·영역·인수 종류·승인 줄은 대상 쪽에서 다시 계산한다.
- 능력: 계획 행 칸 "— 능력: ios, gui-macos", 없으면 설정 키 "능력". 어휘는 CAPS(gui-macos, ios, android), 게이트가 CAPS 환경변수로 넘긴다.
- 계정: 게이트(PR 코드 실행)와 판정(토큰·병합)은 다른 계정(공유 파일 §4 Q1 답).

## 행
- [x] 1 능력 판별: caps.sh(어휘·플랫폼 대응 정본), 행 칸 "능력"(ap-status.sh --caps), 설정 키 "능력", plan-lint 값 검사
- [x] 2 설정 키 "검사 check": 정본 CI check 이름(;로 나열). 있으면 게이트는 검사를 건너뛰고 판정이 그 check 결과를 읽는다. 없으면 게이트가 검사
- [x] 3 review-gates.sh: --no-check(검사는 CI 정본), --no-accept(다른 플랫폼 몫), 실행 없이 초안을 다시 계산하고 게이트 결과를 합치는 모드(판정용)
- [x] 4 gh-review.sh 하위 명령 route·gate·judge, 인자 없음은 기존 단일 흐름. gate.json 형식(qa 자리 포함)
- [x] 5 judge: head의 정본 CI check를 GitHub API로 읽는다(기다림 한도). 실패면 FAIL, 없음·시간 초과면 ERROR. artifact 검증(schema·head·base·merge·필요 플랫폼), 설치본 무결성 확인
- [x] 6 판정 재사용: 같은 패치(트리 같음)에 이미 PASS 판정 코멘트가 있으면 게이트·검수자를 다시 돌리지 않는다(대상이 움직인 rebase·병합 갱신)
- [x] 7 workflow 틀 skills/review/github/alice-review-split.yml(job별 권한, 포크·draft 조건, !cancelled, ESCALATE 성공 처리, QA 자리)
- [x] 8 selftest: 능력, route·gate·judge, CI check 읽기(가짜 gh), 판정 재사용, 새 틀 ESCALATE→성공, 옛 단일 흐름 회귀. 로컬 전체 통과(Linux는 push 뒤 selftest-linux로 확인)
- [x] 9 문서: github/README.md, review SKILL, init 안내(검사 check·능력 키), autopilot SETUP
- [x] 10 P1(D1 뒤): 시험 PR에서 맥미니 + alice-runner-01-gate·review로 실제 통과(PASS·ESCALATE·macOS 능력 행). 공유 파일 §3에 P1 완료와 PR 번호
- [x] 11 P2(D1 뒤): selftest.yml selftest-linux를 [self-hosted, alice-linux]로
- [x] 12 PR(#12 구현, #13 P2, #14 검수 설정, 시험 #15·#16·#17)
- [ ] 보류 13 AI 실사용 QA(Linux Xvfb·Playwright, macOS 시뮬레이터, 스크린샷을 판정·PR 코멘트에): 이번엔 qa 자리만. 게이트 계정의 claude 토큰 문제(공유 파일 §4 Q4)가 먼저 풀려야 한다
- [ ] 보류 14 Windows 게이트
