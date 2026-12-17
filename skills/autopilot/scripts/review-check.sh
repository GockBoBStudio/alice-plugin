#!/bin/bash
# review-check.sh [--root <dir>] [--state-dir <dir>] <행>
# 검수의 기계 게이트 로컬 어댑터(환경 1: autopilot). 행 상태·잠금·미리보기 worktree를 맡고 게이트는 review-gates.sh(환경 공통 코어)가 돈다. 행 브랜치 끝을 대상 브랜치 끝과 합친 병합 미리보기를 임시 worktree에 만들고
#   그 안에서 게이트를 돌려 판정 초안(review/verdict.md 형식)을 쓴다. 판정값은 비워 둔다: 검수자가 읽고 verdict.sh finalize로 확정한다.
#   행 worktree·행 브랜치·대상 브랜치는 건드리지 않는다(임시 worktree는 끝날 때 지운다).
# 순서
#   1. 행 상태(worktree·branch·base)와 행 worktree가 깨끗한지(커밋한 끝을 검수한다) 본다. 끝 = 행 브랜치 ref.
#   2. 검사·병합 잠금(<상태 디렉터리 옆>/check.lock, row-check.sh·merge-row.sh와 같은 잠금) 안에서 돈다.
#   3. 미리보기: mktemp -d 아래 git worktree add --detach <tip>. 대상이 끝의 조상이 아니면 git merge --no-ff --no-commit <target>
#      (충돌이면 gates.merge=conflict로 게이트 실패). preview_tree = 그 인덱스의 트리.
#   4. 설정 "env setup" → "env doctor"(각각 있으면) → "check"(설정 "needs full"가 대상과의 병합 기준에 비해 출력을 내면 "full check") →
#      행 인수가 명령이면 그 명령(ap-status.sh --accept-cmd, 대상 계획 파일). 모두 ap-run.sh "time limit"로 미리보기에서 돈다.
#      설정은 본 worktree(대상 쪽)에서 읽는다(행 브랜치가 고친 검사로 돌지 않게).
#   5. changeset.sh --head <tip> --base <대상과 끝의 병합 기준>: 영역 밖·다른 행 겹침·T1 후보·의도 diff(대상 쪽 스크립트).
#   6. 초안 <상태 디렉터리 옆>/verdicts/<행>/<시각>-<pid>.json을 쓰고 경로를 마지막 줄에 낸다. 실행 기록은 runs/<행>/<시각>-review-*/.
# exit 0  게이트 통과, 판단할 항목 없음
#      1  게이트 실패(충돌·검사·인수): 검수자는 FAIL로 확정한다
#      10 전제 없음(초안 prerequisite, ESCALATE) 또는 게이트는 통과했지만 판단할 항목(changeset needs_judgment: T1 후보·의도 diff·영역 밖·겹침)이 있다
#      3  게이트를 돌리지 못했다(준비·진단 실패·검사를 띄우지 못함·changeset 오류): 초안의 error에 사유. 검수자는 ERROR로 확정한다
#      2  쓰는 법·상태 오류(행 상태·worktree·브랜치 없음, 행 worktree가 깨끗하지 않음, 행이 대상 계획에 없음). 초안을 쓰지 않는다
main() {
set -u
shopt -u patsub_replacement 2>/dev/null || true
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "review-check: $*" >&2; exit 2; }
say() { echo "review-check: $*"; }
command -v jq >/dev/null || die "jq가 필요하다"

root="."; state_dir=""; row=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) [ -z "$row" ] || die "행은 하나만 준다"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "사용: review-check.sh [--root <dir>] [--state-dir <dir>] <행>"
case "$row" in */*|.*|*[[:space:]]*|*[[:cntrl:]]*) die "행 ID가 올바르지 않다: '$row'" ;; esac

main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "git 저장소 밖이다: --root <dir>"
main_wt=$(cd "$main_wt" && pwd -P) || die "본 worktree로 갈 수 없다"
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }
cfg() { "$here/ap-config.sh" --root "$main_wt" "$@"; }
mg() { git -C "$main_wt" "$@"; }
[ -n "$state_dir" ] || state_dir=$(rs dir) || exit 2
state_dir=$(mkdir -p "$state_dir" && cd "$state_dir" && pwd -P) || die "상태 디렉터리 $state_dir 를 쓸 수 없다"

# 1. 행 상태와 끝
rs exists "$row" || die "행 $row 의 상태 파일이 없다($state_dir)"
branch=$(rs get "$row" branch 2>/dev/null) || die "행 $row 에 branch 기록이 없다"
wt=$(rs get "$row" worktree 2>/dev/null) || die "행 $row 에 worktree 기록이 없다"
[ -d "$wt" ] || die "행 $row 의 worktree $wt 가 없다"
[ -z "$(git -C "$wt" status --porcelain)" ] || die "행 worktree $wt 가 깨끗하지 않다: 검수는 커밋한 끝을 본다(통과한 트리를 커밋한 뒤 부른다)"
tip=$(mg rev-parse -q --verify "refs/heads/$branch") || die "행 브랜치 $branch 가 없다"
target=$(mg symbolic-ref --short -q HEAD) || die "본 worktree가 브랜치에 서 있지 않다(대상 브랜치에 둔다)"
target_sha=$(mg rev-parse HEAD)
"$here/ap-status.sh" --root "$main_wt" --accept-kind "$row" >/dev/null || die "행 $row 이 대상 계획 파일에 열린 행 줄로 없다"
cfg "check" >/dev/null || exit 2

# 2. 잠금, 3. 미리보기
. "$here/aplock.sh"
pv=""
cleanup() {
  if [ -n "$pv" ]; then
    mg worktree remove --force "$pv/t" >/dev/null 2>&1 || true
    rm -rf "$pv"; mg worktree prune >/dev/null 2>&1 || true
  fi
  lock_release
}
trap cleanup EXIT
trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
lock_take "$(dirname "$state_dir")/check.lock" 0 "review-check.sh(행 $row)" || die "검사·병합 잠금을 잡지 못했다"
stamp=$(date -u +%Y%m%dT%H%M%SZ)
runs="$(dirname "$state_dir")/runs/$row"
vdir="$(dirname "$state_dir")/verdicts/$row"
mkdir -p "$vdir" || die "$vdir 를 만들 수 없다"
pv=$(mktemp -d "${TMPDIR:-/tmp}/ap-review.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
mg worktree add -q --detach "$pv/t" "$tip" >/dev/null 2>&1 || die "미리보기 worktree를 만들지 못했다"
p="$pv/t"
merge=ff
if ! mg merge-base --is-ancestor "$target_sha" "$tip"; then
  if git -C "$p" merge -q --no-ff --no-commit "$target_sha" >/dev/null 2>&1; then merge=clean
  else merge=conflict; git -C "$p" merge --abort >/dev/null 2>&1 || true
  fi
fi

# 4~6. 게이트 코어(review-gates.sh)를 미리보기에서 돌린다. 설정은 본 worktree(대상 쪽)에서 읽는다
rc=0
"$here/review-gates.sh" --dir "$p" --config-root "$main_wt" --head "$tip" --base "$target_sha" --target "$target" \
  --merge "$merge" --row "$row" --state-dir "$state_dir" --runs "$runs" --out "$vdir/$stamp-$$.json" || rc=$?
exit "$rc"
}

main "$@"; exit
