---
name: init
description: 새 프로젝트에 autopilot 설정과 설계 의도를 지키는 검사를 준비한다. 트리거는 `/alice:init`, `alice 셋업`, `이 프로젝트에 autopilot 적용`이다.
---

# 프로젝트 셋업

1. 프로젝트에서 이 스킬의 `scripts/detect.sh`를 실행한다. `git_root`에서 작업한다. Git 저장소 밖이면 대상 저장소를 확인한다. `languages`, `build_tools`, `check_cmd`, `executor_tests`, `candidates`, `claude_sections`를 읽는다. 루트에 없는 모듈은 각 모듈의 manifest와 CI 명령을 확인해 루트에서 돌릴 명령으로 합친다. 기존 `## autopilot` 값은 형제 스킬의 `scripts/ap-config.sh`로 읽는다. 셸에서 감지 출력을 source하지 않는다.
2. 설계 규칙 후보를 아래 네 관점에서 코드·기존 검사·문서로 먼저 찾는다. 각 후보에 감지한 모듈·데이터 예를 넣는다.
   - 어느 층이 어느 층의 타입이나 패키지를 몰라야 하는가?
   - 어떤 값이나 동작을 새 코드 없이 데이터만으로 추가할 수 있어야 하는가?
   - 어떤 외부 의존을 어디에서 갈아 끼울 수 있어야 하는가?
   - 정상 입력과 잘못된 입력을 비교했을 때 절대 일어나면 안 되는 동작은 무엇인가?

   후보마다 뚜렷한지 애매한지 가른다. **뚜렷하면 묻지 않는다.**
   - 뚜렷함: 기존 검사·린트·규칙 파일(예 import 경계 설정, archcheck 규칙)이 이미 지키는 것, 지금 코드 구조에서 예외 없이 읽히는 것(예 코어 모듈이 저장소 계층을 import한 곳이 하나도 없다), 프로젝트 문서(CLAUDE.md·README·설계 문서)가 이미 정한 것, 언어·프레임워크의 관례로 답이 하나인 것.
   - 애매함: 지금 코드가 어기는 곳이 있어 새 제약이 되는 것, 코드에서 읽는 방식이 둘 이상인 것, 제품 판단(무엇을 데이터로 열어 둘지, 무엇이 절대 일어나면 안 되는지)이 필요한 것, 되돌리기 어려운 것.
   뚜렷한 것은 "이렇게 하겠다" 목록 한 묶음으로 근거(파일·검사 이름)와 함께 보고하고 그대로 3단계로 간다. 사용자가 고치라고 하면 그때 고친다.
   애매한 것만 `AskUserQuestion`으로 네 개씩 묶어 묻는다. 질문마다 추천 선택지를 첫째로 두고 근거(지금 코드가 어떤지)를 적는다. 애매한 것이 없으면 묻지 않는다.
3. 규칙마다 `| 규칙과 의도 | 지키는 검사 |` 표에 한 줄을 만든다. 검사 칸에는 실제 타깃·시험 이름을 쓴다. 검사가 없으면 `예정 INIT-1 · import 경계 시험`처럼 계획 행과 연결한다. 예컨대 코어가 저장소 어댑터를 몰라야 한다면 금지 import를 넣은 fixture에서 실패하고 정상 의존에서 통과하는 검사를 계획한다. 기계로 판별할 결과가 불분명하면 구체적인 반례부터 묻는다.
   표의 기존 시험마다 최종 `검사`와 같은 타깃·필터의 목록 또는 dry-run을 확인한다. 예를 들어 `검사`가 `make verify`이고 레시피가 시험을 명시하면 `scripts/check-listed.sh TestCoreBoundary make -n verify`로 이름을 대조한다. 목록이 시험 단위까지 나오지 않으면 레시피에서 호출하는 러너, 대상 경로와 제외 필터를 따라가 해당 시험의 실행 로그를 사람이 확인한다. 확인되지 않은 시험은 검사에 연결하고 다시 확인하거나 예정 행으로 기록한다.
4. 도구별로 아래 장치를 제안한다. 감지한 후보를 저장소 설정·CI와 대조하고, 설치된 도구로 로컬에서 실행 가능한 읽기 전용 검사를 확인한다. `format --write`, 설치·배포·유료 호출을 포함한 명령은 검사로 쓰지 않는다. 기존 통합 타깃이 있으면 해당 타깃을 재사용한다. 메인 검사는 실패를 전파하도록 `&&`로 묶고, 실행자에게는 바뀐 파일·패키지만 지정할 수 있는 시험 앞말을 준다. 포트·브라우저가 필요한 시험(e2e 등)도 `실행자 시험`·`기준선 시험`에 명령 하나씩(`cd`·`&&`·파이프 없이) 넣으면 실행자가 직접 돌린다(codex는 그 명령만 샌드박스 밖에서 돈다). 실행자 시험 앞말은 인자로 다른 명령을 실을 수 없고 범위(패키지·파일)를 좁혀 받는 시험 러너만 넣는다. 셸·태스크 러너처럼 무엇이든 돌리는 앞말이나, `검사`와 같은 실행 파일이라 hook이 전체 검사와 구분하지 못하는 앞말은 넣지 않는다(넣기 전에 hook이 그 명령을 허용하는지 확인한다). 그런 시험은 메인이 돌리는 `검사`나 행의 인수 명령으로 둔다.

   감지한 스택마다 그 저장소와 CI가 이미 돌리는, 트리를 바꾸지 않는 검사(포맷 확인·컴파일·타입 검사·정적 분석·린트·시험)를 찾는다. `detect.sh`의 후보는 출발점일 뿐이고, 저장소에 없는 도구를 새로 들이지 않는다.

   컴파일·타입 검사와 린트는 언어마다 달라 플러그인이 대신 강제하지 않는다. 정적 검사를 `검사` 앞쪽에 넣어 시험보다 먼저 빨리 실패하게 하고, 시험 코드의 고정 대기(시간으로 기다리기)처럼 검사 시간을 늘리는 꼴을 막는 린트 규칙이 있으면 함께 제안한다. 검사 시간에 절대 목표가 있는 프로젝트면 `검사 목표 시간`(초)을 제안한다(없어도 `row-check.sh`가 과거 통과 기준선 대비 증가를 경고한다).
   주석 금지 또는 기존 주석 수를 늘리지 않는 기준이 필요하면 언어 파서로 주석과 문자열을 구분하고 필수 지시문을 보존하는 검사를 제안한다. 필요한 장치가 없으면 설치·설정·기본 검사 연결을 계획 행에 넣는다. 기존 검사가 하나도 없으면 현재 실행 가능한 최소 검사(예: `git diff --check && git diff --cached --check`)의 범위를 설명하고 첫 행에 언어 검사를 추가한다. 셋업 중 패키지를 설치하지 않는다.
   새 worktree와 병합 뒤 의존성을 맞출 `환경 준비`(예 `make setup`), 도구·SDK·세션을 확인할 `환경 진단`(예 `make doctor`) 명령을 각각 묻는다. 필요 없는 키는 생략한다. 옛 `미리보기 준비`가 있으면 재사용하고 둘 다 있으면 `환경 준비`가 우선한다. 준비는 반복 실행해도 안전하고 lockfile을 따르도록 한다. 도구 버전은 저장소가 이미 고정한 방식(버전 파일·툴체인 파일)을 로컬과 CI가 같이 따르도록 제안한다.
   준비·진단 실패와 전제 부족의 판정은 [판정 형식](../review/verdict.md#환경-error와-전제-없음)을 따른다. 특정 인수에만 기계 전제가 필요하면 그 규약의 표지 줄을 출력하도록 제안한다.
5. `scripts/init.sh`를 인자만 주어 실행하고 diff를 살핀 뒤 같은 인자에 `--apply`를 더한다. `--name`은 `plan_<이름>.md`의 이름이다. 기존 glob이 다르면 그에 맞춰 `--plan-file`을 준다. 공백이 있는 파일명은 `--plan-file "docs/plans/plan_팀 계획.md"`처럼 인용한다. `--check-cmd`, `--env-prep`(환경 준비), `--env-doctor`(환경 진단), `--executor-tests`, `--branch`, `--merge=--no-ff`, `--timeout`, `--guard-title`, `--cautions`로 기본값을 바꿀 수 있다. 규칙마다 `--rule` 한 번, 계획 행마다 `--row` 한 번을 준다. `--row`의 두 인자는 행 전체와 그 아래 `왜:`에 넣을 이유다. 기존 행 ID와 겹치지 않게 정한다.

   ```sh
   "$init" --name setup --check-cmd 'make verify' \
     --rule '| 코어는 DB 교체를 위해 어댑터를 직접 참조하지 않는다. | 예정 INIT-1 · import 경계 시험 |' \
     --row '- [ ] INIT-1 import 경계 검사 추가 — 인수: go test ./internal/arch — 의존: 없음 — 영역: internal/arch/, Makefile — 등급: 중' 'DB 교체가 코어 수정으로 번지는 회귀를 잡는다.'
   ```

5단계의 설정에 이어 `AskUserQuestion`으로 “리포트 깔때기 쓸래?”를 묻는다(끄기 기본 / 켜기). [정보 범위](../autopilot/SETUP.md#리포트-깔때기)와 비공개 저장소에 여러 프로젝트의 사건·호스트명·로그 일부가 함께 올라간다는 점을 먼저 알린다. 끄기면 추가 작업을 하지 않는다. 켜기면 CLAUDE.md의 `## autopilot` 절에 ``- `리포트`: `켜기` `` 한 줄을 추가하거나 기존 키를 바꾸고 `../autopilot/scripts/ap-config.sh --check`로 확인한다. 이 기계에 `~/.config/alice/reports.conf`가 없으면 `AskUserQuestion`으로 비공개 저장소(사용자가 만들고 접근을 확인한 `<소유자>/<저장소>`, 기본값 없음)를 묻고 `../autopilot/scripts/ap-report.sh --setup <확인한 소유자/저장소>`로 설정과 clone을 만든다. 이미 있으면 저장소를 알려 주고 인자 없이 `--setup`으로 확인한다. runner는 제외한다.

5b. 모델 표(기계 설정, 프로젝트가 아니다): `../autopilot/scripts/models.sh file`이 `~/.config/alice/models.tsv`를 가리키면 `models.sh table`을 보여 주고 넘어간다(바꾸고 싶은지만 한 줄로 알린다).
   없으면(기본 표 `models.default.tsv`, claude만) `models.sh detect`로 이 기계에 있는 도구 CLI를 감지해 표를 제안한다. claude 줄은 감지가 채운다. 다른 도구의 `<…>` 칸은 그 도구 CLI의 모델 목록 명령에서 상(어려운 행)·중(범위가 분명한 행)·자문(의견용, 가볍게) 후보를 골라 채운다.
   `AskUserQuestion`으로 쓸 도구(여러 개 선택)를 묻는다: 선택지는 감지한 도구들, 추천은 claude 포함. 감지되지 않은 도구는 묻지 않는다. 우선순위는 묻지 않는다: 실행자는 주간 남은 사용량(%)이 가장 많은 도구부터 쓴다(줄 순서는 같을 때만).
   답대로 `~/.config/alice/models.tsv`를 쓰고(머리 줄 `도구 상 중 자문`, 탭 구분) `models.sh check`로 확인한다. 모델 이름은 사용자가 확인한 것만 쓰고, 모르면 그 칸을 `-`로 두고 알린다.
   이 기계의 모든 프로젝트가 같은 표를 쓴다는 점을 알린다. GitHub PR runner 기계는 그 기계에서 따로 정한다.
6. 검수 환경을 묻는다(`AskUserQuestion` 한 질문): 1 로컬 단독(autopilot이 행마다 로컬에서 검수·병합), 2 GitHub PR(PR 이벤트로 self-hosted runner가 검수). 2는 원격이 GitHub이고 `gh`가 로그인돼 있어야 한다: 아니면 묻지 않고 1로 둔다. 표는 [검수 스킬](../review/SKILL.md)의 "환경". 2면 먼저 저장소에 닿는 runner의 라벨을 본다(`gh api repos/<저장소>/actions/runners`, 조직 runner면 `orgs/<조직>/actions/runners`). 라벨 `alice-review-linux-gate`와 `alice-review-linux` runner가 있으면 나눈 틀 `review/github/alice-review-split.yml`을 기본으로, 없으면 옛 틀 `review/github/alice-review.yml`을 `.github/workflows/`에 복사하는 diff를 보여 준다(PASS를 job이 병합하도록 `contents: write`와 `gh-review.sh --merge-on-pass`, 나눈 틀은 judge job에만. 게이트 job에는 인수 명령이 쓰는 도구 설치 단계를 넣는다). `T1 경로`(CI 설정·DB 마이그레이션처럼 병합 뒤 되돌리기 어려운 경로)도 제안한다. 나눈 틀이면 검사를 CI가 정본으로 돌게 한다([안내](../review/github/README.md#pr-ci-만들기-검사-check의-정본)): 프로젝트 CI가 PR마다 `검사`를 돌면 그 check 이름을 설정 `검사 check`로, 없으면 Linux runner에서 `검사`를 도는 PR CI workflow diff(workflow 단위 paths 필터 없이, 도구는 workflow가 설치)와 그 job 이름의 `검사 check`를 제안한다. 사용자가 PR CI를 원하지 않으면 `검사 check`를 두지 않는다(게이트가 검사를 돈다). macOS runner에는 macOS가 아니면 못 돌리는 job(iOS·macOS 앱)만 두고, 그런 행에만 행 칸 `— 능력: ios`(또는 `gui-macos`)를 제안한다. 배포 전용 runner 라벨로는 job을 보내지 않는다. autopilot이 행마다 로컬 검수·병합 대신 PR을 내도록 5단계의 `init.sh`에 `--review-env github-pr`을 더한다(설정 줄 `검수 환경: github-pr`, autopilot SKILL §3b. 이미 셋업한 프로젝트도 같은 인자로 다시 돌리면 그 줄만 더한다). 사람·비용 인수 행은 PASS여도 사용자가 대상 브랜치의 행 아래에 쓴 `승인:` 줄이 있어야 job이 병합한다는 점을 알린다. 브랜치 보호를 쓸 수 없는 저장소(비공개·무료)에서는 사람이 PASS check를 보지 않고 병합하지 않도록 안내한다. 사용자에게 남길 일로 Secret 명령 `gh secret set CLAUDE_CODE_OAUTH_TOKEN -R <저장소>`(비밀값이라 에이전트가 넣지 않는다)과, 고른 틀의 runner 라벨(나눈 틀은 `alice-review-linux-gate`·`alice-review-linux`·macOS `alice-review`, 옛 틀은 `alice-review`)이 저장소에 닿는지 확인을 적는다. runner 등록·브랜치 보호는 [안내](../review/github/README.md)대로 사용자에게 맡긴다. workflow 틀은 스택별 설치를 고정하지 않는다. 감지한 프로젝트에서 필요한 도구 설치 단계만 diff로 제안한다(runner 계정을 여럿 둔 장비면 /tmp 고정 경로에 푸는 설치 action에 `env: TMPDIR: ${{ runner.temp }}`, [안내](../review/github/README.md#준비)). `gh-review.sh`가 준비·진단을 부르므로 중복 실행하지 않는다. 원격 등록·push는 하지 않는다.
7. 프로젝트 루트에서 형제 `autopilot/scripts/ap-config.sh --check`를 실행하고 `autopilot/scripts/ap-start.sh`의 표와 종료 코드를 보여 준다. 설정 오류(2), 세션 PID 필요(3), hook·상태 확인 필요(10)는 출력에 따라 해결한다. 새 행이 있으면 `brief.sh <행 ID>`로 보호 원칙·유효 주의사항·인수를 확인한다. 첫 커밋이 없는 브랜치에서는 시작 점검이 실패한다. 셋업 diff를 확인해 프로젝트의 커밋 절차로 설정과 계획 행을 대상 브랜치에 기록한 뒤 점검을 다시 돌린다. 새 행 worktree는 이 커밋에서 시작한다. 실행 가능한 첫 행과 `/alice:autopilot`을 안내한다.
