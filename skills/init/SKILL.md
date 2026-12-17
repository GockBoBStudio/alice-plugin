---
name: init
description: 새 프로젝트에 autopilot 설정과 설계 의도를 지키는 검사를 준비하는 스킬이다. `/alice:init`, "alice 셋업", "이 프로젝트에 autopilot 적용" 때 쓴다.
---

# 프로젝트 셋업

1. 프로젝트에서 `scripts/detect.sh`를 실행하고 `git_root`에서 작업한다(Git 저장소 밖이면 대상 저장소를 확인한다). `languages`, `build_tools`, `check_cmd`, `executor_tests`, `candidates`, `claude_sections`를 읽는다. 루트 밖 모듈은 각 manifest·CI 명령을 보고 루트에서 돌릴 명령으로 합친다. 기존 `## autopilot` 값은 형제 스킬의 `scripts/ap-config.sh`로 읽는다. 감지 출력을 셸에서 source하지 않는다.
2. 설계 규칙 후보를 코드·기존 검사·문서에서 아래 네 관점으로 찾고, 후보마다 감지한 모듈·데이터 예를 붙인다.
   - 어느 층이 어느 층의 타입·패키지를 몰라야 하는가?
   - 무엇을 새 코드 없이 데이터만으로 추가할 수 있어야 하는가?
   - 어떤 외부 의존을 어디서 갈아 끼울 수 있어야 하는가?
   - 잘못된 입력에서 절대 일어나면 안 되는 동작은 무엇인가?

   **뚜렷한 후보는 묻지 않는다.** 기존 검사·린트·문서가 이미 정했거나 지금 코드에서 예외 없이 읽히거나 언어·프레임워크 관례로 답이 하나인 것은 근거(파일·검사 이름)와 함께 "이렇게 하겠다" 목록으로 보고하고 3단계로 간다(사용자가 고치라면 고친다). 지금 코드가 어기거나, 해석이 둘 이상이거나, 제품 판단이 필요하거나, 되돌리기 어려운 애매한 후보만 `AskUserQuestion`으로 네 개씩 묶어 묻는다. 추천 선택지를 첫째로 두고 근거를 적는다.
3. 규칙마다 `| 규칙과 의도 | 지키는 검사 |` 표에 한 줄을 만든다. 검사 칸에는 실제 타깃·시험 이름을 쓰고, 없으면 `예정 INIT-1 · import 경계 시험`처럼 계획 행과 연결한다. 계획하는 검사는 위반 fixture에서 실패하고 정상 경우에 통과해야 한다. 판별 기준이 불분명하면 구체적인 반례부터 묻는다.
   표의 기존 시험은 최종 `check`가 실제로 돌리는지 확인한다(`scripts/check-listed.sh <시험> <검사의 dry-run 명령>`, 목록이 시험 단위로 안 나오면 러너·경로·제외 필터를 따라가 실행 로그로 확인). 확인되지 않은 시험은 검사에 연결해 다시 확인하거나 예정 행으로 기록한다.
4. 검사 장치를 제안한다.
   - 저장소와 CI가 이미 돌리는, 트리를 바꾸지 않는 검사(포맷 확인·컴파일·타입 검사·정적 분석·린트·시험)를 쓴다. `detect.sh` 후보는 출발점이고 저장소에 없는 도구를 새로 들이지 않는다. 셋업 중 패키지를 설치하지 않는다. 트리를 고치는 명령(`format --write` 등)과 설치·배포·유료 호출은 검사로 쓰지 않는다.
   - 기존 통합 타깃이 있으면 재사용한다. `check`는 `&&`로 묶어 실패를 전파하고, 정적 검사를 앞에 두어 빨리 실패하게 한다. 검사 시간을 늘리는 꼴(고정 대기 등)을 막는 린트 규칙이 있으면 함께 제안하고, 시간 목표가 있으면 `check target`(초)을 제안한다.
   - 실행자에게는 바뀐 범위(패키지·파일)만 받는 시험 러너를 `executor tests` 앞말로 준다. 다른 명령을 실을 수 있는 앞말(셸·태스크 러너)이나 `check`와 같은 실행 파일인 앞말은 넣지 않는다(hook이 허용하는지 먼저 확인). 그런 시험은 `check`나 행 인수로 둔다. 포트·브라우저가 필요한 시험도 `executor tests`·`baseline tests`에 명령 하나씩(`cd`·`&&`·파이프 없이) 넣을 수 있다.
   - 주석 기준이 필요하면 언어 파서로 주석과 문자열을 구분하고 필수 지시문을 보존하는 검사를 제안한다. 필요한 장치가 없으면 설치·설정·검사 연결을 계획 행에 넣는다. 검사가 하나도 없으면 최소 검사(예 `git diff --check && git diff --cached --check`)의 범위를 설명하고 첫 행에 언어 검사를 넣는다.
   - `env setup`(새 worktree·병합 뒤 의존성 맞추기)와 `env doctor`(도구·SDK·세션 확인) 명령을 각각 묻고, 필요 없으면 생략한다. 옛 `preview setup`가 있으면 재사용하되 둘 다 있으면 `env setup`가 우선한다. 준비는 반복 실행해도 안전하고 lockfile을 따르게 하며, 도구 버전은 저장소가 이미 고정한 방식을 로컬과 CI가 같이 따르게 한다.
   - 준비·진단 실패와 전제 부족의 판정은 [판정 형식](../review/verdict.md#환경-error와-전제-없음)을 따른다. 특정 인수에만 기계 전제가 필요하면 그 규약의 표지 줄을 출력하도록 제안한다.
5. `scripts/init.sh`를 인자만 주어 실행해 diff를 살핀 뒤 같은 인자에 `--apply`를 더한다. `--name`은 `plan_<이름>.md`의 이름이고, 기존 glob이 다르면 `--plan-file`을 준다(공백이 있으면 인용). 기본값은 `--check-cmd`, `--env-prep`, `--env-doctor`, `--executor-tests`, `--branch`, `--merge=--no-ff`, `--timeout`, `--guard-title`, `--cautions`로 바꾼다. 규칙마다 `--rule`, 계획 행마다 `--row`(행 전체, `왜:`에 넣을 이유)를 한 번씩 준다. 행 ID는 기존 것과 겹치지 않게 한다.
   - 모든 행의 `area:`에 바꿀 경로를 적는다. 문서 외 파일이 있으면 `true`·`:` 같은 명령 대신 변경한 동작을 확인하는 인수를 적는다. 설정 `check`와 같은 인수는 경고만 나온다. 새 행은 적용 전에 `plan-lint.sh`로 검사한다.

   ```sh
   "${CLAUDE_PLUGIN_ROOT}/skills/init/scripts/init.sh" --name setup --check-cmd '<검사 명령>' \
     --rule '| 코어는 DB 교체를 위해 어댑터를 직접 참조하지 않는다. | 예정 INIT-1 · import 경계 시험 |' \
     --row '- [ ] INIT-1 코어의 DB 어댑터 import를 막는 시험 추가 — accept: go test ./internal/arch — depends: none — area: internal/arch/, Makefile — grade: mid' 'DB 교체가 코어 수정으로 번지는 회귀를 잡는다.'
   ```

   표준 오류에 나온 실제 플러그인 루트와 `permissions.allow`·`statusLine` 제안을 사용자에게 보여 준다. 설정에 넣는 방법은 [도입 안내](../autopilot/SETUP.md)를 따른다.

이어 `AskUserQuestion`으로 리포트 깔때기를 쓸지 묻는다(끄기 기본). 먼저 [정보 범위](../autopilot/SETUP.md#리포트-깔때기)와 여러 프로젝트의 사건·호스트명·로그 일부가 비공개 저장소에 함께 올라간다는 점을 알린다. 켜기면 `## autopilot` 절에 ``- `reports`: `on` ``를 넣고(있으면 바꾸고) `../autopilot/scripts/ap-config.sh --check`로 확인한다. `~/.config/alice/reports.conf`가 없으면 사용자가 만든 비공개 저장소(기본값 없음)를 물어 `../autopilot/scripts/ap-report.sh --setup <소유자/저장소>`를 돌리고, 있으면 저장소를 알려 주고 인자 없이 `--setup`으로 확인한다. runner는 제외한다.

5b. 모델 표(기계 설정): `../autopilot/scripts/models.sh file`이 `~/.config/alice/models.tsv`를 가리키면 `models.sh table`을 보여 주고 넘어간다. 없으면 `models.sh detect`로 이 기계의 도구 CLI를 감지하고, `AskUserQuestion`으로 쓸 도구를 고르게 한다(감지한 것만, claude 포함 추천, 우선순위는 묻지 않는다). 다른 도구의 `<…>` 칸은 그 CLI의 모델 목록에서 high·mid·자문 후보로 채운다. `~/.config/alice/models.tsv`(머리 줄 `도구 high mid 자문`, 탭 구분)를 쓰고 `models.sh check`로 확인한다. 모델 이름은 사용자가 확인한 것만 쓰고 모르면 `-`로 둔다. 이 기계의 모든 프로젝트가 같은 표를 쓰고 PR runner 기계는 따로 정한다는 점을 알린다.
6. 검수 환경을 한 질문으로 묻는다: 1 로컬 단독, 2 GitHub PR([검수 스킬](../review/SKILL.md)의 "환경"). 원격이 GitHub가 아니거나 `gh`가 로그인돼 있지 않으면 묻지 않고 1로 둔다. 2면:
   - `AskUserQuestion`으로 검수 틀을 고르게 한다. GitHub 호스팅(`review/github/alice-review-hosted.yml`, 기본)은 job마다 새 VM을 쓰고 플러그인과 검수 CLI를 받는다. self-hosted(`review/github/alice-review-split.yml`, 강화 옵션)는 게이트와 judge의 runner 계정을 분리하고 설치본을 준비한다. self-hosted를 고른 경우만 저장소에 닿는 runner 라벨을 본다(`gh api repos/<저장소>/actions/runners`, 조직이면 `orgs/<조직>/actions/runners`).
   - 고른 틀 하나를 `.github/workflows/`에 복사하는 diff를 보여 준다. 병합 권한(`contents: write`, `gh-review.sh --merge-on-pass`)은 judge job에 두고, 게이트 job에는 검사·인수 명령이 쓰는 도구 설치를 제안한다. 준비·진단은 `gh-review.sh`가 부르니 중복하지 않는다.
   - `t1 paths`(병합 뒤 되돌리기 어려운 경로)를 제안한다.
   - 검사를 CI가 정본으로 돌게 한다([안내](../review/github/README.md#pr-ci-만들기-check-runs의-정본)): PR마다 `check`를 도는 CI check가 있으면 그 이름을 `check runs`로, 없으면 선택한 방식의 Linux runner에서 `check`를 도는 PR CI workflow diff(workflow 단위 paths 필터 없이, 도구는 workflow가 설치)와 그 job 이름을 제안한다. 사용자가 원하지 않으면 `check runs`를 두지 않는다.
   - macOS runner에는 macOS가 아니면 못 돌리는 job만 두고, 그런 행에만 `— caps: ios`(또는 `gui-macos`)를 제안한다. 배포 전용 runner로는 job을 보내지 않는다.
   - 화면이 있는 앱에서 self-hosted를 골랐다면 AI 실사용 QA(옵트인, [안내](../review/github/README.md#ai-실사용-qa-옵트인))를 알린다. 원하면 `qa setup`(떠 있는 앱 실행 명령)·`qa url`를 제안하고, 화면으로 볼 행에만 `— verify: <볼 것>` 칸을 쓴다. 기존 계획에 AI 실사용 QA를 요구하는 행이 있으면 self-hosted 선택지를 안내한다.
   - 5단계 `init.sh`에 `--review-env github-pr`을 더한다(autopilot SKILL §3b. 셋업된 프로젝트도 같은 인자로 다시 돌리면 그 줄만 더한다).
   - 사람·비용 인수 행은 PASS여도 사용자의 `approved:` 줄이 있어야 병합된다는 점, 브랜치 보호가 없는 저장소에서는 PASS check 없이 사람이 병합하지 말라는 점을 알린다.
   - 사용자에게 `gh secret set CLAUDE_CODE_OAUTH_TOKEN -R <저장소>`와 브랜치 보호를 안내한다([준비](../review/github/README.md#준비)). 호스팅은 기본 플러그인 커밋을 사용하며, 사용자가 ref를 고르면 저장소 변수 `ALICE_PLUGIN_REF`를 설정한다. self-hosted는 runner 등록·라벨과 플러그인 설치본을 확인한다. 비밀값 입력·원격 등록·push는 사용자가 한다.
7. 프로젝트 루트에서 `autopilot/scripts/ap-config.sh --check`와 `autopilot/scripts/ap-start.sh`를 실행해 표와 종료 코드를 보여 준다. 설정 오류(2), 세션 PID 필요(3), hook·상태 확인 필요(10)는 출력대로 해결한다. 새 행이 있으면 `brief.sh <행 ID>`로 보호 원칙·주의사항·인수를 확인한다. 첫 커밋이 없으면 시작 점검이 실패하니, 셋업 diff를 프로젝트의 커밋 절차로 대상 브랜치에 기록한 뒤 다시 점검한다(새 행 worktree는 이 커밋에서 시작한다). 실행 가능한 첫 행과 `/alice:autopilot`을 안내한다.
