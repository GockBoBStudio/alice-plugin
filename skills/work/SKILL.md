---
name: work
description: 계획 행 하나를 착수부터 제출 보고까지 진행하는 작업 절차 스킬. autopilot의 위임이나 "/alice:work <행>"으로 쓴다. 병합·판정은 하지 않는다(검수 몫).
---

# 작업 (Work)

행 하나를 제출 가능한 상태로 만들고 "제출 보고"로 끝낸다. 판정은 [검수](../review/SKILL.md)가 따로 낸다.
실행자 몫의 절차는 [executor.md](executor.md)에 있고, `brief.sh`가 브리프의 "작업 절차" 절로 원문 그대로 싣는다(원칙도 같다).

- 시작: 위임(새 행), 검수 FAIL 지적(재작업), 끊긴 시도(복원)
- 읽는 것: 브리프(행·하위 줄·먼저 읽을 문서·보호 원칙·주의사항·작업 절차·원칙)
- 쓰는 것: 행 worktree의 변경(커밋은 메인이 검사 뒤에)과 제출 보고
- 다음: 검수(`review`). T1 결정이나 행과 되풀어 쓴 목표가 어긋나면 사람에게 넘긴다.

## 실행자 몫

[executor.md](executor.md)가 정본이다: 진입 가르기(신규·재개·복원) → 착수 → 쪼개기 → 구현(red 먼저) → 자기 리뷰 →
검수 예행(자기 worktree에서만) → 제출 보고. T1이면 멈춘다.

## 원칙 묶음

[principles.tsv](principles.tsv)가 행의 `종류:`(기능·버그·리팩터·운영, 없으면 기본)마다 실을 원칙을 정한다.
"공통"(laziness-protocol, sequence-verifiable-units, prove-it-works)은 늘 싣는다. 본문은 [principles/](principles/README.md)에 있다.

## 자기 리뷰와 검수의 경계

- 자기 리뷰(Spec·Standards 두 갈래)는 작업의 일부다. 새 문맥 서브에이전트로 돌릴 수 있으면 돌리고, 아니면 체크리스트로 본다.
- 비싼 독립 리뷰(다른 계열 모델의 적대적 리뷰, 주석 점검)와 병합 미리보기 검사는 검수 몫이므로 되풀이하지 않는다.
