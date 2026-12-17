#!/bin/bash
# abort-row.sh: 행의 실행을 멈추고 그 행 worktree를 정리한다(F2). 실행자 교체·재위임 전, 그리고 행을 보류로 둘 때 부른다.
#   abort-row.sh [--root <dir>] [--state-dir <dir>] [--wait <초>] <행> [--keep | --discard-commits | --park]
#     --root       행 worktree(기본: 지금 디렉터리). git rev-parse --show-toplevel이 행 상태 파일에 기록된 worktree이고
#                  그 worktree가 기록된 행 브랜치에 서 있을 때만 돈다(다른 브랜치·detached HEAD는 되감지 않는다).
#                  본 worktree(첫 worktree)에서는 무엇이 기록돼 있든 거부한다
#     --state-dir  행 상태 디렉터리(기본: rowstate.sh dir). 실행 기록은 그 옆 runs/<행>/
#     --wait       기록된 pid가 스스로 끝나기를 기다릴 초(기본 5). 넘으면 TERM
#   모드(하나만):
#     (없음)       기준 커밋으로 되돌린다. 브랜치 끝이 기준과 다르면(기준 뒤 커밋: 몰래 커밋, 메인의 검사 커밋, merge-row의
#                  반영 커밋) 거부한다. 그 커밋을 어떻게 할지 아래 셋 중 하나로 정해 다시 부른다
#     --keep       작업 트리 전체(untracked 포함)를 refs/autopilot/wip/<행>/<시각>에 커밋 객체로 둔 뒤 기준 커밋으로 되돌린다
#                  (임시 인덱스 → commit-tree, 부모는 그때 HEAD라 기준 뒤 커밋도 그 ref에서 닿는다. 브랜치에는 커밋하지 않는다)
#     --discard-commits  보존하지 않고 기준 커밋으로 되돌린다(기준 뒤 커밋은 reflog에만 남는다)
#     --park       보류용: 브랜치 커밋은 그대로 두고 미커밋 변경(untracked 포함)만 wip ref에 둔 뒤 작업 트리를 HEAD로 깨끗이 한다.
#                  hold-decision·hold-blocked 행은 이것으로 멈춘다(브랜치 보존)
#   복원: git diff --binary <ref>^ <ref> | git apply(지운 파일까지), 또는 git checkout <ref> -- <경로>
# 단계: 위치·브랜치 확인과 기준 뒤 커밋 확인(먼저, 아무것도 멈추기 전에) →
#   ① 기록된 pid가 이 행의 것일 때만(아래) kill -0으로 기다린 뒤 TERM한다. 이 행의 것: pid_start가 기록돼 있으면 시작 시각이
#      같고, 명령이 ap-run.sh이면 인자에 이 행의 runs/<행>/ 경로가, dispatch.sh이면 인자에 행 ID가 있다(pid 재사용으로 다른 행의
#      실행자·편집기를 멈추지 않는다). 그다음 명령 인자에 이 행 ID가 있는 dispatch.sh가 뒤처리(상태 파일의 pid·session 쓰기)를
#      끝낼 때까지 기다린다(기록된 pid가 이미 끝났어도). 그 행 실행 기록(runs/<행>/*, merge-row.sh의 *-merge-* 제외)의
#      procs.start·procs.end에 남은 자손(시작 시각이 같은 것)이 살아 있으면 TERM 뒤 KILL한다. 상태 파일의 pid·pid_start·session을
#      지운다(되돌린 트리에서 옛 세션을 이으면 실행자가 사라진 변경을 안다고 믿는다)
#   → ② 보존(--keep·--park) → ③ git reset --hard <기준, --park면 HEAD> && git clean -fd. 다음 실행자는 dispatch.sh로 띄운다.
# 닿지 않는 것:
#   - .gitignore에 걸린 파일(로컬 .env, 빌드 산출물)은 보존하지도 지우지도 않는다(clean -fd는 ignored를 남긴다). 다음 실행자에게 남는다.
#   - 보존은 작업 트리 기준이다. 인덱스의 staged 상태는 따로 남지 않는다(staged X를 고쳐 Y로 만들었으면 Y만 남는다).
# Claude 서브에이전트에는 pid가 없다: 메인이 먼저 멈춘다.
# exit 0 멈춤·정리 끝   2 거부(위치·브랜치·기록·기준 뒤 커밋), 프로세스가 멈추지 않음, 쓰는 법 오류
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "abort-row: $*" >&2; exit 2; }
say() { echo "abort-row: $*"; }

root="."; state_dir=""; row=""; mode=""; wait_s=5
set_mode() { [ -z "$mode" ] || die "--keep·--discard-commits·--park 가운데 하나만 준다"; mode="$1"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --root|--state-dir|--wait)
      [ $# -ge 2 ] || die "$1 에 값이 필요하다"
      case "$1" in --root) root="$2" ;; --state-dir) state_dir="$2" ;; --wait) wait_s="$2" ;; esac
      shift 2 ;;
    --keep) set_mode keep; shift ;;
    --discard-commits) set_mode discard; shift ;;
    --park) set_mode park; shift ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) [ -z "$row" ] || die "행은 하나만 준다"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "사용: abort-row.sh [--root <dir>] [--state-dir <dir>] [--wait <초>] <행> [--keep | --discard-commits | --park]"
case "$row" in */*|.*) die "행 ID가 올바르지 않다: '$row'" ;; esac
case "$wait_s" in ""|*[!0-9]*) die "--wait는 초 단위 정수" ;; esac

canon() { (cd "$1" 2>/dev/null && pwd -P); }
top=$(git -C "$root" rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: 행 worktree에서 부른다"
top=$(canon "$top") || die "$top 로 갈 수 없다"
main_wt=$(git -C "$top" worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
main_wt=$(canon "$main_wt") || die "본 worktree로 갈 수 없다"
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }
st() { rs get "$row" "$1" 2>/dev/null || true; }
[ -n "$state_dir" ] || state_dir=$(rs dir) || exit 2

# 위치: 기록된 행 worktree, 기록된 행 브랜치에서만. 본 worktree에서는 절대 안 된다
[ "$top" != "$main_wt" ] || die "본 worktree($top)에서는 되돌리지 않는다: 행 worktree에서 부른다(--root)"
rs exists "$row" || die "행 $row 의 상태 파일이 없다($state_dir)"
wt=$(st worktree); base=$(st base); branch=$(st branch)
[ -n "$wt" ] || die "행 $row 에 기록된 worktree가 없다"
[ -n "$base" ] || die "행 $row 에 기록된 기준 커밋이 없다"
[ -n "$branch" ] || die "행 $row 에 기록된 브랜치가 없다"
wt_c=$(canon "$wt") || die "기록된 worktree $wt 가 없다"
[ "$top" = "$wt_c" ] || die "여기($top)는 행 $row 의 기록된 worktree($wt_c)가 아니다: 다른 행·본 디렉터리에서는 되돌리지 않는다"
cur=$(git -C "$top" symbolic-ref --short -q HEAD) || die "$top 의 HEAD가 브랜치에 있지 않다(detached): 행 브랜치 $branch 로 돌아간 뒤 부른다"
[ "$cur" = "$branch" ] || die "$top 가 행 브랜치 $branch 가 아니라 $cur 에 서 있다: 그 브랜치를 되감지 않는다"
base_c=$(git -C "$top" rev-parse -q --verify "$base^{commit}") || die "기준 커밋 $base 를 찾을 수 없다"

# 기준 뒤 커밋: 모드 없이 부르면 말없이 버리지 않는다. 프로세스를 멈추기 전과 멈춘 뒤에 본다
commits_guard() {
  local h
  [ -z "$mode" ] || return 0
  h=$(git -C "$top" rev-parse HEAD) || die "HEAD를 읽을 수 없다"
  [ "$h" != "$base_c" ] || return 0
  die "브랜치 $branch 끝(${h:0:12})이 기준 ${base_c:0:12} 과 다르다(기준 뒤 커밋 $(git -C "$top" rev-list --count "$base_c..$h")개: 몰래 커밋·검사 커밋·반영 커밋). 되감지 않는다: --keep(wip ref에 보존 뒤 되감기), --discard-commits(버림), --park(브랜치 유지, 미커밋분만 보존) 가운데 하나로 다시 부른다"
}
commits_guard

# ① 프로세스
alive() { kill -0 "$1" 2>/dev/null; }
lstart() { LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'; }
runs_dir="$(dirname "$state_dir")/runs/$row"
runs_c=$(canon "$runs_dir") || runs_c=""
# has_row_arg <명령줄>: 낱말 하나가 행 ID다
has_row_arg() { case " $1 " in *" $row "*) return 0 ;; esac; return 1; }
# row_proc <pid>: 기록된 pid가 지금도 이 행의 dispatch.sh·ap-run.sh인가
row_proc() {
  local cmd want
  cmd=$(ps -o command= -p "$1" 2>/dev/null) || return 1
  want=$(st pid_start)
  if [ -n "$want" ] && [ "$(lstart "$1")" != "$want" ]; then return 1; fi
  case "$cmd" in
    *ap-run.sh*)
      case "$cmd" in *"$runs_dir/"*) return 0 ;; esac
      if [ -n "$runs_c" ]; then case "$cmd" in *"$runs_c/"*) return 0 ;; esac; fi
      return 1 ;;
    *dispatch.sh*) has_row_arg "$cmd" ;;
    *) return 1 ;;
  esac
}
# row_dispatchers: 명령 인자에 이 행 ID가 있는 dispatch.sh의 pid들
row_dispatchers() {
  LC_ALL=C ps -axo pid=,command= 2>/dev/null | while read -r p c; do
    case "$c" in *dispatch.sh*) if has_row_arg "$c" && [ "$p" != "$$" ]; then echo "$p"; fi ;; esac
  done
}
pid=$(st pid)
if [ -n "$pid" ] && alive "$pid"; then
  if row_proc "$pid"; then
    n=0; while alive "$pid" && [ "$n" -lt "$wait_s" ]; do sleep 1; n=$((n+1)); done
    if alive "$pid"; then
      say "① pid $pid 가 아직 돈다: TERM"
      kill -TERM "$pid" 2>/dev/null
      # ap-run은 TERM을 받으면 자손에 TERM, 5초 뒤 KILL하고 끝난다. dispatch.sh는 ap-run을 멈춘 뒤 끝난다
      n=0; while alive "$pid" && [ "$n" -lt 15 ]; do sleep 1; n=$((n+1)); done
      alive "$pid" && die "pid $pid 가 TERM 뒤 15초가 지나도 끝나지 않았다: 확인한 뒤 다시 부른다"
    fi
    say "① pid $pid 끝남"
  else
    say "① 기록된 pid $pid 는 이 행의 dispatch.sh·ap-run.sh가 아니다(pid 재사용): 건드리지 않는다"
  fi
fi
# ap-run이 끝난 뒤에도 dispatch.sh는 상태 파일(pid·session)을 쓴다: 그것이 끝나야 아래에서 지운 것이 남는다
n=0; while [ -n "$(row_dispatchers)" ] && [ "$n" -lt 15 ]; do sleep 1; n=$((n+1)); done
left=$(row_dispatchers | tr '\n' ' ')
[ -z "$left" ] || die "행 $row 의 dispatch.sh(pid $left)가 15초가 지나도 끝나지 않았다: 확인한 뒤 다시 부른다"
# 실행 기록에 남은 자손: 시작 시각까지 같으면 그 프로세스다. merge-row.sh의 반영 검사(*-merge-*)는 이 행의 실행자가 아니다
left=""; still=""
for f in "$runs_dir"/*/procs.start "$runs_dir"/*/procs.end; do
  [ -f "$f" ] || continue
  case "$(basename "$(dirname "$f")")" in *-merge-*) continue ;; esac
  while read -r p _pp _pg l1 l2 l3 l4 l5 _rest; do
    case "$p" in ""|*[!0-9]*) continue ;; esac
    [ "$(lstart "$p")" = "$l1 $l2 $l3 $l4 $l5" ] || continue
    case " $left " in *" $p "*) ;; *) left="$left $p" ;; esac
  done < "$f"
done
if [ -n "$left" ]; then
  say "① 실행 기록의 자손이 살아 있다:$left — TERM"
  # shellcheck disable=SC2086
  kill -TERM $left 2>/dev/null
  n=0; while [ "$n" -lt 5 ]; do still=""; for p in $left; do alive "$p" && still="$still $p"; done; [ -n "$still" ] || break; sleep 1; n=$((n+1)); done
  # shellcheck disable=SC2086
  [ -z "$still" ] || { kill -KILL $still 2>/dev/null; sleep 1; }
  for p in $left; do alive "$p" && [ -n "$(lstart "$p")" ] && die "자손 $p 가 멈추지 않았다: 확인한 뒤 다시 부른다"; done
fi
commits_guard
rs unset "$row" pid pid_start session agent_at interrupted || exit 2

# ② 보존: --keep은 기준 뒤 커밋까지(부모 HEAD), --park는 미커밋분만(브랜치가 그대로라 HEAD 위의 차이)
head=$(git -C "$top" rev-parse HEAD) || die "HEAD를 읽을 수 없다"
if [ "$mode" = keep ] || [ "$mode" = park ]; then
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/abort-row.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
  trap 'rm -rf "$tmp"' EXIT
  export GIT_INDEX_FILE="$tmp/index"
  git -C "$top" read-tree HEAD && git -C "$top" add -A -- . && tree=$(git -C "$top" write-tree) || die "작업 트리를 임시 인덱스에 담지 못했다"
  unset GIT_INDEX_FILE
  if [ "$tree" = "$(git -C "$top" rev-parse "HEAD^{tree}")" ] && { [ "$mode" = park ] || [ "$head" = "$base_c" ]; }; then
    say "② 보존할 변경이 없다(작업 트리가 $([ "$mode" = park ] && echo "브랜치 끝" || echo "기준 커밋")과 같다)"
  else
    when=$(date -u +%Y%m%dT%H%M%SZ)
    ref="refs/autopilot/wip/$row/$when"
    c=$(git -C "$top" commit-tree "$tree" -p "$head" -m "autopilot wip $row $when ($mode, 기준 $base_c)") || die "보존 커밋 객체를 만들지 못했다"
    git -C "$top" update-ref "$ref" "$c" "" || die "$ref 를 만들지 못했다(같은 시각의 ref가 있다: 다시 부른다)"
    say "② 보존: $ref ($c). 복원은 git diff --binary $ref^ $ref | git apply 또는 git checkout $ref -- <경로>"
  fi
elif [ -n "$(git -C "$top" status --porcelain)" ] || [ "$head" != "$base_c" ]; then
  say "② 보존하지 않고 버린다: $(git -C "$top" status --porcelain | wc -l | tr -d ' ')개 경로, 기준 뒤 커밋 $(git -C "$top" rev-list --count "$base_c..HEAD")개$([ "$mode" = discard ] && echo "(--discard-commits)")"
fi

# ③ 되돌림
if [ "$mode" = park ]; then
  git -C "$top" reset -q --hard HEAD && git -C "$top" clean -fdq || die "reset·clean이 실패했다"
  say "③ $top 의 미커밋 변경을 치웠다. 브랜치 $branch 는 ${head:0:12} 그대로(보류)"
else
  git -C "$top" reset -q --hard "$base_c" && git -C "$top" clean -fdq || die "reset·clean이 실패했다"
  say "③ $top 를 기준 커밋 ${base_c:0:12} 로 되돌렸다. 다음 실행자는 dispatch.sh $row"
fi
exit 0
}

main "$@"; exit
