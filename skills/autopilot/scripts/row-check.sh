#!/bin/bash
# row-check.sh [--root <dir>] [--state-dir <dir>] [--full] [--allow-empty] <행>
# 행 worktree(행 상태 파일의 worktree)에서 설정 "검사"(--full이면 "전체 검사")를 ap-run.sh "시간 한도"로 돌리는 한 경로.
#   검사·병합 잠금(<상태 디렉터리 옆>/check.lock, merge-row.sh와 같은 잠금) 안에서 돈다: 다른 검사·병합이 돌면 끝날 때까지 기다린다.
#   설정(검사 명령·시간 한도)은 본 worktree(대상 쪽)에서 읽는다: 행 브랜치가 고친 설정으로 돌지 않게(merge-row.sh와 같다).
#   검사 전에 행 브랜치가 기준(행 상태 base) 대비 바뀐 것이 있는지 본다: 기준 뒤 커밋도, 작업 트리 변경(untracked 포함, ignore 제외)도
#   없으면 실행자가 아무것도 하지 않은 것이라 검사를 돌리지 않고 실패(exit 1, 연속 실패로 센다)다. 기존 코드로 인수가 이미 통과해도
#   통과로 넘기지 않는다. 저장소 밖 작업이라 브랜치에 변경이 없는 것이 맞는 행만 --allow-empty.
#   실행자가 끝났다는 뜻이라 Claude 실행자의 점유 표지(agent_at)를 지운다.
#   통과하면 행 상태 check_fails=0, 실패하면(시간 한도 142 포함) 하나 올린다. 검사를 띄우지 못했으면(ap-run이 명령을 돌리기 전에
#   멈춤: 출력 디렉터리에 exit 파일이 없다) 세지 않고 exit 2. 실행 기록은 <상태 디렉터리 옆>/runs/<행>/<시각>-check-<pid>/.
#   변경을 확인한 뒤 잠금 안에서 환경 준비 → 환경 진단 → 검사 순으로 실행한다.
#   문서만 바꾼 행(--full 없음, gate-lib.bash gate_pick: 설정 "문서 검사"가 있고 "도장 확인"이 없을 때)은 준비·진단·통합 필요 없이
#   "문서 검사"(계획이 바뀌었으면 plan-lint.sh 먼저)만 돌리고, 돌릴 것이 없으면(생략) 검사 없이 통과한다.
# exit 0  통과
#      1  실패(연속 실패 1회): 수정 지시 뒤 다시
#      3  ERROR 환경 준비·진단 실패(출력 끝 5줄). check_fails는 그대로
#      10 ESCALATE 검사 출력에 "alice: 전제 없음: <이유>" 줄이 있다. check_fails는 그대로
#      12 차단기: 검사가 연속 2회 실패했다. 행을 보류-막힘(<원인>)으로 두고 abort-row.sh <행> --park, 의존하지 않는 다음 행으로
#      2  쓰는 법·설정·상태 오류(행 상태 파일·worktree 없음, worktree가 행 브랜치가 아님, 검사를 띄우지 못함 등). check_fails는 그대로
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { reason="$*"; echo "row-check: $*" >&2; exit 2; }
. "$here/aplock.sh"

root=""; state_dir=""; full=0; row=""; allow_empty=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    --full) full=1; shift ;;
    --allow-empty) allow_empty=1; shift ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) [ -z "$row" ] || die "행은 하나만 준다"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "사용: row-check.sh [--root <dir>] [--state-dir <dir>] [--full] [--allow-empty] <행>"
[ -n "$root" ] || root=.
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }
stage=check; log=""; reason="검사 설정·실행 오류"
report_failure() {
  local status=$?
  lock_release
  [ "$status" -ne 0 ] || return 0
  "$here/ap-report.sh" --root "${main_wt:-$root}" --state-dir "$state_dir" --kind gate-fail --row "$row" --stage "$stage" --exit "$status" --summary "$reason" ${log:+--evidence "$log" --body-file "$log"} || true
}
trap report_failure EXIT
state_dir=$(rs dir) || exit 2
rs exists "$row" || die "행 $row 의 상태 파일이 없다($state_dir): dispatch.sh가 만든 행만 검사한다"
wt=$(rs get "$row" worktree 2>/dev/null) || die "행 $row 에 worktree 기록이 없다"
[ -d "$wt" ] || die "행 $row 의 worktree $wt 가 없다"
branch=$(rs get "$row" branch 2>/dev/null || true)
[ -z "$branch" ] || [ "$(git -C "$wt" symbolic-ref --short -q HEAD)" = "$branch" ] || die "worktree $wt 가 행 브랜치 $branch 에 서 있지 않다"
key="검사"; [ "$full" -eq 0 ] || key="전체 검사"
# 설정은 본 worktree(대상 쪽)에서 읽는다: 행 브랜치가 고친 검사 명령으로 돌지 않게(merge-row.sh와 같다)
main_wt=$(git -C "$wt" worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
cmd=$("$here/ap-config.sh" --root "$main_wt" "$key") || exit 2
secs=$("$here/ap-config.sh" --root "$main_wt" "시간 한도") || exit 2
# 실행자가 끝났다: Claude 실행자의 점유 표지를 지운다
rs unset "$row" agent_at >/dev/null 2>&1 || true
# 변경 없음: 기준 뒤 커밋도 작업 트리 변경도 없으면 실행자가 아무것도 하지 않았다
fail_count() { # <사유>: 연속 실패를 하나 올리고 1 또는 12로 끝난다
  local n
  reason="$1"
  n=$(rs get "$row" check_fails 2>/dev/null || echo 0)
  n=$((n + 1))
  rs set "$row" check_fails="$n" || exit 2
  if [ "$n" -ge 2 ]; then
    echo "row-check: 차단기: 행 $row 의 검사가 연속 $n 회 실패했다($1). 행을 보류-막힘(<원인>)으로 두고 abort-row.sh $row --park 뒤 의존하지 않는 다음 행으로 간다" >&2
    exit 12
  fi
  echo "row-check: 행 $row 검사 실패($1, 연속 $n 회): 수정 지시(dispatch.sh $row --fix) 뒤 다시 돌린다" >&2
  exit 1
}
if [ "$allow_empty" -eq 0 ]; then
  rbase=$(rs get "$row" base 2>/dev/null || true)
  if [ -n "$rbase" ] && [ "$(git -C "$wt" rev-parse HEAD)" = "$(git -C "$wt" rev-parse "$rbase^{commit}" 2>/dev/null)" ] &&
     [ -z "$(git -C "$wt" status --porcelain)" ]; then
    echo "row-check: 행 $row 브랜치에 기준 ${rbase:0:12} 뒤 변경이 하나도 없다(커밋·작업 트리 모두): 실행자가 아무것도 하지 않았다. 실행 출력(dispatch 결과)을 보고 다시 위임한다(권한 거부면 --skip <실행자>). 저장소 밖 작업 행만 --allow-empty" >&2
    fail_count "변경 없음"
  fi
fi

. "$here/gate-lib.bash"
# 문서만 바뀐 행: 설정 "문서 검사"가 있으면 검사 대신 그것(gate_pick, 계획이 바뀌었으면 plan-lint.sh). --full이면 고르지 않는다
pick=검사
if [ "$full" -eq 0 ]; then
  pbase=$(rs get "$row" base 2>/dev/null || true)
  if [ -n "$pbase" ]; then
    pfiles=$({ git -C "$wt" -c core.quotepath=off diff --no-renames --name-only "$pbase"; git -C "$wt" -c core.quotepath=off ls-files --others --exclude-standard; } | sort -u)
    gate_pick "$main_wt" "$pfiles" || exit 2
  fi
fi

lock_take "$(dirname "$state_dir")/check.lock" 0 "row-check.sh(행 $row)" || die "검사·병합 잠금을 잡지 못했다"
out="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-check-$$"
if [ "$pick" = 생략 ]; then
  rs set "$row" check_fails=0 || exit 2
  echo "row-check: 행 $row 은 문서만 바꿨다(문서 검사: 생략): 검사를 건너뛴다"
  exit 0
fi
[ "$pick" = 검사 ] || { cmd="$pick_cmd"; echo "row-check: 행 $row 은 문서만 바꿨다: 검사 대신 문서 검사($cmd)"; }
error=""
[ "$pick" != 검사 ] || gate_environment "$main_wt" "$wt" "$out" || exit 2
if [ -n "$error" ]; then
  reason=${error%%$'\n'*}
  case "$error" in "ERROR 환경 준비"*) stage=setup; log="$out-prep/output" ;; *) stage=doctor; log="$out-doctor/output" ;; esac
  printf 'row-check: %s\n' "$error" >&2; exit 3
fi
# 통합 필요: --full 없이 불렸으면 검사 전에 묻는다(커밋 hook이 같은 판정으로 unit 도장을 거부하기 전에 전체 검사를 고른다)
if [ "$full" -eq 0 ] && [ "$pick" = 검사 ]; then
  need_cmd=$("$here/ap-config.sh" --root "$main_wt" "통합 필요" 2>/dev/null) || need_cmd=""
  if [ -n "$need_cmd" ]; then
    base=$(rs get "$row" base 2>/dev/null || true)
    [ -n "$base" ] || die "행 $row 에 base 기록이 없어 통합 필요를 물을 수 없다"
    need_err=$(mktemp); need_out=$(cd "$wt" && bash -c "${need_cmd//<기준 커밋>/$base}" 2>"$need_err"); need_rc=$?
    if [ "$need_rc" -ne 0 ]; then
      echo "row-check: 통합 필요 명령이 실패했다(exit $need_rc): 전체 검사로 돈다" >&2
      sed 's/^/    /' "$need_err" >&2
      key="전체 검사"
    elif [ -n "$need_out" ]; then
      echo "row-check: 통합 시험이 필요한 경로를 바꿨다(통합 필요): 전체 검사로 돈다"
      printf '%s\n' "$need_out" | sed 's/^/    /'
      key="전체 검사"
    fi
    rm -f "$need_err"
    [ "$key" = "검사" ] || cmd=$("$here/ap-config.sh" --root "$main_wt" "$key") || exit 2
  fi
fi

(cd "$wt" && exec "$here/ap-run.sh" --out "$out" "$secs" -- bash -c "$cmd")
rc=$?
[ -f "$out/exit" ] || die "검사를 띄우지 못했다(ap-run exit $rc, 위 출력): 연속 실패로 세지 않는다. 설정을 고친 뒤 다시 부른다"
log="$out/output"
marker=$(gate_marker "$out/output")
if [ -n "$marker" ]; then
  reason="$marker"
  printf 'row-check: ESCALATE\n%s\n' "$marker" >&2
  exit 10
fi
if [ "$rc" -eq 0 ]; then
  rs set "$row" check_fails=0 || exit 2
  echo "row-check: 행 $row 검사 통과($cmd)"
  exit 0
fi
fail_count "exit $rc, 출력 $out"
}

main "$@"; exit
