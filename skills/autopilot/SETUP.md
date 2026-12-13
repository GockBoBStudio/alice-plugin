# autopilot 도입

- [ ] 설치: 플러그인 저장소를 `~/.claude/skills/alice`에 clone한다(`alice@skills-dir`로 자동 로드). 설치·갱신 뒤에는 새 세션을 연다(hook·스킬은 세션 시작에 로드된다). 스킬은 `/alice:autopilot`.
- [ ] 상태줄: `~/.claude/settings.json`의 `statusLine`을 `{"type":"command","command":"$HOME/.claude/skills/alice/skills/autopilot/scripts/statusline-tee.sh"}`로 둔다. Claude 잔량은 이 스크립트가 남기는 상태줄 입력 캐시에서 읽으므로, 없으면 claude 실행자는 조회 실패로 고르지 않는다(`claude-statusline-usage`가 PATH에 있어야 한다).
- [ ] 계획 파일: 행 형식은 `scripts/ap-config.sh --table`의 `계획 파일` 줄이고, 줄 끝에 `— 영역: <glob> — 등급: 상|중`을 더한다(`changeset.sh`가 영역, `dispatch.sh`가 등급을 읽는다). 등급이 없으면 `dispatch.sh`가 거부한다(계획 형식 검사가 없는 프로젝트만 `--grade 상|중`). 형식 검사는 프로젝트 `검사`에 넣는다.
- [ ] 허용 목록: 스킬이 무인으로 돌리는 명령(`~/.claude/skills/alice/skills/autopilot/scripts/*`, 검사, git, 실행자 CLI `codex`·`agy`·`cursor-agent`).
- [ ] CLAUDE.md `## autopilot` 절: 키 목록은 `scripts/ap-config.sh --table`, 확인은 `--check`.
- [ ] 필요하면 ``- `환경 준비`: `make setup` ``과 ``- `환경 진단`: `make doctor` ``를 각각 설정한다. 옛 `미리보기 준비`는 `환경 준비`가 없을 때만 쓴다. 새 worktree와 대상 갱신 뒤에 반복 실행해도 안전하게 의존성을 맞춘다. 도구 버전 고정과 프로젝트별 workflow 설치 단계는 init이 제안한다.
- [ ] 준비·진단 실패는 환경 ERROR다. 검사·인수에서 전제가 없을 때는 `alice: 전제 없음: <이유>` 한 줄로 ESCALATE를 알린다. exit 77만으로는 FAIL이다. 산출물은 무시하고 `row-commit.sh <행> --preview`로 영역 밖 새 경로를 확인한다.
- [ ] CLAUDE.md 보호 원칙 절: `보호 원칙` 키에 적은 제목으로 `## <제목>` 절을 만들고 실행자 브리프에 항상 넣을 규칙(글머리 줄·표)을 적는다. 없거나 비면 `ap-start.sh`가 막는다(exit 2).
- [ ] `scripts/ap-start.sh`가 exit 0인지 본다(설정·보호 원칙 절, claude-hook 등록과 이 세션에서 도는지, `.autopilot/` 무시, 도장 hook을 확인하고 고칠 줄을 낸다). claude-hook은 플러그인 alice의 `hooks/hooks.json`이 걸고, CLAUDE.md에 `## autopilot` 절이 없는 프로젝트에서는 아무것도 하지 않는다.
- [ ] 사용자 값: 실행자 표는 `~/.config/alice/executors.tsv`에 바꿀 실행자 줄만 적는다(같은 이름 줄을 기본 표 위에 덮어쓰고, 새 이름은 끝에 붙는다). agy 5시간 잔량 기준은 `~/.config/alice/quota.json`에 `{"min_5h": 90}`.

- [ ] PR 모드(선택, 검수 환경 2): CLAUDE.md `## autopilot`에 ``- `검수 환경`: `github-pr` ``. 프로젝트에 [검수 workflow](../review/github/README.md)를 `--merge-on-pass`·`contents: write`로 두고, `gh`가 로그인돼 있고 원격 `origin`이 있어야 한다. 행은 `scripts/pr-row.sh`로 PR을 내고 job의 판정을 따른다(SKILL §3b). `ap-start.sh`의 "검수 환경" 절이 확인한다. 검수 job은 ESCALATE를 실패로 띄우지 않는다(초록, 라벨 `alice:결정-필요`와 판정 코멘트로 알림): workflow는 `review/github/alice-review.yml` 틀대로 `gh-review.sh`의 exit 10을 성공으로 바꾼다(옛 틀을 복사한 프로젝트는 그 단계를 틀과 맞춘다). 브랜치 보호를 쓰는 저장소에서도 ESCALATE PR은 자동 병합되지 않는다(job은 PASS만 병합하고 ESCALATE면 auto-merge를 끈다).

스크립트별 쓰는 법·종료 코드는 각 머리 주석에, 시험은 `scripts/selftest.sh <이름>`에 있다.
