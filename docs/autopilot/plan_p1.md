# 계획: P1 검수 시험 (review-split)

나눈 PR 검수(route · gate-linux · gate-macos · judge)를 실제 runner에서 확인하는 시험 행이다. 계획 docs/plans/plan_review-split.md 10행.
시험 PR은 브랜치 `ap-<행>`으로 연다. 행이 병합되면 그 줄은 지운다.

## 행
- [ ] p1-linux 시험 문서 docs/autopilot/p1-linux.txt를 더한다 — 인수: test -s docs/autopilot/p1-linux.txt — 의존: 없음
- [ ] p1-macos 시험 문서 docs/autopilot/p1-macos.txt를 더하고 macOS 게이트에서 인수를 확인한다 — 인수: test "$(uname -s)" = Darwin && test -s docs/autopilot/p1-macos.txt — 의존: 없음 — 능력: gui-macos
