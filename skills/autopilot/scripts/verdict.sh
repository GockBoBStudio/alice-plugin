#!/bin/bash
# verdict.sh: 검수 판정을 확정하고 행 상태에 묶는다. 판정 형식은 skills/review/verdict.md가 정본이다.
#   verdict.sh [--root <dir>] [--state-dir <dir>] finalize <초안> <PASS|FAIL|ESCALATE|ERROR> [--review <검수자 JSON>] [--findings <추가 지적>] [--note <글>] [--t1-approved]
#                [--sink local|none] (none만 [--reversible true|false] [--reversible-why <글>])
#   verdict.sh [--root <dir>] approval <행> <대상 커밋>  대상 계획의 승인 줄 확인(없으면 exit 1)
#   verdict.sh [--root <dir>] [--state-dir <dir>] show <행>
# finalize: review-check.sh가 쓴 초안에 판정값·지적·메모를 더해 <초안 이름>.final.json으로 쓰고 행 상태 verdict에 적는다.
#   스크립트가 막는 것(검수자가 쓴 값을 그대로 믿지 않는다):
#   - 초안을 쓴 뒤 행 브랜치 끝이 움직였으면 거부(review-check.sh를 다시)
#   - PASS: 게이트 실패(gates_ok false)·게이트 오류(error)·차단 지적(block true)이 있으면 거부. T1(초안 t1)이면 --t1-approved가 있어야 하고,
#     그 밖의 판단 항목(needs_judgment: 영역 밖·겹침)이 있으면 판단 근거 --note가 있어야 한다. 영역 밖 경로는 행 본문에도 있어야 한다.
#     로컬 PASS는 검수자 JSON의 가역성·근거(evidence)가 필수다. 검수자가 비가역(reversible false: 병합 뒤 되돌릴 수 없는 일이 생긴다)으로 봤으면 T1과 같이 --t1-approved가 있어야 한다
#     (사람이 병합을 정한다. 승인이 없으면 ESCALATE). 확정 파일 irreversible = T1 또는 검수자 비가역
#   - FAIL: 게이트 실패나 차단 지적이 하나는 있어야 한다(막으려면 근거가 있어야 한다)
#   - 초안 error가 있으면 ERROR, prerequisite가 있으면 ESCALATE만 허용하고 초안 사유를 note에 그대로 쓴다.
#   - 그 밖의 ESCALATE(T1·사람 결정이 필요)·ERROR(검수를 끝내지 못함, 작업 결함 아님): --note(질문·사유)가 있어야 한다
#   지적 파일: [{id, axis: spec|standards|gate|adversarial, block: bool, claim, where?, evidence?}] (축·형식이 틀리면 거부)
#   행 상태 review_fails: FAIL이면 하나 올리고 PASS면 0, ERROR·ESCALATE는 그대로.
#   --sink: 판정을 어디에 남기나. local(기본, 환경 1): 행 상태·행 브랜치를 보고 verdict·review_fails를 적는다.
#     none(환경 2·3): 규칙 검사와 확정 파일만. 행 상태를 보지도 쓰지도 않고, 기록(PR 코멘트·서버)은 부른 어댑터가 한다.
#     none의 종료 코드: PASS 0, FAIL 1, ESCALATE 10, ERROR 3(차단기 12는 없다)
# exit 0  PASS 확정      1  FAIL 확정(연속 1회): 지적을 재작업 지시로 보낸다
#      12 차단기: 검수 FAIL이 같은 문제로 두 번(막는 지적의 축·파일이 직전 FAIL과 겹침, fail-sig.sh) 또는 연속 상한(5).
#         행을 hold-blocked(<원인>)으로 두고 abort-row.sh <행> --park
#      10 ESCALATE 확정: 행을 hold-decision(<질문>)으로 두고 사용자에게 묻는다
#      3  ERROR 확정: 검수만 다시 시도한다(재작업 아님)
#      2  거부·쓰는 법 오류(초안 없음·이미 확정·끝이 움직임·규칙 위반)
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "verdict: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq가 필요하다"

root="."; state_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || die "사용: verdict.sh [--root <dir>] [--state-dir <dir>] finalize <초안> <값> [--review <파일>] [--findings <파일>] [--note <글>] [--t1-approved] | show <행>"
cmd="$1"; shift
main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "git 저장소 밖이다: --root <dir>"
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }

approved() {
  local glob globs g files spec paths=()
  git -C "$main_wt" diff --quiet "$2" -- CLAUDE.md || return 1
  glob=$("$here/ap-config.sh" --root "$main_wt" "plan files") || return 1
  read -r -a globs <<< "$glob"
  for g in "${globs[@]}"; do paths+=(":(glob)$g"); done
  files=$(git -C "$main_wt" -c core.quotepath=off grep -lF 'approved:' "$2" -- "${paths[@]}") || return 1
  while IFS= read -r spec; do
    git -C "$main_wt" show "$spec" | "$here/plan-row.sh" approval "$1" >/dev/null && return 0
  done <<< "$files"
  return 1
}

case "$cmd" in
  approval)
    [ $# -eq 2 ] || die "사용: approval <행> <대상 커밋>"
    approved "$1" "$2" ;;
  show)
    [ $# -eq 1 ] || die "사용: show <행>"
    vf=$(rs get "$1" verdict 2>/dev/null) || { echo "verdict: 행 $1 에 확정한 판정이 없다" >&2; exit 1; }
    [ -f "$vf" ] || die "판정 파일 $vf 가 없다"
    jq '{row, value, head, base, tree, gates_ok, t1, t1_approved, reversible, reversible_why, irreversible, evidence, note, error, findings, finalized_at, file: input_filename}' "$vf" ;;
  finalize)
    [ $# -ge 2 ] || die "사용: finalize <초안> <PASS|FAIL|ESCALATE|ERROR> [--review <파일>] [--findings <파일>] [--note <글>] [--t1-approved]"
    draft="$1"; value="$2"; shift 2
    findings_f=""; note=""; t1_ok=false; sink=local; rev=""; rev_why=""; review_f=""; review=null; rev_arg=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --review) [ $# -ge 2 ] || die "--review에 파일이 필요하다"; review_f="$2"; shift 2 ;;
        --findings) [ $# -ge 2 ] || die "--findings에 파일이 필요하다"; findings_f="$2"; shift 2 ;;
        --note) [ $# -ge 2 ] || die "--note에 글이 필요하다"; note="$2"; shift 2 ;;
        --t1-approved) t1_ok=true; shift ;;
        --reversible) rev_arg=1; [ $# -ge 2 ] || die "--reversible에 true|false가 필요하다"; rev="$2"; shift 2 ;;
        --reversible-why) rev_arg=1; [ $# -ge 2 ] || die "--reversible-why에 글이 필요하다"; rev_why="$2"; shift 2 ;;
        --sink) [ $# -ge 2 ] || die "--sink에 local|none이 필요하다"; sink="$2"; shift 2 ;;
        *) die "알 수 없는 인자 $1" ;;
      esac
    done
    case "$value" in PASS|FAIL|ESCALATE|ERROR) ;; *) die "판정값은 PASS·FAIL·ESCALATE·ERROR 가운데 하나다: '$value'" ;; esac
    [ -f "$draft" ] || die "초안 $draft 가 없다"
    jq -e 'type == "object" and .final == false and (.row | type == "string")' "$draft" >/dev/null 2>&1 || die "$draft 는 확정하지 않은 판정 초안이 아니다(review-check.sh가 쓴 것)"
    case "$sink" in local|none) ;; *) die "--sink는 local·none" ;; esac
    case "$rev" in ""|true|false) ;; *) die "--reversible은 true·false" ;; esac
    row=$(jq -r '.row' "$draft")
    if [ "$sink" = local ]; then
    [ -z "$rev_arg" ] || die "local 가역성은 --review에서만 읽는다"
    if [ -n "$review_f" ]; then
      review=$(jq -cse 'if length == 1 then .[0] | select(type == "object" and (.findings | type == "array")
        and (.reversible | type == "boolean") and (.reversible_why == null or (.reversible_why | type == "string"))) else empty end' "$review_f") ||
        die "검수자 JSON에 reversible(boolean)과 findings(배열)가 필요하다"
      rev=$(jq -r '.reversible' <<< "$review")
      rev_why=$(jq -r '.reversible_why // ""' <<< "$review")
    fi
    rs exists "$row" || die "행 $row 의 상태 파일이 없다"
    branch=$(rs get "$row" branch 2>/dev/null) || die "행 $row 에 branch 기록이 없다"
    tip=$(git -C "$main_wt" rev-parse -q --verify "refs/heads/$branch") || die "행 브랜치 $branch 가 없다"
    [ "$tip" = "$(jq -r '.head' "$draft")" ] || die "초안을 쓴 뒤 행 브랜치 끝이 움직였다(초안 $(jq -r '.head[0:12]' "$draft"), 지금 ${tip:0:12}): review-check.sh $row 를 다시 돌린다"
    fi
    findings='[]'
    if [ -n "$findings_f" ]; then
      [ -f "$findings_f" ] || die "지적 파일 $findings_f 가 없다"
      findings=$(jq -cse 'select(length == 1) | .[0] | select(type == "array")' "$findings_f" 2>/dev/null) || die "지적 파일이 JSON 배열이 아니다"
    fi
    if [ "$review" != null ]; then
      findings=$(jq -c --argjson extra "$findings" '.findings + $extra' <<< "$review") || die "지적을 합치지 못했다"
    fi
    if [ "$findings" != '[]' ]; then
      bad=$(printf '%s' "$findings" | jq -r 'if type != "array" then "배열이 아니다" else
        (to_entries[] | .key as $i | .value |
          if type != "object" then "\($i): 객체가 아니다"
          elif (.id | type) != "string" or .id == "" then "\($i): id가 없다"
          elif ([.axis] | inside(["spec","standards","gate","adversarial"])) | not then "\($i): axis는 spec·standards·gate·adversarial"
          elif (.block | type) != "boolean" then "\($i): block은 true|false"
          elif (.claim | type) != "string" or .claim == "" then "\($i): claim이 없다"
          else empty end) end' 2>/dev/null) || die "지적 파일을 읽지 못했다"
      [ -z "$bad" ] || die "지적 파일 형식: $bad"
      dup=$(printf '%s' "$findings" | jq -r '[.[].id] | group_by(.) | map(select(length > 1)[0]) | join(", ")')
      [ -z "$dup" ] || die "지적 id가 겹친다: $dup"
    fi
    gates_ok=$(jq -r '.gates_ok' "$draft"); err=$(jq -r '.error // ""' "$draft"); t1=$(jq -r '.t1' "$draft")
    marker=$(jq -r '.prerequisite // empty' "$draft")
    if [ -n "$err" ]; then
      [ "$value" = ERROR ] || die "$value 거부: 게이트 오류는 ERROR로 확정한다($err)"
      note="$err"
    elif [ -n "$marker" ]; then
      [ "$value" = ESCALATE ] || die "$value 거부: 전제 없음은 ESCALATE로 확정한다($marker)"
      note="$marker"
    fi
    blocks=$(printf '%s' "$findings" | jq '[.[] | select(.block)] | length')
    others=$(jq -r '[.needs_judgment[] | select(startswith("t1:") or startswith("intent_diff") | not)] | join("; ")' "$draft")
    case "$value" in
      PASS)
        [ "$gates_ok" = true ] || die "PASS 거부: 기계 게이트가 실패했다(초안 gates). FAIL로 확정한다"
        [ "$blocks" -eq 0 ] || die "PASS 거부: 차단 지적이 $blocks 건 있다"
        if [ "$sink" = local ]; then
          jq -e '.value == "PASS" and (.evidence | type == "string" and test("\\S"))' <<< "$review" >/dev/null ||
            die "PASS 거부: --review에 검수자 PASS와 근거(evidence)가 필요하다"
        fi
        [ "$t1" != true ] || [ "$t1_ok" = true ] || die "PASS 거부: T1 후보·의도 diff가 있다. 사용자가 대상 계획에 승인 줄을 커밋했으면 --t1-approved, 아니면 ESCALATE"
        [ "$rev" != false ] || [ "$t1_ok" = true ] || die "PASS 거부: 검수자가 비가역 변경으로 봤다(${rev_why:-사유 없음}). 사람이 병합을 정한다: 승인했으면 --t1-approved, 아니면 ESCALATE"
        if [ "$sink" = local ] && [ "$t1_ok" = true ]; then
          target=$(git -C "$main_wt" symbolic-ref --short -q HEAD) || die "대상 브랜치가 없다"
          [ "$target" = "$(jq -r '.target' "$draft")" ] && approved "$row" "$(git -C "$main_wt" rev-parse HEAD)" ||
            die "PASS 거부: 대상 브랜치의 행 $row 아래에 사용자 approved: 줄이 필요하다"
        fi
        jq -e '(.gates.changeset // {}) as $cs |
          (($cs.outside_area // []) - ($cs.listed_outside // []) | length == 0) and
          (all(.needs_judgment[]; startswith("outside_area:") | not) or ($cs.outside_area | length > 0))' "$draft" >/dev/null ||
          die "PASS 거부: 영역 밖 경로가 계획 행 본문에 없다"
        [ -z "$others" ] || [ -n "$note" ] || die "PASS 거부: 판단 항목($others)이 있다. 받아들인 근거를 --note로 적는다(위임 범위 밖 변경이면 FAIL)" ;;
      FAIL) [ "$gates_ok" != true ] || [ "$blocks" -gt 0 ] || die "FAIL 거부: 게이트가 통과했고 차단 지적(block true)이 없다. 막으려면 재현 근거가 있는 차단 지적을 낸다" ;;
      ESCALATE|ERROR) [ -n "$note" ] || die "$value 에는 --note(질문·사유)가 있어야 한다" ;;
    esac
    final="${draft%.json}.final.json"
    [ ! -e "$final" ] || die "$final 이 이미 있다(확정한 초안)"
    jq --argjson review "$review" --arg v "$value" --argjson f "$findings" --arg note "$note" --argjson t1a "$t1_ok" --arg rev "$rev" --arg rw "$rev_why" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '.final = true | .value = $v | .findings = $f | .note = (if $note == "" then null else $note end) | .t1_approved = $t1a
       | .reversible = (if $rev == "" then null else ($rev == "true") end) | .reversible_why = (if $rw == "" then null else $rw end)
       | if $review == null then . else .evidence = $review.evidence end
       | .irreversible = (.t1 == true or .reversible == false) | .finalized_at = $at' \
      "$draft" > "$final.tmp" && mv "$final.tmp" "$final" || die "$final 을 쓰지 못했다"
    if [ "$sink" = none ]; then
      echo "$final"
      case "$value" in PASS) exit 0 ;; FAIL) exit 1 ;; ESCALATE) exit 10 ;; ERROR) exit 3 ;; esac
    fi
    rs set "$row" verdict="$final" || exit 2
    n=$(rs get "$row" review_fails 2>/dev/null || echo 0)
    case "$value" in
      PASS) rs set "$row" review_fails=0 || exit 2; echo "verdict: 행 $row PASS 확정($final)"; exit 0 ;;
      FAIL)
        n=$((n + 1)); rs set "$row" review_fails="$n" || exit 2
        # 차단기: 같은 문제(막는 지적의 축·파일이 직전 FAIL과 겹침)로 두 번이거나 연속 상한(fail-sig.sh judge)
        sd_=$(rs dir) || exit 2
        it=$(mktemp "${TMPDIR:-/tmp}/verdict-sig.XXXXXX") || exit 2
        "$here/fail-sig.sh" findings "$final" > "$it" 2>/dev/null || : > "$it"
        j=$("$here/fail-sig.sh" judge "$(dirname "$sd_")/runs/$row/review.sig" "$it" "$n"); jrc=$?
        rm -f "$it"
        if [ "$jrc" -eq 12 ] || { [ "$jrc" -ne 0 ] && [ "$n" -ge 2 ]; }; then
          case "$j" in same*) why="같은 문제로 다시 FAIL이다(겹친 지적: ${j#same }, 연속 $n 회)" ;; *) why="연속 $n 회 FAIL이다(상한)" ;; esac
          echo "verdict: 차단기: 행 $row 의 검수가 $why($final). 행을 hold-blocked(<원인>)으로 두고 abort-row.sh $row --park" >&2
          exit 12
        fi
        echo "verdict: 행 $row FAIL 확정(연속 $n 회, $final): 차단 지적을 재작업 지시(dispatch.sh $row --fix)로 보낸다"; exit 1 ;;
      ESCALATE) echo "verdict: 행 $row ESCALATE 확정($final): 행을 hold-decision(<질문>)으로 두고 사용자에게 묻는다"; exit 10 ;;
      ERROR) echo "verdict: 행 $row ERROR 확정($final): 작업 결함이 아니다. 원인을 풀고 검수만 다시 한다"; exit 3 ;;
    esac ;;
  *) die "알 수 없는 명령 $cmd" ;;
esac
}

main "$@"; exit
