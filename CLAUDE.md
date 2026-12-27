# alice-plugin

## autopilot
이 저장소의 PR 검수(.github/workflows/alice-review.yml, 나눈 job 틀)가 읽는 설정이다. 키 정의는 `plugin/skills/autopilot/scripts/ap-config.sh --table`.
- `plan files`: `docs/autopilot/plan_*.md` (docs/plans/의 작업 계획은 autopilot 행 형식이 아니라 따로 둔다)
- `check`: `bash plugin/skills/autopilot/scripts/selftest.sh`
- `check runs`: `selftest; selftest-linux; selftest-windows` (.github/workflows/selftest.yml의 job. 검수는 검사를 다시 돌리지 않고 이 결과를 읽는다)
- `branch`: `ap-{row}`
- `guardrails`: `서브에이전트 브리프에 항상 넣을 규칙`
- `time limit`: `3600`
- `review env`: `github-pr`
- `qa setup`: `python3 -m http.server "$ALICE_PORT_BASE" --bind 127.0.0.1 --directory docs/qa-fixture` (AI 실사용 QA 시험 페이지. 행에 "verify" 칸이 있을 때만 돈다)
- `qa setup ios`: `xcrun simctl launch "$ALICE_QA_SIM_UDID" com.apple.Preferences` (iOS 시뮬레이터 QA 시험: 설정 앱을 띄운다. 능력 ios 행에 "verify" 칸이 있을 때만 돈다)
- `qa url`: `http://127.0.0.1:${ALICE_PORT_BASE}/`
- `qa timeout`: `600`

## 서브에이전트 브리프에 항상 넣을 규칙
- GitHub 호스팅 runner를 쓰지 않는다. workflow의 runs-on은 self-hosted 라벨만 쓴다.
- 비밀값(토큰·키)을 커밋하거나 출력하지 않는다.
