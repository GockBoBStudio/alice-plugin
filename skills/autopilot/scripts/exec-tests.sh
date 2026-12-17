#!/bin/bash
# Build agy and Codex allow rules from configuration in the main worktree.
#   exec-tests.sh [--root <dir>] [--state-dir <dir>] list <key>   Print one command per line, splitting on ;, trimming spaces and skipping empty commands.
#                                                               dispatch.sh uses this for agy's {allow_tests}.
#                                                               Exit 2 if a quote or backslash prevents embedding the value in a rule string.
#   exec-tests.sh [--root <dir>] codex-rules [--dry-run|--if-exists]
#   "codex rules" on replaces the rule file. Otherwise remove it. --dry-run previews and --if-exists updates only an existing file.
#   Rule file: ${CODEX_HOME:-~/.codex}/rules/alice-<repository>-<first 8 SHA-256 digits of the main worktree path>.rules
#   Use the resolved path of the main worktree (first entry from git worktree list) for one file per project,
#   regardless of the number of row worktrees.
#   Generate a prefix_rule for each of check, full check and docs check. The rule also allows trailing arguments.
#   Split tokens like dispatch.sh command templates, using xargs whitespace splitting and single quotes.
#   Warn and skip commands containing shell metacharacters outside single quotes. Codex evaluates the segments of a && b separately.
#   exec-tests.sh [--root <dir>] accept-allow <row>
#                                                               Print the agy allowlist fragment ,"command(<acceptance>*)" or nothing.
# Report status and warnings to stderr. Print --dry-run rule contents to stdout.
# Exit 0 when written, removed or skipped, 1 on write or permissions failure, or 2 for usage and configuration errors.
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
[ $# -ge 1 ] || die "Usage: exec-tests.sh [--root <dir>] list <key> | codex-rules [--dry-run]"
if [ -z "$root" ]; then root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Outside a Git repository. Specify --root <dir>."; fi
root=$(cd "$root" 2>/dev/null && pwd -P) || die "Could not enter $root"
# Read settings from the target branch in the main worktree, as dispatch.sh does.
main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || main_wt="$root"
main_wt=$(cd "$main_wt" 2>/dev/null && pwd -P) || die "Could not enter main worktree $main_wt"

# list <key> parses the command list for that key.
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

sha8() { printf '%s' "$1" | "$here/sha256.sh" | cut -c1-8; }

# rule_of <command> prints one prefix_rule or gives the reason on stderr and returns 1.
rule_of() {
  local c="$1" bare toks t pat=""
  case "$c" in *"''"*) echo "Codex rules: warning: skipping command with an empty argument" >&2; return 1 ;; esac
  bare=$(printf '%s' "$c" | sed "s/'[^']*'//g")
  case "$bare" in
    *'|'*|*'&'*|*';'*|*'<'*|*'>'*|*'$('*|*'`'*) echo "Codex rules: warning: skipping command with unquoted shell metacharacters: $c" >&2; return 1 ;;
    *"'"*) echo "Codex rules: warning: skipping command with unmatched single quotes: $c" >&2; return 1 ;;
  esac
  toks=$(printf '%s\n' "$c" | xargs -n1 printf '%s\n' 2>/dev/null) || { echo "Codex rules: warning: could not split command into tokens: $c" >&2; return 1; }
  while IFS= read -r t; do pat="$pat${pat:+, }\"$t\""; done <<EOF
$toks
EOF
  [ -n "$pat" ] || return 1
  printf 'prefix_rule(pattern=[%s], decision="allow", justification="%s")\n' "$pat" "alice check: $repo"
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

codex_rules() {
  local dry=0 home dir f enabled k c r rules="" n=0 tmpf ifex=0
  [ "${1:-}" = "--dry-run" ] && dry=1
  [ "${1:-}" = "--if-exists" ] && ifex=1
  repo=$(printf '%s' "$(basename "$main_wt")" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_')
  home="${CODEX_HOME:-$HOME/.codex}"
  dir="$home/rules"
  f="$dir/alice-$repo-$(sha8 "$main_wt").rules"
  [ "$ifex" -eq 0 ] || [ -e "$f" ] || return 0
  if [ "$dry" -eq 0 ]; then
    . "$here/aplock.sh"
    lock_take "${TMPDIR:-/tmp}/alice-codex-rules-$repo-$(sha8 "$main_wt").lock" 0 "exec-tests.sh codex-rules" || { echo "Codex rules: could not acquire the lock" >&2; return 1; }
  fi
  enabled=$("$here/ap-config.sh" --root "$main_wt" --optional "codex rules") || exit 2
  if [ "$enabled" = on ]; then
    if ! command -v codex >/dev/null 2>&1; then echo "Codex rules: skipped (codex is missing from PATH)" >&2; return 0; fi
    for k in "check" "full check" "docs check"; do
      c=$("$here/ap-config.sh" --root "$main_wt" --optional "$k") || exit 2
      [ -n "$c" ] || continue
      [ "$k" != "docs check" ] || [ "$c" != skip ] || continue
      case "$c" in *'"'*|*\\*) echo "Codex rules: warning: skipping \"$k\" command with a quote or backslash" >&2; continue ;; esac
      if r=$(rule_of "$c"); then
        case "$rules" in *"$r"*) ;; *) rules="$rules$r"$'\n'; n=$((n + 1)) ;; esac
      fi
    done
  fi
  if [ "$n" -eq 0 ]; then
    if [ "$dry" -eq 1 ]; then echo "Codex rules (preview): would remove $f" >&2; return 0; fi
    if [ -e "$f" ]; then rm -f "$f" || { echo "Codex rules: could not remove $f" >&2; return 1; }; echo "Codex rules: removed $f" >&2
    else echo "Codex rules: no rule file" >&2; fi
    return 0
  fi
  body=$(printf '# Generated by alice dispatch.sh (exec-tests.sh). Replaced on each dispatch. Edit the project settings instead.\n# Source project: %s\n# Source settings: "check", "full check" and "docs check" in CLAUDE.md "## autopilot". To disable, set "codex rules" to "off".\n%s' "$main_wt" "$rules")
  if [ "$dry" -eq 1 ]; then
    echo "Codex rules (preview): $f (rule count: $n)" >&2
    printf '%s\n' "$body"
    return 0
  fi
  mkdir -p "$dir" 2>/dev/null || { echo "Codex rules: could not create $dir" >&2; return 1; }
  tmpf=$(mktemp "$dir/.alice-rules.XXXXXX") || { echo "Codex rules: could not create a temporary file in $dir" >&2; return 1; }
  if printf '%s\n' "$body" > "$tmpf" && mv -f "$tmpf" "$f"; then
    echo "Codex rules: $f (rule count: $n)" >&2
  else
    rm -f "$tmpf"; echo "Codex rules: could not write $f" >&2; return 1
  fi
}

case "$1" in
  list) [ $# -eq 2 ] || die "Usage: exec-tests.sh list <key>"; list "$2" ;;
  accept-allow)
    # Print the agy allowlist fragment for an in-progress row with command acceptance.
    [ $# -eq 2 ] || die "Usage: exec-tests.sh accept-allow <row>"
    if c=$(accept_of "$2"); then printf ',"command(%s*)"' "$c"; fi
    ;;
  codex-rules) shift; [ $# -le 1 ] || die "Usage: exec-tests.sh codex-rules [--dry-run]"; case "${1:-}" in ""|--dry-run|--if-exists) ;; *) die "Unknown option $1" ;; esac; codex_rules "$@" ;;
  *) die "Unknown command $1" ;;
esac
}
main "$@"; exit
