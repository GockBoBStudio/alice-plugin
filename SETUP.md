# autopilot 도입

## 프로젝트 준비
- [ ] 행 단위 계획 파일: 행 ID·범위·경계·**의존**·**등급**(`등급: 상|중`, `scripts/dispatch.sh`가 모델을 고른다)·상태·승인된 계약/완료 기준·결정 칸. 상태 값 `남음/진행/병합 대기/완료/보류-결정/보류-막힘/취소`
- [ ] 한 줄로 통과/실패가 갈리는 검사 명령(예 `make verify`)과 전체 검사(통합 시험 포함)
- [ ] 허용 목록: 스킬이 무인으로 돌리는 명령 전부(검사(`scripts/ap-run.sh`로 감쌈), git, 리뷰, `scripts/dispatch.sh`와 그것이 띄우는 실행자 CLI(`codex`·`agy`·`cursor-agent`), 잔량 스크립트 등)
- [ ] 프로젝트 CLAUDE.md에 아래 `## autopilot` 절을 두고 `scripts/ap-config.sh --check`가 exit 0인지 확인

## CLAUDE.md `## autopilot` 키 (기계 값)
키 한 줄은 `- `키`: `값`` 형식이다. 값은 **첫 백틱 안의 글만** 읽히고(`scripts/ap-config.sh <키>`), 값 뒤의 글은 사람을 위한 자유 설명이다. 한 줄에 키는 하나. 이 절 밖의 줄은 읽지 않는다. 키 목록·형식의 정본은 `scripts/ap-config.sh`의 `spec`이고, 아래 표는 같은 내용이다. 키를 더하거나 고치면 둘을 함께 고친다(`scripts/selftest.sh ap-config`가 확인).

| 키 | 필수 | 값 형식 | 예 |
|---|---|---|---|
| `계획 파일` | 필수 | 경로 규칙 | `docs/plans/plan_*.md` |
| `검사` | 필수 | 한 줄로 통과/실패가 갈리는 명령 | `make verify` |
| `실행자 시험` | 선택 | 실행자(agy 허용 목록)에게 허락할 시험 명령 앞말, `;`로 나열. 전체 검사는 넣지 않는다 | `go test; flutter test` |
| `전체 검사` | 선택 | 통합 시험까지 도는 명령 | `make verify-full` |
| `브랜치` | 필수 | 행 브랜치 이름 규칙, `{행}`이 행 ID | `srd-{행}` |
| `병합` | 선택 | 병합 방식 옵션 | `--no-ff` |
| `도장 확인` | 선택 | 브랜치 끝 커밋이 대상에 병합될 만큼 검사를 통과했는지 exit로 답하는 명령(`<커밋>`·`<대상>` 자리). `scripts/merge-row.sh`가 대상 브랜치 worktree에서 돌려 hook을 거치지 않은 끝(`--no-verify`·cherry-pick·rebase)을 잡는다. 없으면 그 판정을 건너뛴다고 출력한다 | `scripts/verify-stamp.sh verified <커밋> <대상>` |
| `상태 기록` | 선택 | 병합 커밋을 만들기 전에 대상 worktree의 병합 트리(`git merge --no-commit`)에서 계획 파일에 행 완료를 쓰는 명령. `<행>` 자리 필수, `<트레일러>`(이 파일에 `키: 값` 트레일러 줄을 쓰면 병합 커밋에 붙는다. `Row:`·`Accept-Red:`는 `scripts/merge-row.sh`가 쓴다)·`<끝>`(병합하는 브랜치 끝) 자리 선택. `계획 파일` glob 안의 파일만 쓴다: 실패하거나, 계획 파일 밖의 경로를 바꾸거나 untracked를 만들거나, git 상태(HEAD·MERGE_HEAD)를 바꾸거나, 도장이 보는 파일을 바꾸면 그 병합을 되돌린다(`git merge --abort`, exit 4. 계획 파일 밖의 변경은 지우지 않고 보고한다). 있으면 `병합`에 `--no-ff`가 있어야 하고, 따로 기록 커밋을 하지 않는다. 키가 있든 없든 병합 커밋 직전에 `git hook run --ignore-missing pre-merge-commit`을 부르고(git 2.36 이상) `git commit`이 `pre-commit`·`commit-msg`를 부른다. 없으면 행 상태 파일만 `완료`로 쓰고 계획 파일은 메인이 쓴다 | `make accept ROW=<행> ARGS="--record <트레일러>"` |
| `보호 원칙` | 필수 | 서브에이전트 브리프에 항상 넣을 규칙이 있는 CLAUDE.md 절 제목 | `서브에이전트 브리프에 항상 넣을 규칙` |
| `주의사항` | 선택 | 사용자 주의사항 원문 파일, 루트 기준 경로. 줄은 `- [표지] 원문`(표지 `유효`·`만료(<날짜>, <대체한 줄>)`·`메인 전용`), 절은 `## 공통`과 `## <계획 파일 이름>`. `scripts/brief.sh`가 `유효`만 넣는다. 계획 파일에는 두지 않는다 | `docs/plans/cautions.md` |
| `의도 diff` | 선택 | 기준 커밋을 받아 의도 검사의 변경을 내는 명령(빈 출력=변경 없음). 검증 장치(검사 스크립트·도장·hook·Makefile처럼 도장을 쓰는 쪽)의 변경도 낸다: 도장은 행 브랜치의 검사가 쓰기 때문이다. 끝에 커밋을 하나 더 주면 작업 트리 대신 그 커밋을 본다(`scripts/merge-row.sh`가 대상 worktree에서 브랜치 끝으로 돌려, 출력이 있으면 exit 10). 없으면 SKILL.md §1의 예전 기준으로 판정 | `scripts/intent-diff.sh <기준 커밋>` |
| `T1 경로` | 선택 | 되돌리기 어려운 변경의 경로 glob, 공백으로 나열. `의도 diff`가 없는 프로젝트는 전송 타입·정본 문서도 여기에 둔다 | `server/internal/store/migrations/ docs/design.md` |
| `리뷰 강도` | 선택 | 코드·시험·문서 행별 리뷰 패스(본문 기본값보다 우선) | `코드=2 시험=1 문서=0` |
| `시간 한도` | 필수 | 초 단위 양의 정수, Bash 실행자 한 번·검사 한 번 | `3600` |
| `병렬` | 선택 | `켬` 또는 `끔`. 없으면 켬(SKILL.md §3a 조건을 만족하는 행만 worktree로 병렬), `끔`이면 순차 | `끔` |
| `절전 방지` | 선택 | 절전 방지 명령(옵션만). `scripts/ap-start.sh`가 `-w <Claude 세션 pid>`를 덧붙여 건다. `-t`·`-d`·`-w`는 쓰지 않는다(만료 없이 세션 수명에 묶는다). 없으면 `caffeinate -ims` | `caffeinate -ims` |

## 검증
- `scripts/ap-config.sh --check`: 필수 키 누락, 형식이 틀린 키, 표에 없는 키, 중복 키마다 한 줄을 내고 하나라도 있으면 exit 2. 프로젝트 루트는 `git rev-parse --show-toplevel`이고 `--root <dir>`로 바꾼다.
- `scripts/ap-config.sh <키>`: 값을 stdout에 낸다. 키가 없거나 형식이 틀리면 exit 2와 `키 X: SETUP.md 형식(…)`. 선택 키가 없을 때의 기본값은 호출하는 쪽이 `|| …`로 정한다.
- `scripts/selftest.sh ap-config`: 모래상자 CLAUDE.md로 위 동작을 시험한다.
- `scripts/brief.sh <행>`: `보호 원칙` 절·`검사` 절·전역 `## 코드 형태`·`주의사항` 파일의 유효 줄·계획 행으로 브리프를 조립한다. 출처 절이 없거나 비거나, 보호 원칙 표의 `make` 타깃이 Makefile에 없으면 exit 2. `--check <브리프>`는 빠진 항목 목록과 exit 2를 낸다(`scripts/selftest.sh brief brief-cautions brief-sources brief-check`).
- `scripts/ap-start.sh`: 시작 점검 한 번(설정 검사 → 실행자 잔량 4행 표 → 절전 방지를 Claude 세션에 묶기 → 도장 hook 설치 확인 → `ap-status.sh`). 사람이 볼 것이 있으면 exit 10.
- `scripts/ap-status.sh`: 행 상태 파일과 계획 행 상태를 git(브랜치·병합·head·worktree·pid)과 대조한 표. 어긋나면 exit 10.
- `scripts/claude-hook.sh`: Claude Code PreToolUse 보조 hook(`--no-verify`·쓰기 명령과 함께 쓴 `-c core.hooksPath`·`git branch -D`·서브에이전트의 `git commit|push|merge` 거부, 표지가 있을 때 brief.sh 표지 없는 Agent는 경고). 다른 프로젝트는 `.claude/settings.json`의 `hooks.PreToolUse`에 `{"matcher":"Bash","hooks":[{"type":"command","command":"$HOME/.claude/skills/autopilot/scripts/claude-hook.sh"}]}`를 등록한다(matcher는 `Bash`만, REPL은 걸지 않는다). 시험은 `scripts/selftest.sh claude-hook`.
- `scripts/rowstate.sh`: 행 상태 파일(`<본 저장소>/.autopilot/rows/<행>.json`, 프로젝트 `.gitignore`에 `.autopilot/`)의 필드 스키마 정본과 읽기·쓰기 도우미(`rowstate.sh fields`). 계획 파일에는 사람용 상태만 둔다.
- `scripts/ap-run.sh <초|설정 키> -- <명령>`: 시간 한도(넘으면 프로세스 그룹과 지켜본 자손을 멈추고 exit 142, 자손 트리는 `procs.start`·`procs.end`)·절전 방지(`caffeinate -ims -w`)·출력 파일·종료 코드 파일을 한 번에. 검사와 셸 실행자가 이 경로로 돈다(`scripts/selftest.sh ap-run`).
- `scripts/dispatch.sh <행> [--fix <파일>|--resume <세션>|--skip <실행자>] [--dry-run]`: 실행자를 부르는 유일한 길. 브리프 조립·점검, 잔량·점유로 실행자 고르기(`executors.tsv`, 전역 잠금 안), `ap-run.sh`로 실행, 실행자 환경의 커밋·병합·푸시 차단(대상 저장소만 지키는 `executor-githooks/`와 push URL 차단), 행 상태 기록. Claude 차례(exit 20)는 메인이 보낸 뒤 `dispatch.sh <행> --sent <실행 디렉터리> [--session <id>]`. 종료 코드는 스크립트 머리(`scripts/selftest.sh dispatch executor-hooks`).
- `scripts/merge-row.sh [--t1-approved] <행>`: `병합 대기` 행을 대상 브랜치(본 worktree가 선 브랜치)에 들이는 길. 먼저 대상 쪽 `의도 diff`로 T1을 보고(exit 10), 대상이 움직였으면 행 worktree에서 반영·검사(`ap-run.sh`)·커밋, `도장 확인`으로 끝 판정, 병합(`--no-commit` 뒤 `상태 기록`을 돌리고 `Row:`·`Accept-Red:`·기록 명령의 트레일러를 단 병합 커밋 하나), 병합 확인, 행 상태 `완료`, worktree 삭제와 `git branch -d`. 종료 코드는 스크립트 머리(`scripts/selftest.sh merge`).
- `scripts/abort-row.sh <행> [--keep|--discard-commits|--park]`: 행 실행을 멈추고(기록된 pid가 그 행의 dispatch.sh·ap-run.sh일 때만(`pid_start`·인자 대조), 실행 기록의 자손과 뒤처리 중인 dispatch.sh까지) 그 행의 기록된 worktree·브랜치를 정리한다. 본 worktree·다른 브랜치에서는 거부. 기본은 기준 커밋으로 되돌리되 기준 뒤 커밋이 있으면 `--keep`(작업 트리 전체를 `refs/autopilot/wip/<행>/<시각>`에 둔 뒤)이나 `--discard-commits` 없이는 거부. `--park`는 보류용으로 브랜치를 두고 미커밋분만 wip ref에 둔다(`scripts/selftest.sh abort`).
