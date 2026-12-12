# alice

```sh
git clone https://github.com/GockBoBStudio/alice-plugin.git ~/.claude/skills/alice
```

설치 뒤 프로젝트에서 새 Claude Code 세션을 연다. `/alice:init`으로 설계 의도·검사·계획 행을 설정하고, `/alice:autopilot`으로 남은 행을 진행한다. autopilot은 행마다 [작업 스킬](skills/work/SKILL.md)(실행자가 구현·제출 보고)과 [검수 스킬](skills/review/SKILL.md)(문맥을 나눈 판정, 형식은 [verdict.md](skills/review/verdict.md))을 차례로 돌린다. 두 스킬은 alice 카드 작업·PR 검수의 판단 절차로도 쓴다.

| 검수 환경 | 누가 쓰나 | 검수를 시작시키는 것 | 판정 기록 | 병합 |
|---|---|---|---|---|
| 1 로컬 단독 | 혼자, PR 없이 | autopilot | 행 상태(`.autopilot/`) | `merge-row.sh` |
| 2 GitHub PR | alice 없이 GitHub만 | PR 이벤트 → Actions(self-hosted) [안내](skills/review/github/README.md) | PR 코멘트·check | 사람 또는 PASS 시 자동 |
| 3 alice 서버 | alice 사용자 | 서버 사건 → runner | 서버 | 서버 (runner가 생긴 뒤) |

세 환경은 작업·검수 스킬, 게이트 코어(`review-gates.sh`), 판정 형식을 같이 쓰고 시작과 기록만 다르다. `/alice:init`이 환경을 묻는다. 상태줄과 실행자 설정은 [도입 안내](skills/autopilot/SETUP.md)를 참고한다.
