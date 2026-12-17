#!/bin/bash
# ap-report.sh --kind gate-fail|verdict|executor|ops-mistake|escaped-bug --row <row>
#   [--root <main worktree>] [--state-dir <dir>] [--stage <stage>] [--exit N] [--category <category>]
#   [--summary <summary>] [--evidence <path|URL>]... [--introduced-by <PR|commit>]
#   [--could-prevent script|skill|project-check|none] [--resolution <resolution>] [--body-file <file>]
# Use --setup [owner/repository] to configure the machine and prepare the clone. Use --pull to update it and print its path.
# Recording always exits 0 and warns on failure. Setup and pull exit 2 on failure.
main() {
set -euo pipefail
case "${1:-}" in
  --setup|--pull) ;;
  *) [ -f "${HOME:-}/.config/alice/reports.conf" ] || return 0 ;;
esac
here=$(cd "$(dirname "$0")" && pwd)
if ! python3 -IB "$here/ap-report.py" "$@"; then
  echo "ap-report: Warning. Check the settings, repository, authentication, and reports-queue." >&2
  case "${1:-}" in --setup|--pull) return 2 ;; esac
fi
return 0
}

main "$@"; exit
