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
- [x] 13 AI 실사용 QA(Linux 끝, 13h macOS는 보류)(2026-12-16 보류 풀림, 공유 파일 §4 Q9). 정한 것(사용자 확인):
  - 대상: 옵트인. 계획 행 칸 "— 확인: <화면에서 볼 것>"이 있고 설정 "실사용 준비"(앱을 띄우는 명령)가 있을 때만 돈다. 지금 저장소들은 동작이 바뀌지 않는다.
  - 무게: 판정의 증거. QA 보고는 PR 코드가 도는 게이트에서 만들어지므로 PR 쪽 자료로 표시한다. 재현되는 결함을 보이면 FAIL, QA가 못 돌면(앱이 안 뜸·보고 없음) ERROR, QA 통과만으로 PASS는 아니다.
  - 스크린샷: judge가 저장소의 전용 브랜치 alice-qa(main과 이력 분리)에 올려 판정 코멘트에 이미지로 넣는다. 못 올리면 artifact 링크.
  - 도구: 앱은 QA 단계가 먼저 띄운다. claude는 브라우저 조작(Playwright MCP)과 플러그인 화면 도구(qa-screen.sh: 스크린샷·클릭·입력)만, 셸·쓰기·웹은 없다.
  - 토큰: 같은 CLAUDE_CODE_OAUTH_TOKEN을 QA 단계 env에만. 게이트 본체(인수)에는 계속 주지 않는다. GitHub 쓰기·병합은 judge만.
- [x] 13a 행 칸 "확인"(ap-status.sh --qa, plan-lint), 설정 키 "실사용 준비"·"실사용 주소"·"실사용 시간"
- [x] 13b qa-screen.sh(Linux X: shot·click·type·key·windows) · qa.sh(Xvfb, 앱 띄우기·주소 기다리기, claude를 조작 도구만으로, 보고 JSON, gate.json qa·스크린샷)
- [x] 13c judge: QA 요구를 대상 쪽에서 다시 계산, 요구했는데 없음·오류면 ERROR, 보고를 검수자 프롬프트에(PR 쪽 자료 표시), reviewer.md 규칙
- [x] 13d 스크린샷을 alice-qa 브랜치에 올려 코멘트에 이미지(못 올리면 artifact 링크)
- [x] 13e 틀: gate-linux QA 단계(토큰은 그 단계만, node·Playwright 브라우저는 job이 설치), README·init·review SKILL 문서
- [x] 13f selftest: 가짜 claude·가짜 gh로 QA 경로(요구·없음·오류·결함·이미지 올리기), 옛 흐름 회귀
- [x] 13g 실제 시험(PR #26 PASS·스크린샷 병합, #27 결함 → QA defect·FAIL): 장비 Q9 준비 뒤 alice-plugin에 정적 페이지(docs/qa-fixture, 설정 실사용 준비·주소)와 시험 행(docs/autopilot/plan_qa.md p1-qa·p1-qa-bad)으로 PR → 스크린샷 달린 판정, 결함 넣은 PR → FAIL
- [x] 13h macOS(iOS 시뮬레이터) QA(2026-12-17 사용자 결정: 맥미니 그대로, iOS 시뮬레이터만, 조작은 AXe): qa.sh macos 경로(기기 만들기·지우기), qa-screen-ios.sh, 설정 "실사용 준비 ios"(능력 ios 행은 이 키만), 틀 gate-macos QA 단계·시뮬레이터 정리 단계. 맥미니 AXe 2.3.0 설치. 실제 시험(2026-12-17): PR #32 QA ok → PASS 병합, #33 QA defect → FAIL(닫음). 처음 시험은 시뮬레이터 이름 난수(tr|head)가 SIGPIPE 무시 환경에서 끝나지 않아 2시간 멈췄고 PR #34로 고쳤다(od, QA 단계 40분 한도). 맥 데스크톱 앱(gui-macos) QA는 보류
- [x] 13i QA 스크린샷 보관(2026-12-17 자문 4표·사용자: #26 이미지 표시 확인): alice-qa에 열린 PR과 최근 30일 것만 남기고 판정 job이 주 1회 새로 만든다(이력 끊기), QA 한 번 = 커밋 하나, 스크린샷 축소, 검수 job이 alice-qa를 받지 않게, artifact 보관 30일 끝(PR #36, 실제 확인 #38: alice-qa가 한 번 새로 만들어졌다(부모 없는 커밋, PR 폴더 4개 남김) 그 위에 QA 커밋 하나, 코멘트에 보관 안내). checkout이 alice-qa를 받는 것은 크기를 보고 따로.
- [ ] 보류 14 Windows 게이트
