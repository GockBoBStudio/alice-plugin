#!/bin/bash
# rowstate.sh: 행 기계 상태 파일(<본 저장소>/.autopilot/rows/<행>.json, gitignore)의 스키마 정본과 읽기·쓰기 도우미.
# 사람이 읽는 상태는 계획 파일에 있고, 여기에는 pid·세션·worktree 같은 기계 상태만 둔다(결정 D-4).
#   rowstate.sh [--root <dir>] [--state-dir <dir>] <명령> ...
#     dir                         상태 디렉터리 경로(기본: 본 저장소 worktree의 .autopilot/rows)
#     fields                      스키마 표(필드, 형식, 쓰는 도구, 뜻)
#     rows                        상태 파일이 있는 행 ID를 줄마다
#     exists <행>                 있으면 exit 0, 없으면 1
#     get <행> <필드>             값을 stdout에(없거나 null이면 exit 1)
#     set <행> <필드=값>...       검증한 뒤 원자적으로 쓴다(없으면 만든다). 형식이 틀리면 exit 2
#     unset <행> <필드>...         필드를 지운다(끝난 실행의 pid, 다른 실행자의 옛 session). row·folded는 못 지운다
#     fold <행> <from> <to>       stdin 줄들을 접힌 커밋 목록으로 .folded 끝에 더한다(changeset.sh)
#     check <행>                  스키마·상태별 필수 필드를 검사해 문제를 줄마다 낸다. 있으면 exit 10
# 쓰기는 같은 디렉터리의 임시 파일에 쓴 뒤 mv한다. 필드 정본은 이 파일의 spec 함수다.
set -u
die() { echo "rowstate: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq가 필요하다"

# spec: "필드<TAB>형식<TAB>쓰는 도구<TAB>뜻" 줄들. 형식: str, sha, int, time, path, status, list
spec() {
  printf '%s\t%s\t%s\t%s\n' \
    row      str    "rowstate(만들 때)"       "행 ID. 파일 이름과 같다" \
    status   status "메인·merge-row.sh"        "기계 상태: 진행, 병합 대기, 완료, 보류-결정, 보류-막힘, 취소" \
    branch   str    "dispatch.sh"              "행 브랜치 이름" \
    worktree path   "dispatch.sh"              "행 worktree 절대 경로" \
    base     sha    "dispatch.sh"              "행을 시작한 기준 커밋" \
    head     sha    "메인(병합 대기로 올릴 때)" "그때 브랜치 끝 커밋" \
    red      sha    "메인(인수 --expect-red 확인 뒤)" "인수가 실패함을 보인 red 커밋. merge-row.sh가 병합 커밋의 Accept-Red 트레일러로 쓴다" \
    executor str    "dispatch.sh"              "실행자 이름" \
    pid      int    "dispatch.sh"              "도는 동안의 pid(점유를 잡을 때 dispatch.sh, 띄운 뒤 ap-run.sh. 끝나면 지운다. Claude 서브에이전트는 없음)" \
    pid_start str   "dispatch.sh"              "pid의 시작 시각(LC_ALL=C ps -o lstart=). abort-row.sh가 pid 재사용을 가린다. pid와 함께 쓰고 지운다" \
    session  str    "dispatch.sh"              "실행자 세션 ID(재개용)" \
    started_at time "dispatch.sh"              "실행 시작 시각(UTC, YYYY-MM-DDTHH:MM:SSZ)" \
    reviews  int    "메인"                      "끝낸 리뷰 패스 수(차단기)" \
    check_fails int "메인"                      "연속 검사 실패 횟수(차단기, 통과하면 0)" \
    folded   list   "changeset.sh"             "실행자가 몰래 만든 커밋을 접은 기록(끝에만 더한다)"
}
# required <상태>: 그 상태에서 있어야 하는 필드(공백 구분)
required() {
  case "$1" in
    진행) echo "branch worktree base executor started_at" ;;
    "병합 대기") echo "branch worktree base executor started_at head" ;;
    *) echo "" ;;
  esac
}

ftype() { spec | awk -F'\t' -v f="$1" '$1 == f { print $2; found = 1 } END { exit found ? 0 : 1 }'; }

# valid_value <형식> <값>
valid_value() {
  case "$1" in
    str|path) [ -n "$2" ] ;;
    sha) printf '%s' "$2" | grep -Eq '^[0-9a-f]{7,40}$' ;;
    int) printf '%s' "$2" | grep -Eq '^[0-9]+$' ;;
    time) printf '%s' "$2" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' ;;
    status) case "$2" in 진행|"병합 대기"|완료|보류-결정|보류-막힘|취소) return 0 ;; *) return 1 ;; esac ;;
    *) return 1 ;;
  esac
}

root=""; state_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || die "사용: rowstate.sh [--root <dir>] [--state-dir <dir>] dir|fields|rows|exists|get|set|unset|fold|check ..."
cmd="$1"; shift

if [ -z "$state_dir" ] && [ "$cmd" != fields ]; then
  main_wt=$(git -C "${root:-.}" worktree list --porcelain 2>/dev/null | awk '/^worktree /{print substr($0,10); exit}')
  [ -n "$main_wt" ] || die "git 저장소 밖이다: --root 또는 --state-dir"
  state_dir="$main_wt/.autopilot/rows"
fi

# file_of <행>: 행 ID는 경로 문자를 못 가진다
file_of() {
  case "$1" in ""|*/*|.*) die "행 ID가 올바르지 않다: '$1'" ;; esac
  printf '%s/%s.json' "$state_dir" "$1"
}
# atomic <파일> <jq 명령...>: 임시 파일에 쓰고 mv
atomic() {
  local f="$1" tmp; shift
  mkdir -p "$state_dir" || die "$state_dir 를 만들 수 없다"
  tmp=$(mktemp "$f.tmp.XXXXXX") || die "임시 파일을 만들 수 없다"
  if "$@" > "$tmp" && mv "$tmp" "$f"; then return 0; fi
  rm -f "$tmp"; die "$f 에 쓰지 못했다"
}

case "$cmd" in
  dir) printf '%s\n' "$state_dir" ;;
  fields) spec | awk -F'\t' '{ printf "%-10s %-7s %-34s %s\n", $1, $2, $3, $4 }' ;;
  rows)
    for f in "$state_dir"/*.json; do if [ -f "$f" ]; then basename "$f" .json; fi; done
    exit 0 ;;
  exists) [ $# -eq 1 ] || die "사용: exists <행>"; [ -f "$(file_of "$1")" ] ;;
  get)
    [ $# -eq 2 ] || die "사용: get <행> <필드>"
    ftype "$2" >/dev/null || die "스키마에 없는 필드 $2"
    f=$(file_of "$1"); [ -f "$f" ] || exit 1
    v=$(jq -er --arg k "$2" '.[$k] | select(. != null) | if type == "array" then tojson else tostring end' "$f" 2>/dev/null) || exit 1
    printf '%s\n' "$v" ;;
  set)
    [ $# -ge 2 ] || die "사용: set <행> <필드=값>..."
    row="$1"; shift; f=$(file_of "$row")
    args=(); expr='.'; n=0
    for kv in "$@"; do
      k="${kv%%=*}"; v="${kv#*=}"
      [ "$k" != "$kv" ] || die "필드=값 형식이 아니다: $kv"
      t=$(ftype "$k") || die "스키마에 없는 필드 $k (rowstate.sh fields)"
      [ "$t" != list ] || die "$k 는 set으로 못 쓴다(fold)"
      [ "$k" != row ] || die "row는 파일 이름이 정한다"
      valid_value "$t" "$v" || die "필드 $k 의 값 '$v' 가 형식 $t 에 맞지 않는다"
      n=$((n+1))
      if [ "$t" = int ]; then args+=(--argjson "v$n" "$v"); else args+=(--arg "v$n" "$v"); fi
      expr="$expr | .[\"$k\"] = \$v$n"
    done
    if [ -f "$f" ]; then
      jq -e 'type == "object"' "$f" >/dev/null 2>&1 || die "$f 가 JSON 객체가 아니다"
      atomic "$f" jq "${args[@]}" "$expr" "$f"
    else
      atomic "$f" jq -n --arg row "$row" "${args[@]}" "{row: \$row} | $expr"
    fi ;;
  unset)
    [ $# -ge 2 ] || die "사용: unset <행> <필드>..."
    row="$1"; shift; f=$(file_of "$row"); [ -f "$f" ] || die "상태 파일 $f 이 없다"
    for k in "$@"; do
      ftype "$k" >/dev/null || die "스키마에 없는 필드 $k (rowstate.sh fields)"
      case "$k" in row|folded) die "$k 는 지울 수 없다" ;; esac
    done
    atomic "$f" jq 'reduce $ARGS.positional[] as $k (.; del(.[$k]))' "$f" --args "$@" ;;
  fold)
    [ $# -eq 3 ] || die "사용: fold <행> <from> <to> (stdin: 커밋 줄들)"
    f=$(file_of "$1"); [ -f "$f" ] || die "상태 파일 $f 이 없다"
    commits=$(jq -Rn '[inputs | select(length > 0)]')
    atomic "$f" jq --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg from "$2" --arg to "$3" --argjson commits "$commits" \
      '.folded = ((.folded // []) + [{at: $at, from: $from, to: $to, commits: $commits}])' "$f" ;;
  check)
    [ $# -eq 1 ] || die "사용: check <행>"
    f=$(file_of "$1"); [ -f "$f" ] || die "상태 파일 $f 이 없다"
    jq -e 'type == "object"' "$f" >/dev/null 2>&1 || { echo "JSON 객체가 아니다"; exit 10; }
    probs=""
    add() { probs="$probs$1"$'\n'; }
    [ "$(jq -r '.row // ""' "$f")" = "$1" ] || add "row 가 파일 이름($1)과 다르다"
    for k in $(jq -r 'keys[]' "$f"); do
      t=$(ftype "$k") || { add "스키마에 없는 필드 $k"; continue; }
      [ "$t" != list ] || continue
      v=$(jq -r --arg k "$k" '.[$k] | tostring' "$f")
      valid_value "$t" "$v" || add "필드 $k 의 값 '$v' 가 형식 $t 에 맞지 않는다"
    done
    st=$(jq -r '.status // ""' "$f")
    if [ -z "$st" ]; then add "status가 없다"; else
      for k in $(required "$st"); do
        jq -e --arg k "$k" 'has($k) and .[$k] != null' "$f" >/dev/null || add "상태 $st 에는 $k 가 있어야 한다"
      done
    fi
    [ -z "$probs" ] && exit 0
    printf '%s' "$probs"; exit 10 ;;
  *) die "알 수 없는 명령 $cmd" ;;
esac
