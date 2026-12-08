#!/bin/bash
# changeset.sh [<행>] [--base <커밋>] [--root <dir>] [--state-dir <dir>] [--t1-paths "<glob...>"] [--no-fold]
# 한 행의 변경 집합을 보고한다(판정은 하지 않는다). 결과는 stdout의 JSON 한 개, 종료 코드는
#   0   점검할 것 없음(HEAD 그대로, 영역 안, 겹침 없음, T1 후보 없음)
#   10  메인이 판단할 항목이 있음(needs_judgment에 사유)
#   2   쓰는 법·상태 오류(기준 커밋을 모름, 행이 계획에 없음, 기준이 HEAD의 조상이 아님 등)
# 기준 커밋: --base, 없으면 행 상태 파일 <본 저장소>/.autopilot/rows/<행>.json 의 "base".
# 행이 없으면(--base만) 영역·겹침 점검은 건너뛰고 파일·T1만 낸다.
# 하는 일
#   1. HEAD가 기준에서 움직였으면(실행자가 몰래 커밋) 커밋 목록을 내고 git reset --soft <기준>으로 접는다.
#      상태 파일이 있으면 .folded에 기록한다. --no-fold면 접지 않고 보고만 한다.
#      행 상태 파일이 기록한 worktree가 아닌 곳에서는 접지 않고 exit 2.
#   2. 파일 = git diff --name-only <기준>(커밋·워킹 트리) + untracked.
#   3. 계획 파일의 그 행 "영역:" glob 밖의 파일.
#   4. 상태 파일이 있는 다른 행(.status가 "완료"가 아닌 것)의 영역에 든 파일.
#   5. T1 후보 = 설정 "T1 경로"(또는 --t1-paths) glob에 걸린 파일, 그리고 설정 "의도 diff" 명령
#      (<기준 커밋>을 기준으로 바꿔 돌림)의 비어 있지 않은 출력. 의도 diff 명령이 실패해도 판단 사유다.
# glob 형식: ** 여러 디렉터리, * 한 이름 안, ? 한 글자, [..], {a,b}, 끝 / 는 그 디렉터리 아래 전부,
#   글자만 있으면 그 경로 또는 그 디렉터리 아래. 영역은 쉼표(중괄호 밖)로 나열한다.
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "changeset: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq가 필요하다"

row=""; base=""; root=""; state_dir=""; t1_override=""; t1_set=0; fold=1
while [ $# -gt 0 ]; do
  case "$1" in
    --base) [ $# -ge 2 ] || die "--base에 커밋이 필요하다"; base="$2"; shift 2 ;;
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    --t1-paths) [ $# -ge 2 ] || die "--t1-paths에 glob이 필요하다"; t1_override="$2"; t1_set=1; shift 2 ;;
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

if [ -z "$state_dir" ]; then
  main_wt=$(git worktree list --porcelain | awk '/^worktree /{print substr($0,10); exit}')
  state_dir="$main_wt/.autopilot/rows"
fi
state_file=""
[ -z "$row" ] || state_file="$state_dir/$row.json"

# jl: 줄 목록을 JSON 문자열 배열로
jl() { printf '%s\n' "$1" | jq -Rn '[inputs | select(length > 0)]'; }

# gfilter <match|nomatch> <glob 줄 목록>: stdin 경로 중 glob에 걸리는(안 걸리는) 것만
gfilter() {
  GF_PATS="$2" awk -v mode="$1" '
  function conv(p,   i, c, n, r, depth, j) {
    if (substr(p, length(p)) == "/") p = substr(p, 1, length(p) - 1)
    r = ""; depth = 0; n = length(p); i = 1
    while (i <= n) {
      c = substr(p, i, 1)
      if (c == "*") {
        if (substr(p, i + 1, 1) == "*") {
          i++
          if (substr(p, i + 1, 1) == "/") { r = r "(.*/)?"; i++ } else r = r ".*"
        } else r = r "[^/]*"
      } else if (c == "?") r = r "[^/]"
      else if (c == "[") {
        j = index(substr(p, i), "]")
        if (j == 0) r = r "\\["
        else {
          c = substr(p, i, j)
          if (substr(c, 2, 1) == "!") c = "[^" substr(c, 3)
          r = r c; i += j - 1
        }
      }
      else if (c == "{") { r = r "("; depth++ }
      else if (c == "}" && depth > 0) { r = r ")"; depth-- }
      else if (c == "," && depth > 0) r = r "|"
      else if (index(".+()^$|\\{}", c) > 0) r = r "\\" c
      else r = r c
      i++
    }
    return "^(" r ")(/.*)?$"
  }
  BEGIN {
    np = split(ENVIRON["GF_PATS"], raw, "\n")
    for (k = 1; k <= np; k++) if (raw[k] != "") { m++; re[m] = conv(raw[k]) }
  }
  {
    hit = 0
    for (k = 1; k <= m; k++) if ($0 ~ re[k]) { hit = 1; break }
    if ((mode == "match" && hit) || (mode == "nomatch" && !hit)) print
  }'
}

# plan_area <행>: 계획 파일에서 행의 영역 glob을 줄마다 하나씩. 행이 없으면 exit 3
plan_area() {
  local glob files
  glob=$("$here/ap-config.sh" --root "$root" "계획 파일") || return 2
  files=$(ls $root/$glob 2>/dev/null)
  [ -n "$files" ] || return 3
  awk -v id="$1" '
  /^- \[ \] / {
    s = substr($0, 7)
    sub(/^보류-[^ (]+(\([^)]*\))? /, "", s)
    split(s, w, " ")
    if (w[1] != id) next
    found = 1
    at = 0; k = 0
    while ((k = index(substr(s, at + 1), "영역: ")) > 0) at += k
    if (at == 0) next
    rest = substr(s, at + length("영역: "))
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
  END { exit found ? 0 : 3 }' $files
}

# ---- 기준 커밋
if [ -z "$base" ]; then
  [ -n "$row" ] || die "기준 커밋이 필요하다: <행>이나 --base"
  [ -f "$state_file" ] || die "행 $row 의 상태 파일 $state_file 이 없다: --base로 기준을 준다"
  base=$(jq -r '.base // empty' "$state_file") || die "$state_file 을 읽을 수 없다"
  [ -n "$base" ] || die "$state_file 에 base가 없다"
fi
base_c=$(git rev-parse --verify -q "$base^{commit}") || die "기준 $base 는 커밋이 아니다"
if [ -n "$state_file" ] && [ -f "$state_file" ]; then
  rec_wt=$(jq -r '.worktree // empty' "$state_file")
  if [ -n "$rec_wt" ] && [ "$(cd "$rec_wt" 2>/dev/null && pwd -P)" != "$root" ]; then
    die "행 $row 가 기록한 worktree($rec_wt)가 아니다: 여기서 접지 않는다"
  fi
fi

# ---- 1. HEAD 이동
head=$(git rev-parse HEAD)
head_moved=false
commits=""
folded=false
if [ "$head" != "$base_c" ]; then
  git merge-base --is-ancestor "$base_c" "$head" || die "기준 $base_c 가 HEAD $head 의 조상이 아니다(HEAD가 기준보다 뒤이거나 갈라짐): 접지 않는다"
  head_moved=true
  commits=$(g log --format='%h %s' "$base_c..$head")
  if [ "$fold" -eq 1 ]; then
    git reset --soft "$base_c" || die "git reset --soft $base_c 실패"
    folded=true
    if [ -n "$state_file" ] && [ -f "$state_file" ]; then
      tmp="$state_file.tmp.$$"
      jq --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg from "$head" --arg to "$base_c" --argjson commits "$(jl "$commits")" \
        '.folded = ((.folded // []) + [{at: $at, from: $from, to: $to, commits: $commits}])' "$state_file" > "$tmp" \
        && mv "$tmp" "$state_file" || die "상태 파일 $state_file 에 기록하지 못했다"
    fi
  fi
fi

# ---- 2. 파일
files=$({ g diff --no-renames --name-only "$base_c"; g ls-files --others --exclude-standard; } | sort -u)

# ---- 3·4. 영역·겹침
area=""; outside=""; overlap='{}'
if [ -n "$row" ]; then
  area=$(plan_area "$row"); rc=$?
  [ "$rc" -eq 0 ] || die "행 $row 를 계획 파일에서 찾지 못했다(또는 계획 파일 설정 오류, rc=$rc)"
  if [ -n "$area" ]; then
    outside=$(printf '%s\n' "$files" | gfilter nomatch "$area")
  else
    outside="$files"
  fi
  if [ -d "$state_dir" ]; then
    for sf in "$state_dir"/*.json; do
      [ -f "$sf" ] || continue
      oid=$(basename "$sf" .json)
      [ "$oid" != "$row" ] || continue
      [ "$(jq -r '.status // ""' "$sf")" != "완료" ] || continue
      oarea=$(plan_area "$oid") || continue
      [ -n "$oarea" ] || continue
      hit=$(printf '%s\n' "$files" | gfilter match "$oarea")
      [ -z "$hit" ] || overlap=$(printf '%s' "$overlap" | jq -c --arg r "$oid" --argjson f "$(jl "$hit")" '.[$r] = $f')
    done
  fi
fi

# ---- 5. T1 후보
if [ "$t1_set" -eq 1 ]; then t1_globs="$t1_override"; else t1_globs=$("$here/ap-config.sh" --root "$root" "T1 경로" 2>/dev/null) || t1_globs=""; fi
t1=""
if [ -n "$t1_globs" ]; then
  t1=$(printf '%s\n' "$files" | gfilter match "$(printf '%s\n' "$t1_globs" | tr -s ' ' '\n')")
fi
intent_cmd=$("$here/ap-config.sh" --root "$root" "의도 diff" 2>/dev/null) || intent_cmd=""
intent_out=""; intent_rc=0
if [ -n "$intent_cmd" ]; then
  intent_out=$(cd "$root" && bash -c "${intent_cmd//<기준 커밋>/$base_c}" 2>&1); intent_rc=$?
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
  --argjson area "$(jl "$area")" --argjson outside "$(jl "$outside")" \
  --argjson overlap "$overlap" --argjson t1 "$(jl "$t1")" \
  --arg intent_cmd "$intent_cmd" --arg intent_out "$intent_out" --argjson intent_rc "$intent_rc" \
  --argjson needs "$needs" '
  {row: (if $row == "" then null else $row end), base: $base, head: $head,
   head_moved: $head_moved, folded: $folded, folded_commits: $commits,
   file_count: ($files | length), files: $files,
   area: (if $row == "" then null else $area end),
   outside_area: $outside, overlap: $overlap,
   t1_candidates: $t1, t1_count: ($t1 | length),
   intent_diff: (if $intent_cmd == "" then null else {exit: $intent_rc, output: $intent_out} end),
   needs_judgment: $needs}'
[ "$(printf '%s' "$needs" | jq length)" -eq 0 ] && exit 0
exit 10
