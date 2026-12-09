# autopilot 도입

- [ ] 계획 파일: 행 형식은 `scripts/ap-config.sh --table`의 `계획 파일` 줄이고, 줄 끝에 `— 영역: <glob>[ — 환경: …][ — 등급: 상|중]`을 더한다(`changeset.sh`가 영역, `dispatch.sh`가 등급을 읽는다). 형식 검사는 프로젝트 `검사`에 넣는다.
- [ ] 허용 목록: 스킬이 무인으로 돌리는 명령(`scripts/*`, 검사, git, 실행자 CLI `codex`·`agy`·`cursor-agent`, 잔량 스크립트).
- [ ] CLAUDE.md `## autopilot` 절: 키 목록은 `scripts/ap-config.sh --table`, 확인은 `--check`.
- [ ] `scripts/ap-start.sh`가 exit 0인지 본다(claude-hook 등록·`.autopilot/` 무시·도장 hook을 확인하고 고칠 줄을 낸다).

스크립트별 쓰는 법·종료 코드는 각 머리 주석에, 시험은 `scripts/selftest.sh <이름>`에 있다.
