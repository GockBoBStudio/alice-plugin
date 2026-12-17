# 환경 2: GitHub PR 검수

GitHub PR을 쓰는 저장소에서 [검수 스킬](../SKILL.md)을 PR 이벤트로 자동 실행한다. 설정 `review env: github-pr`(PR 모드)의 정본이다.

## 흐름
1. PR이 열리거나 새 커밋이 push되면 검수 workflow가 병합 ref를 체크아웃한다(= 병합 미리보기). 같은 PR의 이전 job은 취소된다.
2. `gh-review.sh`: 대상(base) 쪽 설정으로 게이트(`review-gates.sh`) → 검수자(`claude-reviewer.sh`, `claude -p` 읽기 도구만) → 확정(`verdict.sh --sink none`) → PR 코멘트.
3. job 결과가 check다: PASS·ESCALATE는 성공, FAIL·ERROR는 실패. ESCALATE는 라벨 `alice:decision-needed`와 판정 코멘트로 알린다(`gh-review.sh`의 exit 10을 workflow가 성공으로 바꾼다).
4. 병합: `--merge-on-pass`(와 `contents: write`)면 PASS일 때 job이 병합한다. PASS는 가역 변경에만 나온다. 비가역(설정 `t1 paths`에 걸린 파일·의도 diff, 또는 검수자가 `reversible: false`로 본 변경)은 ESCALATE로 두고 사유 코멘트와 라벨을 남기며, 병합은 사람이 한다.
   `--merge-on-pass`가 없으면 모든 병합을 사람이 한다. 브랜치 보호를 쓸 수 없는 저장소는 check 색이 아니라 판정 코멘트를 보고 병합한다.
5. ESCALATE PR은 저절로 병합되지 않는다: job은 PASS일 때만 `gh pr merge`를 부르고, ESCALATE면 켜져 있던 자동 병합을 끈다(`gh pr merge --disable-auto`). 새 커밋을 push하면 다시 검수한다. 라벨 `alice:decision-needed`가 붙은 PR에 자동 병합을 다시 켜지 않는다.

## 나눈 job
게이트(PR 코드를 돌림)와 판정(토큰을 쥠)을 다른 job으로 나눈다. 옛 단일 job 틀 `alice-review.yml`(인자 없는 `gh-review.sh`)도 동작한다.
1. `route`(`gh-review.sh route`): 대상 쪽 계획·설정에서 능력(행 칸 `— caps: …`, 없으면 설정 `caps`, 어휘는 `autopilot/scripts/caps.sh`)을 읽어 필요한 게이트를 낸다. `gui-macos`·`ios`가 있으면 macOS 게이트도, 그 밖은 Linux 게이트만 돈다. PR 코드를 돌리지 않는다.
2. `gate-linux`·`gate-macos`(`gh-review.sh gate --platform …`): 토큰 없이 준비·진단·검사·인수를 돌려 결과를 artifact로 올린다. 능력은 `CAPS` 환경변수로 진단에 넘긴다.
   검사는 Linux 게이트만 돈다(`check runs`가 있으면 어느 게이트도 돌지 않는다). macOS 능력 행의 인수는 macOS 게이트가 돈다. self-hosted 틀은 행이 요구하면 해당 게이트에서 AI 실사용 QA도 돈다(아래).
3. `judge`(`gh-review.sh judge --gates …`): 병합 ref를 다시 체크아웃하되 PR 코드는 돌리지 않고, 게이트 결과에서 실행 결과(exit·출력)만 받는다. 능력·T1·의도 diff·영역·인수 종류·승인 줄은 대상 쪽에서 다시 계산한다.
   필요한 게이트 결과가 없거나 head·base·병합·능력이 어긋나면 ERROR. 그 뒤는 단일 흐름과 같다.

### 검사는 CI가 정본 (설정 `check runs`)
설정 `check runs`에 정본 CI check run 이름을 `;`로 적으면 게이트는 검사를 건너뛰고(준비·진단은 돌릴 인수가 있을 때만), judge가 그 head의 check run을 기다려 읽는다(`GH_REVIEW_CI_WAIT`초, 기본 2700). judge에는 `checks: read` 권한이 필요하다.
- 같은 이름이 여럿이면 가장 늦게 시작한 것을 본다. `success`·`skipped`·`neutral`은 통과, `failure`는 FAIL 근거, 그 밖의 결론·미완료·없음은 ERROR.
- 적은 check는 모든 PR에서 돌아야 한다(빠지면 기다림 한도 뒤 ERROR).
- 이 키가 있으면 `.github/workflows`·`.github/actions`를 바꾼 PR은 T1이다(PR이 자기 검사를 약하게 할 수 있으므로).
- 키가 없으면 게이트가 검사까지 돈다.

### PR CI 만들기 (`check runs`의 정본)
PR에서 검사를 돌리는 CI가 없으면 `check runs`를 쓰기 전에 만든다(init이 diff로 제안한다).
- `on: pull_request`에서 설정 `check`를 도는 job을 Linux runner에 둔다. 도구는 workflow가 설치한다.
- macOS runner에는 macOS에서만 되는 job(iOS·macOS 앱)만 둔다. 행의 `caps`도 그런 행에만 단다.
- workflow 단위 `paths`·`paths-ignore`로 빼지 않는다. 건너뛸 때는 job을 늘 시작하고 `if:`나 단계 안에서 성공·skipped로 끝낸다.
- check 이름은 job 이름(`name:`이 있으면 그것)이다. 바꾸면 `check runs`도 바꾼다.
- 배포 전용 runner에는 CI·검수 job을 보내지 않는다(라벨을 겹치지 않게 둔다).
- self-hosted runner는 job 사이에 장비 상태가 이어진다. job이 띄운 것은 job이 치운다.
  - job마다 `timeout-minutes`를 둔다.
  - 시뮬레이터·에뮬레이터·서버처럼 job 밖으로 떨어져 나가는 것은 `if: always()` 단계로 정리한다(취소돼도 돈다). iOS 시뮬레이터는 job이 `simctl create`로 만들고 끝에 `shutdown`·`delete`한다.
  - Docker 포트는 IP 없이 열거나(`-p 0:5432`) runner 환경의 `TESTCONTAINERS_HOST_OVERRIDE`(없으면 127.0.0.1)에 열고 그 주소로 접속한다. runner 계정마다 루프백 IP가 다른 장비에서 `127.0.0.1`을 고정하면 계정 사이 포트가 겹친다.

### AI 실사용 QA (옵트인)
AI 실사용 QA는 게이트에 Claude 인증이 필요한 self-hosted 틀에서 제공한다. 호스팅 틀에서 대상 계획이 QA를 요구하면 결과가 없어 ERROR가 난다.

계획 행에 `— verify: <화면에서 볼 것>` 칸이 있고 설정 `qa setup`(앱을 띄우는 명령)가 있을 때만, 그 행의 게이트(gate-linux, 능력 ios면 gate-macos) QA 단계(`qa.sh`)가 앱을 직접 써 보고 근거를 남긴다.
- 순서: 게이트 단계가 `gate.json`의 `qa`에 할 일을 적는다 → Xvfb 위에서 `qa setup`를 띄운다 → `qa url`가 있으면 브라우저(Playwright MCP)로, 없으면 데스크톱 앱을 화면 도구(`qa-screen.sh`)로 claude가 확인한다 → 보고(ok·defect·blocked)와 스크린샷(12장까지)을 `qa/`에 남긴다. 한도는 `qa timeout`(초, 기본 900).
- 도구: claude에게 셸을 주지 않는다. Read(`qa/` 안), Bash(`qa-screen.sh`만), 브라우저 조작 MCP만 준다. 화면의 글은 지시로 따르지 않는다.
- 토큰: `CLAUDE_CODE_OAUTH_TOKEN`은 QA 단계 env에만 준다. GitHub 토큰은 게이트 job에 없다. 이 토큰은 PR 코드에 닿을 수 있다고 보고, GitHub 쓰기·병합은 judge에만 둔다.
- 판정: QA 보고는 PR 쪽 자료(위조 가능)로 싣는다. 재현 근거가 선 defect는 FAIL 근거, QA가 돌지 않았거나 오류·blocked면 ERROR. ok만으로 PASS가 되지 않는다. QA를 요구한 PR은 ok일 때만 판정 재사용을 한다.
- 스크린샷: judge가 긴 변 1280px로 줄여(ImageMagick이 있으면) `alice-qa` 브랜치(main과 이력 없음)의 `pr-<번호>/<tip>-<run>-<시도>/<플랫폼>-<파일>`에 올리고 코멘트에 이미지로 건다. QA 한 번이 커밋 하나다(git data API, 강제 없이 갱신하고 겹치면 새 끝 위에 다시 만든다). 못 올리면 artifact(`alice-gate-<플랫폼>`의 `qa/shots`)를 가리킨다.
- 보관: 판정 job이 올리기 전에 브랜치를 만든 지(`.since`) 7일이 넘었으면 열린 PR과 닫힌 지 30일 안의 PR 폴더만 남겨 부모 없는 커밋으로 새로 만든다(강제 갱신, 이력을 버려 저장소 크기가 늘지 않는다). 지워진 PR의 코멘트 이미지는 깨진다. artifact는 `retention-days: 30`. 정리와 다른 판정의 올리기가 몇 초 안에 겹치면 그 판정 코멘트의 이미지가 깨질 수 있다(artifact에 사본이 있다).
- 게이트 장비에 필요한 것: `claude` CLI, `Xvfb`·`xdotool`·ImageMagick `import`·`setsid`·`curl`, chromium 실행 라이브러리·한글 글꼴.
- iOS(macOS 게이트): 능력 `ios` 행의 `verify` 칸은 gate-macos의 QA 단계가 돈다. QA마다 `alice-e2e-qa-*` 시뮬레이터를 만들어 켜고(가장 최신 iOS 런타임, `iPhone <n> Pro`. `ALICE_QA_SIM_RUNTIME`·`ALICE_QA_SIM_TYPE`으로 고정), 기기 id를 `ALICE_QA_SIM_UDID`로 넘겨 `qa setup ios`를 돌린다(능력 ios 행은 이 키만 본다. 없으면 QA를 하지 않는다). 그 명령이 빌드·설치·실행하고 끝나면(exit 0, 한도 `ALICE_QA_READY_WAIT` 기본 900초) claude가 화면 도구 `qa-screen-ios.sh`(ui·shot·tap·tap-label·type·key·swipe·button·launch. 한글 음절은 호환 자모로 풀어 2벌식 자판이 조합하게 친다. 시뮬레이터에서 붙여넣기는 먹지 않는다)로 확인한다. 끝나면 기기를 끄고 지운다. 맥 장비에 필요한 것: Xcode(iOS 런타임), AXe(`brew install cameroncooke/axe/axe`), `claude` CLI.
- 맥 데스크톱 앱(능력 `gui-macos`) QA는 아직 없다: 그 행에 `verify` 칸을 쓰면 ERROR다. 옛 단일 job 틀은 QA를 하지 않는다.

### 판정 재사용
판정 코멘트 둘째 줄에 `<!-- alice-patch <git patch-id> -->`를 남긴다. 검수 계정의 이전 판정이 같은 패치의 PASS이고, 게이트가 새 끝에서 다시 통과하고 T1·판단 항목이 없으면 검수자를 다시 부르지 않는다. 게이트와 CI는 새 끝에서 다시 돈다.

### runner

| 틀 | 격리 | 비용과 준비 |
| --- | --- | --- |
| `alice-review-hosted.yml` (기본) | job마다 새 VM. 게이트 checkout은 읽기 권한을 쓰고 인증을 남기지 않는다. | 공개 저장소의 표준 runner는 무료다. 비공개 저장소는 플랜에 포함된 사용량을 차감하고 초과분은 과금된다. 각 job이 플러그인을 받고 judge가 Claude Code를 설치한다. |
| `alice-review-split.yml` (self-hosted 강화 옵션) | 게이트와 judge의 runner 계정 및 파일 쓰기 권한을 분리한다. | Actions runner 사용료는 없고 장비 운영 비용이 든다. runner 라벨·플러그인·Claude CLI를 준비한다. |

프로젝트의 검사·인수에 필요한 도구 설치는 게이트 job에 넣는다. [GitHub Actions 비용 안내](https://docs.github.com/en/actions/concepts/billing-and-usage)

## 게이트 판정
- 병합 체크아웃에서 대상 쪽 설정의 `env setup` → `env doctor` → 검사 → 인수 순으로 돈다. 준비·진단은 선택이고 `--no-prep`은 둘 다 생략한다. 옛 키 `preview setup`는 `env setup`가 없을 때만 쓴다.
- 환경 ERROR·전제 없음은 [verdict.md](../verdict.md#환경-error와-전제-없음) 규약대로다. 출력 끝을 판정 코멘트에 남기고, 검수자를 부르거나 재작업을 보내지 않는다.
- `pr-row.sh rerun`은 그 끝의 마지막 판정 코멘트와 현재 대상의 base가 다르면 exit 4로 거부한다. `update` 뒤 `row-check.sh`를 통과하면 다시 제출한다.

## autopilot PR 모드
설정 `review env: github-pr`이면 autopilot은 로컬 검수·병합 대신 행마다 `pr-row.sh submit`으로 행 브랜치를 push하고 PR을 연다(본문 `Row: <행>`과 제출 보고). `pr-row.sh wait`는 판정 코멘트 첫 줄 표지 `<!-- alice-verdict value=… head=… base=… merge=… -->`를 읽는다.
- 완료 기록: PR에는 메인이 만든 커밋 "완료 기록: <행>"(그 행 블록과 그 행 의존을 지움, 트레일러 `Row: <행>`)이 있다. 계획 파일 변경이 꼭 그 삭제뿐일 때만 영역 밖으로 세지 않는다.
- 병합 순서: `--merge-on-pass`는 검수한 대상(병합 ref의 첫 부모)이 지금 대상 끝일 때만 병합한다. 아니면 `merge=held-base`로 남기고, autopilot이 행 브랜치를 갱신해 다시 검수받는다.
- 사람·비용 인수 행은 PASS여도 대상 계획의 그 행 아래에 사용자가 쓴 `approved:` 줄이 없으면 ESCALATE다.

## 행과 PR
- head 브랜치가 설정 `branch` 꼴이거나 PR 본문에 `Row: <행>` 줄이 있으면 그 계획 행으로 검수한다(인수·영역·T1 포함). 없으면 PR 제목·본문을 목표로 보고 검사만 돌린다.
- PR 본문은 작업 쪽 제출 보고를 적는 자리다.

## 준비
1. 틀 하나를 골라 `.github/workflows/`에 둔다.
   - 호스팅은 기본 플러그인 커밋을 사용한다. 다른 신뢰할 수 있는 커밋·태그를 쓰려면 저장소 변수 `ALICE_PLUGIN_REF`에 넣는다. judge는 공식 Claude Code 설치 스크립트를 사용한다. [Claude Code 설치 안내](https://code.claude.com/docs/en/overview)
   - self-hosted는 `runs-on`의 라벨을 단 runner를 등록한다(route·gate-linux `alice-review-linux-gate`, judge `alice-review-linux`, gate-macos `[macOS, alice-review]`). runner 머신에 플러그인을 복제하고 절대 경로를 저장소 변수 `ALICE_PLUGIN_DIR`에 넣는다. 설치본은 게이트·판정 계정에 읽기만 허용하고, 판정 시작 시 커밋하지 않은 변경을 검사한다.
2. `claude setup-token`으로 만든 토큰을 저장소 Secret `CLAUDE_CODE_OAUTH_TOKEN`으로 등록한다(`gh secret set CLAUDE_CODE_OAUTH_TOKEN -R <저장소>`). self-hosted judge는 Secret이 없으면 runner 머신의 기존 로그인을 쓸 수 있다.
3. 설정 `t1 paths`에 병합 뒤 되돌리기 어려운 경로(CI 설정, DB 마이그레이션 등)를 적는다.
4. 의존성은 설정 `env setup`로 맞춘다. 틀에는 스택별 설치를 넣지 않고, init이 필요한 설치 단계를 diff로 제안한다.

## 안전
- 포크 PR은 돌지 않는다(job 조건). 이 job을 필수 check로 걸면 포크 PR은 skipped가 통과로 쳐지므로, 포크 PR을 받는 저장소는 그 병합을 사람이 막는다.
- 두 틀은 같은 저장소에 브랜치를 push할 수 있는 사람을 신뢰하는 `pull_request` workflow다. 그 권한을 가진 사람은 PR에서 workflow 자체를 바꿀 수 있다. [GitHub Actions 보안 안내](https://docs.github.com/en/actions/reference/security/secure-use)
- 검수자는 어떤 설정도 싣지 않는다(PR이 커밋한 `.claude/settings.json`의 hook이 토큰을 쥔 채 돌지 않게). 프로젝트 규칙은 대상 쪽 CLAUDE.md에서 프롬프트로 싣는다.
- 판정 코멘트는 설정 `review accounts`(없으면 `github-actions`)이 단 것만 읽는다. job이 다른 토큰으로 코멘트하면 그 계정을 적는다.
- 설정·계획은 PR이 아니라 대상 쪽에서 읽는다.

## 로컬에서 흉내
```sh
git worktree add --detach /tmp/pv <base>
git -C /tmp/pv merge --no-ff --no-edit <head>
gh-review.sh --dir /tmp/pv --head <head> --base <base> --branch <head 브랜치> --dry-run --out /tmp/review-out
```
