---
name: review
description: 행 브랜치(또는 PR)를 작업 세션과 문맥을 나누어 검수하고 PASS·FAIL·ESCALATE·ERROR 판정을 확정하는 스킬이다. autopilot 검수 단계나 "/alice:review <행>"에서 쓴다. 코드를 고치지 않는다.
---

# 검수 (Review)

판정은 코드를 쓰지 않은 쪽이 낸다. 검수는 코드를 고치지 않고 판정과 근거만 낸다. 판정 형식은 [verdict.md](verdict.md).

| 질문 | 답 |
|---|---|
| 무엇이 시작시키나 | 작업 쪽 제출(행 worktree가 커밋된 끝). autopilot §3, 또는 사용자 |
| 무엇을 읽나 | 행 브랜치 diff(대상과의 병합 기준부터), 행의 목표·인수·결정·영역, 제출 보고. **작업 세션의 대화는 받지 않는다** |
| 무엇을 쓰나 | 판정 파일 하나(`verdicts/<행>/`)와 행 상태 `verdict`·`review_fails` |
| 다음에 무엇을 부르나 | PASS → 병합, FAIL → 재작업, ESCALATE → 사람, ERROR → 검수 다시 |
| 언제 사람에게 넘기나 | T1·비가역, 계획과 어긋남, 차단기(같은 문제 2회·연속 상한) |

## 순서

1. **기계 게이트(메인 세션이 돌린다):** `review-check.sh <행>`. 마지막 줄이 판정 초안 경로다.
   - 환경 ERROR(exit 3, 초안 `error`)와 전제 없음 ESCALATE(exit 10, 초안 `prerequisite`)는 [verdict.md](verdict.md#환경-error와-전제-없음) 규약대로다. 다른 exit 10은 기존 판단 항목을 검토한다.
   - 초안에 `error`나 `prerequisite`가 있으면 2~4를 건너뛰고 5에서 그 판정으로 확정한다. 사유를 사용자에게 그대로 알리고 재작업·FAIL 집계에서 뺀다.
2. **검수자(새 문맥 서브에이전트, 읽기 전용):** 요약이 아니라 원본(diff, 행, 제출 보고 파일)을 준다.
   - Spec: 인수와 완료 조건을 하나씩 게이트 출력이나 직접 실행으로 근거를 단다. 범위 밖 변경, 행에 없는 기능.
   - Standards: 프로젝트 CLAUDE.md 보호 원칙·주의사항 위반. 같은 일을 하는 장치가 겹치면 통일 형태를 지적한다. 코드 냄새는 메모(`block: false`)다.
3. **적대적 갈래(첫 전체 검수에서만):** [adversarial.md](adversarial.md) 원문에 검토 자료(행 worktree 절대 경로, diff 범위 기준 커밋..끝, 행 원문)를 붙여 질문 파일을 만든다.
   검수자와 다른 계열 모델에게 준다: `../autopilot/scripts/ask.sh --panel`에서 부르는 법이 `셸`인 첫 도구로 `ask.sh --root <행 worktree> <도구> <질문 파일>`.
   그런 도구가 없거나 실패하면(exit 1·2) 새 문맥 Claude 서브에이전트에 같은 파일을 준다.
   받아들인 지적은 axis `adversarial`로 넣는다. evidence가 있는 high·medium만 `block: true` 후보, 나머지는 `block: false`.
   재검수(재작업 뒤)는 앞 지적과 게이트만 다시 본다.
4. **주석(첫 전체 검수에서만):** [comment-audit.md](comment-audit.md) 원문에 같은 검토 자료를 붙여 새 문맥 서브에이전트(읽기 전용)로 돌린다. 받아들인 것은 `block: false`로 넣는다.
5. **확정:** 검수자 응답을 그대로 저장하고 `verdict.sh finalize <초안> <값> --review <검수자 JSON> [--findings <추가 지적 배열>] [--note <글>] [--t1-approved]`로 확정한다. 3·4에서 더한 지적만 별도 배열로 준다. 검수자를 건너뛰었으면 `--review`를 생략한다.
   - 로컬 PASS는 검수자가 PASS로 답하고 `reversible`과 `evidence`를 쓴 경우에만 가능하다.
   - T1 후보·비가역이면 사용자가 대상 브랜치의 계획 파일에서 그 행 아래에 들여쓴 `승인:` 줄을 커밋했을 때만 `--t1-approved`로 PASS를 확정한다. 승인이 없으면 ESCALATE다. 에이전트는 승인 줄을 쓰지 않는다.
   - 영역 밖·겹침은 `--note`로 근거를 남기거나, 막을 일이면 FAIL.

## 검수자 지시

지시 본문은 [reviewer.md](reviewer.md) 하나다.
- 환경 1(로컬): 메인이 reviewer.md 원문에 검수 자료(행 원문·diff 명령·제출 보고·판정 초안 경로·보호 원칙·주의사항)를 붙여 새 문맥 서브에이전트로 띄운다. 다음 지시도 붙인다. “응답 JSON의 최상위에 `evidence` 문자열을 추가한다. PASS이면 확인한 인수·검사 결과와 지적별 확인 내용(없으면 지적 없음)을 적는다. T1·비가역에 사용자 승인이 있으면 나머지 조건을 충족할 때 PASS를 권할 수 있다.”
- 환경 2(GitHub PR): `github/gh-review.sh`가 같은 원문에 PR 자료를 붙여 `claude -p`로 돌린다. job 구성은 [github/README.md](github/README.md).

## 환경

| 환경 | 시작 | 게이트 | 판정 기록 | 병합 |
|---|---|---|---|---|
| 1 로컬 단독 | autopilot §3 | `review-check.sh` → `review-gates.sh` | `verdict.sh finalize`(행 상태) | `merge-row.sh` |
| 2 GitHub PR | `pull_request` 이벤트(self-hosted). PR 모드면 `pr-row.sh submit`의 push | `gh-review.sh` → `review-gates.sh` | `--sink none` → PR 코멘트, job 결과가 check(PASS·ESCALATE 성공, FAIL·ERROR 실패) | `--merge-on-pass`면 가역 PASS를 job이 병합. 그 밖은 사람 |

## 하지 않는 것

- 코드 수정·커밋·push. 병합은 부른 쪽(autopilot의 `merge-row.sh`, PR이면 job이나 사람)이 한다.
- 작업 세션의 자기 리뷰 결과를 판정 근거로 쓰기. 근거는 이 검수에서 직접 확인한 것만 센다.
