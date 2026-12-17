#!/bin/bash
# change-kind.sh [--root <설정 루트>]: 표준 입력의 경로(줄마다 하나, 저장소 루트 기준)를 종류로 나눈다. 분류 규칙의 정본이다.
#   출력: 줄마다 "<종류><TAB><경로>". 종류는 코드·시험·문서·계획. 빈 줄은 건너뛴다.
#   설정은 --root(대상 쪽 worktree, 기본 git 루트)의 CLAUDE.md에서 읽는다: 행 브랜치가 고친 설정으로 분류하지 않게.
#   규칙(위에서 먼저 걸린 것):
#     코드  프로젝트 지침(CLAUDE.md·AGENTS.md·GEMINI.md), .claude/ 아래, 설정 "t1 paths" 아래(셸 case: g, g/*, g*),
#           설정 "code paths" glob(changeset.sh glob 형식: SKILL.md·프롬프트처럼 .md지만 코드인 경로)
#     계획  설정 "plan files" glob
#     시험  test·tests·testdata·__tests__ 디렉터리 아래, 이름이 *_test.*·*.test.*·*_spec.*·*.spec.*
#     문서  *.md·*.rst
#     코드  그 밖 전부(.txt 기준선 포함)
#   쓰는 곳: merge-row.sh(리뷰 강도, 계획은 문서 강도), gate-lib.bash gate_pick(문서만 바뀐 변경의 검사 고르기).
# exit 0 됨  2 설정 오류
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "change-kind: $*" >&2; exit 2; }
root=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    *) die "알 수 없는 인자 $1" ;;
  esac
done
[ -n "$root" ] || root=$(git rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: --root <dir>"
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
plan_hits=$(printf '%s\n' "$paths" | gfilter match "$plan_glob") || exit 2
kind_of() {
  local f="$1" b="${1##*/}" g
  case "$b" in CLAUDE.md|AGENTS.md|GEMINI.md) echo 코드; return ;; esac
  case "$f" in .claude/*|*/.claude/*) echo 코드; return ;; esac
  for g in ${t1_globs[@]+"${t1_globs[@]}"}; do
    case "$f" in $g|$g/*|$g*) echo 코드; return ;; esac
  done
  case "$nl$code_hits$nl" in *"$nl$f$nl"*) echo 코드; return ;; esac
  case "$nl$plan_hits$nl" in *"$nl$f$nl"*) echo 계획; return ;; esac
  case "$f" in test/*|*/test/*|tests/*|*/tests/*|testdata/*|*/testdata/*|__tests__/*|*/__tests__/*) echo 시험; return ;; esac
  case "$b" in *_test.*|*.test.*|*_spec.*|*.spec.*) echo 시험; return ;; esac
  case "$b" in *.md|*.rst) echo 문서; return ;; esac
  echo 코드
}
while IFS= read -r f; do
  printf '%s\t%s\n' "$(kind_of "$f")" "$f"
done <<EOF
$paths
EOF
}
main "$@"; exit
