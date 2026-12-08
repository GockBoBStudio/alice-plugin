#!/bin/bash
# ap-status.sh [--root <dir>] [--state-dir <dir>] [--target <브랜치>]
# 행 상태 파일(rowstate.sh)과 계획 파일의 행 상태를 git(브랜치 존재·병합 여부·HEAD·worktree·pid)과 대조해 표로 낸다.
#   exit 0  어긋남 없음
#   exit 10 어긋남이 있다(표 아래에 사유를 줄마다)
#   exit 2  쓰는 법·설정 오류
# 표에는 상태 파일이 있거나, 계획 상태가 남음이 아니거나, 행 브랜치가 있는 행만 나온다.
# 기록 없는 행 브랜치는 참고로만 보인다(어긋남이 아님: 상태 파일은 dispatch.sh부터 쓴다).
# 대상 브랜치 기본값은 본 저장소 worktree가 가리키는 브랜치다.
#
# 계획 상태와 기록 상태가 짝이 맞는 조합(계획 파일의 정본은 대상 브랜치라 병합 대기는 행 브랜치에만 적힐 수 있다)
#   기록 진행 → 계획 진행 / 기록 병합 대기 → 계획 진행·병합 대기 / 기록 완료 → 계획 완료·행 없음
#   기록 보류-* → 계획 같은 보류-* / 기록 취소 → 계획 취소·행 없음
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "ap-status: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq가 필요하다"

root=""; state_dir=""; target=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    --target) [ $# -ge 2 ] || die "--target에 브랜치가 필요하다"; target="$2"; shift 2 ;;
    *) die "알 수 없는 인자 $1" ;;
  esac
done
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: --root <dir>"
fi
cd "$root" || die "$root 로 갈 수 없다"
root=$(pwd -P)
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }

state_dir=$(rs dir) || exit 2
state_rows=$(rs rows)
glob=$("$here/ap-config.sh" --root "$root" "계획 파일") || exit 2
pattern=$("$here/ap-config.sh" --root "$root" "브랜치") || exit 2
plans=$(ls $root/$glob 2>/dev/null)
[ -n "$plans" ] || die "계획 파일($glob)이 없다"
if [ -z "$target" ]; then
  target=$(git worktree list --porcelain | awk '/^worktree /{n++} n==1 && /^branch /{sub("refs/heads/","",$2); print $2; exit}')
  [ -n "$target" ] || die "대상 브랜치를 알 수 없다(본 저장소가 분리된 HEAD): --target"
fi
git rev-parse --verify -q "refs/heads/$target" >/dev/null || die "대상 브랜치 $target 이 없다"
wt_list=$(git worktree list --porcelain | awk '/^worktree /{print substr($0,10)}')

# 계획 파일의 행: "<ID><TAB><상태>". 상태는 보류-* 접두, 줄 안 마지막 "상태: <값>", [x]면 완료, 아니면 남음
plan_rows() {
  awk '
  /^- \[[ x]\] / {
    mark = substr($0, 4, 1); s = substr($0, 7); st = ""
    if (match(s, /^보류-[^ (]+(\([^)]*\))? /)) {
      st = substr(s, 1, RLENGTH - 1); sub(/\(.*/, "", st); s = substr(s, RLENGTH + 1)
    }
    split(s, w, " "); id = w[1]
    if (st == "") {
      n = split($0, parts, "상태: ")
      if (n > 1 && match(parts[n], /^(남음|진행|병합 대기|완료|취소|보류-[^ (,)]+)/)) st = substr(parts[n], 1, RLENGTH)
    }
    if (st == "") st = (mark == "x") ? "완료" : "남음"
    print id "\t" st
  }' $plans
}
plan=$(plan_rows)
plan_of() { printf '%s\n' "$plan" | awk -F'\t' -v r="$1" '$1 == r { print $2; exit }'; }

is_state() { printf '%s\n' "$state_rows" | grep -Fxq "$1"; }
branch_of() { # <행>: 기록된 브랜치, 없으면 규칙
  local b
  if is_state "$1" && b=$(rs get "$1" branch 2>/dev/null); then printf '%s\n' "$b"; return; fi
  printf '%s\n' "${pattern//\{행\}/$1}"
}
pre="${pattern%%\{행\}*}"; suf="${pattern#*\{행\}}"
branch_rows() { # 규칙에 맞는 행 브랜치의 행 ID
  local b id
  git for-each-ref --format='%(refname:short)' refs/heads | while IFS= read -r b; do
    case "$b" in "$pre"*"$suf") id="${b#"$pre"}"; id="${id%"$suf"}"; [ -z "$id" ] || printf '%s\n' "$id" ;; esac
  done
}

ids=$( { printf '%s\n' "$state_rows"; printf '%s\n' "$plan" | awk -F'\t' '$2 != "남음" { print $1 }'; branch_rows; } | sort -u | grep -v '^$' )

rows_out=""; problems=""; remaining=$(printf '%s\n' "$plan" | awk -F'\t' '$2 == "남음"' | wc -l | tr -d ' ')
nprob=0
probs=""
add() { if [ -n "$probs" ]; then probs="$probs; $1"; else probs="$1"; fi; }
while IFS= read -r id; do
  [ -n "$id" ] || continue
  rec=""; plst=$(plan_of "$id"); [ -n "$plst" ] || plst="(계획에 없음)"
  have=false; if is_state "$id"; then have=true; fi
  br=$(branch_of "$id"); tip=""; bstate="없음"
  if git rev-parse --verify -q "refs/heads/$br" >/dev/null; then
    tip=$(git rev-parse "refs/heads/$br")
    bstate="있음"
    # 병합됨 = 끝이 대상의 조상이고 일을 시작한 지점(기록한 base)이 아니다. base를 모르면 병합 여부는 불명이다
    start=""; if [ "$have" = true ]; then start=$(rs get "$id" base 2>/dev/null || true); fi
    if [ -n "$start" ]; then start=$(git rev-parse "$start^{commit}" 2>/dev/null || true); fi
    if git merge-base --is-ancestor "$tip" "refs/heads/$target"; then
      if [ -z "$start" ]; then bstate="조상(base 불명)"
      elif [ "$tip" = "$start" ]; then bstate="시작점"
      else bstate="병합됨"; fi
    fi
  fi
  wt=""; pidcol="-"; own=""; probs=""
  if [ "$have" = true ]; then
    rec=$(rs get "$id" status 2>/dev/null || true)
    sp=$(rs check "$id" 2>&1) || while IFS= read -r l; do if [ -n "$l" ]; then add "기록: $l"; fi; done <<EOF
$sp
EOF
    wt=$(rs get "$id" worktree 2>/dev/null || true)
    pid=$(rs get "$id" pid 2>/dev/null || true)
    if [ -n "$pid" ]; then
      if kill -0 "$pid" 2>/dev/null; then pidcol="$pid 살아 있음"; else pidcol="$pid 없음"; fi
    fi
    case "$rec" in
      진행) okp="진행" ;;
      "병합 대기") okp="진행 병합 대기" ;;
      완료|취소) okp="$rec (계획에 없음)" ;;
      보류-*) okp="$rec" ;;
      *) okp="" ;;
    esac
    case " $okp " in *" $plst "*) ;; *) if [ -n "$okp" ]; then add "계획 상태 '$plst' 가 기록 '$rec' 와 짝이 안 맞는다"; fi ;; esac
    case "$rec" in
      진행|"병합 대기")
        if [ "$bstate" = "없음" ]; then add "브랜치 없음($br)"; fi
        if [ "$bstate" = "병합됨" ]; then add "브랜치가 이미 $target 에 병합됨: 기록이 $rec 로 남아 있다"; fi
        if [ -n "$wt" ]; then
          if [ ! -d "$wt" ]; then add "worktree 없음($wt)"
          else
            wtreal=$(cd "$wt" && pwd -P)
            printf '%s\n' "$wt_list" | grep -Fxq "$wtreal" || add "worktree($wt)가 git에 등록돼 있지 않다"
          fi
        fi
        if [ -n "$pid" ] && [ "$rec" = "진행" ] && ! kill -0 "$pid" 2>/dev/null; then add "진행인데 pid $pid 가 없다: 끝났는지 죽었는지 확인"; fi
        ;;
    esac
    if [ "$rec" = "병합 대기" ] && [ -n "$tip" ]; then
      h=$(rs get "$id" head 2>/dev/null || true)
      if [ -n "$h" ] && [ "$(git rev-parse "$h^{commit}" 2>/dev/null || echo "?")" != "$tip" ]; then add "기록한 head(${h:0:8})와 브랜치 끝(${tip:0:8})이 다르다"; fi
    fi
    case "$rec" in
      완료) if [ "$bstate" = "있음" ]; then add "완료인데 브랜치 $br 가 병합되지 않았다"; fi ;;
      보류-막힘) if [ "$bstate" = "없음" ]; then add "보류-막힘인데 보존할 브랜치가 없다($br)"; fi ;;
    esac
  else
    case "$plst" in
      진행|"병합 대기") add "계획 상태 '$plst' 인데 상태 파일이 없다" ;;
    esac
    if [ "$bstate" != "없음" ] && [ "$plst" = "남음" -o "$plst" = "(계획에 없음)" ]; then own="기록 없는 브랜치(참고)"; fi
  fi
  # 표에는 기록·브랜치가 있거나 진행 중인 행만 올린다(완료·보류·남음은 아래 집계로)
  if [ "$have" = false ] && [ "$bstate" = "없음" ] && [ "$plst" != "진행" ] && [ "$plst" != "병합 대기" ]; then continue; fi
  tshort="-"; if [ -n "$tip" ]; then tshort="${tip:0:8}"; fi
  verdict="ok"
  if [ -n "$probs" ]; then verdict="어긋남"; nprob=$((nprob+1)); problems="$problems$id: $probs"$'\n'
  elif [ -n "$own" ]; then verdict="$own"; fi
  rows_out="$rows_out$id"$'\t'"$plst"$'\t'"${rec:--}"$'\t'"$bstate"$'\t'"$tshort"$'\t'"${wt:--}"$'\t'"$pidcol"$'\t'"$verdict"$'\n'
done <<EOF
$ids
EOF

summary=$(printf '%s\n' "$plan" | awk -F'\t' '{ k = $2; sub(/^보류-.*/, "보류", k); n[k]++ } END { for (k in n) printf "%s %d  ", k, n[k] }')
echo "대상 브랜치: $target / 상태 디렉터리: $(rs dir)"
echo "계획 행: ${summary:-없음}(표에는 기록·브랜치가 있거나 진행 중인 행만)"
{ printf '행\t계획\t기록\t브랜치\t끝\tworktree\tpid\t판정\n'; printf '%s' "$rows_out"; } | column -t -s $'\t'
if [ "$nprob" -gt 0 ]; then
  echo "어긋남 $nprob 건:"
  printf '%s' "$problems" | sed 's/^/  /'
  exit 10
fi
exit 0
