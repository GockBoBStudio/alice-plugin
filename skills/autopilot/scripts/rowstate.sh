#!/bin/bash
# rowstate.sh: 행 기계 상태 파일(<본 저장소>/.autopilot/rows/<행>.json, gitignore)의 스키마 정본과 읽기·쓰기 도우미.
# 계획 파일은 행 줄(열린 행·보류 접두·지운 행)만 갖고 상태 글자를 쓰지 않는다. 행의 기계 상태는 여기 하나다(ap-status.sh가 둘을 대조).
#   rowstate.sh [--root <dir>] [--state-dir <dir>] <명령> ...
#     dir                         상태 디렉터리 경로(기본: 본 저장소 worktree의 .autopilot/rows)
#     migrate-status [--dry-run]  옛 상태만 이관한다(migrate-en.sh)
#     fields                      스키마 표(필드, 형식, 쓰는 도구, 뜻)
#     rows                        상태 파일이 있는 행 ID를 줄마다
#     exists <행>                 있으면 exit 0, 없으면 1
#     get <행> <필드>             값을 stdout에(없거나 null이면 exit 1)
#     set <행> <필드=값>...       검증한 뒤 원자적으로 쓴다(없으면 만든다). 형식이 틀리면 exit 2.
#                                 reviews를 쓰면 기록된 worktree의 지금 트리(커밋 안 한 변경·untracked 포함, ignore 제외)를
#                                 reviewed_tree로 함께 적는다: 리뷰 패스 수는 그 트리에 묶인다(merge-row.sh가 끝의 트리와 대조)
#     begin <행> <필드=값>...     새 시도(dispatch.sh의 새 위임·인계·--start): row·folded만 남기고 기록을 주어진 필드로 새로 쓴다.
#                                 지난 시도의 head·reviews·check_fails·session·pending 등이 새 시도로 넘어가지 않는다
#     unset <행> <필드>...         필드를 지운다(끝난 실행의 pid, 다른 실행자의 옛 session). row·folded는 못 지운다
#     fold <행> <from> <to>       stdin 줄들을 접힌 커밋 목록으로 .folded 끝에 더한다(changeset.sh)
#     check <행>                  스키마·상태별 필수 필드를 검사해 문제를 줄마다 낸다. 있으면 exit 10
# 쓰기는 같은 디렉터리의 임시 파일에 쓴 뒤 mv한다. 필드 정본은 이 파일의 spec 함수다.
main() {
set -u
die() { echo "rowstate: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq가 필요하다"

# spec: "필드<TAB>형식<TAB>쓰는 도구<TAB>뜻" 줄들. 형식: str, sha, int, time, path, status, grade, list
spec() {
  printf '%s\t%s\t%s\t%s\n' \
    row      str    "rowstate(만들 때)"       "행 ID. 파일 이름과 같다" \
    status   status "메인·merge-row.sh·pr-row.sh" "기계 상태: in-progress, merge-pending, pr-pending(PR 모드: push해 PR 검수를 기다림), done, hold-decision, hold-blocked, cancelled" \
    branch   str    "dispatch.sh"              "행 브랜치 이름" \
    worktree path   "dispatch.sh"              "행 worktree 절대 경로" \
    base     sha    "dispatch.sh"              "행을 시작한 기준 커밋" \
    head     sha    "메인(merge-pending로 올릴 때)" "그때 브랜치 끝 커밋" \
    red      sha    "이전 버전" "기존 행 상태 파일과의 호환을 위한 필드" \
    grade    str    "dispatch.sh"              "계획 행 등급" \
    model    str    "dispatch.sh"              "실행 모델" \
    reviewer_model str "메인"                  "알려진 검수 모델" \
    rework_count int "dispatch.sh"             "행에서 --fix로 다시 위임한 횟수(인계 포함)" \
    executor str    "dispatch.sh"              "실행자 이름" \
    pid      int    "dispatch.sh"              "도는 동안의 pid(점유를 잡을 때 dispatch.sh, 띄운 뒤 ap-run.sh. 끝나면 지운다. Claude 서브에이전트는 없음)" \
    pid_start str   "dispatch.sh"              "pid의 시작 시각(LC_ALL=C ps -o lstart=). abort-row.sh가 pid 재사용을 가린다. pid와 함께 쓰고 지운다" \
    session  str    "dispatch.sh"              "실행자 세션 ID(재개용)" \
    pending  path   "dispatch.sh"              "Claude 차례(exit 20)에 만든 실행 디렉터리: 메인이 그 prompt.md를 보내기를 기다린다. dispatch.sh --sent가 지운다" \
    pending_sha str "dispatch.sh"              "pending prompt.md의 sha256(끝 줄바꿈 뺌). claude-hook.sh가 Agent·SendMessage 프롬프트와 대조한다" \
    agent_at time   "dispatch.sh --sent"       "Claude 실행자: 메인이 프롬프트를 보낸 시각. 서브에이전트가 도는 동안 Claude를 점유한다. row-check.sh·pr-row.sh submit·abort-row.sh가 지운다(실행자가 끝났다)" \
    interrupted str "dispatch.sh(신호를 받을 때)" "실행이 끝나지 않고 끊김: dispatch.sh가 신호를 받아 실행자를 멈춘 사유와 시각. ap-status.sh가 끊김으로 보인다. 다음 발송(재개·새 위임)이 지운다" \
    started_at time "dispatch.sh"              "실행 시작 시각(UTC, YYYY-MM-DDTHH:MM:SSZ)" \
    reviews  int    "메인(자기 리뷰 패스를 끝낼 때)" "작업 쪽 자기 리뷰 패스 수(기록용). 병합 관문은 이것이 아니라 verdict다" \
    reviewed_tree sha "rowstate(reviews를 쓸 때)" "reviews를 쓴 때 행 worktree의 트리(커밋 안 한 변경 포함). 직접 쓰지 않는다(기록용)" \
    verdict  path   "verdict.sh(판정을 확정할 때)" "확정한 검수 판정 파일(review/verdict.md 형식). merge-row.sh가 리뷰 강도가 0보다 큰 행에 PASS이고 트리가 병합할 끝과 같은 판정을 요구한다" \
    review_fails int "verdict.sh"              "연속 검수 FAIL 횟수(PASS면 0, ERROR·ESCALATE는 세지 않음). 2가 되면 verdict.sh가 차단기 exit 12" \
    check_fails int "row-check.sh"             "연속 검사 실패 횟수(통과하면 0). 2가 되면 row-check.sh가 차단기 exit 12" \
    pr       int    "pr-row.sh submit"         "PR 모드: 행 PR 번호(재작업·갱신 뒤에도 같은 PR)" \
    pr_head  sha    "pr-row.sh submit"         "PR 모드: 마지막으로 push한 끝. 검수 판정은 이 끝에 묶인 코멘트만 센다" \
    pr_verdict str  "pr-row.sh wait"           "PR 모드: 마지막으로 처리한 검수 판정(PASS·FAIL·ESCALATE·ERROR)" \
    pr_comment str  "pr-row.sh wait"           "PR 모드: 마지막으로 처리한 판정 코멘트 id(같은 판정을 두 번 세지 않는다)" \
    review_errors int "pr-row.sh wait"         "PR 모드: 연속 검수 ERROR 횟수(다른 판정이면 0). 2가 되면 pr-row.sh가 exit 13(hold-blocked(검수 환경))" \
    pr_merged sha   "pr-row.sh(병합을 확인할 때)" "PR 모드: GitHub 병합 커밋" \
    folded   list   "changeset.sh"             "실행자가 몰래 만든 커밋을 접은 기록(끝에만 더한다)"
}
# required <상태>: 그 상태에서 있어야 하는 필드(공백 구분)
required() {
  case "$1" in
    in-progress) echo "branch worktree base executor started_at" ;;
    "merge-pending") echo "branch worktree base executor started_at head" ;;
    "pr-pending") echo "branch worktree base executor started_at head pr pr_head" ;;
    *) echo "" ;;
  esac
}

ftype() { spec | awk -F'\t' -v f="$1" '$1 == f { print $2; found = 1 } END { exit found ? 0 : 1 }'; }

# valid_value <형식> <값>
valid_value() {
  case "$1" in
    grade) case "$2" in high|mid|low) return 0 ;; *) return 1 ;; esac ;;
    str|path) [ -n "$2" ] ;;
    sha) printf '%s' "$2" | grep -Eq '^[0-9a-f]{7,40}$' ;;
    int) printf '%s' "$2" | grep -Eq '^[0-9]+$' ;;
    time) printf '%s' "$2" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' ;;
    status) case "$2" in in-progress|"merge-pending"|"pr-pending"|done|hold-decision|hold-blocked|cancelled) return 0 ;; *) return 1 ;; esac ;;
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
[ $# -ge 1 ] || die "사용: rowstate.sh [--root <dir>] [--state-dir <dir>] dir|migrate-status|fields|rows|exists|get|set|begin|unset|fold|check ..."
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
# worktree_tree <worktree>: 그 worktree의 지금 내용(커밋 안 한 변경·untracked 포함, ignore 제외)의 트리 해시. 인덱스는 건드리지 않는다
# cp -p: 사본이 원본 index의 mtime을 지켜야 git의 racy 검사가 산다(그렇지 않으면 마지막 index 쓰기와 같은 초에 같은 크기로 고친 파일을 안 바뀐 것으로 읽는다)
worktree_tree() {
  local idx src rc
  idx=$(mktemp "${TMPDIR:-/tmp}/rowstate-idx.XXXXXX") || return 1
  src=$(git -C "$1" rev-parse --path-format=absolute --git-path index 2>/dev/null) || { rm -f "$idx"; return 1; }
  if [ -f "$src" ]; then cp -p "$src" "$idx"; else rm -f "$idx"; fi
  GIT_INDEX_FILE="$idx" git -C "$1" add -A . >/dev/null 2>&1 && GIT_INDEX_FILE="$idx" git -C "$1" write-tree; rc=$?
  rm -f "$idx"
  return "$rc"
}
# atomic <파일> <jq 명령...>: 임시 파일에 쓰고 mv
atomic() {
  local f="$1" tmp; shift
  mkdir -p "$state_dir" || die "$state_dir 를 만들 수 없다"
  tmp=$(mktemp "$f.tmp.XXXXXX") || die "임시 파일을 만들 수 없다"
  if "$@" > "$tmp" && mv "$tmp" "$f"; then return 0; fi
  rm -f "$tmp"; die "$f 에 쓰지 못했다"
}

legacy='{"진행":"in-progress","PR 대기":"pr-pending","병합 대기":"merge-pending",
         "완료":"done","보류-결정":"hold-decision","보류-막힘":"hold-blocked","취소":"cancelled"}'

# 호출자가 누락된 필드와 옛 상태를 구분할 수 있도록 값이나 목록을 내기 전에 멈춘다.
guard='if type == "object" and (.status | type == "string") and $map[.status] then
         "rowstate: 옛 상태 기록이 있다. migrate-en.sh로 옮겨라 (\(input_filename))\n" | halt_error(2)
       else . end'
files=()
case "$cmd" in
  dir|rows)
    for f in "$state_dir"/*.json; do [ ! -f "$f" ] || files+=("$f"); done ;;
  exists|set|begin|unset|fold|check)
    f=$(file_of "${1:-}") || exit 2
    [ ! -f "$f" ] || files+=("$f") ;;
esac
if [ "${#files[@]}" -gt 0 ]; then
  jq --argjson map "$legacy" "$guard | empty" "${files[@]}" || {
    rc=$?
    if [ "$cmd" = check ] && [ "$rc" != 2 ]; then echo "JSON 객체가 아니다"; exit 10; fi
    exit 2
  }
fi

case "$cmd" in
  migrate-status)
    [ $# -eq 0 ] || { [ $# -eq 1 ] && [ "$1" = --dry-run ]; } || die "사용: migrate-status [--dry-run]"
    for f in "$state_dir"/*.json; do
      [ -f "$f" ] || continue
      [ ! -L "$f" ] || die "$f"
      change=$(jq -r --argjson map "$legacy" '
        select(.status | type == "string") | select($map[.status]) | [.status, $map[.status]] | @tsv' "$f") || exit 2
      [ -n "$change" ] || continue
      IFS=$'\t' read -r before after <<< "$change"
      if [ $# -eq 1 ]; then
        row=${f##*/}; printf '%s: %s -> %s\n' "${row%.json}" "$before" "$after"
      else
        atomic "$f" jq --arg before "$before" --arg after "$after" 'if .status == $before then .status = $after else error("status") end' "$f"
      fi
    done ;;
  dir) printf '%s\n' "$state_dir" ;;
  fields) spec | awk -F'\t' '{ printf "%-10s %-7s %-34s %s\n", $1, $2, $3, $4 }' ;;
  rows)
    if [ "${#files[@]}" -gt 0 ]; then for f in "${files[@]}"; do basename "$f" .json; done; fi
    exit 0 ;;
  exists) [ $# -eq 1 ] || die "사용: exists <행>"; [ -f "$(file_of "$1")" ] ;;
  get)
    [ $# -eq 2 ] || die "사용: get <행> <필드>"
    ftype "$2" >/dev/null || die "스키마에 없는 필드 $2"
    f=$(file_of "$1"); [ -f "$f" ] || exit 1
    v=$(jq -er --argjson map "$legacy" --arg k "$2" "$guard | "'.[$k] | select(. != null) | if type == "array" then tojson else tostring end' "$f") || { [ "$?" != 2 ] || exit 2; exit 1; }
    printf '%s\n' "$v" ;;
  set|begin)
    [ $# -ge 2 ] || die "사용: $cmd <행> <필드=값>..."
    row="$1"; shift; f=$(file_of "$row")
    if [ -f "$f" ]; then jq -e 'type == "object"' "$f" >/dev/null 2>&1 || die "$f 가 JSON 객체가 아니다"; fi
    if [ "$cmd" = begin ]; then expr='{row: .row} + (if .folded then {folded: .folded} else {} end)'; else expr='.'; fi
    args=(); n=0; wt_rec=""; reviewing=0
    [ ! -f "$f" ] || wt_rec=$(jq -r '.worktree // empty' "$f")
    for kv in "$@"; do
      k="${kv%%=*}"; v="${kv#*=}"
      [ "$k" != "$kv" ] || die "필드=값 형식이 아니다: $kv"
      t=$(ftype "$k") || die "스키마에 없는 필드 $k (rowstate.sh fields)"
      [ "$t" != list ] || die "$k 는 set으로 못 쓴다(fold)"
      [ "$k" != row ] || die "row는 파일 이름이 정한다"
      [ "$k" != reviewed_tree ] || die "reviewed_tree는 직접 쓰지 않는다: reviews를 쓰면 rowstate가 행 worktree의 트리를 적는다"
      [ "$k" != grade ] || t=grade
      valid_value "$t" "$v" || die "필드 $k 의 값 '$v' 가 형식 $t 에 맞지 않는다"
      case "$k" in reviews) reviewing=1 ;; worktree) wt_rec="$v" ;; esac
      n=$((n+1))
      if [ "$t" = int ]; then args+=(--argjson "v$n" "$v"); else args+=(--arg "v$n" "$v"); fi
      expr="$expr | .[\"$k\"] = \$v$n"
    done
    if [ "$reviewing" = 1 ]; then
      [ -n "$wt_rec" ] && [ -d "$wt_rec" ] || die "reviews를 쓰려면 기록된 worktree가 있어야 한다(리뷰한 트리를 적는다)"
      tree=$(worktree_tree "$wt_rec") || die "worktree $wt_rec 의 트리를 읽지 못했다"
      n=$((n+1)); args+=(--arg "v$n" "$tree"); expr="$expr | .reviewed_tree = \$v$n"
    fi
    if [ -f "$f" ]; then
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
}

main "$@"; exit
