# autopilot 도입

- [ ] 설치는 [README](../../README.md)를 따른다. 설치·갱신 뒤 새 세션에서 `/alice:init`을 실행하면 실제 플러그인 루트와 허용 목록 제안이 나온다. 플러그인 루트에는 `.claude-plugin/plugin.json`이 있다.
- [ ] 상태줄(선택)은 `/alice:init`의 제안에서 실제 경로가 든 `statusLine`을 `~/.claude/settings.json`에 넣는다. 쓰던 상태줄 명령이 있으면 `command` 앞에 `ALICE_STATUSLINE_BASE='<그 명령>' `을 붙인다. 상태줄 캐시가 없거나 API 키 사용 등으로 `rate_limits` 정보가 비어 있으면 Claude를 잔량 확인 없이 쓴다.
- [ ] 계획 파일: 행 형식은 `scripts/ap-config.sh --table`의 `plan files` 줄이고, 줄 끝에 `— area: <glob> — grade: high|mid|low`를 더한다. 등급이 없으면 `dispatch.sh`가 거부한다(계획 형식 검사가 없는 프로젝트만 `--grade`). 공통 형식은 `scripts/plan-lint.sh`가, 프로젝트 고유 규칙은 프로젝트 `check`·`docs check`가 검사한다.
- [ ] 모델 표: `~/.config/alice/models.tsv`에 쓸 도구와 모델을 적는다(`/alice:init`이 제안한다). 탭으로 나눈 `도구 high mid 자문` 칸(끝에 `low`를 더할 수 있다)이고 쓰지 않을 역할은 `-`. 실행자는 주간 잔량이 가장 많은 도구부터 쓴다. 예:

  ```
  도구	high	mid	자문
  claude	opus@medium	sonnet@medium	opus@high
  codex	<모델>@medium	<모델>@medium	<모델>@low
  ```

  파일이 없으면 claude만 쓴다. 켠 도구의 명령이 PATH에 없으면 `ap-start.sh`·`dispatch.sh`가 exit 2로 멈춘다. 확인: `scripts/models.sh table`·`check`.
- [ ] 허용 목록은 `/alice:init`이 보여 주는 스크립트별 `Bash(<절대 경로> *)` 규칙을 이 기계의 Claude Code 설정 `permissions.allow`에 추가한다. 스크립트는 규칙에 표시된 경로 표기 그대로 실행한다. 공백이 있는 경로는 `'/path/plugin copy/skills/autopilot/scripts/ap-start.sh'`처럼 인용된다. 그 밖에 무인으로 돌릴 명령은 설정의 검사 명령, 상태를 읽는 git 명령, 모델 표에 켠 도구의 CLI다. 저장소 밖에 효과를 내는 일(push·PR)은 플러그인 스크립트가 한다. 플러그인 경로가 바뀌면 상태줄과 허용 목록의 경로를 갱신한다.
- [ ] CLAUDE.md `## autopilot` 절: 키 목록은 `scripts/ap-config.sh --table`, 확인은 `--check`.
- [ ] 필요하면 `env setup`(의존성 설치)와 `env doctor`을 설정한다. `env setup`는 새 worktree와 대상 갱신 뒤마다 돌므로 반복 실행해도 안전해야 한다.
- [ ] 검사 시간(선택): `row-check.sh`는 자기 기준선보다 검사가 크게 느려지면 경고한다. 절대 목표가 있으면 `check target`(초)을 둔다.
- [ ] PR 모드 제출(선택): `serial prs`이 없거나 `on`이면 다른 행이 pr-pending인 동안 submit을 미룬다(exit 31). 검수 runner가 여러 대라 동시 검수를 원하면 `off`.
- [ ] 문서만 바뀐 변경(선택): `docs check`를 두면 바뀐 파일이 전부 문서·계획일 때 `check`와 준비·진단 대신 그 명령을 돈다(.md가 코드인 경로는 `code paths` glob, 값 `skip`이면 명령 없이 통과). `stamp check`이 있으면 쓰지 않는다. 커밋 hook이 검사 도장을 요구하는 프로젝트는 이 키를 두지 않거나 그 명령이 도장을 남기게 한다.
  프로젝트 CI는 플러그인이 정하지 않는다. `check runs`에 적을 check job은 모든 PR에서 시작해야 한다(`paths-ignore` 대신 단계 안에서 건너뛴다): [PR CI 만들기](../review/github/README.md#pr-ci-만들기-check-runs의-정본).
- [ ] 준비·진단 실패와 기계 전제 부족의 판정은 [verdict.md](../review/verdict.md#환경-error와-전제-없음)를 따른다.
- [ ] CLAUDE.md 보호 원칙 절: `guardrails` 키에 적은 제목으로 `## <제목>` 절을 만들고 실행자 브리프에 항상 넣을 규칙을 적는다. 없거나 비면 `ap-start.sh`가 막는다(exit 2).
- [ ] `git`, `jq`, `perl`, `python3`를 설치하고 PATH에 둔다. `scripts/ap-start.sh`는 누락된 도구를 알리고 exit 2로 멈춘다. 설치 뒤 Claude Code의 Bash 도구로 실행해 exit 0인지 본다. 설정, hook 등록, 최근 60초 이내 판정 완료 표지, 무시 목록 등을 확인한다. 표지는 사용자 캐시에 공유되므로 세션별 동작을 보증하는 데에는 쓸 수 없다.
- [ ] Claude Code의 `PreToolUse` hook은 본 worktree의 CLAUDE.md에 `## autopilot` 절이 있는 프로젝트에서 동작하는 보조 장치다. Bash 명령에서 인식한 Git hook 건너뛰기와 `git branch -D`를 거부한다. Claude 서브에이전트의 커밋·푸시·병합, 설정된 전체 검사(해당 실행자의 행 인수 명령은 허용), 보호 경로를 지우거나 옮기는 명령도 거부한다. 행 상태가 있는 저장소의 본 worktree, 기록된 행 worktree와 그 Git 항목, `.autopilot/`이 보호 대상이다. Agent·SendMessage에서는 행 위임 프롬프트가 발송 대기 기록과 어긋날 때 경고만 한다.
  REPL이나 외부 셸 실행은 이 hook을 거치지 않는다. Bash 호출에서도 별도 스크립트 안의 동작과 분석 시점에 알 수 없는 명령·경로는 그대로 진행한다. 입력 해석 오류나 시간 초과로 판정을 마치지 못하면 호출을 통과시키고 완료 표지를 갱신하지 않는다. Bash의 행 기록 조회가 불완전하면 확인할 수 있는 범위에서 판정하되 표지는 갱신하지 않는다. Git hook을 설치한 프로젝트의 검사 도장 강제는 Git hook이 맡는다.
- [ ] Codex 전역 규칙(선택)은 기본으로 꺼져 있다. 끄면 Codex가 명령마다 권한을 묻거나 샌드박스 안에서만 실행한다. 켜려면 본 worktree의 CLAUDE.md `## autopilot` 절에 ``- `codex rules`: `on` ``를 넣는다. `dispatch.sh`는 Codex 발송 전에 `check`·`full check`·`docs check` 명령만 `${CODEX_HOME:-~/.codex}/rules/alice-<저장소>-<해시>.rules`에 쓴다. 같은 Codex 홈을 쓰는 **다른 프로젝트에서도** 해당 명령과 뒤에 인자가 붙은 명령을 샌드박스 밖에서 실행할 수 있다.
  키를 빼거나 `off`로 바꾸면 다음 Codex 발송 때 이 저장소의 파일만 지운다. 바로 반영하려면 프로젝트에서 `<플러그인 루트>/skills/autopilot/scripts/exec-tests.sh codex-rules`를 실행한다. 저장소를 옮기거나 지웠다면 예전 경로의 규칙 파일은 직접 지운다.
- [ ] 사용자 값: 도구를 부르는 법을 바꾸거나 새 도구를 더하려면 `~/.config/alice/executors.tsv`에 그 줄만 적는다(같은 이름 줄을 통째로 덮는다, 형식은 `executors.tsv` 머리 주석). 새 도구는 모델 표에도 켜야 쓰인다. agy의 5시간 잔량 기준은 `~/.config/alice/quota.json`(`{"min_5h": 90}`).

- [ ] PR 모드(선택): CLAUDE.md `## autopilot`에 ``- `review env`: `github-pr` ``. 프로젝트에 [검수 workflow](../review/github/README.md)를 `--merge-on-pass`·`contents: write`로 두고, `gh` 로그인과 원격 `origin`이 있어야 한다(SKILL §3b, `ap-start.sh`가 확인한다). workflow는 틀대로 ESCALATE(exit 10)를 실패로 띄우지 않게 둔다.

스크립트별 쓰는 법·종료 코드는 각 머리 주석에, 시험은 `scripts/selftest.sh <이름>`에 있다.

## 리포트 깔때기

1. 기계마다 Python 3.9 이상, Git 커밋 이름·메일과 비공개 저장소(첫 커밋이 있는) HTTPS 읽기·쓰기 인증을 준비한다. 사용자에게 소유자와 접근 범위를 확인하고 `scripts/ap-report.sh --setup <소유자>/<저장소>`를 실행한다. 기존 설정은 덮어쓰지 않는다. 다른 기계도 같은 저장소를 쓴다.
2. 허용한 프로젝트의 본 worktree CLAUDE.md `## autopilot` 절에 ``- `reports`: `on` ``를 넣는다. 생략·`off`이거나 기계 설정이 없으면 기록하지 않는다. runner에는 설정하지 않는다.
3. 기계 설정 `~/.config/alice/reports.conf`는 한 줄에 한 값이다. 인증정보를 적지 않는다.

```ini
repo=<소유자>/<저장소>
dir=~/.local/share/alice/reports
```

`dir`은 전용 clone이다. 기록은 `events/YYYY/MM/` 아래 사건마다 파일 하나로 push하고, 실패하면 경고만 내고 `~/.local/share/alice/reports-queue/`에 남겨 다음 기록에 합친다. `--pull`은 회고용으로 clone을 갱신하고 경로를 출력한다.

저장 내용에는 origin 이름, 호스트명, 플러그인 커밋, 행·등급·실행자·모델, 단계·결과·근거 경로와 짧은 로그가 들어간다. `exit`은 row-check 종료 코드 또는 실행자 실패 코드, `rework_count`는 이 행에서 보낸 `--fix` 횟수(인계 포함)다. 모르는 값은 비워 둔다. 메인은 PR wait에서 받은 판정과 확인한 PASS 병합만 기록한다(로컬 병합·sync에서만 확인한 병합은 분모에 들지 않는다). 자동 필터는 흔한 토큰과 비밀번호를 가리지만 임의의 개인정보나 업무 기밀까지 판별하지 못한다: 민감한 로그를 내는 프로젝트는 켜기 전에 출력부터 정리하고, 수동 근거에는 인증정보 없는 경로·URL만 준다.

### category 분류표

| 값 | 판단 기준 |
|---|---|
| env | 설치·인증·도구 버전 등 환경 |
| boundary | 모듈 경계·의존 방향 위반 |
| contract | API·자료 형태·호출 계약 위반 |
| test-gap | 필요한 사례·회귀 시험 누락 |
| spec-misread | 요구사항·인수 조건 오독 |
| tool-misuse | 명령·실행 위치·도구 선택 실수 |
| review-miss | 검수에서 확인할 근거를 놓침 |
| plugin-bug | 플러그인 자체의 결함 |
| flaky | 같은 조건에서 결과가 흔들림 |
| other | 분류하기 어려운 알려진 원인 |

새 값도 허용한다. 확실하지 않으면 비워 두고 [회고](../retro/SKILL.md)에서 원문과 함께 본다.
