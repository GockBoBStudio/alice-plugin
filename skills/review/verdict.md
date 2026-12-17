# 판정 파일 형식

검수 판정은 JSON 파일 하나다. `review-check.sh`가 초안(`final: false`, `value: null`)을 쓰고, `verdict.sh finalize`가
판정값·지적·메모를 더해 `<초안 이름>.final.json`으로 확정한 뒤 행 상태 `verdict`에 그 경로를 적는다.
위치: `<상태 디렉터리 옆>/verdicts/<행>/<시각>-<pid>.json`(로컬 autopilot은 `.autopilot/verdicts/`).

| 필드 | 뜻 |
|---|---|
| `row` | 행 ID |
| `final` | 확정했으면 true. 병합 게이트는 확정 판정만 센다 |
| `value` | `PASS` · `FAIL` · `ESCALATE` · `ERROR` (아래) |
| `head`, `tree` | 검수한 행 브랜치 끝과 그 트리. 판정은 이 트리에 묶인다: 끝이 바뀌면 다시 검수한다 |
| `base`, `target` | 검수할 때의 대상 브랜치 끝 커밋, 대상 브랜치 이름 |
| `merge_base` | 대상과 끝의 병합 기준(changeset이 비교한 기준) |
| `preview_tree` | 끝과 대상을 합친 병합 미리보기 트리. 병합할 때 반영 트리가 이와 같으면(대상이 그대로) 검사·인수를 다시 돌리지 않는다 |
| `gates` | `merge`(clean·ff·conflict), `prep`·`doctor`·`check`·`accept`(각 `{cmd, exit, out}`, accept는 `kind` 포함), `changeset`(changeset.sh 출력) |
| `gates_ok` | 게이트가 모두 통과했나 |
| `error` | 게이트를 돌리지 못한 사유. 환경 준비·진단 실패는 출력 끝을 포함한다. 있으면 ERROR로만 확정한다 |
| `prerequisite` | 검사·인수 출력의 첫 `alice: 전제 없음: <이유>` 줄. 있으면 이 줄을 note로 ESCALATE만 허용한다 |
| `needs_judgment`, `t1` | changeset의 판단 항목(T1 후보·의도 diff·영역 밖·겹침)과 그 가운데 T1이 있나 |
| `findings` | 지적 목록: `{id, axis, block, claim, where?, evidence?}`. axis는 `spec`·`standards`·`gate`·`adversarial` |
| `evidence` | 로컬 PASS 필수. 검수자가 확인한 인수·검사 결과와 지적별 확인 내용(없으면 지적 없음)을 담은 문자열. 공백만 있으면 거부한다 |
| `note` | 판단 근거·질문·사유 |
| `t1_approved` | T1(또는 비가역)을 사용자가 승인해 PASS로 확정했나 |
| `reversible`, `reversible_why` | 검수자가 본 가역성(병합 뒤 revert로 원상복구되나)과 근거. 답이 없으면 `null` |
| `irreversible` | `t1` 또는 `reversible: false`. 로컬은 대상 계획의 사용자 승인 줄을 병합 전에 다시 확인한다. PR은 사람이 병합한다 |

로컬 `finalize --review <파일>`은 [검수자 응답](reviewer.md)의 JSON 객체에 최상위 `evidence`를 더한 파일을 읽는다. 가역성은 이 객체의 `reversible`(boolean)과 `reversible_why`에서만 가져온다. 응답의 지적과 `--findings`의 추가 지적을 합쳐 검사한다.
로컬 PASS는 응답의 `value`도 PASS여야 한다. T1·비가역은 `--t1-approved`와 대상 커밋의 해당 계획 행 아래 사용자 `approved:` 줄이 모두 필요하다. PR job은 기존 `--sink none`으로 가역성을 전달한다.

## 판정값

| 값 | 뜻 | 다음 |
|---|---|---|
| `PASS` | 게이트 통과, 차단 지적 없음. T1·비가역은 승인됐고 그 밖의 판단 항목은 `note`에 근거가 있다 | 병합 |
| `FAIL` | 게이트 실패나 재현 근거가 있는 차단 지적이 있다 | 지적을 재작업으로. 차단기(같은 문제 2회, 연속 상한)면 hold-blocked |
| `ESCALATE` | 사람이 정할 것이 있다(T1, 비가역, 계획과 어긋남). 검수는 통과했는데 비가역이라 멈춘 것도 여기다 | hold-decision(PR이면 라벨 `alice:decision-needed`). 질문은 `note` |
| `ERROR` | 검수를 끝내지 못했다(도구·인증·환경). 작업 결함이 아니다 | 검수만 다시. 재작업하지 않는다 |

## 환경 ERROR와 전제 없음

- `env setup`·`env doctor`이 실패하면 환경 ERROR다(`error`에 출력 끝). 작업 결함이 아니므로 재작업하지 않고, 환경을 갖춘 뒤 검수만 다시 한다.
- 검사·인수가 저장소 밖 기계 전제가 없어 돌 수 없으면, 그 명령이 `alice: 전제 없음: <이유>`를 독립된 줄로 출력한다. 이 줄이 있으면 ESCALATE(`prerequisite`)이고 재작업·FAIL 집계에서 뺀다.
- 표지 줄 없는 검사·인수 실패는 종료 코드와 상관없이(77 포함) FAIL이다.

## 막는 기준

막는 지적(`block: true`)에는 재현 근거(`evidence`)가 있어야 한다: 실패하는 명령과 출력, 이 변경이 틀리게 만든 줄,
보호 원칙 위반 위치. 원래 있던 문제·취향·코드 냄새는 막지 않고 `block: false`로 남긴다(후속 행 후보).
판정 순서: 완료 조건(인수) → 위임 범위(영역·행의 목표) → 보호 원칙 → 나머지는 메모.
