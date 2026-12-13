# 계획: 모델 설정 분리와 외부 의존 정리 (generalize-models)

목표: 다른 사용자도 쓸 수 있게 모델명·도구 목록을 사용자 설정으로 빼고, 플러그인 밖 스킬·에이전트·플러그인 의존을 없앤다.

설계
- 사용자(기계) 설정 `~/.config/alice/models.tsv`: `도구 상 중 자문`. 줄이 있는 도구만 쓰고 줄 순서가 우선순위다. `-`는 그 역할에 쓰지 않는다.
  파일이 없으면 플러그인 `skills/autopilot/models.default.tsv`(claude만).
- 플러그인 `executors.tsv`: 도구를 부르는 법만(시작·재개·세션·결과·자문 틀·자문 결과). 모델명 없음.
- 켜진 도구의 CLI가 없으면 시작 점검에서 멈춘다. 잔량 조회는 도구마다 가두고, 조회기가 없는 도구는 통과로 본다.

- [x] 1 `models.default.tsv`·`scripts/models.sh`(list·get·check) 추가, `executors.tsv`에서 모델 칸을 빼고 자문 틀·자문 결과 칸 추가
- [x] 2 `dispatch.sh`: 켜진 도구·순서·모델을 models.sh에서 읽는다(사용자 executors.tsv 덮어쓰기는 유지)
- [x] 3 `agent-quota.py`: 도구별 예외 가둠, CLI 없음은 불가, 조회기 없는 도구는 통과, 켜진 도구만 조회
- [x] 4 `ap-start.sh`: models.sh check(없는 CLI는 exit 2), 잔량 표를 켜진 도구로
- [x] 5 `skills/consult`(tri-advisor 이전·일반화)와 `scripts/ask.sh`(자문 틀로 한 번 묻기)
- [x] 6 검수: 적대적 갈래를 ask.sh + `review/adversarial.md`로 일반화, `review/comment-audit.md`(주석 점검 지시), adversarial-fix-loop 언급 삭제
- [x] 7 문서: autopilot SKILL(T2 규칙·모델 예시), executors.md, SETUP.md, README
- [x] 8 원칙 문서 13개를 alice 맥락의 한국어로 새로 쓰기, principles README·라이선스 파일·brief.sh 출처 문구 정리(외부 이름 없음)
- [x] 9 selftest 갱신과 전체 통과
- [x] 10 이 기계 `~/.config/alice/models.tsv`를 지금 구성대로 작성, 맥미니 안내
- [x] 11 init: 기계에 models.tsv가 없으면 설치된 CLI를 감지해 줄을 제안하고 확인받아 쓴다(있으면 보여 주고 넘어간다)
- [x] 12 init 질의 개선: 감지·코드로 답이 뚜렷한 설계 규칙은 "이렇게 하겠다"로 보고만 하고, 애매한 것만 묻는다
- [x] 13 행 찾기: 같은 ID의 체크리스트 행이 있으면 표 행을 후보에서 뺀다(brief.sh rowmatch, 행 줄을 찾는 모든 스크립트를 한 규칙으로)
- [x] 14 PR(#7 병합)
- [x] 15 pr-row: PR 제목을 200자로 자른다(GitHub 256자 제한). `pr_title` 함수와 짧은·긴 제목 시험
- [x] 16 pr-row `is_plan_path`: 계획 파일 패턴을 현재 디렉터리의 파일 이름으로 펼치지 않는다(set -f). 다른 계획 파일이 있는 디렉터리에서 update하면 계획 충돌을 풀지 못하던 버그
- [x] 17 consult: 모델 표 자문 칸의 패널만 쓴다(내장 advisor·보조 서브에이전트 없음)
- [x] 18 실행자 고르기: 모델 표 줄 순서 대신 주간 남은 사용량(%)이 가장 많은 도구부터(같으면 줄 순서, 잔량 값 없음은 맨 뒤). agent-quota.py가 weekly_remaining_pct를 낸다
- [x] 19 pr-row: PR 제목은 그 행 줄에서 읽는다(설치본에만 있던 수정을 옮김)
