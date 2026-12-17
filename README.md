# alice

Claude Code 2.1.275 이상에서는 세션에서 마켓플레이스를 추가하고 설치할 수 있다.

```text
/plugin install alice --marketplace GockBoBStudio/alice-plugin
```

직접 복제한 플러그인을 쓰려면 원하는 위치에 복제하고, 프로젝트에서 그 경로를 지정해 세션을 연다.

```sh
git clone https://github.com/GockBoBStudio/alice-plugin.git "$HOME/alice-plugin"
# 작업할 프로젝트 디렉터리에서 실행
claude --plugin-dir "$HOME/alice-plugin"
```

설치 뒤 프로젝트에서 새 Claude Code 세션을 연다. 현재 브랜치의 커밋을 검수하려면 다음 한 줄만 입력한다.

```text
/alice:review
```

대상(origin/HEAD → main → master)과의 공통 조상부터 새 문맥에서 검수한다. 초기 설정이나 계획 행 없이도 쓸 수 있다. 대상의 `검사`가 있으면 실행하고 없으면 생략했다고 보고한다. 판정만 알려주며 병합하지 않는다. [브랜치·커밋 범위·PR 번호 지정](skills/review/SKILL.md#가벼운-검수)도 가능하다.

계획 행을 진행하려면 `/alice:init`으로 설계 의도·검사·계획 행을 설정하고, `/alice:autopilot`으로 남은 행을 진행한다. autopilot은 행마다 [작업 스킬](skills/work/SKILL.md)(실행자가 구현·제출 보고)과 [검수 스킬](skills/review/SKILL.md)(문맥을 나눈 판정, 형식은 [verdict.md](skills/review/verdict.md))을 차례로 돌린다. PR 검수 job도 같은 검수 스킬을 쓴다.

| 검수 환경 | 누가 쓰나 | 검수를 시작시키는 것 | 판정 기록 | 병합 |
|---|---|---|---|---|
| 1 로컬 단독 | 혼자, PR 없이 | autopilot | 행 상태(`.autopilot/`) | `merge-row.sh` |
| 2 GitHub PR | alice 없이 GitHub만 | PR 이벤트 → Actions(self-hosted) [안내](skills/review/github/README.md) | PR 코멘트·check | 사람 또는 PASS 시 자동 |

두 환경은 작업·검수 스킬, 게이트 코어(`review-gates.sh`), 판정 형식을 같이 쓰고 시작과 기록만 다르다. 원격이 GitHub가 아니면 1을 쓴다. `/alice:init`이 환경을 묻는다. 상태줄과 실행자 설정은 [도입 안내](skills/autopilot/SETUP.md)를 참고한다.

## 모델 표

어떤 도구(claude·codex·agy·cursor-agent 등)를 어떤 모델로 쓸지는 사람·기계마다 다르므로 플러그인에 박지 않고 `~/.config/alice/models.tsv`에 둔다(`도구 상 중 자문`). 표가 없으면 claude만 쓴다. 실행자는 주간 남은 사용량(%)이 가장 많은 도구부터 쓴다(같으면 줄 순서). `/alice:init`이 이 기계의 CLI를 감지해 표를 제안하고, 표에 켠 도구만 실행자·자문에 쓴다. 상·중은 행 등급별 실행자 모델, 자문은 [consult 스킬](skills/consult/SKILL.md)(여러 모델 의견 종합)과 검수의 적대적 갈래가 쓰는 모델이다.

## 플러그인 개발

직접 복제한 설치본은 main만 따라가고 병합 뒤 `git pull`만 한다. 고치는 일은 별도 clone에서 브랜치·PR로 한다(설치본을 고치면 그 기계에서 도는 autopilot이 고치는 중인 스크립트를 읽는다). 시험은 `skills/autopilot/scripts/selftest.sh <이름>`, 전체는 PR의 selftest CI가 돈다.

## 리포트 깔때기

`/alice:init`에서 프로젝트별로 켜면 메인이 게이트 실패·실행자 이상·PR 판정과 PASS 병합을 여러 프로젝트가 공유하는 비공개 Git 저장소에 모은다. 운영 실수와 병합 뒤 발견된 버그는 메인이 원인과 함께 기록한다. 기본은 꺼짐이다. [기계 설정과 기록 범위](skills/autopilot/SETUP.md#리포트-깔때기)를 먼저 확인한다.

예를 들어 `/alice:retro 지난달 전체 프로젝트`로 [회고](skills/retro/SKILL.md)를 요청하면 반복 실패와 놓친 버그를 이전 기간과 비교해 플러그인·프로젝트별 개선안을 저장한다.
