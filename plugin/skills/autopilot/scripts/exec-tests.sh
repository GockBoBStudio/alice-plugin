#!/bin/bash
# Build agy allow rules from configuration in the main worktree.
#   exec-tests.sh [--root <dir>] [--state-dir <dir>] list <key>   Print one command per line, splitting on ;, trimming spaces and skipping empty commands.
#                                                               dispatch.sh uses this for agy's {allow_tests}.
#                                                               Exit 2 if a quote or backslash prevents embedding the value in a rule string.
#   exec-tests.sh [--root <dir>] accept-allow <row>
#                                                               Print the agy allowlist fragment ,"command(<acceptance>*)" or nothing.
# Report warnings to stderr. Exit 0 when printed or skipped, or 2 for usage and configuration errors.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "exec-tests: $*" >&2; exit 2; }
root=""; state_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a value"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir requires a value"; state_dir="$2"; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || die "Usage: exec-tests.sh [--root <dir>] list <key> | accept-allow <row>"
if [ -z "$root" ]; then root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Outside a Git repository. Specify --root <dir>."; fi
root=$(cd "$root" 2>/dev/null && pwd -P) || die "Could not enter $root"
# Read settings from the target branch in the main worktree, as dispatch.sh does.
main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || main_wt="$root"
main_wt=$(cd "$main_wt" 2>/dev/null && pwd -P) || die "Could not enter main worktree $main_wt"

list() {
  local key="$1" v c old_ifs
  v=$("$here/ap-config.sh" --root "$main_wt" --optional "$key") || exit 2
  case "$v" in *'"'*|*\\*) die "The \"$key\" setting contains a quote or backslash and cannot be embedded in a JSON allow rule: $v" ;; esac
  old_ifs=$IFS; IFS=';'
  for c in $v; do
    c=$(printf '%s' "$c" | sed -e 's/^ *//' -e 's/ *$//')
    [ -z "$c" ] || printf '%s\n' "$c"
  done
  IFS=$old_ifs
}

# Read acceptance commands from the main worktree so a row branch cannot expand its own allowlist.
# Warn and omit acceptance that matches or starts with check or full check, which the main agent runs.
# Also warn and skip commands that contain quotes or backslashes that cannot go in an allow rule string.
accept_of() { # <row>: print an allowable acceptance command or return 1.
  local r="$1" c k chk
  c=$("$here/ap-status.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} --accept-cmd "$r" 2>/dev/null) || return 1
  c=$(printf '%s' "$c" | sed -e 's/^ *//' -e 's/ *$//'); [ -n "$c" ] || return 1
  case "$c" in *'"'*|*\\*) echo "Allow rules: warning: skipping row $r acceptance because it contains a quote or backslash: $c" >&2; return 1 ;; esac
  for k in "check" "full check"; do
    chk=$("$here/ap-config.sh" --root "$main_wt" --optional "$k" 2>/dev/null) || chk=""
    [ -n "$chk" ] || continue
    case "$c" in "$chk"|"$chk "*) echo "Allow rules: warning: row $r acceptance starts with \"$k\", which the main agent runs: $c" >&2; return 1 ;; esac
  done
  printf '%s\n' "$c"
}

case "$1" in
  list) [ $# -eq 2 ] || die "Usage: exec-tests.sh list <key>"; list "$2" ;;
  accept-allow)
    # Print the agy allowlist fragment for an in-progress row with command acceptance.
    [ $# -eq 2 ] || die "Usage: exec-tests.sh accept-allow <row>"
    if c=$(accept_of "$2"); then printf ',"command(%s*)"' "$c"; fi
    ;;
  *) die "Unknown command $1" ;;
esac
}
main "$@"; exit
