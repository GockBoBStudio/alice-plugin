#!/bin/bash
# exec-tests.sh: 설정 "실행자 시험"·"기준선 시험"(프로젝트 CLAUDE.md "## autopilot")을 실행자 허용 규칙으로 바꾸는 한 곳.
#   exec-tests.sh [--root <dir>] list <키>       그 키의 명령을 한 줄에 하나씩 낸다(;로 나누고 앞뒤 공백을 지운다, 빈 명령은 뺀다).
#                                                 dispatch.sh의 {allow_tests}(agy 허용 목록)와 아래 codex 규칙이 이 출력 하나를 쓴다.
#                                                 값에 " 나 \ 가 있으면 exit 2(허용 규칙 JSON·codex 규칙 문자열에 넣을 수 없다)
#   exec-tests.sh [--root <dir>] codex-rules [--dry-run]
#                                                 codex 허용 규칙 파일을 통째로 다시 쓴다(임시 파일 뒤 mv). --dry-run이면 쓰지 않고 경로와 내용만 낸다.
#     파일: ${CODEX_HOME:-~/.codex}/rules/alice-<저장소 이름>-<본 저장소 경로 sha256 앞 8자>.rules
#       본 저장소(git worktree list의 첫 worktree)의 실제 경로로 정하므로 행 worktree가 몇 개여도 프로젝트마다 한 파일이고,
#       같은 기계의 다른 프로젝트 파일은 건드리지 않는다.
#     명령 하나 → prefix_rule(pattern=[토큰...], decision="allow"). codex는 pattern을 명령 argv의 앞말로 맞춘다: 실행자 시험(앞말)은
#       뒤 인자가 붙어도 맞고, 기준선 시험(완전한 명령)도 같은 앞말 규칙이 된다. 맞은 명령만 샌드박스 밖에서 돌아 포트·브라우저 시험이 된다.
#     토큰은 dispatch.sh 명령 틀과 같은 규칙(공백으로 나누고 작은따옴표로 묶는다, xargs)으로 나눈다.
#     작은따옴표 밖에 셸 메타문자(| & ; < > $( `)가 남는 명령은 규칙으로 만들지 않고 경고한다(codex는 a && b의 뒤쪽을 따로 판정한다).
#     전체 검사(설정 "검사")는 넣지 않는다. 시험 명령이 하나도 없으면 이 프로젝트의 파일을 지운다. codex가 PATH에 없으면 건너뛴다.
# 출력: 상태 한 줄(과 경고 줄)은 stderr, --dry-run의 파일 내용은 stdout.
# exit 0  썼다·지웠다·건너뛰었다    1  쓰지 못했다(디렉터리·권한)    2  쓰는 법·설정 오류
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "exec-tests: $*" >&2; exit 2; }
root=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root 에 값이 필요하다"; root="$2"; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || die "사용: exec-tests.sh [--root <dir>] list <키> | codex-rules [--dry-run]"
if [ -z "$root" ]; then root=$(git rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: --root <dir>"; fi
root=$(cd "$root" 2>/dev/null && pwd -P) || die "$root 로 갈 수 없다"
# 설정은 본 worktree(대상 브랜치)에서 읽는다(dispatch.sh와 같다)
main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || main_wt="$root"
main_wt=$(cd "$main_wt" 2>/dev/null && pwd -P) || die "본 worktree $main_wt 로 갈 수 없다"

# list <키>: 정본 파싱
list() {
  local key="$1" v c old_ifs
  v=$("$here/ap-config.sh" --root "$main_wt" --optional "$key") || exit 2
  case "$v" in *'"'*|*\\*) die "설정 \"$key\"에 \" 나 \\ 가 있어 허용 규칙(JSON 문자열)에 넣을 수 없다: $v" ;; esac
  old_ifs=$IFS; IFS=';'
  for c in $v; do
    c=$(printf '%s' "$c" | sed -e 's/^ *//' -e 's/ *$//')
    [ -z "$c" ] || printf '%s\n' "$c"
  done
  IFS=$old_ifs
}

sha8() {
  if command -v shasum >/dev/null 2>&1; then printf '%s' "$1" | shasum -a 256 | cut -c1-8
  elif command -v sha256sum >/dev/null 2>&1; then printf '%s' "$1" | sha256sum | cut -c1-8
  else printf '%s' "$1" | cksum | awk '{ printf "%08x", $1 }'
  fi
}

# rule_of <명령>: prefix_rule 한 줄을 낸다. 만들 수 없으면 사유를 stderr에 내고 1
rule_of() {
  local c="$1" bare toks t pat=""
  bare=$(printf '%s' "$c" | sed "s/'[^']*'//g")
  case "$bare" in
    *'|'*|*'&'*|*';'*|*'<'*|*'>'*|*'$('*|*'`'*) echo "codex 규칙: 경고: 셸 메타문자가 있어 규칙으로 만들지 않는다(설정 값을 명령 하나로 나눈다): $c" >&2; return 1 ;;
    *"'"*) echo "codex 규칙: 경고: 작은따옴표 짝이 맞지 않아 규칙으로 만들지 않는다: $c" >&2; return 1 ;;
  esac
  toks=$(printf '%s\n' "$c" | xargs -n1 printf '%s\n' 2>/dev/null) || { echo "codex 규칙: 경고: 낱말로 나누지 못해 규칙으로 만들지 않는다: $c" >&2; return 1; }
  while IFS= read -r t; do pat="$pat${pat:+, }\"$t\""; done <<EOF
$toks
EOF
  [ -n "$pat" ] || return 1
  printf 'prefix_rule(pattern=[%s], decision="allow", justification="alice 실행자 시험: %s")\n' "$pat" "$repo"
}

codex_rules() {
  local dry=0 home dir f cmds c rules="" n=0 tmpf
  [ "${1:-}" = "--dry-run" ] && dry=1
  if ! command -v codex >/dev/null 2>&1; then echo "codex 규칙: 건너뜀(codex가 PATH에 없다)" >&2; return 0; fi
  repo=$(printf '%s' "$(basename "$main_wt")" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_')
  home="${CODEX_HOME:-$HOME/.codex}"
  dir="$home/rules"
  f="$dir/alice-$repo-$(sha8 "$main_wt").rules"
  cmds=$( { list "실행자 시험" && list "기준선 시험"; } ) || exit 2
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    if r=$(rule_of "$c"); then
      case "$rules" in *"$r"*) ;; *) rules="$rules$r"$'\n'; n=$((n + 1)) ;; esac
    fi
  done <<EOF
$cmds
EOF
  if [ "$n" -eq 0 ]; then
    if [ "$dry" -eq 1 ]; then echo "codex 규칙(미리보기): 시험 명령이 없어 $f 를 지운다" >&2; return 0; fi
    if [ -e "$f" ]; then rm -f "$f" || { echo "codex 규칙: $f 를 지우지 못했다" >&2; return 1; }; echo "codex 규칙: 시험 명령이 없어 $f 를 지웠다" >&2
    else echo "codex 규칙: 시험 명령이 없다(파일 없음)" >&2; fi
    return 0
  fi
  body=$(printf '# alice dispatch.sh(exec-tests.sh)가 만든다. 손으로 고치지 않는다: 실행자를 띄울 때마다 통째로 다시 쓴다.\n# 출처 프로젝트: %s\n# 출처 설정: CLAUDE.md "## autopilot"의 "실행자 시험"·"기준선 시험". 지우려면 이 파일을 지운다(다음 codex 실행 때 다시 생긴다).\n%s' "$main_wt" "$rules")
  if [ "$dry" -eq 1 ]; then
    echo "codex 규칙(미리보기, 쓰지 않음): $f (규칙 ${n}개)" >&2
    printf '%s\n' "$body"
    return 0
  fi
  mkdir -p "$dir" 2>/dev/null || { echo "codex 규칙: $dir 를 만들지 못했다" >&2; return 1; }
  tmpf=$(mktemp "$dir/.alice-rules.XXXXXX") || { echo "codex 규칙: $dir 에 임시 파일을 만들지 못했다" >&2; return 1; }
  if printf '%s\n' "$body" > "$tmpf" && mv -f "$tmpf" "$f"; then
    echo "codex 규칙: $f (규칙 ${n}개)" >&2
  else
    rm -f "$tmpf"; echo "codex 규칙: $f 를 쓰지 못했다" >&2; return 1
  fi
}

case "$1" in
  list) [ $# -eq 2 ] || die "사용: exec-tests.sh list <키>"; list "$2" ;;
  codex-rules) shift; [ $# -le 1 ] || die "사용: exec-tests.sh codex-rules [--dry-run]"; case "${1:-}" in ""|--dry-run) ;; *) die "알 수 없는 옵션 $1" ;; esac; codex_rules "$@" ;;
  *) die "알 수 없는 명령 $1" ;;
esac
}
main "$@"; exit
