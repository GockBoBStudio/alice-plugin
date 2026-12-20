#!/bin/bash
# change-kind.sh [--root <config root>] classifies repository-relative paths, one per line on stdin.
# Output is <kind><TAB><path>, with kind code, test, docs or plan. Blank lines are skipped.
# Read CLAUDE.md from --root (the target worktree, defaulting to the Git root) so row changes cannot affect classification.
# First matching rule wins.
#   code: Project instructions (CLAUDE.md, AGENTS.md, GEMINI.md), .claude/ and "t1 paths" (shell patterns g, g/* and g*).
#         Also matches "code paths" globs for Markdown code such as SKILL.md and prompts. See changeset.sh for glob syntax.
#   plan: A plan file or its roadmap.
#   test: Under test, tests, testdata or __tests__, or named *_test.*, *.test.*, *_spec.* or *.spec.*.
#   docs: *.md or *.rst.
#   code: All remaining files, including .txt baselines.
# merge-row.sh uses this result for review levels (plans count as docs). gate_pick uses it to choose checks for docs-only changes.
# Exit 0 on success or 2 for configuration errors.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "change-kind: $*" >&2; exit 2; }
root=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    *) die "Unknown argument $1" ;;
  esac
done
[ -n "$root" ] || root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Outside a Git repository. Specify --root <dir>"
. "$here/glob-lib.bash"
cfg() { "$here/ap-config.sh" --root "$root" "$@"; }
t1_paths=$(cfg --optional "t1 paths") || exit 2
code_globs=$(cfg --optional "code paths") || exit 2
plan_glob=$(cfg "plan files") || exit 2
read -r -a t1_globs <<< "$t1_paths"
paths=$(sed '/^$/d')
[ -n "$paths" ] || exit 0
nl=$'\n'
code_hits=""
[ -z "$code_globs" ] || code_hits=$(printf '%s\n' "$paths" | gfilter match "$(printf '%s\n' "$code_globs" | tr -s ' ' '\n')") || exit 2
plan_hits=$(printf '%s\n' "$paths" | gfilter match "$plan_glob"$'\n'docs/autopilot/roadmap.md) || exit 2
kind_of() {
  local f="$1" b="${1##*/}" g
  case "$b" in CLAUDE.md|AGENTS.md|GEMINI.md) echo code; return ;; esac
  case "$f" in .claude/*|*/.claude/*) echo code; return ;; esac
  for g in ${t1_globs[@]+"${t1_globs[@]}"}; do
    case "$f" in $g|$g/*|$g*) echo code; return ;; esac
  done
  case "$nl$code_hits$nl" in *"$nl$f$nl"*) echo code; return ;; esac
  case "$nl$plan_hits$nl" in *"$nl$f$nl"*) echo plan; return ;; esac
  case "$f" in test/*|*/test/*|tests/*|*/tests/*|testdata/*|*/testdata/*|__tests__/*|*/__tests__/*) echo test; return ;; esac
  case "$b" in *_test.*|*.test.*|*_spec.*|*.spec.*) echo test; return ;; esac
  case "$b" in *.md|*.rst) echo docs; return ;; esac
  echo code
}
while IFS= read -r f; do
  printf '%s\t%s\n' "$(kind_of "$f")" "$f"
done <<EOF
$paths
EOF
}
main "$@"; exit
