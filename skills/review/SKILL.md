---
name: review
description: 행 브랜치(또는 PR)를 작업 세션과 문맥을 나누지 않고 검수해 PASS·FAIL·ESCALATE·ERROR 판정을 확정한다. 코드를 고치지 않는다. autopilot이 행마다 부르고, PR 검수 job도 같은 절차를 쓴다. 트리거는 autopilot의 검수 단계, 또는 사용자가 "/alice:review <행>"으로 직접 부를 때다.
---

# 검수 (Review)

작성자는 자기가 만들려던 것만 확인한다. 그래서 판정은 코드를 쓰지 않은 쪽이 낸다. 검수는 코드를 고치지 않고,
판정과 근거만 낸다. 판정 형식은 [verdict.md](verdict.md).

| 질문 | 답 |
|---|---|
| 무엇이 시작시키나 | 작업 쪽 제출(행 worktree가 커밋된 끝). autopilot §3, 또는 사용자 |
| 무엇을 읽나 | 행 브랜치 diff(대상과의 병합 기준부터), 행의 목표·인수·결정·영역, 제출 보고. **작업 세션의 대화는 받지 않는다** |
| 무엇을 쓰나 | 판정 파일 하나(`verdicts/<행>/`)와 행 상태 `verdict`·`review_fails` |
| 다음에 무엇을 부르나 | PASS → 병합, FAIL → 재작업, ESCALATE → 사람, ERROR → 검수 다시 |
| 언제 사람에게 넘기나 | T1·비가역(병합 뒤 되돌릴 수 없는 변경), 계획과 어긋남, 차단기(같은 문제 2회·연속 상한) |

## 순서

1. **기계 게이트(메인이 돌린다):** `review-check.sh <행>`. 병합 미리보기 worktree를 새로 만들어 `환경 준비` → `환경 진단` → `검사` → 인수
   명령을 돌리고 `changeset.sh`로 영역 밖·겹침·T1 후보를 낸 뒤 판정 초안 경로를 마지막 줄에 낸다.
   서브에이전트는 전체 검사를 돌릴 수 없으므로(`claude-hook.sh`) 이 단계는 메인 세션이 스크립트로 돌린다.
   - 준비와 진단은 각각 선택이다. 환경 ERROR(exit 3, 초안 `error`)와 전제 없음 ESCALATE(exit 10, 초안 `prerequisite`)의 규약은 [verdict.md](verdict.md#환경-error와-전제-없음). 다른 exit 10은 기존 판단 항목을 검토한다.
   - 초안에 `error`나 `prerequisite`가 있으면 2~4를 건너뛰고 해당 판정으로 5에서 확정한다. 사유를 그대로 사용자에게 알리고 재작업과 FAIL 집계에서 뺀다.
2. **검수자(새 문맥 서브에이전트, 읽기 전용):** 아래 지시로 띄운다. 작업 세션의 대화·보고 요약 말고 원본(diff, 행, 제출 보고 파일)을 준다.
   - Spec: 인수와 완료 조건을 하나씩, 게이트 출력으로 확인하거나 직접 실행해 근거를 단다. 범위 밖 변경, 행에 없는 기능.
   - Standards: 프로젝트 CLAUDE.md 보호 원칙 표와 주의사항 위반. 구조: 같은 일을 하는 장치가 하나로 모였나, 새 장치가 기존 것과 겹치지 않나(겹치면 통일 형태를 지적으로). 코드 냄새는 메모(`block: false`)다.
3. **적대적 갈래(첫 전체 검수에서만):** [adversarial.md](adversarial.md) 원문에 검토 자료(행 worktree 절대 경로, diff 범위 기준 커밋..끝, 행 원문)를 붙여 질문 파일을 만든다.
   검수자와 다른 계열의 모델이 보게 한다: `../autopilot/scripts/ask.sh --panel`에서 부르는 법이 `셸`인 첫 도구로
   `ask.sh --root <행 worktree> <도구> <질문 파일>`. 그런 도구가 없거나 실패하면(exit 1·2) 새 문맥 Claude 서브에이전트에 같은 질문 파일을 준다.
   받아들인 지적은 axis `adversarial`로 넣는다. 재현 근거(evidence)가 있는 high·medium만 `block: true` 후보이고, 나머지는 `block: false`.
   재검수(재작업 뒤)는 앞 지적과 게이트만 다시 본다.
4. **주석(첫 전체 검수에서만):** [comment-audit.md](comment-audit.md) 원문에 같은 검토 자료를 붙여 새 문맥 서브에이전트(읽기 전용)로 돌린다. 받아들인 것은 `block: false` 지적으로 넣는다.
5. **확정:** 지적을 JSON 파일로 모아 `verdict.sh finalize <초안> <값> --findings <파일> [--note <글>] [--t1-approved]`.
   스크립트가 막는 것: 게이트 실패·차단 지적이 있는 PASS, 근거 없는 FAIL, 판단 항목이 있는데 근거 없는 PASS, 초안 뒤 끝이 움직임.
   - T1 후보는 사용자가 승인했을 때만 `--t1-approved`로 PASS다. 아니면 ESCALATE.
   - 검수자가 비가역(`reversible: false`)으로 봤으면 `--reversible false --reversible-why <근거>`를 넘긴다. T1과 같이 다룬다: 승인 없이는 PASS가 아니고 ESCALATE다. 가역으로 봤으면 `--reversible true`.
   - 영역 밖·겹침은 검수자가 판단해 `--note`로 근거를 남기거나, 막을 일이면 FAIL.

## 검수자 지시

지시 본문은 [reviewer.md](reviewer.md) 하나다. 환경마다 띄우는 방법만 다르다.
- 환경 1(로컬 autopilot): 메인이 reviewer.md 원문에 검수 자료(행 원문·diff 명령·제출 보고·판정 초안 경로·보호 원칙·주의사항)를 붙여 새 문맥 서브에이전트로 띄운다.
- 환경 2(GitHub PR): `github/gh-review.sh`가 같은 원문에 PR 자료를 붙여 `claude -p`로 돌린다([github/README.md](github/README.md)). 게이트와 판정을 job으로 나누는 틀(`alice-review-split.yml`: route·플랫폼별 게이트·judge, 설정 `검사 check`면 검사는 CI가 정본, 행 칸 `확인`과 설정 `실사용 준비`면 게이트에서 AI 실사용 QA)도 있다.

## 환경

| 환경 | 시작시키는 것 | 게이트 | 판정 기록 | 병합 |
|---|---|---|---|---|
| 1 로컬 단독 | autopilot §3 | `review-check.sh`(미리보기 worktree·잠금) → `review-gates.sh` | `verdict.sh finalize`(sink local: 행 상태) | `merge-row.sh` |
| 2 GitHub PR | `pull_request` 이벤트(Actions, self-hosted 권장). autopilot PR 모드면 `pr-row.sh submit`의 push | `gh-review.sh` → `review-gates.sh`(병합 ref 체크아웃이 미리보기) | `--sink none` 확정 파일 → PR 코멘트(표지 줄), job 종료 코드가 check(PASS·ESCALATE 초록, FAIL·ERROR 빨강) | `--merge-on-pass`면 PASS(가역, 사람·비용 인수는 승인 줄 있음)를 검수한 대상이 지금 끝일 때 병합. 비가역·승인 없음은 ESCALATE와 라벨 `alice:결정-필요`, 사람이 병합 |

## 하지 않는 것

- 코드 수정·커밋·push. 통과한 것을 병합하는 일은 부른 쪽(autopilot의 `merge-row.sh`, PR이면 job이나 사람)이 한다.
- 작업 세션의 자기 리뷰 결과를 판정 근거로 쓰기. 근거는 이 검수에서 직접 확인한 것만 센다.
