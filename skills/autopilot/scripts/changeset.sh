#!/bin/bash
# changeset.sh [<행>] [--base <commit>] [--head <commit>] [--root <dir>] [--state-dir <dir>] [--t1-paths "<glob...>"] [--no-fold]
# --staged-new <행>: 현재 --root 인덱스의 HEAD 대비 새 경로 중 영역 밖만 줄마다 출력(접기·의도 diff 없이 exit 0).
# 한 행의 변경 집합을 보고한다(판정은 하지 않는다). 결과는 stdout의 JSON 한 개, 종료 코드는
#   0   점검할 것 없음(HEAD 그대로, 영역 안, 겹침 없음, T1 후보 없음)
#   10  메인이 판단할 항목이 있음(needs_judgment에 사유)
#   2   쓰는 법·상태 오류(기준 커밋을 모름, 행이 계획에 없음, 기준이 HEAD의 조상이 아님 등)
# 기준 커밋: --base, 없으면 행 상태 파일(스키마 정본·읽기·쓰기는 rowstate.sh)의 base.
# 행이 없으면(--base만) 영역·겹침 점검은 건너뛰고 파일·T1만 낸다.
# --head <commit>: 읽기 전용 판정(검수 review-check.sh가 쓴다). 작업 트리 대신 <기준>..<commit>의 커밋된 변경만 보고, HEAD 이동 접기(1)와
#   기록한 worktree로 옮겨 가기를 하지 않는다(--no-fold를 겸한다). 의도 diff는 끝 인자로 그 커밋을 받는다(merge-row.sh와 같다).
#   --root가 본 worktree여도 된다: git 상태·파일을 바꾸지 않는다. 계획 파일·설정은 본 worktree 대신 --root(대상 쪽 트리)에서 읽는다.
# 하는 일
#   1. HEAD가 기준에서 움직였으면(실행자가 몰래 커밋) 커밋 목록을 내고 git reset --soft <기준>으로 접는다.
#      상태 파일이 있으면 .folded에 기록한다. --no-fold면 접지 않고 보고만 한다.
#      행 상태 파일이 기록한 worktree가 아닌 곳에서 부르면 그 worktree로 옮겨 가서 한다(기록한 worktree가 없으면 exit 2).
#   2. 파일 = git diff --name-only <기준>(커밋·워킹 트리) + untracked.
#   3. 계획 파일의 그 행 "area:" glob 밖의 파일. 계획 파일·설정은 대상 브랜치에 선 본 worktree에서 읽는다(행 worktree는
#      갈라진 뒤 메인이 대상에 고친 영역을 모른다).
#   4. 상태 파일이 있는 다른 행(.status가 "done"가 아닌 것)의 영역에 든 파일.
#   2'. --head와 행이 있으면(검수): 기준 계획에서 그 행 블록과 그 행에 대한 의존만 지운 글(plan-row.sh record)이
#       끝의 글과 같으면 파일 목록에서 빼고 row_record에 넣는다. 그 밖의 계획 파일 변경은 영역 점검을 받는다.
#   5. T1 후보 = 설정 "t1 paths"(또는 --t1-paths) glob에 걸린 파일, 그리고 설정 "intent diff" 명령
#      (<base>을 기준으로 바꿔 돌림)의 비어 있지 않은 출력. 의도 diff 명령이 실패해도 판단 사유다.
# glob 형식: ** 여러 디렉터리, * 한 이름 안, ? 한 글자, [..], {a,b}, 끝 / 는 그 디렉터리 아래 전부,
#   글자만 있으면 그 경로 또는 그 디렉터리 아래. 영역은 쉼표(중괄호 밖)로 나열한다.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "changeset: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq가 필요하다"

row=""; base=""; head_arg=""; root=""; state_dir=""; t1_override=""; t1_set=0; fold=1; staged_new=0
while [ $# -gt 0 ]; do
  case "$1" in
    --base) [ $# -ge 2 ] || die "--base에 커밋이 필요하다"; base="$2"; shift 2 ;;
    --head) [ $# -ge 2 ] || die "--head에 커밋이 필요하다"; head_arg="$2"; fold=0; shift 2 ;;
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    --t1-paths) [ $# -ge 2 ] || die "--t1-paths에 glob이 필요하다"; t1_override="$2"; t1_set=1; shift 2 ;;
    --staged-new) staged_new=1; shift ;;
    --no-fold) fold=0; shift ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) [ -z "$row" ] || die "행은 하나만 받는다"; row="$1"; shift ;;
  esac
done
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: --root <dir>"
fi
cd "$root" || die "$root 로 갈 수 없다"
root=$(pwd -P)
g() { git -c core.quotepath=off "$@"; }
main_wt=$(git worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
main_wt=$(cd "$main_wt" 2>/dev/null && pwd -P) || die "본 worktree를 찾지 못했다"
# --head(읽기 전용 검수)는 계획·설정을 --root에서 읽는다: 부른 쪽이 대상 쪽 트리를 준다(GitHub 검수는 base 커밋을 꺼낸 임시 worktree)
[ -z "$head_arg" ] || main_wt="$root"

# rs <명령...>: 행 상태 파일 도우미. 상태 디렉터리 기본값도 거기서 정한다
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }
have_state=false
if [ -n "$row" ]; then
  state_rows=$(rs rows) || exit 2
  if grep -Fxq -- "$row" <<< "$state_rows"; then have_state=true; fi
fi

# jl: 줄 목록을 JSON 문자열 배열로
jl() { printf '%s\n' "$1" | jq -Rn '[inputs | select(length > 0)]'; }

. "$here/glob-lib.bash"

# plan_area <행> [body]: body면 ID 뒤의 행 본문만, 기본은 계획 파일에서 행의 영역 glob을 줄마다 하나씩. 행이 없으면 exit 3
plan_area() {
  local glob
  local -a files
  glob=$("$here/ap-config.sh" --root "$main_wt" "plan files") || return 2
  local IFS=
  shopt -s nullglob
  files=("$main_wt"/$glob)
  shopt -u nullglob
  [ "${#files[@]}" -gt 0 ] || return 3
  awk -v id="$1" -v mode="${2:-}" '
  FNR == 1 { sect = 0; fence = 0; while ((getline l < FILENAME) > 0) if (l ~ /^## Rows( |$)/) { sect = 1; break }; close(FILENAME); insect = !sect }
  /^```/ { fence = !fence; next }
  fence { next }
  /^## / { if (sect) insect = ($0 ~ /^## Rows( |$)/); next }
  !insect { next }
  /^- \[ \] / {
    s = substr($0, 7)
    sub(/^hold-(decision|blocked)(\([^)]*\))? /, "", s)
    split(s, w, " ")
    if (w[1] "" != id "") next
    found = 1
    if (mode == "body") {
      sub(/^[^ ]+ */, "", s)
      sub(/ — (accept|depends|area|grade|caps|verify):.*/, "", s)
      print s
      exit
    }
    n = split(s, parts, " — ")
    for (j = 2; j <= n; j++) if (sub(/^area: +/, "", parts[j])) break
    if (j > n) next
    rest = parts[j]
    depth = 0; cur = ""
    for (i = 1; i <= length(rest); i++) {
      c = substr(rest, i, 1)
      if (c == "{") depth++
      if (c == "}") depth--
      if (c == "," && depth == 0) { gsub(/^ +| +$/, "", cur); if (cur != "") print cur; cur = "" }
      else cur = cur c
    }
    gsub(/^ +| +$/, "", cur); if (cur != "") print cur
  }
  END { exit found ? 0 : 3 }' "${files[@]}"
}

if [ "$staged_new" -eq 1 ]; then
  [ -n "$row" ] && [ -z "$head_arg" ] || die "--staged-new에는 행만 준다"
  area=$(plan_area "$row") || die "행 $row 의 영역을 읽지 못했다"
  set -o pipefail
  # 대상 반영 병합 중이면 대상 쪽에서 온 새 경로는 행의 새 경로가 아니다(MERGE_HEAD에도 없는 것만)
  if mh=$(g rev-parse -q --verify MERGE_HEAD); then
    g diff --cached --no-renames --diff-filter=A --name-only HEAD -- | sort > "${TMPDIR:-/tmp}/cs-new.$$" || exit 2
    g diff --cached --no-renames --diff-filter=A --name-only "$mh" -- | sort | comm -12 "${TMPDIR:-/tmp}/cs-new.$$" - | gfilter nomatch "$area"; rc=$?
    rm -f "${TMPDIR:-/tmp}/cs-new.$$"; [ "$rc" -eq 0 ] || exit 2
    exit 0
  fi
  g diff --cached --no-renames --diff-filter=A --name-only HEAD -- | gfilter nomatch "$area" || exit 2
  exit 0
fi

# ---- 기준 커밋
if [ -z "$base" ]; then
  [ -n "$row" ] || die "기준 커밋이 필요하다: <행>이나 --base"
  [ "$have_state" = true ] || die "행 $row 의 상태 파일이 없다(rowstate.sh dir): --base로 기준을 준다"
  base=$(rs get "$row" base) || die "행 $row 의 상태 파일에 base가 없다"
fi
base_c=$(git rev-parse --verify -q "$base^{commit}") || die "기준 $base 는 커밋이 아니다"
if [ "$have_state" = true ] && [ -z "$head_arg" ]; then
  rec_wt=$(rs get "$row" worktree) || rec_wt=""
  if [ -n "$rec_wt" ] && [ "$(cd "$rec_wt" 2>/dev/null && pwd -P)" != "$root" ]; then
    cd "$rec_wt" 2>/dev/null || die "행 $row 가 기록한 worktree $rec_wt 로 갈 수 없다"
    root=$(pwd -P)
    echo "changeset: 행 $row 가 기록한 worktree $root 에서 한다" >&2
  fi
fi

# ---- 1. HEAD 이동(--head면 읽기 전용: 접지 않고 이동으로 보지 않는다)
if [ -n "$head_arg" ]; then
  head=$(git rev-parse --verify -q "$head_arg^{commit}") || die "--head $head_arg 는 커밋이 아니다"
  git merge-base --is-ancestor "$base_c" "$head" || die "기준 $base_c 가 --head $head 의 조상이 아니다"
else
  head=$(git rev-parse HEAD)
fi
head_moved=false
commits=""
folded=false
if [ -z "$head_arg" ] && [ "$head" != "$base_c" ]; then
  git merge-base --is-ancestor "$base_c" "$head" || die "기준 $base_c 가 HEAD $head 의 조상이 아니다(HEAD가 기준보다 뒤이거나 갈라짐): 접지 않는다"
  head_moved=true
  commits=$(g log --format='%h %s' "$base_c..$head")
  if [ "$fold" -eq 1 ]; then
    git reset --soft "$base_c" || die "git reset --soft $base_c 실패"
    folded=true
    if [ "$have_state" = true ]; then
      printf '%s\n' "$commits" | rs fold "$row" "$head" "$base_c" || die "상태 파일에 접은 기록을 쓰지 못했다"
    fi
  fi
fi

# ---- 2. 파일
if [ -n "$head_arg" ]; then
  files=$(g diff --no-renames --name-only "$base_c" "$head" | sort -u)
else
  files=$({ g diff --no-renames --name-only "$base_c"; g ls-files --others --exclude-standard; } | sort -u)
fi

# ---- 2'. PR 모드 완료 기록(행 블록·의존 삭제만)
record=""
if [ -n "$head_arg" ] && [ -n "$row" ] && [ -n "$files" ]; then
  pglob=$("$here/ap-config.sh" --root "$main_wt" "plan files") || exit 2
  pfiles=$(printf '%s\n' "$files" | gfilter match "$pglob")
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    old_text=$(g show "$base_c:$f" 2>/dev/null && printf x) || continue
    want=$(printf '%s' "${old_text%x}" | "$here/plan-row.sh" record "$row" 2>/dev/null && printf x) || continue
    got=$(g show "$head:$f" 2>/dev/null && printf x) || continue
    [ "$want" != "$old_text" ] || continue
    [ "$want" != "$got" ] || record="$record$f"$'\n'
  done <<EOF2
$pfiles
EOF2
  record=$(printf '%s' "$record" | sed '/^$/d')
  [ -z "$record" ] || files=$(printf '%s\n' "$files" | grep -vxF -- "$record" || true)
fi

# ---- 3·4. 영역·겹침
area=""; outside=""; listed=""; overlap='{}'
if [ -n "$row" ]; then
  area=$(plan_area "$row"); rc=$?
  [ "$rc" -eq 0 ] || die "행 $row 를 계획 파일에서 찾지 못했다(또는 계획 파일 설정 오류, rc=$rc)"
  if [ -n "$area" ]; then
    outside=$(printf '%s\n' "$files" | gfilter nomatch "$area")
  else
    outside="$files"
  fi
  if [ -n "$outside" ]; then
    body=$(plan_area "$row" body) || die "행 $row 의 본문을 읽지 못했다"
    # 경로 전체가 독립적으로 적혀 있어야 한다. 파일명 일부나 상위 디렉터리는 허용하지 않는다.
    listed=$(BODY="$body" awk '
      BEGIN {
        n = split(ENVIRON["BODY"], spans, /`/)
        for (i = 1; i <= n; i++) {
          if (i % 2 == 0) names[spans[i]] = 1
          else {
            m = split(spans[i], words, /[[:space:],()]+/)
            for (j = 1; j <= m; j++) names[words[j]] = 1
          }
        }
      }
      $0 in names { print }' <<< "$outside") || exit 2
  fi
  for oid in $state_rows; do
    [ "$oid" != "$row" ] || continue
    [ "$(rs get "$oid" status)" != "done" ] || continue
    oarea=$(plan_area "$oid") || continue
    [ -n "$oarea" ] || continue
    hit=$(printf '%s\n' "$files" | gfilter match "$oarea")
    [ -z "$hit" ] || overlap=$(printf '%s' "$overlap" | jq -c --arg r "$oid" --argjson f "$(jl "$hit")" '.[$r] = $f')
  done
fi

# ---- 5. T1 후보
if [ "$t1_set" -eq 1 ]; then t1_globs="$t1_override"; else t1_globs=$("$here/ap-config.sh" --root "$main_wt" "t1 paths" 2>/dev/null) || t1_globs=""; fi
t1=""
if [ -n "$t1_globs" ]; then
  t1=$(printf '%s\n' "$files" | gfilter match "$(printf '%s\n' "$t1_globs" | tr -s ' ' '\n')")
fi
intent_cmd=$("$here/ap-config.sh" --root "$main_wt" "intent diff" 2>/dev/null) || intent_cmd=""
intent_out=""; intent_rc=0
if [ -n "$intent_cmd" ]; then
  if [ -n "$head_arg" ]; then
    intent_out=$(cd "$main_wt" && bash -c "${intent_cmd//<base>/$base_c} \"\$1\"" changeset "$head" 2>&1); intent_rc=$?
  else
    intent_out=$(cd "$root" && bash -c "${intent_cmd//<base>/$base_c}" 2>&1); intent_rc=$?
  fi
fi

# ---- 보고
needs='[]'
add_need() { needs=$(printf '%s' "$needs" | jq -c --arg n "$1" '. + [$n]'); }
[ "$head_moved" = false ] || add_need "head_moved: 실행자가 커밋을 만들었다(접어서 변경 집합에 포함)"
[ -z "$outside" ] || add_need "outside_area: 행 영역 밖 파일 $(printf '%s\n' "$outside" | wc -l | tr -d ' ')개"
[ "$overlap" = '{}' ] || add_need "overlap: 진행 중인 다른 행 영역과 겹침(대상 브랜치 반영 후 재검사 필요)"
[ -z "$t1" ] || add_need "t1: T1 경로에 걸린 파일 $(printf '%s\n' "$t1" | wc -l | tr -d ' ')개"
[ "$intent_rc" -eq 0 ] || add_need "intent_diff_failed: 의도 diff 명령이 exit $intent_rc"
{ [ -z "$intent_out" ] || [ "$intent_rc" -ne 0 ]; } || add_need "intent_diff: 의도 검사의 변경이 있다"

jq -n \
  --arg row "$row" --arg base "$base_c" --arg head "$head" \
  --argjson head_moved "$head_moved" --argjson folded "$folded" \
  --argjson commits "$(jl "$commits")" --argjson files "$(jl "$files")" \
  --argjson area "$(jl "$area")" --argjson outside "$(jl "$outside")" --argjson listed "$(jl "$listed")" \
  --argjson overlap "$overlap" --argjson t1 "$(jl "$t1")" --argjson record "$(jl "$record")" \
  --arg intent_cmd "$intent_cmd" --arg intent_out "$intent_out" --argjson intent_rc "$intent_rc" \
  --argjson needs "$needs" '
  {row: (if $row == "" then null else $row end), base: $base, head: $head,
   head_moved: $head_moved, folded: $folded, folded_commits: $commits,
   file_count: ($files | length), files: $files, row_record: $record,
   area: (if $row == "" then null else $area end),
   outside_area: $outside, listed_outside: $listed, overlap: $overlap,
   t1_candidates: $t1, t1_count: ($t1 | length),
   intent_diff: (if $intent_cmd == "" then null else {exit: $intent_rc, output: $intent_out} end),
   needs_judgment: $needs}'
[ "$(printf '%s' "$needs" | jq length)" -eq 0 ] && exit 0
exit 10
}

main "$@"; exit
