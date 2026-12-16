# 계획: PR 모드 현장 결함(NatCrit) 고치기 (pr-mode-fixes)

목표: 커밋 hook이 검사 도장을 요구하는 저장소, 여러 행에 의존하는 관문 행, 실행 중 계획 행 추가에서 PR 모드가 막히지 않게 한다.

현상(NatCrit, 검수 환경 github-pr)
1. `pr-row.sh update`가 병합 직후 커밋해서 검사하지 않은 트리라며 도장 hook이 거부한다. 병합은 되돌려진다.
2. 완료 기록의 의존 삭제가 관문 행 한 줄에서 행 PR끼리 충돌한다. 1 때문에 update가 실패해 풀리지 않았다.
3. 로컬 대상에 커밋한 계획 행 때문에 대상이 origin과 갈라지고, sync·wait가 fast-forward만 해서 멈춘다.
4. update 뒤(브랜치를 다시 만든 뒤) row-check가 행 base 대비 diff를 써서 대상 쪽 변경을 행 변경으로 본다(통합 필요 오판).

설계(advisor 검토)
- 1: update는 병합을 스테이징하고 커밋을 시도한다. hook이 거부하면 되돌리지 않고 병합을 스테이징한 채 둔다. row-check가 그 트리를 검사(도장)한 뒤 submit이 반영 커밋을 먼저 만든다(hook 통과).
- 4: row-check의 바뀐 파일·통합 필요 `<기준 커밋>`은 MERGE_HEAD가 있으면 그것, 없으면 merge-base(HEAD, 대상). 반영 병합이 스테이징돼 있으면 통합 필요는 HEAD 기준으로도 물어 합친다(NatCrit pre-commit은 커밋을 HEAD와 견줘 full 도장을 요구한다). rowstate base의 뜻은 그대로 둔다.
- 2: dropdep은 의도된 기능이라 그대로 둔다. update가 대상 쪽 글에 완료 기록을 다시 적용해 충돌을 푼다(1이 고쳐지면 동작). 문서(SKILL.md)를 코드에 맞춘다.
- 3: 계획 PR은 행 없이 검수(gh-review.sh: Row 없는 PR은 행 없이 검수, PASS면 병합). 열린 계획 PR이 있으면 plan은 새로 열지 않는다. ap-start는 계획 커밋만 앞선 대상을 알리기만 한다. ff_target은 대상의 origin에 없는 커밋이 계획 파일만 바꿨으면 origin 위로 rebase한다. `pr-row.sh plan`은 그 계획 커밋을 PR로 낸다. submit은 행이 origin 대상 계획에 열려 있어야 낸다.
- 행 브랜치를 다시 만든 뒤 red를 맞추는 명령: 취소(1이 고쳐지면 브랜치를 다시 만들 일이 없다).

- [x] 1 update: hook 거부 때 병합을 스테이징한 채 둔다, submit이 반영 커밋을 먼저 만든다
- [x] 2 row-check: 기준 커밋을 MERGE_HEAD 또는 merge-base(HEAD, 대상)로
- [x] 3 selftest: 도장 hook 재현(update → row-check → submit), 통합 필요 오판 재현
- [x] 4 ff_target 계획 커밋 rebase, `pr-row.sh plan`, submit의 origin 계획 확인 + selftest
- [x] 5 문서: SKILL.md(완료 기록은 의존도 뺀다, 계획 행 추가 절차, update 스테이징), ap-start 안내
- [x] 6 selftest 전체 통과
- [x] 7 커밋·push·PR(#22 병합, 배포: 이 맥·맥미니·alice-runner-01)
