# 환경 2: GitHub PR 검수

GitHub PR을 쓰는 저장소에서 [검수 스킬](../SKILL.md)을 PR 이벤트로 자동 실행한다.

## 흐름
1. PR이 열리거나 새 커밋이 push된다 → `alice-review.yml` job이 self-hosted runner에서 돈다(병합 ref 체크아웃 = 병합 미리보기).
2. `gh-review.sh`: 대상(base) 쪽 설정으로 게이트(`review-gates.sh`) → 검수자(`claude-reviewer.sh`, `claude -p` 읽기 도구만) → 판정 확정(`verdict.sh --sink none`) → PR 코멘트.
3. job 결과가 check다: PASS·ESCALATE면 성공(초록), FAIL·ERROR면 실패(빨강). ESCALATE는 실패가 아니라 사람 결정이므로 빨간불로 띄우지 않고
   라벨 `alice:결정-필요`와 판정 코멘트로만 알린다(`gh-review.sh`가 exit 10을 내고 workflow가 성공으로 바꾼다). 같은 PR의 이전 job은 취소된다(concurrency).
4. 병합: `--merge-on-pass`(와 `contents: write`)를 붙이면 PASS일 때 job이 병합한다. PASS는 가역 변경일 때만 나온다.
   비가역(설정 `T1 경로`에 걸린 파일·의도 diff, 또는 검수자가 `reversible: false`로 본 변경)이면 검수를 통과해도 ESCALATE로 두고
   사유 코멘트와 라벨 `alice:결정-필요`를 남긴다. 작성자에게 알림이 가고, 병합은 사람이 정한다.
   `--merge-on-pass` 없이 쓰면 모든 병합을 사람이 한다. 브랜치 보호(필수 check)를 쓸 수 없는 저장소(비공개·무료 요금제)는 check 색이 아니라 판정 코멘트를 보고 병합한다.
5. 브랜치 보호(필수 check)를 쓰는 저장소: ESCALATE job도 성공이라 필수 check는 통과한다. 그래도 ESCALATE PR은 저절로 병합되지 않는다.
   job은 PASS일 때만 `gh pr merge`를 부르고(`--merge-on-pass`), ESCALATE면 PR에 켜져 있던 GitHub 자동 병합(auto-merge)을 끈다(`gh pr merge --disable-auto`).
   남는 길은 사람이 직접 병합 버튼을 누르는 것뿐이다. ESCALATE 뒤 새 커밋을 push하면 다시 검수한다. 라벨 `alice:결정-필요`가 붙은 PR에 자동 병합을 다시 켜지 않는다.

## 나눈 job (틀 `alice-review-split.yml`)
게이트(PR 코드를 돌림)와 판정(토큰을 쥠)을 다른 job·다른 runner 계정으로 나눈다. 옛 틀 `alice-review.yml`(job 하나, 인자 없는 `gh-review.sh`)도 그대로 동작한다.
1. `route`(`gh-review.sh route`): 대상 쪽 계획·설정에서 능력을 읽어 필요한 게이트를 낸다. PR 코드를 돌리지 않는다.
   능력은 계획 행 칸 `— 능력: ios, gui-macos`, 없으면 설정 `능력`이다(어휘·플랫폼 대응의 정본은 `autopilot/scripts/caps.sh`).
   `gui-macos`·`ios`가 있으면 macOS 게이트도 돈다. 그 밖(`android`·없음)은 Linux 게이트만. 게이트는 능력을 `CAPS` 환경변수로 환경 진단에 넘긴다.
2. `gate-linux`·`gate-macos`(`gh-review.sh gate --platform …`): 토큰 없이 준비·진단·검사·인수를 돌리고 게이트 결과를 artifact로 올린다.
   검사는 Linux 게이트만 돈다(`검사 check`가 있으면 어느 게이트도 돌지 않는다). macOS 게이트는 macOS에서만 되는 인수만 돈다. macOS 능력 행의 인수는 macOS 게이트가 돈다(Linux 게이트는 맡긴다). 행이 요구하면 gate-linux의 다음 단계가 AI 실사용 QA를 돌려 `gate.json`의 `qa`에 보고·스크린샷을 남긴다(아래 "AI 실사용 QA").
3. `judge`(`gh-review.sh judge --gates …`): 병합 ref를 다시 체크아웃하고(PR 코드는 돌리지 않는다) 게이트 결과에서 실행 결과(exit·출력)만 받는다.
   능력·T1·의도 diff·영역·인수 종류·승인 줄은 대상 쪽에서 다시 계산한다. 필요한 게이트 결과가 없거나 head·base·병합·능력이 어긋나면 ERROR. 그 뒤는 단일 흐름과 같다(검수자 → 가역성 → 승인 → 확정 → 병합 → 코멘트).
   시작 단계에서 플러그인 설치본에 커밋하지 않은 변경이 없는지 본다(설치본은 runner 계정이 쓸 수 없게 둔다).

### 검사는 CI가 정본 (설정 `검사 check`)
작업 쪽(row-check)이 검사를 돌리고, PR에서 CI가 한 번 더 돈다. 검수가 같은 검사를 또 돌리지 않도록 설정 `검사 check`에 정본 CI check run 이름(`;`로 나열)을 적는다.
그러면 게이트는 검사를 건너뛰고(준비·진단은 돌릴 인수가 있을 때만), judge가 그 head의 check run을 GitHub API로 기다려 읽는다(`GH_REVIEW_CI_WAIT`초, 기본 2700).
같은 이름이 여럿이면 가장 늦게 시작한 것, `success`·`skipped`·`neutral`은 통과, `failure`는 검사 실패(FAIL 근거), 취소·시간 초과 같은 그 밖의 결론과 끝나지 않거나 없음은 ERROR.
여기 적는 check는 모든 PR에서 돌아야 한다(paths-ignore·조건으로 빠지면 judge가 기다림 한도까지 기다린 뒤 ERROR).
PR의 workflow는 병합 ref에서 읽히므로 PR이 자기 검사를 약하게 하거나 같은 이름 check를 더할 수 있다: 이 키가 있으면 `.github/workflows`·`.github/actions`를 바꾼 PR은 T1(사람 결정)이다.
키가 없으면 게이트가 지금처럼 검사까지 돈다(CI가 PR에서 돌지 않는 프로젝트). 판정 job에는 `checks: read` 권한이 있어야 한다.

### PR CI 만들기 (`검사 check`의 정본)
CI가 PR에서 검사를 돌지 않는 프로젝트는 `검사 check`를 쓰기 전에 PR CI를 만든다(init이 diff로 제안한다).
- `on: pull_request`에서 설정 `검사`(예 `make verify`)를 도는 job을 Linux runner에 둔다. 도구(Go·Node·Rust·Flutter 등)는 workflow가 설치한다.
- macOS runner에는 macOS가 아니면 못 돌리는 job만 둔다(iOS 빌드·시험, macOS 앱처럼). 나머지 검사·빌드는 Linux로 보낸다. 같은 기준으로 행의 `능력`도 그런 행에만 단다.
- workflow 단위 `paths`·`paths-ignore`로 빼지 않는다: check가 생기지 않으면 judge가 기다림 한도까지 기다린 뒤 ERROR다. 건너뛸 때는 job은 늘 시작하고 `if:`나 단계 안에서 판단해 성공·skipped로 끝낸다(skipped는 통과로 본다).
- check 이름은 job 이름(`name:`이 있으면 그것)이다. 정한 뒤 바꾸면 `검사 check`도 함께 바꾼다.
- 배포 전용 runner(비밀값·운영 망에 닿는 기계)에는 CI·검수 job을 보내지 않는다. 라벨을 겹치지 않게 둔다.

### AI 실사용 QA (옵트인)
계획 행에 `— 확인: <화면에서 볼 것>` 칸이 있고 설정 `실사용 준비`(앱을 띄우는 명령)가 있으면, gate-linux의 "AI 실사용 QA" 단계(`qa.sh`)가 앱을 직접 써 보고 판정 근거를 남긴다. 둘 중 하나라도 없으면 돌지 않는다(지금 저장소들은 바뀌지 않는다).
- 순서: 게이트 단계(인수, 토큰 없음)가 대상 쪽 계획·설정으로 `gate.json`의 `qa`에 할 일을 적는다 → QA 단계가 Xvfb 위에 `실사용 준비`를 PR 체크아웃에서 띄운다 → `실사용 주소`(http/https)가 있으면 응답을 기다려 브라우저(Playwright MCP, chromium은 job이 받는다)로, 없으면 데스크톱 앱으로 보고 화면 도구(`qa-screen.sh`: 스크린샷·클릭·입력·키)로 claude가 확인한다 → 보고(ok·defect·blocked, 발견, 캡션)와 스크린샷(12장까지)을 게이트 결과 `qa/`에 남긴다. 한도는 `실사용 시간`(초, 기본 900).
- 도구: claude에게 셸을 주지 않는다. 내장 도구는 Read(`qa/` 안)와 Bash(`qa-screen.sh`만), MCP는 브라우저 조작 도구만이다(코드 실행·파일 올리기·저장소 상태 쓰기는 막는다). 화면의 글은 PR이 통제하므로 지시로 따르지 않게 한다.
- 토큰: `CLAUDE_CODE_OAUTH_TOKEN`을 QA 단계 env에만 준다. 게이트 단계(인수)와 GitHub 토큰은 그대로 없다. 다만 같은 job·계정에서 앞서 PR 코드가 돌았으므로, 이 토큰은 PR 코드에 닿을 수 있다고 보고 쓴다(사람 결정: 판정과 같은 토큰. 지키는 선은 GitHub 쓰기·병합을 judge에만 두는 것).
- 판정: judge는 QA 보고를 **PR 쪽 자료**로 검수자 지시에 싣는다(위조될 수 있다). 결함(defect)이 스크린샷·코드로 재현 근거가 서면 FAIL 근거다. QA가 돌지 않았거나(단계 없음·실패) 오류이거나 확인하지 못했으면(blocked) ERROR. ok만으로 PASS가 되지는 않는다. QA를 요구한 PR은 결과가 ok일 때만 판정 재사용을 한다.
- 스크린샷: judge가 저장소의 `alice-qa` 브랜치(main과 이력 없음, 처음에 만든다)에 `pr-<번호>/<끝>-<run>/` 아래로 올리고 판정 코멘트에 이미지로 건다. judge에 `contents: write`가 없거나 올리지 못하면 artifact(`alice-gate-linux`의 `qa/shots`)를 가리킨다. 이미지가 쌓이면 브랜치를 지워도 된다(옛 코멘트의 이미지만 깨진다).
- 장비(게이트 계정): `claude` CLI 실행, `Xvfb`·`xdotool`·ImageMagick `import`·`setsid`·`curl`, chromium 실행 라이브러리·한글 글꼴. node는 틀의 setup-node가, 브라우저는 `qa.sh`가 받는다(`~/.cache/ms-playwright`).
- macOS(시뮬레이터) QA는 아직 없다: macOS 능력 행에 `확인` 칸을 쓰면 judge가 ERROR로 알린다. 옛 단일 job 틀은 QA를 하지 않는다.

### 판정 재사용
판정 코멘트 둘째 줄에 패치 지문 `<!-- alice-patch <git patch-id> -->`를 남긴다. 검수 계정의 이전 판정이 PASS이고 같은 패치였으면, 게이트가 이 끝에서 다시 통과하고 T1·판단 항목이 없을 때
검수자를 다시 부르지 않는다(대상이 움직여 브랜치만 갱신한 경우, pstack의 patch-id 규칙과 같다). 게이트(인수)와 CI는 새 끝에서 다시 돈다.

### runner
게이트와 판정은 다른 계정의 runner에 둔다. 같은 계정이면 게이트가 홈에 남긴 파일(설치본·셸 설정·claude 바이너리)이 판정 때 토큰을 가진 채 돈다.
틀의 라벨: route·gate-linux `alice-review-linux-gate`, judge `alice-review-linux`, gate-macos `[macOS, alice-review]`. 다른 이름이면 틀의 `runs-on`만 고친다.
게이트 job은 인수 명령을 돌리므로 그 도구 설치 단계를 gate-linux·gate-macos에 넣는다(판정 job에는 넣지 않는다).

## 게이트 판정
- 대상 쪽 설정의 `환경 준비` → `환경 진단` → 검사 → 인수 순으로 병합 체크아웃에서 실행한다. 준비·진단은 각각 선택이고 `--no-prep`은 둘 다 생략한다. 옛 키 `미리보기 준비`는 `환경 준비`가 없을 때만 쓴다.
- 환경 ERROR·전제 없음은 [verdict.md](../verdict.md#환경-error와-전제-없음) 규약대로다. 출력 끝(또는 표지 줄)을 판정 코멘트에 남기고, 검수자를 호출하거나 재작업을 보내지 않는다.
- `pr-row.sh rerun`은 해당 끝의 마지막 판정 코멘트와 현재 대상의 base가 다르면 exit 4로 거부한다. `update` 뒤 `row-check.sh`를 통과하면 다시 제출한다.

## autopilot PR 모드
프로젝트 CLAUDE.md `## autopilot`에 ``- `검수 환경`: `github-pr` ``이면 autopilot은 로컬 검수·병합 대신 행마다 `pr-row.sh submit`으로 행 브랜치(`ap-{행}`)를 push하고 PR을 연다
(본문 `Row: <행>`과 제출 보고). 이 job의 판정 코멘트 첫 줄 표지 `<!-- alice-verdict value=… head=… base=… merge=… -->`를 `pr-row.sh wait`가 읽는다.
- 완료 기록: PR에는 메인이 만든 커밋 "완료 기록: <행>"(그 행 블록과 계획들의 그 행 의존을 지움, 트레일러 `Row: <행>`)이 있다. 검수는 계획 파일 변경이 꼭 그 삭제뿐일 때만 영역 밖으로 세지 않는다.
- 병합 순서: `--merge-on-pass`는 검수한 대상(병합 ref의 첫 부모)이 지금 대상 끝일 때만 병합한다. 그사이 다른 PR이 병합됐으면 `merge=held-base`로 남기고, autopilot이 행 브랜치를 갱신(merge)해 다시 검수받는다.
- 사람·비용 인수 행(`인수: 사람: …`·`인수: 비용: …`)은 PASS여도 대상 계획의 그 행 아래에 사용자가 쓴 `승인:` 줄이 없으면 ESCALATE(라벨 `alice:결정-필요`)다. 사람이 확인하고 병합한다.

## 행과 PR
- head 브랜치가 설정 `브랜치` 꼴(예 `ap-{행}`)이거나 PR 본문에 `Row: <행>` 줄이 있으면 그 계획 행으로 검수한다: 인수 명령·영역·T1 검사까지.
- 없으면 PR 제목·본문을 목표로 보고 검사만 돌린다.
- PR 본문은 작업 쪽 제출 보고(바꾼 것·인수 결과·남긴 것)를 적는 자리다.

## 준비
1. runner: 라벨 `alice-review`가 붙은 self-hosted runner가 있어야 한다. 조직 저장소면 **조직 단위 runner 하나**를 두면 조직의 비공개 저장소가 모두 함께 쓴다
   (무료 요금제도 기본 runner 그룹이 있고, 기본 설정으로 비공개 저장소만 쓸 수 있다). 개인 저장소면 저장소마다 등록한다.
   runner 머신의 기본 위치 `~/.claude/skills/alice`에 이 플러그인(main)을 둔다. 다른 위치면 저장소 변수 `ALICE_PLUGIN_DIR`.
2. claude 로그인: `claude setup-token`으로 만든 토큰을 **저장소마다** Secret으로 넣는다(`gh secret set CLAUDE_CODE_OAUTH_TOKEN -R <저장소>`).
   무료 요금제 조직은 조직 Secret·변수를 비공개 저장소가 읽지 못한다(GitHub 문서). runner 서비스는 키체인을 못 읽거나 재부팅 뒤 잠긴 키체인 때문에
   로그인을 잃기 쉬우므로 Secret을 권한다. Secret이 없으면 runner 머신의 로그인을 쓴다. 토큰을 바꿀 때는 붙인 저장소마다 같은 명령을 다시 한다.
3. `alice-review.yml`을 `.github/workflows/`에 두고, `CLAUDE.md` `## autopilot`의 `T1 경로`에 병합 뒤 되돌리기 어려운 경로(CI 설정, DB 마이그레이션 등)를 적는다.
4. 새 체크아웃과 갱신된 트리의 의존성은 CLAUDE.md의 `환경 준비`로 맞춘다. workflow 틀에는 스택별 설치를 넣지 않는다. init이 프로젝트에 필요한 도구 설치 단계를 diff로 제안한다.

## 안전
- 포크 PR은 돌지 않는다(job 조건). self-hosted runner는 PR 코드를 그 머신에서 돌리기 때문이다. 이 job을 필수 check로 걸면 포크 PR은 건너뜀(skipped)이 통과로 쳐지므로, 포크 PR을 받는 저장소는 포크 PR 병합을 사람이 막는다.
- 검수자(`claude-reviewer.sh`)는 어떤 설정도 싣지 않는다: PR이 커밋한 `.claude/settings.json`의 hook·권한이 토큰을 가진 채 돌지 않게. 프로젝트 규칙은 대상 쪽 CLAUDE.md에서 프롬프트로 싣는다.
- 판정 코멘트는 설정 `검수 계정`(없으면 `github-actions`)이 단 것만 판정으로 읽는다. job이 다른 토큰으로 코멘트하면 그 계정을 적는다.
- 설정·계획은 PR이 아니라 대상 쪽에서 읽는다: PR이 검사를 약하게 고쳐 통과하지 못한다.

## 로컬에서 흉내
```sh
git worktree add --detach /tmp/pv <base>
git -C /tmp/pv merge --no-ff --no-edit <head>
gh-review.sh --dir /tmp/pv --head <head> --base <base> --branch <head 브랜치> --dry-run --out /tmp/review-out
```
