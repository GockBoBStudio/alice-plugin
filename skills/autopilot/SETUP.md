# autopilot 도입

- [ ] 설치: 플러그인 저장소를 `~/.claude/skills/alice`에 clone한다(`alice@skills-dir`로 자동 로드). 설치·갱신 뒤에는 새 세션을 연다(hook·스킬은 세션 시작에 로드된다). 스킬은 `/alice:autopilot`.
- [ ] 상태줄(선택): `~/.claude/settings.json`의 `statusLine`을 `{"type":"command","command":"$HOME/.claude/skills/alice/skills/autopilot/scripts/statusline-tee.sh"}`로 둔다. 원래 쓰던 상태줄 명령이 있으면 앞에 `ALICE_STATUSLINE_BASE=<그 명령> `을 붙인다(그 출력 뒤에 잔량을 붙인다). Claude 잔량은 이 스크립트가 남기는 상태줄 입력 캐시에서 읽는다. 캐시가 없으면 claude는 잔량을 보지 않고 쓴다(조회 없음).
- [ ] 계획 파일: 행 형식은 `scripts/ap-config.sh --table`의 `계획 파일` 줄이고, 줄 끝에 `— 영역: <glob> — 등급: 상|중|하`를 더한다(`changeset.sh`가 영역, `dispatch.sh`가 등급을 읽는다). 등급이 없으면 `dispatch.sh`가 거부한다(계획 형식 검사가 없는 프로젝트만 `--grade 상|중|하`). 스크립트가 읽는 형식(ID·보류 접두·인수·의존 칸)은 플러그인 `scripts/plan-lint.sh`가 검사한다. 프로젝트 고유 규칙(등급·영역 필수 등)은 프로젝트 `검사`와 `문서 검사`에 넣는다.
- [ ] 모델 표: `~/.config/alice/models.tsv`에 쓸 도구와 모델을 적는다(`/alice:init`이 이 기계의 CLI를 감지해 제안한다). 칸은 탭으로 나눈 `도구 상 중 자문`(끝에 `하` 칸을 더할 수 있다. 없으면 등급 `하` 행은 `중` 모델)이고 쓰지 않을 역할은 `-`. 실행자는 주간 남은 사용량(%)이 가장 많은 도구부터 쓴다(같으면 줄 순서, 잔량 조회가 없는 도구는 맨 뒤). 예:

  ```
  도구	상	중	자문
  claude	opus@medium	sonnet@medium	opus@high
  codex	<모델>@medium	<모델>@medium	<모델>@low
  ```

  파일이 없으면 claude만 쓴다(`models.default.tsv`). 표에 켠 도구의 명령이 PATH에 없으면 `ap-start.sh`·`dispatch.sh`가 exit 2로 멈춘다. 확인: `scripts/models.sh table`·`scripts/models.sh check`.
- [ ] 허용 목록: 무인으로 도는 명령은 플러그인 스크립트(`~/.claude/skills/alice/skills/autopilot/scripts/*`), 설정의 검사 명령, 상태를 읽는 git 명령, 모델 표에 켠 도구의 CLI다. 저장소 밖에 효과를 내는 일(push·PR)은 플러그인 스크립트가 하니 따로 허용하지 않는다.
- [ ] CLAUDE.md `## autopilot` 절: 키 목록은 `scripts/ap-config.sh --table`, 확인은 `--check`.
- [ ] 필요하면 ``- `환경 준비`: `make setup` ``과 ``- `환경 진단`: `make doctor` ``를 각각 설정한다. 옛 `미리보기 준비`는 `환경 준비`가 없을 때만 쓴다. 새 worktree와 대상 갱신 뒤에 반복 실행해도 안전하게 의존성을 맞춘다. 도구 버전 고정과 프로젝트별 workflow 설치 단계는 init이 제안한다. runner 계정을 여럿 둔 장비(게이트·판정·CI 계정이 한 기계)에서는 /tmp에 고정 경로로 쓰는 설치 action(예: `jdx/mise-action`)에 `env: TMPDIR: ${{ runner.temp }}`를 준다. 안 주면 다른 계정이 먼저 만든 /tmp 파일을 덮어쓰지 못해 설치가 실패한다(먼저 돈 계정에 따라 어느 쪽이든).
- [ ] 검사 시간(선택): `row-check.sh`는 통과한 검사의 걸린 시간을 `.autopilot/check-times.tsv`에 남기고, 같은 종류 최근 통과 중앙값보다 1.5배 이상·60초 이상 늘면 경고한다(프로젝트마다 다른 절대 기준 대신 자기 기준선). 절대 목표가 있으면 `검사 목표 시간`(초)을 둔다: 넘으면 경고하고 메인이 최종 보고에 검사 시간 줄이기 행을 제안한다.
- [ ] PR 모드 제출(선택): `PR 직렬`이 없거나 `켬`이면 다른 행이 PR 대기인 동안 submit을 미룬다(exit 31, 검수 job 한 번에 하나). 검수 runner가 여러 대라 동시 검수를 원하면 `끔`.
- [ ] 문서만 바뀐 변경(선택): `문서 검사`를 두면 행·검수·반영의 바뀐 파일이 전부 문서·계획일 때(분류는 `scripts/change-kind.sh`, .md가 코드인 경로는 `코드 경로` glob) `검사`와 준비·진단 대신 그 명령을 돌린다. 계획 파일이 바뀌었으면 `plan-lint.sh`가 먼저 돈다. 값이 `생략`이면 명령 없이 통과한다(계획이 바뀌었으면 lint만). `도장 확인`이 있으면 쓰지 않는다. 커밋 hook이 검사 도장을 요구하는 프로젝트는 이 키를 두지 않거나 그 명령이 도장을 남기게 한다. 판정 초안의 `gates.check.kind`가 고른 검사(검사·전체 검사·문서·생략)를 남긴다.
  프로젝트 자체 CI는 플러그인이 정하지 않는다. 필수 check job을 `paths-ignore`로 빼면 건너뛴 PR이 대기로 남으니, job은 늘 시작하고 첫 단계에서 바뀐 파일을 보고 뒤 단계를 `if:`로 건너뛰게 한다(이 저장소의 `.github/workflows/selftest.yml`이 예). 그 check를 `검사 check`에 적으면 judge가 이 결과를 검사로 쓴다: [PR CI 만들기](../review/github/README.md#pr-ci-만들기-검사-check의-정본).
- [ ] 준비·진단 실패와 기계 전제 부족의 판정은 [verdict.md](../review/verdict.md#환경-error와-전제-없음)를 따른다. 산출물은 무시하고 `row-commit.sh <행> --preview`로 영역 밖 새 경로를 확인한다.
- [ ] CLAUDE.md 보호 원칙 절: `보호 원칙` 키에 적은 제목으로 `## <제목>` 절을 만들고 실행자 브리프에 항상 넣을 규칙(글머리 줄·표)을 적는다. 없거나 비면 `ap-start.sh`가 막는다(exit 2).
- [ ] `scripts/ap-start.sh`가 exit 0인지 본다(설정·보호 원칙 절, claude-hook 등록과 이 세션에서 도는지, `.autopilot/` 무시, 도장 hook을 확인하고 고칠 줄을 낸다). claude-hook은 플러그인 alice의 `hooks/hooks.json`이 걸고, CLAUDE.md에 `## autopilot` 절이 없는 프로젝트에서는 아무것도 하지 않는다.
- [ ] codex 실행자: dispatch.sh가 codex를 띄울 때마다 설정 `실행자 시험`·`기준선 시험`으로 `${CODEX_HOME:-~/.codex}/rules/alice-<저장소 이름>-<본 저장소 경로 해시>.rules`를 다시 쓴다(그 명령만 샌드박스 밖에서 돌아 포트·브라우저 시험이 된다. 시험 명령이 없으면 지운다, codex가 없으면 건너뛴다). 끄거나 정리하려면 그 파일을 지운다(`rm ${CODEX_HOME:-~/.codex}/rules/alice-*.rules`, 다음 codex 실행 때 다시 생긴다). 저장소를 옮기거나 지우면 옛 경로의 파일이 남으니 함께 지운다. 확인: `codex execpolicy check --pretty --rules <파일> <명령...>`. codex는 rules 디렉터리의 파일을 모두 읽으므로 한 프로젝트의 시험 명령 앞말은 이 기계의 다른 codex 세션에서도 샌드박스 밖으로 돈다: 시험 명령은 좁게 적는다.
- [ ] 사용자 값: 도구를 부르는 법(명령 틀)을 바꾸거나 새 도구를 더하려면 `~/.config/alice/executors.tsv`에 그 줄만 적는다(같은 이름 줄을 기본 표 위에 덮어쓰고, 새 이름은 끝에 붙는다. 형식은 `executors.tsv` 머리 주석). 새 도구는 모델 표에도 켜야 쓰이고, 잔량 조회기가 없는 도구는 잔량을 보지 않고 쓴다. agy 5시간 잔량 기준은 `~/.config/alice/quota.json`에 `{"min_5h": 90}`.

- [ ] PR 모드(선택, 검수 환경 2): CLAUDE.md `## autopilot`에 ``- `검수 환경`: `github-pr` ``. 프로젝트에 [검수 workflow](../review/github/README.md)를 `--merge-on-pass`·`contents: write`로 두고, `gh`가 로그인돼 있고 원격 `origin`이 있어야 한다. 행은 `scripts/pr-row.sh`로 PR을 내고 job의 판정을 따른다(SKILL §3b). `ap-start.sh`의 "검수 환경" 절이 확인한다. 검수 job은 ESCALATE를 실패로 띄우지 않는다(초록, 라벨 `alice:결정-필요`와 판정 코멘트로 알림): workflow는 `review/github/alice-review.yml` 틀대로 `gh-review.sh`의 exit 10을 성공으로 바꾼다(옛 틀을 복사한 프로젝트는 그 단계를 틀과 맞춘다. 나눈 틀 `alice-review-split.yml`은 judge job의 같은 단계). 브랜치 보호를 쓰는 저장소에서도 ESCALATE PR은 자동 병합되지 않는다(job은 PASS만 병합하고 ESCALATE면 auto-merge를 끈다).

스크립트별 쓰는 법·종료 코드는 각 머리 주석에, 시험은 `scripts/selftest.sh <이름>`에 있다.

## 리포트 깔때기

1. 기계마다 Python 3.9 이상, Git 커밋 이름·메일과 비공개 저장소 HTTPS 읽기·쓰기 인증을 준비한다. 저장소는 README 등 첫 커밋이 있어야 한다. 사용자에게 소유자와 접근 범위를 확인하고 autopilot 디렉터리에서 `scripts/ap-report.sh --setup <소유자>/<저장소>`를 실행한다. 기존 설정은 덮어쓰지 않는다. 다른 기계도 같은 저장소를 쓴다.
2. 허용한 프로젝트의 본 worktree CLAUDE.md `## autopilot` 절에 ``- `리포트`: `켜기` ``를 넣는다. 생략·`끄기` 또는 기계 설정이 없으면 기록하지 않는다. runner에는 설정하지 않는다.
3. 기계 설정 `~/.config/alice/reports.conf`는 한 줄에 한 값이다. 인증정보를 적지 않는다.

```ini
repo=<소유자>/<저장소>
dir=~/.local/share/alice/reports
```

`dir`은 전용 clone으로 둔다. 메인이 `events/YYYY/MM/<UTC시각>-<고유값>-<프로젝트>-<행>-<종류>.md`를 추가한다. 같은 기계는 잠금으로 직렬화하고 다른 기계와 겹치면 pull --rebase 뒤 push를 총 세 번까지 시도한다. 실패하면 경고만 내고 `~/.local/share/alice/reports-queue/<저장소 해시>/`에 남겨 다음 기록에 합친다. 인증·통신·전용 clone의 작업 트리를 확인하고 다음 기록 뒤 대기열이 비었는지 본다. `--pull`은 회고용으로 clone을 갱신하고 경로를 출력한다.

저장 내용에는 origin 이름, 호스트명, 플러그인 커밋, 행·등급·실행자·모델, 단계·결과·근거 경로와 짧은 로그가 포함된다. `exit`은 row-check 종료 코드 또는 실행자 실패 코드다. `rework_count`는 이 행에서 지금까지 발송한 `--fix` 횟수(인계 포함)다. 모르는 값은 비워 둔다. 메인은 PR wait에서 받은 판정과 확인한 PASS 병합만 기록한다. 로컬 병합·sync에서만 확인한 병합은 분모에 들지 않는다. 자동 필터가 흔한 토큰과 비밀번호를 가리지만 임의의 개인정보나 업무 기밀까지 판별하지 못한다. 민감한 로그를 내는 프로젝트는 켜기 전에 출력부터 정리한다. 수동 근거에는 인증정보 없는 경로·URL만 준다.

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
