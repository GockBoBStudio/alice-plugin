#!/bin/bash
# ap-report.sh --kind gate-fail|verdict|executor|ops-mistake|escaped-bug --row <행>
#   [--root <본>] [--state-dir <dir>] [--stage <단계>] [--exit N] [--category <분류>]
#   [--summary <요약>] [--evidence <경로|URL>]... [--introduced-by <PR|커밋>]
#   [--could-prevent script|skill|project-check|none] [--resolution <결과>] [--body-file <파일>]
# ap-report.sh --setup [소유자/저장소]  기계 설정·clone 준비. --pull은 retro용 갱신 후 경로 출력
# exit 기록은 항상 0(실패는 경고), --setup·--pull은 실패 2
main() {
set -euo pipefail
case "${1:-}" in
  --setup|--pull) ;;
  *) [ -f "${HOME:-}/.config/alice/reports.conf" ] || return 0 ;;
esac
here=$(cd "$(dirname "$0")" && pwd)
if ! python3 -IB "$here/ap-report.py" "$@"; then
  echo "ap-report: 경고: 설정·저장소·인증과 reports-queue를 확인한다" >&2
  case "${1:-}" in --setup|--pull) return 2 ;; esac
fi
return 0
}

main "$@"; exit
