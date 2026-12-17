#!/bin/bash
# row-check.sh [--root <dir>] [--state-dir <dir>] [--full] [--allow-empty] <행>
# 행 worktree(행 상태 파일의 worktree)에서 설정 "check"(--full이면 "full check")를 ap-run.sh "time limit"로 돌리는 한 경로.
#   검사·병합 잠금(<상태 디렉터리 옆>/check.lock, merge-row.sh와 같은 잠금) 안에서 돈다: 다른 검사·병합이 돌면 끝날 때까지 기다린다.
#   설정(검사 명령·시간 한도)은 본 worktree(대상 쪽)에서 읽는다: 행 브랜치가 고친 설정으로 돌지 않게(merge-row.sh와 같다).
#   검사 전에 행 브랜치가 기준(행 상태 base) 대비 바뀐 것이 있는지 본다. 문서만 바꿨는지·통합 필요의 <base>은 행이 바꾼 것만 보도록
#   대상 반영 뒤 기준(diff_base: 스테이징한 반영 병합의 MERGE_HEAD, 또는 merge-base(HEAD, 대상))으로 본다.
#   반영 병합이 스테이징돼 있으면 통합 필요는 HEAD 기준으로도 물어 합친다(반영 커밋이 HEAD 대비 들이는 대상 쪽 변경): 기준 뒤 커밋도, 작업 트리 변경(untracked 포함, ignore 제외)도
#   없으면 실행자가 아무것도 하지 않은 것이라 검사를 돌리지 않고 실패(exit 1, 연속 실패로 센다)다. 기존 코드로 인수가 이미 통과해도
#   통과로 넘기지 않는다. 저장소 밖 작업이라 브랜치에 변경이 없는 것이 맞는 행만 --allow-empty.
#   실행자가 끝났다는 뜻이라 Claude 실행자의 점유 표지(agent_at)를 지운다.
#   통과하면 행 상태 check_fails=0, 실패하면(시간 한도 142 포함) 하나 올린다. 검사를 띄우지 못했으면(ap-run이 명령을 돌리기 전에
#   멈춤: 출력 디렉터리에 exit 파일이 없다) 세지 않고 exit 2. 실행 기록은 <상태 디렉터리 옆>/runs/<행>/<시각>-check-<pid>/.
#   변경을 확인한 뒤 잠금 안에서 환경 준비 → 환경 진단 → 검사 순으로 실행한다.
#   문서만 바꾼 행(--full 없음, gate-lib.bash gate_pick: 설정 "docs check"가 있고 "stamp check"이 없을 때)은 준비·진단·통합 필요 없이
#   "docs check"(계획이 바뀌었으면 plan-lint.sh 먼저)만 돌리고, 돌릴 것이 없으면(생략) 검사 없이 통과한다.
# exit 0  통과
#      1  실패(연속 실패 1회): 수정 지시 뒤 다시
#      3  ERROR 환경 준비·진단 실패(출력 끝 5줄). check_fails는 그대로
#      10 ESCALATE 검사 출력에 "alice: 전제 없음: <이유>" 줄이 있다. check_fails는 그대로
#      12 차단기: 같은 문제로 두 번 실패했다(실패 항목이 직전 실패와 겹친다, fail-sig.sh) 또는 연속 실패가 상한(5)이다.
#         행을 hold-blocked(<원인>)으로 두고 abort-row.sh <행> --park, 의존하지 않는 다음 행으로. 다른 문제로 실패하면 연속 2회여도 1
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
key="check"; [ "$full" -eq 0 ] || key="full check"
# 설정은 본 worktree(대상 쪽)에서 읽는다: 행 브랜치가 고친 검사 명령으로 돌지 않게(merge-row.sh와 같다)
main_wt=$(git -C "$wt" worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
if [ "$full" -eq 1 ]; then
  # 선택 키 "full check"가 없으면 --full은 "check"로 대신 돈다(통합 시험을 따로 두지 않은 프로젝트)
  cmd=$("$here/ap-config.sh" --root "$main_wt" --optional "full check") || exit 2
  if [ -z "$cmd" ]; then
    key="check"; echo "row-check: 설정에 \"full check\"가 없어 --full을 \"check\"로 대신 돈다"
    cmd=$("$here/ap-config.sh" --root "$main_wt" "check") || exit 2
  fi
else
  cmd=$("$here/ap-config.sh" --root "$main_wt" "$key") || exit 2
fi
secs=$("$here/ap-config.sh" --root "$main_wt" "time limit") || exit 2
# 실행자가 끝났다: Claude 실행자의 점유 표지를 지운다
rs unset "$row" agent_at >/dev/null 2>&1 || true
# 변경 없음: 기준 뒤 커밋도 작업 트리 변경도 없으면 실행자가 아무것도 하지 않았다
fail_count() { # <사유> [<검사 출력>]: 연속 실패를 하나 올리고 1 또는 12로 끝난다.
  #   차단기는 같은 문제로 두 번 실패했을 때(fail-sig.sh judge: 실패 항목이 직전 실패와 겹친다) 또는 연속 실패가 상한(5)일 때 멈춘다.
  #   출력이 없으면(변경 없음·시간 한도) 사유 자체가 항목이다
  local n items sigf j jrc
  reason="$1"
  n=$(rs get "$row" check_fails 2>/dev/null || echo 0)
  n=$((n + 1))
  rs set "$row" check_fails="$n" || exit 2
  sigf="$(dirname "$state_dir")/runs/$row/check.sig"; mkdir -p "$(dirname "$sigf")"
  items=$(mktemp "${TMPDIR:-/tmp}/row-check-sig.XXXXXX") || exit 2
  if [ -n "${2:-}" ] && [ -f "$2" ]; then "$here/fail-sig.sh" check "$2" > "$items" 2>/dev/null || : > "$items"
  else printf '<%s>\n' "$1" > "$items"; fi
  j=$("$here/fail-sig.sh" judge "$sigf" "$items" "$n"); jrc=$?
  rm -f "$items"
  case "$jrc:$j" in
    12:same*) echo "row-check: 차단기: 행 $row 의 검사가 같은 문제로 다시 실패했다(연속 $n 회, 겹친 항목: ${j#same }, $1). 행을 hold-blocked(<원인>)으로 두고 abort-row.sh $row --park 뒤 의존하지 않는 다음 행으로 간다" >&2; exit 12 ;;
    12:*) echo "row-check: 차단기: 행 $row 의 검사가 매번 다른 문제로 연속 $n 회 실패했다(상한, $1). 행을 hold-blocked(<원인>)으로 두고 abort-row.sh $row --park 뒤 의존하지 않는 다음 행으로 간다" >&2; exit 12 ;;
    0:*) ;;
    *) [ "$n" -lt 2 ] || { echo "row-check: 차단기: 행 $row 의 검사가 연속 $n 회 실패했다($1, 서명 비교 실패). abort-row.sh $row --park" >&2; exit 12; } ;;
  esac
  if [ "$n" -ge 2 ]; then
    echo "row-check: 행 $row 검사 실패($1, 연속 $n 회, 직전과 다른 문제라 계속한다): 수정 지시(dispatch.sh $row --fix) 뒤 다시 돌린다" >&2
  else
    echo "row-check: 행 $row 검사 실패($1, 연속 $n 회): 수정 지시(dispatch.sh $row --fix) 뒤 다시 돌린다" >&2
  fi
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
# diff_base: 행이 바꾼 것을 볼 기준. 대상 반영 병합이 스테이징돼 있으면(pr-row.sh update) MERGE_HEAD,
#   아니면 행 base와 merge-base(HEAD, 대상)·merge-base(HEAD, origin/대상) 가운데 가장 뒤의 것(행 base의 자손일 때만).
#   대상을 반영한 뒤에도 행 base 대비 diff를 쓰면 다른 행이 대상에 들인 변경까지 이 행의 변경으로 센다
diff_base() {
  local b t c mh r
  if mh=$(git -C "$wt" rev-parse -q --verify MERGE_HEAD); then printf '%s\n' "$mh"; return 0; fi
  b=$(rs get "$row" base 2>/dev/null) || return 1
  [ -n "$b" ] || return 1
  t=$(git -C "$main_wt" symbolic-ref --short -q HEAD) || { printf '%s\n' "$b"; return 0; }
  for r in "refs/heads/$t" "refs/remotes/origin/$t"; do
    c=$(git -C "$wt" merge-base HEAD "$r" 2>/dev/null) || continue
    git -C "$wt" merge-base --is-ancestor "$b" "$c" 2>/dev/null && b="$c"
  done
  printf '%s\n' "$b"
}
# 문서만 바뀐 행: 설정 "docs check"가 있으면 검사 대신 그것(gate_pick, 계획이 바뀌었으면 plan-lint.sh). --full이면 고르지 않는다
pick=check
if [ "$full" -eq 0 ]; then
  pbase=$(diff_base || true)
  if [ -n "$pbase" ]; then
    pfiles=$({ git -C "$wt" -c core.quotepath=off diff --no-renames --name-only "$pbase"; git -C "$wt" -c core.quotepath=off ls-files --others --exclude-standard; } | sort -u)
    gate_pick "$main_wt" "$pfiles" || exit 2
  fi
fi

lock_take "$(dirname "$state_dir")/check.lock" 0 "row-check.sh(행 $row)" || die "검사·병합 잠금을 잡지 못했다"
out="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-check-$$"
if [ "$pick" = skip ]; then
  rs set "$row" check_fails=0 || exit 2
  echo "row-check: 행 $row 은 문서만 바꿨다(docs check: skip): 검사를 건너뛴다"
  exit 0
fi
[ "$pick" = check ] || { cmd="$pick_cmd"; echo "row-check: 행 $row 은 문서만 바꿨다: 검사 대신 문서 검사($cmd)"; }
error=""
[ "$pick" != check ] || gate_environment "$main_wt" "$wt" "$out" || exit 2
if [ -n "$error" ]; then
  reason=${error%%$'\n'*}
  case "$error" in "ERROR env setup"*) stage=setup; log="$out-prep/output" ;; *) stage=doctor; log="$out-doctor/output" ;; esac
  printf 'row-check: %s\n' "$error" >&2; exit 3
fi
# 통합 필요: --full 없이 불렸으면 검사 전에 묻는다(커밋 hook이 같은 판정으로 unit 도장을 거부하기 전에 전체 검사를 고른다)
if [ "$full" -eq 0 ] && [ "$pick" = check ]; then
  need_cmd=$("$here/ap-config.sh" --root "$main_wt" "needs full" 2>/dev/null) || need_cmd=""
  if [ -n "$need_cmd" ]; then
    base=$(diff_base || true)
    [ -n "$base" ] || die "행 $row 에 base 기록이 없어 통합 필요를 물을 수 없다"
    # 대상 반영 병합이 스테이징돼 있으면 두 기준을 합친다: 대상(MERGE_HEAD) 대비 행의 변경과, 반영 커밋이 HEAD 대비 들이는 변경
    #   (커밋 hook은 커밋을 HEAD와 견주므로 대상 쪽이 통합 경로를 바꿨으면 반영 커밋에 전체 검사 도장을 요구할 수 있다)
    bases="$base"
    if git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null; then bases="$base $(git -C "$wt" rev-parse HEAD)"; fi
    need_err=$(mktemp); need_out=""; need_rc=0
    for b in $bases; do
      o=$(cd "$wt" && bash -c "${need_cmd//<base>/$b}" 2>>"$need_err") || { need_rc=$?; break; }
      need_out=$(printf '%s\n%s\n' "$need_out" "$o" | sed '/^$/d' | sort -u)
    done
    if [ "$need_rc" -ne 0 ]; then
      echo "row-check: 통합 필요 명령이 실패했다(exit $need_rc): 전체 검사로 돈다" >&2
      sed 's/^/    /' "$need_err" >&2
      key="full check"
    elif [ -n "$need_out" ]; then
      echo "row-check: 통합 시험이 필요한 경로를 바꿨다(통합 필요): 전체 검사로 돈다"
      printf '%s\n' "$need_out" | sed 's/^/    /'
      key="full check"
    fi
    rm -f "$need_err"
    if [ "$key" != "check" ]; then
      # 통합 필요가 통합 시험을 요구했다: "full check"가 없으면 검사로 대신하지 않는다(통합 시험 없이 통과로 보이지 않게)
      cmd=$("$here/ap-config.sh" --root "$main_wt" --optional "$key") || exit 2
      [ -n "$cmd" ] || die "설정 \"needs full\"가 통합 시험을 요구했는데 \"full check\"가 없다: CLAUDE.md ## autopilot에 \"full check\"를 더한다(검사가 통합까지 돌면 같은 명령을 적는다)"
    fi
  fi
fi

t0=$(date +%s)
(cd "$wt" && exec "$here/ap-run.sh" --out "$out" "$secs" -- bash -c "$cmd")
rc=$?
took=$(( $(date +%s) - t0 ))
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
  echo "row-check: 행 $row 검사 통과($cmd) ${took}초"
  # 검사 시간: 과거 통과(기준선)보다 크게 늘었거나 설정 "check target"을 넘었으면 경고 한 줄(check-time.sh). 문서 검사는 세지 않는다
  if [ "$pick" = check ]; then
    target=$("$here/ap-config.sh" --root "$main_wt" --optional "check target" 2>/dev/null) || target=""
    "$here/check-time.sh" record "$(dirname "$state_dir")/check-times.tsv" "$key" "$took" "$row" ${target:+--target "$target"} |
      sed 's/^/row-check: /' || true
  fi
  exit 0
fi
if [ "$rc" -eq 142 ]; then fail_count "time limit"; fi
fail_count "exit $rc, 출력 $out" "$out/output"
}

main "$@"; exit
