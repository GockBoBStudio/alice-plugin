#!/bin/bash
# merge-row.sh: "병합 대기" 행을 대상 브랜치에 들이는 길(F1). 손으로 하던 반영·검사·병합·확인·정리를 한 경로로 묶는다.
#   merge-row.sh [--root <dir>] [--state-dir <dir>] [--t1-approved] <행>
#     --root         저장소 안 아무 디렉터리(기본: 지금 디렉터리). 대상 브랜치는 본 worktree(첫 worktree)가 서 있는 브랜치이고,
#                    설정(ap-config.sh)도 본 worktree의 CLAUDE.md에서 읽는다
#     --state-dir    행 상태 디렉터리(기본: rowstate.sh dir). 반영 단계 검사 기록은 그 옆 runs/<행>/<시각>-merge-check/
#     --t1-approved  의도 diff가 비어 있어도 아니어도 진행한다. SKILL §1 인계철선으로 판정해 T1이 아닐 때(계획 행이 그 검사의
#                    변경을 명시함), 또는 사용자가 그 변경을 승인했을 때만 준다
# 단계(다시 부르면 끝난 단계는 건너뛴다):
#   ① 행 상태가 "병합 대기"인지, 기록(branch·worktree·head)이 git과 맞는지, 행 worktree와 본 worktree가 깨끗한지 본다.
#      "보류-*" 등 다른 상태는 거부하고 브랜치를 건드리지 않는다. "완료"인데 브랜치가 남았으면 ⑤·⑦만 한다.
#      지난 실행이 ② 도중 멈췄으면(행 worktree에 대상 쪽 MERGE_HEAD가 남음, 기록된 head가 브랜치에 오르지 못한 반영 커밋)
#      그것을 되돌리고 다시 시작한다.
#   T1 설정 "의도 diff"(<기준 커밋> 자리에 대상, 끝에 브랜치 끝)를 본 worktree에서, 곧 대상 쪽 스크립트로 돌린다. 출력이 있으면
#      exit 10: 행이 의도 검사나 검증 장치(검사 스크립트·도장·hook)를 바꿨다. 도장은 행 브랜치의 검사가 쓰므로 그 장치를 바꾼 행은
#      ②·③을 스스로 통과시킬 수 있다. 그래서 반영 검사를 돌리기 전에 멈춘다. 메인이 §1로 판정해 --t1-approved로 다시 부른다.
#      설정이 없으면 건너뛴다고 출력한다.
#   ② 대상 반영: 대상이 브랜치 끝의 조상이 아니면 행 worktree에서 git merge --no-ff --no-commit <대상> →
#      설정 "검사"를 ap-run.sh "시간 한도"로 → 검사한 트리 그대로 반영 커밋. 병합 트리가 이미 "도장 확인"을 통과하면
#      (대상 쪽 변경이 도장이 보지 않는 경로뿐이면) 검사를 다시 돌리지 않는다. "검사" 뒤에도 도장 확인이 더 높은 검사를
#      요구하면(통합 시험 경로를 건드린 행) 설정 "전체 검사"를 돌린다. 충돌·검사 실패·신호(INT·TERM·HUP)면 병합을 되돌리고
#      검사가 만든 untracked도 지운다(② 전에 행 worktree가 깨끗했으므로 그 파일은 검사가 만든 것이다).
#      반영 커밋은 commit-tree로 만들어 head 기록을 먼저 쓰고 브랜치를 그 사이 움직이지 않았을 때만(update-ref 비교) 올린다.
#      행 worktree의 hook은 행 브랜치의 코드이므로 판정은 ③이 대상 쪽 판정기로 한다.
#      실행자는 커밋·병합할 수 없으므로(E2) 이 단계를 스크립트가 맡는다.
#   ③ 설정 "도장 확인"(<커밋>·<대상> 자리)으로 브랜치 끝을 판정한다: --no-verify·cherry-pick·rebase처럼 hook을 거치지 않은 끝을
#      대상이 움직이기 전에 잡는 백스톱. 본 worktree에서 돌려 대상 쪽 판정기를 쓴다. 설정이 없으면 건너뛴다고 출력한다.
#      끝이 이미 대상에 들어 있으면(hook 없는 fast-forward 등) 판정만 돌려 통과하지 못할 때 경고한다.
#   ④ 본 worktree에서 git merge <설정 "병합", 기본 --no-ff> <판정한 끝>. 반영을 끝냈으므로 병합 트리는 판정한 트리와 같다.
#   ⑤ merge-base --is-ancestor로 브랜치(지금 끝)가 대상에 들어갔는지 확인한다.
#   ⑥ 행 상태 파일에 status=완료를 쓰고 pid를 지운다. 계획 파일의 사람용 상태는 아직 메인이 대상 브랜치에서 쓴다(02-8 전).
#   ⑦ git worktree remove(깨끗하지 않으면 git이 거부, --force 없음) 뒤 git branch -d(-D 경로 없음).
#      git은 어느 worktree에든 체크아웃된 브랜치를 지우지 않으므로 worktree를 먼저 지운다.
#      worktree remove는 .gitignore에 걸린 파일(로컬 .env, 빌드 산출물)을 묻지 않고 함께 지운다.
# 선택 설정(도장 확인·의도 diff·전체 검사·병합)은 줄이 없을 때만 건너뛴다. 줄이 있는데 읽지 못하면 exit 2.
# 끝에 계획 파일에 적을 병합 해시를 낸다. 검사가 길 수 있으므로 메인은 백그라운드로 띄우고 종료 코드로 판정한다.
# exit 0  병합·정리 끝
#      1  반영 단계 검사 실패(병합을 되돌림, ap-run 출력 경로를 냄)
#      2  거부(상태·기록·깨끗함), 도장 없음, 쓰는 법·설정 오류, "병합 안 됨: 원인 확인"(⑤·⑦), 대상 병합 실패
#      3  반영 단계 충돌(병합을 되돌림): 한 번 풀어 볼지 보류-막힘으로 둘지는 메인이 정한다
#     10  의도 diff가 비어 있지 않다(행은 병합 대기 그대로). SKILL §1로 판정: 계획 행이 명시한 변경이면 --t1-approved,
#         아니면 T1(보류-결정), 사용자가 승인하면 --t1-approved
#   128+n 신호로 멈춤(② 도중이면 병합을 되돌린 뒤)
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "merge-row: $*" >&2; exit 2; }
say() { echo "merge-row: $*"; }
command -v jq >/dev/null || die "jq가 필요하다"

root="."; state_dir=""; row=""; t1_ok=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    --t1-approved) t1_ok=1; shift ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) [ -z "$row" ] || die "행은 하나만 준다"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "사용: merge-row.sh [--root <dir>] [--state-dir <dir>] [--t1-approved] <행>"
case "$row" in */*|.*) die "행 ID가 올바르지 않다: '$row'" ;; esac

canon() { (cd "$1" 2>/dev/null && pwd -P); }
main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "git 저장소 밖이다: --root <dir>"
main_wt=$(canon "$main_wt") || die "본 worktree로 갈 수 없다"
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }
st() { rs get "$row" "$1" 2>/dev/null || true; }
cfg() { "$here/ap-config.sh" --root "$main_wt" "$@"; }
mg() { git -C "$main_wt" "$@"; }
[ -n "$state_dir" ] || state_dir=$(rs dir) || exit 2

# 선택 설정: 줄이 없으면 빈 값, 잘못 적었으면 멈춘다
opt() { cfg --optional "$1" || die "설정 \"$1\"을 읽지 못했다(위 출력): CLAUDE.md ## autopilot을 고친 뒤 다시 부른다"; }
stamp_cmd=$(opt "도장 확인") || exit 2
intent_cmd=$(opt "의도 diff") || exit 2
full_cmd=$(opt "전체 검사") || exit 2
merge_opt=$(opt "병합") || exit 2
[ -n "$merge_opt" ] || merge_opt="--no-ff"

# ① 상태·기록·깨끗함
rs exists "$row" || die "행 $row 의 상태 파일이 없다($state_dir)"
status=$(st status)
case "$status" in
  "병합 대기"|완료) ;;
  보류-*) die "행 $row 는 $status 다: 병합하지 않고 브랜치를 그대로 둔다" ;;
  *) die "행 $row 의 상태가 '$status' 다: '병합 대기'인 행만 병합한다" ;;
esac
if [ "$status" = "병합 대기" ]; then
  probs=$(rs check "$row") || die "행 상태 파일이 스키마에 맞지 않는다:
$probs"
fi
branch=$(st branch); wt=$(st worktree); head=$(st head)
[ -n "$branch" ] || die "행 $row 에 branch 기록이 없다"
target=$(mg symbolic-ref --short -q HEAD) || die "본 worktree $main_wt 가 브랜치에 서 있지 않다(대상 브랜치에 둔다)"
[ "$branch" != "$target" ] || die "행 브랜치($branch)가 대상 브랜치와 같다"
[ -z "$(mg status --porcelain --untracked-files=no)" ] || die "본 worktree $main_wt 에 커밋하지 않은 변경이 있다: 대상 브랜치를 깨끗하게 둔 뒤 부른다"
target_sha=$(mg rev-parse HEAD) || die "대상 브랜치를 읽을 수 없다"
if ! tip=$(mg rev-parse -q --verify "refs/heads/$branch"); then
  if [ "$status" = 완료 ]; then say "행 $row 는 이미 완료이고 브랜치 $branch 도 없다: 할 일 없음"; exit 0; fi
  die "행 브랜치 $branch 가 없다"
fi

# stamp_ok <커밋>: 설정 "도장 확인"을 본 worktree(대상 쪽 판정기)에서 돌린다
stamp_ok() {
  local c="${stamp_cmd//<커밋>/$1}"
  c="${c//<대상>/$target_sha}"
  (cd "$main_wt" && bash -c "$c")
}

if [ "$status" = "병합 대기" ] && ! mg merge-base --is-ancestor "$tip" "$target_sha"; then
  [ -n "$wt" ] || die "행 $row 에 worktree 기록이 없다"
  wt_c=$(canon "$wt") || die "기록된 worktree $wt 가 없다"
  [ "$wt_c" != "$main_wt" ] || die "기록된 worktree가 본 worktree다: 행은 자기 worktree에서 일한다"
  [ "$(git -C "$wt_c" symbolic-ref --short -q HEAD)" = "$branch" ] || die "worktree $wt_c 가 행 브랜치 $branch 에 서 있지 않다"
  # 지난 실행이 ② 도중 멈춘 흔적: 대상 쪽 MERGE_HEAD, 브랜치에 오르지 못한 반영 커밋을 가리키는 head 기록
  if mh=$(git -C "$wt_c" rev-parse -q --verify MERGE_HEAD); then
    mg merge-base --is-ancestor "$mh" "$target_sha" || die "행 worktree $wt_c 에 대상이 아닌 병합(MERGE_HEAD $mh)이 진행 중이다: 확인한 뒤 git merge --abort"
    git -C "$wt_c" merge --abort >/dev/null 2>&1 || git -C "$wt_c" reset -q --merge || die "지난 반영 병합을 되돌리지 못했다"
    say "① 지난 실행이 남긴 반영 병합(MERGE_HEAD ${mh:0:12})을 되돌렸다"
  fi
  if [ -n "$head" ] && [ "$tip" != "$(git -C "$wt_c" rev-parse -q --verify "$head^{commit}")" ] &&
     [ "$(git -C "$wt_c" rev-parse -q --verify "$head^1")" = "$tip" ] &&
     h2=$(git -C "$wt_c" rev-parse -q --verify "$head^2") && mg merge-base --is-ancestor "$h2" "$target_sha"; then
    rs set "$row" head="$tip" || exit 2
    say "① 지난 실행의 반영 커밋 ${head:0:12} 이 브랜치에 오르기 전에 멈췄다: head 기록을 브랜치 끝 ${tip:0:12} 으로 되돌렸다"
    head="$tip"
  fi
  [ "$tip" = "$(git -C "$wt_c" rev-parse "$head" 2>/dev/null)" ] || die "브랜치 끝($tip)이 기록된 head($head)와 다르다: 병합 대기 뒤 커밋이 생겼다. changeset.sh로 점검한 뒤 head를 다시 적는다"
  [ -z "$(git -C "$wt_c" status --porcelain)" ] || die "행 worktree $wt_c 가 깨끗하지 않다(커밋하지 않은 변경·untracked): 검사한 트리와 병합할 트리가 달라진다"

  # T1: 대상 쪽 의도 diff. 행 브랜치의 검사·hook이 도장을 쓰므로 그것을 바꾼 행은 반영 검사를 돌리기 전에 멈춘다
  if [ -n "$intent_cmd" ]; then
    c="${intent_cmd//<기준 커밋>/$target_sha}"
    if ! iout=$(cd "$main_wt" && bash -c "$c \"\$1\"" merge-row "$tip" 2>&1); then
      echo "$iout"
      die "설정 \"의도 diff\" 명령이 실패했다($c $tip)"
    fi
    if [ -n "$iout" ]; then
      echo "$iout"
      if [ "$t1_ok" -ne 1 ]; then
        echo "merge-row: 의도 diff: 행 $row 가 의도 검사·검증 장치를 바꿨다(위 출력, 대상 쪽 스크립트로 봄). 반영 검사·병합을 하지 않았다(행은 병합 대기 그대로). SKILL §1로 판정해 계획 행이 명시한 변경이거나 사용자가 승인했으면 --t1-approved로 다시 부른다" >&2
        exit 10
      fi
      say "--t1-approved: 위 의도 diff를 판정을 마친 변경으로 두고 진행한다"
    fi
  else
    say "설정 \"의도 diff\"가 없다: T1(의도 검사·검증 장치 변경) 확인을 건너뛴다"
  fi

  # ② 대상 반영
  if ! mg merge-base --is-ancestor "$target_sha" "$tip"; then
    ar_pid=""
    # abort_reflect: 반영 병합을 되돌리고 검사가 만든 untracked를 지운다(② 전에 깨끗했다)
    abort_reflect() {
      git -C "$wt_c" merge --abort >/dev/null 2>&1 || git -C "$wt_c" reset -q --merge >/dev/null 2>&1
      git -C "$wt_c" clean -fdq >/dev/null 2>&1
    }
    on_sig() {
      trap '' INT TERM HUP
      if [ -n "$ar_pid" ]; then kill -TERM "$ar_pid" 2>/dev/null; wait "$ar_pid" 2>/dev/null; fi
      abort_reflect
      echo "merge-row: ② 도중 신호를 받았다: 반영 병합을 되돌렸다" >&2
      exit "$1"
    }
    trap 'on_sig 130' INT; trap 'on_sig 143' TERM; trap 'on_sig 129' HUP
    say "② 대상 $target(${target_sha:0:12})을 행 브랜치에 반영한다"
    if ! out=$(git -C "$wt_c" merge --no-ff --no-commit "$target_sha" 2>&1); then
      abort_reflect
      echo "$out"
      echo "merge-row: ② 반영 충돌: 병합을 되돌렸다. 한 번 풀어 보거나 보류-막힘으로 둔다" >&2
      exit 3
    fi
    # probe_ok: 지금 인덱스(반영한 병합 트리)를 커밋 객체로 만들어(브랜치는 그대로) 도장 확인에 묻는다
    probe_ok() {
      local probe
      probe=$(git -C "$wt_c" commit-tree "$(git -C "$wt_c" write-tree)" -p "$tip" -p "$target_sha" -m "merge-row 판정용") || return 1
      stamp_ok "$probe"
    }
    # reflect_check <명령> <이름>: 행 worktree에서 ap-run으로 검사하고, 실패하거나 트리를 바꾸면 병합을 되돌리고 끝낸다.
    #   신호가 검사 도중에도 바로 닿도록 ap-run을 뒤에 띄우고 wait한다
    reflect_check() {
      local out_dir rc
      out_dir="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-merge-$2"
      say "② 반영한 트리를 검사한다: $1"
      (cd "$wt_c" && exec "$here/ap-run.sh" --root "$main_wt" --out "$out_dir" "시간 한도" -- bash -c "$1") &
      ar_pid=$!
      wait "$ar_pid"; rc=$?; ar_pid=""
      if [ "$rc" -ne 0 ]; then
        abort_reflect
        echo "merge-row: ② 반영한 트리의 검사가 exit $rc: 병합을 되돌렸다(출력 $out_dir)" >&2
        exit 1
      fi
      if ! git -C "$wt_c" diff --quiet || [ -n "$(git -C "$wt_c" ls-files --others --exclude-standard)" ]; then
        abort_reflect
        die "② 검사가 작업 트리를 바꿨다(검사한 트리와 커밋할 트리가 다르다): 병합을 되돌렸다"
      fi
    }
    if [ -n "$stamp_cmd" ] && probe_ok >/dev/null 2>&1; then
      say "② 반영한 트리가 이미 도장 확인을 통과한다(대상 쪽 변경이 도장이 보지 않는 경로뿐): 검사를 다시 돌리지 않는다"
    else
      check=$(cfg "검사") || { abort_reflect; exit 2; }
      reflect_check "$check" check
      if [ -n "$stamp_cmd" ] && ! probe_ok >/dev/null 2>&1; then
        if [ -z "$full_cmd" ]; then
          out=$(probe_ok 2>&1); abort_reflect; echo "$out"
          die "② 검사 뒤에도 반영한 트리가 도장 확인을 통과하지 못한다(설정 \"전체 검사\" 없음): 병합을 되돌렸다"
        fi
        say "② 도장 확인이 더 높은 검사를 요구한다: 전체 검사"
        reflect_check "$full_cmd" full-check
        if ! out=$(probe_ok 2>&1); then
          abort_reflect; echo "$out"
          die "② 전체 검사 뒤에도 반영한 트리가 도장 확인을 통과하지 못한다: 병합을 되돌렸다"
        fi
      fi
    fi
    # 반영 커밋: head 기록을 먼저 쓰고, 브랜치가 그대로일 때만 올린다. 이 사이에는 신호로 멈추지 않는다
    trap '' INT TERM HUP
    if ! new=$(git -C "$wt_c" commit-tree "$(git -C "$wt_c" write-tree)" -p "$tip" -p "$target_sha" -m "Merge $target into $branch ($row)"); then
      abort_reflect; die "② 반영 커밋 객체를 만들지 못했다: 병합을 되돌렸다"
    fi
    rs set "$row" head="$new" || { abort_reflect; exit 2; }
    if ! git -C "$wt_c" update-ref -m "merge-row: $target 반영 ($row)" "refs/heads/$branch" "$new" "$tip"; then
      rs set "$row" head="$tip"
      abort_reflect
      die "② 검사하는 동안 행 브랜치 $branch 가 움직였다: 반영을 되돌렸다(head 기록은 $tip 그대로)"
    fi
    git -C "$wt_c" merge --quit >/dev/null 2>&1 || true
    trap - INT TERM HUP
    tip="$new"
    say "② 반영 커밋 ${tip:0:12}"
  else
    say "② 대상이 움직이지 않았다: 반영 단계를 건너뛴다"
  fi

  # ③ 브랜치 끝 도장
  if [ -n "$stamp_cmd" ]; then
    if ! out=$(stamp_ok "$tip" 2>&1); then
      echo "$out"
      die "③ 브랜치 끝 ${tip:0:12} 이 도장 확인을 통과하지 못한다: 대상을 그대로 두고 멈춘다"
    fi
    say "③ 브랜치 끝 ${tip:0:12} 도장 확인 통과"
  else
    say "③ 설정 \"도장 확인\"이 없다: 브랜치 끝 판정을 건너뛴다(hook을 거치지 않은 끝을 잡지 못한다)"
  fi

  # ④ 대상 병합: 판정한 끝을 들인다
  [ "$(mg rev-parse HEAD)" = "$target_sha" ] || die "대상 브랜치가 그사이 움직였다: 다시 부른다"
  # shellcheck disable=SC2086 # 설정 값은 옵션 여러 개일 수 있다
  if ! out=$(mg merge $merge_opt -m "Merge: $row ($branch)" "$tip" 2>&1); then
    if mg rev-parse -q --verify MERGE_HEAD >/dev/null; then mg merge --abort >/dev/null 2>&1; fi
    echo "$out"
    die "④ 대상 병합이 실패했다: 대상을 그대로 두었다"
  fi
  say "④ $target 에 병합: $(mg rev-parse --short HEAD)"
elif [ "$status" = "병합 대기" ]; then
  say "브랜치 끝 ${tip:0:12} 은 이미 $target 에 들어 있다: ⑤부터"
  if [ -n "$stamp_cmd" ] && ! out=$(stamp_ok "$tip" 2>&1); then
    echo "$out"
    say "경고: 이미 $target 에 들어간 끝 ${tip:0:12} 이 도장 확인을 통과하지 못한다(hook을 거치지 않은 fast-forward 등으로 대상이 움직였다). 대상 브랜치의 검사를 확인한다"
  fi
fi

# ⑤ 병합 확인: 브랜치의 지금 끝
now=$(mg rev-parse -q --verify "refs/heads/$branch") || now=""
if [ -z "$now" ] || ! mg merge-base --is-ancestor "$now" HEAD; then
  die "병합 안 됨: 원인 확인(브랜치 $branch 의 끝 ${now:-없음}이 $target 에 들어 있지 않다. 병합 뒤 커밋이 생겼을 수 있다)"
fi
merged=$(mg rev-parse --short HEAD)

# ⑥ 행 상태
if [ "$status" != 완료 ]; then rs set "$row" status=완료 || exit 2; fi
rs unset "$row" pid pid_start >/dev/null 2>&1 || true

# ⑦ 정리: worktree 먼저(체크아웃된 브랜치는 지울 수 없다), 그다음 branch -d
if [ -n "$wt" ] && wt_c=$(canon "$wt") && [ "$wt_c" != "$main_wt" ] && mg worktree list --porcelain | grep -qxF "worktree $wt_c"; then
  if ! out=$(mg worktree remove "$wt_c" 2>&1); then
    echo "$out"
    die "worktree $wt_c 를 지우지 못했다(깨끗하지 않다): 확인한 뒤 git worktree remove, git branch -d $branch"
  fi
fi
if ! out=$(mg branch -d "$branch" 2>&1); then
  echo "$out"
  die "병합 안 됨: 원인 확인(git branch -d $branch 실패)"
fi
say "완료: $row → $target $merged(브랜치 $branch 삭제)"
echo "계획 파일: 대상 브랜치에서 행 $row 를 완료로 적는다(병합 $merged)"
exit 0
