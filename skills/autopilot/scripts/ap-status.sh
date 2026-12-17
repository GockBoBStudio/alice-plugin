#!/bin/bash
# ap-status.sh [--root <dir>] [--state-dir <dir>] [--target <브랜치>] [--next | --can-start <행> | --accept-kind <행> | --accept-cmd <행> | --caps <행> | --qa <행>]
# 행 상태 파일(rowstate.sh)을 계획 파일의 행 줄과 git(브랜치 존재·병합 여부·HEAD·worktree·pid)에 대조해 표로 낸다.
#   exit 0  어긋남 없음
#   exit 10 어긋남이 있다(표 아래에 사유를 줄마다)
#   exit 2  쓰는 법·설정 오류
# --next            실행 가능한 행 ID를 계획 순서대로 줄마다 낸다(없으면 exit 1과 열린 행마다 막힌 까닭을 stderr에).
#                   실행 가능 = --can-start를 통과하고 행 상태 파일이 진행·merge-pending가 아님
# --can-start <행>  새로 시작할 수 있는지: 열린 행이고, 보류 접두가 없고, 의존 칸이 있고, 의존한 행이 모두 닫혔고(어느 계획
#                   파일에도 열린 행 줄이 없고, 닫힌 것이 확인된다: 행 상태 기록이 done·cancelled이거나 대상 브랜치에 Row: 트레일러가 있다.
#                   어디에도 없으면 모르는 의존), 행 상태 기록이 done·cancelled가 아니다(끝난 행인데 줄이 남음).
#                   되면 exit 0, 아니면 exit 1과 까닭(dispatch.sh가 부른다)
# --accept-kind <행> 열린 행의 인수 종류: command, human("accept: human: …"), cost("accept: cost: …"), 칸이 없으면 none.
#                   열린 행이 아니면 exit 1(merge-row.sh가 red를 요구할지 정한다)
# --accept-cmd <행>  열린 행의 인수가 명령이면 그 명령 글을 낸다. 아니면 exit 1(claude-hook.sh가 실행자의 인수 실행을 허용한다)
# --caps <행>       열린 행의 "— caps: …" 칸 글(칸이 없으면 빈 줄). 열린 행이 아니면 exit 1(caps.sh row가 부른다)
# --qa <행>         열린 행의 "— verify: …" 칸 글(AI 실사용 QA로 화면에서 볼 것, 칸이 없으면 빈 줄). 열린 행이 아니면 exit 1(PR 검수가 부른다)
# 행 줄은 계획 파일의 "## Rows" 절 안(그 절이 없으면 파일 전체)에서, 코드 펜스(```) 밖의 "- [ ] " 줄만 읽는다.
# 계획 파일은 상태 글자를 쓰지 않는다. 행 줄 "- [ ] [hold-<종류>(<사유>) ]<ID> … — depends: <ID, …|none> …"이 있으면 열린 행,
#   보류 접두가 있으면 그 보류, 줄이 없으면 닫힌 행(끝난 행은 지운다)이다. 기록과 짝이 맞는 조합:
#   기록 in-progress·merge-pending → 보류 접두 없는 열린 행 / 기록 done·cancelled → 행 줄 없음 / 기록 hold-* → 같은 보류 접두
# PR 모드(설정 "review env" github-pr): 메인은 대상 브랜치에 직접 쓰지 않으므로(SKILL §4) 보류는 행 상태 기록에만 둔다. 그래서 기록 hold-*에
#   보류 접두 없는 열린 행 줄도 짝이 맞고, --next는 기록이 hold-*·pr-pending인 행을 고르지 않는다. 기록 pr-pending → 보류 접두 없는 열린 행.
# 끊김: 기록 진행인데 dispatch.sh가 신호로 멈췄다고 적었거나(interrupted) 기록된 pid가 살아 있는 dispatch.sh·ap-run.sh가 아니다.
#   판정 칸 "끊김"과 이어 가는 길(dispatch.sh <행> --fix <지시 파일>, 기록된 세션을 잇는다)을 어긋남으로 낸다(exit 10). 끊긴 행은 실행자를 점유하지 않는다.
# 표에는 상태 파일이나 행 브랜치가 있는 행만 나온다. 기록 없는 행 브랜치는 참고로만 보인다(상태 파일은 dispatch.sh부터 쓴다).
# 대상 브랜치 기본값은 본 저장소 worktree가 가리키는 브랜치다.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "ap-status: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq가 필요하다"

root=""; state_dir=""; target=""; mode=table; ask=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    --target) [ $# -ge 2 ] || die "--target에 브랜치가 필요하다"; target="$2"; shift 2 ;;
    --next) mode=next; shift ;;
    --can-start) [ $# -ge 2 ] || die "--can-start에 행이 필요하다"; mode=can; ask="$2"; shift 2 ;;
    --accept-kind) [ $# -ge 2 ] || die "--accept-kind에 행이 필요하다"; mode=accept; ask="$2"; shift 2 ;;
    --accept-cmd) [ $# -ge 2 ] || die "--accept-cmd에 행이 필요하다"; mode=acceptcmd; ask="$2"; shift 2 ;;
    --caps) [ $# -ge 2 ] || die "--caps에 행이 필요하다"; mode=caps; ask="$2"; shift 2 ;;
    --qa) [ $# -ge 2 ] || die "--qa에 행이 필요하다"; mode=qa; ask="$2"; shift 2 ;;
    *) die "알 수 없는 인자 $1" ;;
  esac
done
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: --root <dir>"
fi
cd "$root" || die "$root 로 갈 수 없다"
root=$(pwd -P)
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }

glob=$("$here/ap-config.sh" --root "$root" "plan files") || exit 2
plans=$(cd "$root" && for f in $glob; do [ -f "$f" ] && printf '%s\n' "$f"; done)
[ -n "$plans" ] || die "계획 파일($glob)이 없다"

# 계획 파일의 열린 행: "<ID><TAB><보류 종류 또는 -><TAB><depends: 쉼표 목록, 없음이면 빈 값, 칸이 없으면 ?><TAB><파일>:<줄><TAB><인수 종류><TAB><인수 글><TAB><능력 칸 글><TAB><확인 칸 글>"
plan_rows() {
  printf '%s\n' "$plans" | while IFS= read -r f; do
    awk -v file="$f" '
    FNR == 1 { sect = 0; fence = 0; while ((getline l < FILENAME) > 0) if (l ~ /^## Rows( |$)/) { sect = 1; break }; close(FILENAME); insect = !sect }
    /^```/ { fence = !fence; next }
    fence { next }
    /^## / { if (sect) insect = ($0 ~ /^## Rows( |$)/); next }
    !insect { next }
    /^- \[ \] / {
      s = substr($0, 7); hold = "-"
      if (match(s, /^hold-(decision|blocked)(\([^)]*\))? /)) {
        hold = substr(s, 1, RLENGTH - 1); sub(/\(.*/, "", hold); s = substr(s, RLENGTH + 1)
      }
      split(s, w, " "); id = w[1]; gsub(/\*/, "", id); sub(/[:.]$/, "", id)
      deps = "?"; acc = "none"; atext = ""; caps = ""; qa = ""
      n = split($0, parts, " — ")
      for (i = 2; i <= n; i++) {
        p = parts[i]
        if (deps == "?" && sub(/^depends: */, "", p)) {
          gsub(/ /, "", p)
          deps = (p == "none") ? "" : p
        } else if (acc == "none" && sub(/^accept: */, "", p)) {
          acc = (p ~ /^human:/) ? "human" : (p ~ /^cost:/) ? "cost" : "command"
          atext = p
        } else if (caps == "" && sub(/^caps: */, "", p)) {
          gsub(/ +$/, "", p); caps = p
        } else if (qa == "" && sub(/^verify: */, "", p)) {
          gsub(/ +$/, "", p); qa = p
        }
      }
      gsub(/\t/, " ", atext); gsub(/\t/, " ", caps); gsub(/\t/, " ", qa)
      print id "\t" hold "\t" deps "\t" file ":" FNR "\t" acc "\t" atext "\t" caps "\t" qa
    }' "$root/$f"
  done
}
plan=$(plan_rows)
field_of() { printf '%s\n' "$plan" | awk -F'\t' -v r="$1" -v k="$2" '$1 "" == r "" { print $k; found = 1; exit } END { exit found ? 0 : 1 }'; }
# plan_of <행>: open, hold-<종류>, 또는 없음
plan_of() {
  local h
  if h=$(field_of "$1" 2); then
    if [ "$h" = "-" ]; then echo open; else echo "$h"; fi
  else
    echo none
  fi
}
if [ "$mode" = accept ]; then
  field_of "$ask" 5 && exit 0
  echo "행 $ask 은 계획 파일($glob)에 열린 행 줄이 없다" >&2; exit 1
fi
if [ "$mode" = caps ] || [ "$mode" = qa ]; then
  field_of "$ask" "$([ "$mode" = caps ] && echo 7 || echo 8)" && exit 0
  echo "행 $ask 은 계획 파일($glob)에 열린 행 줄이 없다" >&2; exit 1
fi
if [ "$mode" = acceptcmd ]; then
  k=$(field_of "$ask" 5) || { echo "행 $ask 은 계획 파일($glob)에 열린 행 줄이 없다" >&2; exit 1; }
  [ "$k" = command ] || { echo "행 $ask 의 인수는 $k 다(명령이 아니다)" >&2; exit 1; }
  field_of "$ask" 6; exit 0
fi

prmode=$("$here/ap-config.sh" --root "$root" --optional "review env") || exit 2
[ "$prmode" = github-pr ] || prmode=""
state_dir=$(rs dir) || exit 2
state_rows=$(rs rows) || exit 2
is_state() { printf '%s\n' "$state_rows" | grep -Fxq "$1"; }
rec_of() { if is_state "$1"; then rs get "$1" status 2>/dev/null || true; fi; }
if [ -z "$target" ]; then
  target=$(git worktree list --porcelain | awk '/^worktree /{n++} n==1 && /^branch /{sub("refs/heads/","",$2); print $2; exit}')
  [ -n "$target" ] || die "대상 브랜치를 알 수 없다(본 저장소가 분리된 HEAD): --target"
fi
git rev-parse --verify -q "refs/heads/$target" >/dev/null || die "대상 브랜치 $target 이 없다"
# 대상 브랜치의 Row: 트레일러(merge-row.sh가 병합 커밋에 쓴다): 닫힌 의존을 확인할 때 한 번 읽는다
row_trailers=""; have_trailers=0
closed_known() {
  case "$(rec_of "$1")" in done|cancelled) return 0 ;; esac
  if [ "$have_trailers" = 0 ]; then
    row_trailers=$(git log --format='%(trailers:key=Row,valueonly)' "refs/heads/$target" 2>/dev/null | sed '/^$/d')
    have_trailers=1
  fi
  printf '%s\n' "$row_trailers" | grep -Fxq "$1"
}
# can_start <행>: 새로 시작할 수 있으면 0, 아니면 1과 까닭을 stdout에
can_start() {
  local h deps d open="" unknown="" rec
  h=$(field_of "$1" 2) || { echo "행 $1 은 계획 파일($glob)에 열린 행 줄이 없다"; return 1; }
  [ "$h" = "-" ] || { echo "행 $1 은 $h 다: 보류를 푼 뒤(접두를 지운 뒤) 시작한다"; return 1; }
  rec=$(rec_of "$1")
  case "$rec" in done|cancelled) echo "행 $1 은 기록이 $rec 인데 계획에 행 줄이 남아 있다: 끝난 행 줄을 지운다"; return 1 ;; esac
  deps=$(field_of "$1" 3)
  [ "$deps" != "?" ] || { echo "행 $1 줄에 의존 칸이 없다: '— depends: <ID, …|none>'을 적는다"; return 1; }
  for d in $(printf '%s' "$deps" | tr ',' ' '); do
    if field_of "$d" 1 >/dev/null; then open="$open $d"
    elif ! closed_known "$d"; then unknown="$unknown $d"; fi
  done
  [ -z "$open" ] || { echo "행 $1 은 의존한 행$open 이 아직 열려 있다"; return 1; }
  [ -z "$unknown" ] || { echo "행 $1 의 의존$unknown 은 모르는 행이다(열린 행 줄도, 완료·취소 기록도, $target 의 Row: 트레일러도 없다): 의존 칸의 ID를 고친다"; return 1; }
  return 0
}
if [ "$mode" = can ]; then
  why=$(can_start "$ask") && exit 0
  echo "$why"; exit 1
fi

if [ "$mode" = next ]; then
  got=0; blocked=""
  for id in $(printf '%s\n' "$plan" | cut -f1); do
    if ! why=$(can_start "$id"); then blocked="$blocked- $why"$'\n'; continue; fi
    rec=$(rec_of "$id")
    case "$rec" in in-progress|"merge-pending"|"pr-pending") blocked="$blocked- 행 $id 은 이미 $rec 다"$'\n'; continue ;; esac
    case "$prmode:$rec" in github-pr:hold-*) blocked="$blocked- 행 $id 은 기록이 $rec 다(PR 모드: 보류는 기록에만 둔다)"$'\n'; continue ;; esac
    printf '%s\n' "$id"; got=1
  done
  [ "$got" -eq 1 ] && exit 0
  { echo "실행 가능한 행이 없다:"; printf '%s' "${blocked:-- 열린 행이 없다}"$'\n'; } >&2
  exit 1
fi

pattern=$("$here/ap-config.sh" --root "$root" "branch") || exit 2
wt_list=$(git worktree list --porcelain | awk '/^worktree /{print substr($0,10)}')

branch_of() { # <행>: 기록된 브랜치, 없으면 규칙
  local b
  if is_state "$1" && b=$(rs get "$1" branch 2>/dev/null); then printf '%s\n' "$b"; return; fi
  printf '%s\n' "${pattern//\{row\}/$1}"
}
pre="${pattern%%\{row\}*}"; suf="${pattern#*\{row\}}"
branch_rows() { # 규칙에 맞는 행 브랜치의 행 ID
  local b id
  git for-each-ref --format='%(refname:short)' refs/heads | while IFS= read -r b; do
    case "$b" in "$pre"*"$suf") id="${b#"$pre"}"; id="${id%"$suf"}"; [ -z "$id" ] || printf '%s\n' "$id" ;; esac
  done
}

ids=$( { printf '%s\n' "$state_rows"; branch_rows; } | sort -u | grep -v '^$' )

rows_out=""; problems=""; nprob=0; probs=""
# alive <pid>: 그 pid가 살아 있는 dispatch.sh·ap-run.sh인가(dispatch.sh의 점유 판정과 같다: pid 재사용을 살아 있음으로 읽지 않는다)
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null && ps -o command= -p "$1" 2>/dev/null | grep -qE '(ap-run|dispatch)\.sh'; }
add() { if [ -n "$probs" ]; then probs="$probs; $1"; else probs="$1"; fi; }
while IFS= read -r id; do
  [ -n "$id" ] || continue
  rec=""; plst=$(plan_of "$id")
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
  wt=""; pidcol="-"; own=""; probs=""; cut=""
  if [ "$have" = true ]; then
    rec=$(rs get "$id" status 2>/dev/null || true)
    sp=$(rs check "$id" 2>&1) || while IFS= read -r l; do if [ -n "$l" ]; then add "기록: $l"; fi; done <<EOF
$sp
EOF
    wt=$(rs get "$id" worktree 2>/dev/null || true)
    pid=$(rs get "$id" pid 2>/dev/null || true)
    if [ -n "$pid" ]; then
      if alive "$pid"; then pidcol="$pid 살아 있음"; else pidcol="$pid 없음"; fi
    elif at=$(rs get "$id" agent_at 2>/dev/null); then pidcol="Claude 보냄 $at"
    elif rs get "$id" pending >/dev/null 2>&1; then pidcol="Claude 발송 대기"
    fi
    case "$rec" in
      in-progress|"merge-pending"|"pr-pending") okp="open" ;;
      done|cancelled) okp="none" ;;
      hold-*) okp="$rec"; if [ -n "$prmode" ] && [ "$plst" = open ]; then okp="open"; fi ;;
      *) okp="" ;;
    esac
    if [ -n "$okp" ] && [ "$okp" != "$plst" ]; then
      case "$okp" in
        open) add "기록이 $rec 인데 계획의 행이 $plst 다(열린 행 줄이 보류 접두 없이 있어야 한다)" ;;
        none) add "기록이 $rec 인데 계획에 행 줄이 $plst 로 남아 있다(끝난 행은 지운다)" ;;
        *) add "기록이 $rec 인데 계획의 행이 $plst 다(같은 보류 접두여야 한다)" ;;
      esac
    fi
    case "$rec" in
      in-progress|"merge-pending"|"pr-pending")
        if [ "$bstate" = "없음" ]; then add "브랜치 없음($br)"; fi
        if [ "$bstate" = "병합됨" ]; then
          if [ "$rec" = "pr-pending" ]; then add "PR이 $target 에 병합됨: pr-row.sh sync로 완료를 적는다"
          else add "브랜치가 이미 $target 에 병합됨: 기록이 $rec 로 남아 있다"; fi
        fi
        if [ -n "$wt" ]; then
          if [ ! -d "$wt" ]; then add "worktree 없음($wt)"
          else
            wtreal=$(cd "$wt" && pwd -P)
            printf '%s\n' "$wt_list" | grep -Fxq "$wtreal" || add "worktree($wt)가 git에 등록돼 있지 않다"
          fi
        fi
        if [ "$rec" = "in-progress" ]; then
          intr=$(rs get "$id" interrupted 2>/dev/null || true)
          if [ -n "$pid" ] && ! alive "$pid"; then cut="pid $pid 가 살아 있지 않다"
          elif [ -n "$intr" ] && ! alive "$pid"; then cut="$intr"; fi
          if [ -n "$cut" ]; then
            sess=$(rs get "$id" session 2>/dev/null || true)
            add "끊김($cut): 실행자 $(rs get "$id" executor 2>/dev/null || echo ?)의 실행이 끝나지 않았다. 실행자는 점유하지 않는다. 이어 가려면 '끊긴 작업을 이어 끝낸다' 수정 지시 파일로 dispatch.sh $id --fix <파일>$(if [ -n "$sess" ]; then echo "(세션 $sess 를 잇는다)"; else echo "(세션 기록이 없어 남은 작업을 새 실행자에게 인계한다)"; fi)"
          fi
        fi
        ;;
    esac
    if [ "$rec" = "merge-pending" ] && [ -n "$tip" ]; then
      h=$(rs get "$id" head 2>/dev/null || true)
      if [ -n "$h" ] && [ "$(git rev-parse "$h^{commit}" 2>/dev/null || echo "?")" != "$tip" ]; then add "기록한 head(${h:0:8})와 브랜치 끝(${tip:0:8})이 다르다"; fi
    fi
    case "$rec" in
      done) if [ "$bstate" = "있음" ]; then add "완료인데 브랜치 $br 가 병합되지 않았다"; fi ;;
      hold-blocked) if [ "$bstate" = "없음" ]; then add "hold-blocked인데 보존할 브랜치가 없다($br)"; fi ;;
    esac
  elif [ "$bstate" != "없음" ]; then
    own="기록 없는 브랜치(참고)"
  fi
  tshort="-"; if [ -n "$tip" ]; then tshort="${tip:0:8}"; fi
  verdict="ok"
  if [ -n "$probs" ]; then verdict="어긋남"; [ -z "$cut" ] || verdict="끊김"; nprob=$((nprob+1)); problems="$problems$id: $probs"$'\n'
  elif [ -n "$own" ]; then verdict="$own"; fi
  rows_out="$rows_out$id"$'\t'"$plst"$'\t'"${rec:--}"$'\t'"$bstate"$'\t'"$tshort"$'\t'"${wt:--}"$'\t'"$pidcol"$'\t'"$verdict"$'\n'
done <<EOF
$ids
EOF

summary=$(printf '%s\n' "$plan" | awk -F'\t' 'NF { k = ($2 == "-") ? "open" : "보류"; n[k]++ } END { for (k in n) printf "%s %d  ", k, n[k] }')
echo "대상 브랜치: $target / 상태 디렉터리: $state_dir"
echo "계획 행: ${summary:-없음}(표에는 기록·브랜치가 있는 행만. 실행 가능한 행은 --next)"
{ printf '행\t계획\t기록\t브랜치\t끝\tworktree\tpid\t판정\n'; printf '%s' "$rows_out"; } | sed $'s/\t/  /g'
if [ "$nprob" -gt 0 ]; then
  echo "어긋남 $nprob 건:"
  printf '%s' "$problems" | sed 's/^/  /'
  exit 10
fi
exit 0
}

main "$@"; exit
