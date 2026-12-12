# 환경 2: GitHub PR 검수

alice 서버 없이 GitHub PR만 쓰는 저장소에서 [검수 스킬](../SKILL.md)을 PR 이벤트로 자동 실행한다.

## 흐름
1. PR이 열리거나 새 커밋이 push된다 → `alice-review.yml` job이 self-hosted runner에서 돈다(병합 ref 체크아웃 = 병합 미리보기).
2. `gh-review.sh`: 대상(base) 쪽 설정으로 게이트(`review-gates.sh`) → 검수자(`claude-reviewer.sh`, `claude -p` 읽기 도구만) → 판정 확정(`verdict.sh --sink none`) → PR 코멘트.
3. job 결과가 check다: PASS면 성공, FAIL·ESCALATE·ERROR면 실패. 같은 PR의 이전 job은 취소된다(concurrency).
4. 병합: `--merge-on-pass`(와 `contents: write`)를 붙이면 PASS일 때 job이 병합한다. PASS는 가역 변경일 때만 나온다.
   비가역(설정 `T1 경로`에 걸린 파일·의도 diff, 또는 검수자가 `reversible: false`로 본 변경)이면 검수를 통과해도 ESCALATE로 두고
   사유 코멘트와 라벨 `alice:결정-필요`를 남긴다. 작성자에게 알림이 가고, 병합은 사람이 정한다.
   `--merge-on-pass` 없이 쓰면 모든 병합을 사람이 한다. 브랜치 보호(필수 check)를 쓸 수 없는 저장소(비공개·무료 요금제)는 PASS check를 보고 병합한다.

## 행과 PR
- head 브랜치가 설정 `브랜치` 꼴(예 `ap-{행}`)이거나 PR 본문에 `Row: <행>` 줄이 있으면 그 계획 행으로 검수한다: 인수 명령·영역·T1 검사까지.
- 없으면 PR 제목·본문을 목표로 보고 검사만 돌린다.
- PR 본문은 작업 쪽 제출 보고(바꾼 것·인수 결과·남긴 것)를 적는 자리다.

## 준비
1. 저장소에 self-hosted runner를 등록하고 라벨 `alice-review`를 붙인다. `claude` 로그인은 `claude setup-token`으로 만든 토큰을 저장소 Secret `CLAUDE_CODE_OAUTH_TOKEN`에 넣는 방식을 권한다(`gh secret set CLAUDE_CODE_OAUTH_TOKEN -R <저장소>`). runner 서비스는 키체인을 못 읽거나 재부팅 뒤 잠긴 키체인 때문에 로그인을 잃기 쉽다. Secret이 없으면 runner 머신의 로그인을 쓴다.
2. `alice-review.yml`을 `.github/workflows/`에 둔다. 플러그인이 기본 위치가 아니면 저장소 변수 `ALICE_PLUGIN_DIR`을 둔다.
3. 새 체크아웃에서 검사가 돌려면 의존성 설치가 필요할 수 있다: CLAUDE.md `## autopilot`에 `미리보기 준비`를 두거나 workflow에 설치 단계를 두고 `--no-prep`.

## 안전
- 포크 PR은 돌지 않는다(job 조건). self-hosted runner는 PR 코드를 그 머신에서 돌리기 때문이다.
- 설정·계획은 PR이 아니라 대상 쪽에서 읽는다: PR이 검사를 약하게 고쳐 통과하지 못한다.

## 로컬에서 흉내
```sh
git worktree add --detach /tmp/pv <base>
git -C /tmp/pv merge --no-ff --no-edit <head>
gh-review.sh --dir /tmp/pv --head <head> --base <base> --branch <head 브랜치> --dry-run --out /tmp/review-out
```
