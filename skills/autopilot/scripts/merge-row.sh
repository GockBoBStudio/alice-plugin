#!/bin/bash
# merge-row.sh: "merge-pending" 행을 대상 브랜치에 들이는 길(F1). 손으로 하던 반영·검사·병합·확인·정리를 한 경로로 묶는다.
#   merge-row.sh [--root <dir>] [--state-dir <dir>] [--t1-approved] <행>
#     --root         저장소 안 아무 디렉터리(기본: 지금 디렉터리). 대상 브랜치는 본 worktree(첫 worktree)가 서 있는 브랜치이고,
#                    설정(ap-config.sh)도 본 worktree의 CLAUDE.md에서 읽는다
#     --state-dir    행 상태 디렉터리(기본: rowstate.sh dir). 반영 단계 검사 기록은 그 옆 runs/<행>/<시각>-merge-check/
#     --t1-approved  대상 커밋의 계획 행 아래에 사용자 승인 줄이 있어야 의도 diff를 통과한다.
# 단계(다시 부르면 끝난 단계는 건너뛴다):
#   잠금: 검사·병합 잠금(<상태 디렉터리 옆>/check.lock, row-check.sh와 같은 잠금)을 잡고 끝까지 쥔다. 다른 검사·병합이 돌면 기다린다.
#   ① 행 상태가 "merge-pending"인지, 기록(branch·worktree·head)이 git과 맞는지, 행 worktree와 본 worktree가 깨끗한지 본다.
#      끝이 이미 대상에 들어 있으면: 이 행의 Row: 트레일러를 단 병합 커밋이 끝을 부모로 두면 지난 실행이 ④ 뒤 멈춘 것이라 ⑤부터.
#      끝이 기준 커밋 그대로면(저장소 밖 작업처럼 행 브랜치에 커밋이 없다) 검수 판정을 먼저 본 뒤 행 worktree에서 빈 커밋 하나를 얹어 같은 병합 길(관문·
#      ②~④, 병합 커밋이 상태 기록을 담는다)로 들인다. 그 밖(merge-row 병합 없이 들어간 끝: hook 없는 fast-forward 등)은 거부한다.
#      검수: 대상과 끝의 병합 기준에서 끝까지 바뀐 파일을 코드·시험·문서로 나눠 설정 "review levels"(없으면 code=2 test=1 docs=0)의 가장
#      높은 요구가 0보다 크면 행 상태 verdict가 이 행의 확정 PASS 판정(verdict.sh, 형식은 skills/review/verdict.md)이어야 한다. 0이면
#      판정 없이 병합한다(문서만 바꾼 행). 바뀐 파일이 없으면 가장 높은 요구. 바뀐 파일은 이름 바꾸기를 따로 보지 않는다
#      (--no-renames: 옮긴 파일은 옛 이름과 새 이름 둘 다). 판정의 tree(검수한 끝의 트리)가 끝(대상 반영 커밋이면 그 첫 부모 쪽 행 끝)의
#      트리와 같아야 한다: 판정 뒤 바뀐 끝, 재위임 전 시도의 판정(begin이 지운다)은 세지 않는다. 종류는 change-kind.sh(분류 정본)가
#      정하고 계획은 문서 강도로 센다.
#      "hold-*" 등 다른 상태는 거부하고 브랜치를 건드리지 않는다. "done"인데 브랜치가 남았으면 ⑤·⑦만 한다.
#      지난 실행이 ② 도중 멈췄으면(행 worktree에 대상 쪽 MERGE_HEAD가 남음, 기록된 head가 브랜치에 오르지 못한 반영 커밋)
#      그것을 되돌리고 다시 시작한다. 지난 실행이 ④ 도중 멈춰 본 worktree에 이 행 브랜치 쪽 MERGE_HEAD가 남았으면 그 병합만
#      git merge --abort로 되돌리고(기록한 계획 파일은 stage해 함께), 그 밖에 남은 변경은 지우지 않아 깨끗함 확인에서 멈춘다.
#   T1 설정 "intent diff"(<base> 자리에 대상, 끝에 브랜치 끝)를 본 worktree에서, 곧 대상 쪽 스크립트로 돌린다. 출력이 있으면
#      exit 10: 행이 의도 검사나 검증 장치(검사 스크립트·도장·hook)를 바꿨다. 도장은 행 브랜치의 검사가 쓰므로 그 장치를 바꾼 행은
#      ②·③을 스스로 통과시킬 수 있다. 그래서 반영 검사를 돌리기 전에 멈춘다. 사용자가 대상에 승인 줄을 커밋하면 --t1-approved로 다시 부른다.
#      설정이 없으면 건너뛴다고 출력한다.
#   ② 대상 반영: 대상이 브랜치 끝의 조상이 아니면 행 worktree에서 git merge --no-ff --no-commit <target> →
#      환경 준비 → 환경 진단(각각 있으면) → 설정 "check"를 ap-run.sh "time limit"로 → 검사한 트리 그대로 반영 커밋. 병합 트리가 검수 판정의 preview_tree와 같으면(판정 뒤
#      대상이 그대로: 검수가 그 트리에서 검사·인수를 통과했다) 검사를 다시 돌리지 않는다. 다르면(판정 뒤 대상이 움직였다) 검사 뒤
#      행 인수가 명령이면(대상 계획 파일) 그 명령도 반영한 트리에서 다시 돌린다. 병합 트리가 이미 "stamp check"을 통과하면
#      (대상 쪽 변경이 도장이 보지 않는 경로뿐이면) 검사를 다시 돌리지 않는다. "check" 뒤에도 도장 확인이 더 높은 검사를
#      요구하면(통합 시험 경로를 건드린 행) 설정 "full check"를 돌린다. 행이 문서만 바꿨으면(대상...끝, gate-lib.bash gate_pick)
#      준비·진단·검사 대신 "docs check"(계획이 바뀌었으면 plan-lint.sh 먼저)를 돌리거나 생략한다. 충돌·검사 실패·신호(INT·TERM·HUP)면 병합을 되돌리고
#      검사가 만든 untracked도 지운다(② 전에 행 worktree가 깨끗했으므로 그 파일은 검사가 만든 것이다).
#      반영 커밋은 commit-tree로 만들어 head 기록을 먼저 쓰고 브랜치를 그 사이 움직이지 않았을 때만(update-ref 비교) 올린다.
#      행 worktree의 hook은 행 브랜치의 코드이므로 판정은 ③이 대상 쪽 판정기로 한다.
#      실행자는 커밋·병합할 수 없으므로(E2) 이 단계를 스크립트가 맡는다.
#   ③ 대상..끝의 커밋에 Row: 트레일러가 있으면 거부한다(행은 ④의 병합 커밋이 끝낸다, --no-verify 커밋도 잡는다).
#      설정 "stamp check"(<commit>·<target> 자리)으로 브랜치 끝을 판정한다: --no-verify·cherry-pick·rebase처럼 hook을 거치지 않은 끝을
#      대상이 움직이기 전에 잡는 백스톱. 본 worktree에서 돌려 대상 쪽 판정기를 쓴다. 설정이 없으면 건너뛴다고 출력한다.
#   ④ 병합 직전에 본 worktree가 깨끗한지 다시 보고(②·③이 도는 동안 바뀌었을 수 있다), 본 worktree에서
#      git merge <설정 "merge", 기본 --no-ff> --no-commit <판정한 끝>. 반영을 끝냈으므로 병합 트리는 판정한 트리와 같다.
#      그 병합 트리를 스냅숏으로 잡는다. 설정 "record status"(<row>·<trailers>·<tip> 자리)이 있으면 병합 트리에서 ap-run.sh "time limit"로
#      돌린다: 계획 파일에 행 완료를 쓰고(NatCrit은 행 줄 삭제와 인수 판정) <trailers> 파일에 "키: 값" 줄을 남긴다. 계획 파일
#      (설정 "plan files" glob)만 stage하고, HEAD·MERGE_HEAD가 그대로인지, 스냅숏과 다른 경로가 계획 파일 안뿐인지, 새 untracked가
#      없는지, 그 트리가 여전히 "stamp check"을 통과하는지 본다. 메시지는 "Merge: <행> (<브랜치>)"와 트레일러 Row: <행>,
#      기록 명령의 트레일러를 담는다.
#      설정 "shrink baselines"(<경로 glob …>: <명령>)가 있으면 기록 뒤 병합 트리에서 그 명령을 ap-run.sh "time limit"로 돌린다(병합마다,
#      줄어든 것이 없어도). 선언한 경로만 stage해 같은 병합 커밋에 넣고, 명령 실패·기록 뒤 트리와 선언 밖 경로가 다름·새 untracked면
#      병합하지 않는다. 도장 확인은 기록·축소를 마친 트리로 한 번 한다(축소한 트리의 도장은 명령이 맞춘다).
#      설정이 없으면 Row 트레일러를 담은 병합 커밋을 만들고 계획 파일은 메인이 쓴다.
#      어느 쪽이든 커밋 직전에 git hook run --ignore-missing pre-merge-commit을 부르고(git commit은 병합을 끝낼 때 그 hook을
#      부르지 않는다. git hook run이 없는 git이면 시작할 때 exit 2), git commit이 pre-commit·commit-msg hook을 부른다.
#      되돌림은 이 실행이 만든 병합 상태만(git merge --abort, 기록한 계획 파일 포함): 계획 파일 밖의 변경은 누구의 것인지 가를 수
#      없으므로 지우지 않고 보고한다. HEAD나 MERGE_HEAD가 이 실행의 것이 아니면 되돌리지 않고 exit 2(수동 확인).
#      기록·축소 실패·경로 대조·도장 불일치·hook 거부면 되돌리고 exit 4, 신호면 되돌리고 128+n. 커밋하는 동안 받은 신호는 커밋이 끝난 뒤
#      판정한다: 병합 커밋이 만들어졌으면 되감지 않고 128+n(다시 부르면 ⑤부터).
#   ⑤ merge-base --is-ancestor로 브랜치(지금 끝)가 대상에 들어갔는지 확인한다.
#   ⑥ 행 상태 파일에 status=완료를 쓰고 pid를 지운다.
#   ⑦ git worktree remove(깨끗하지 않으면 git이 거부, --force 없음) 뒤 git branch -d(-D 경로 없음).
#      git은 어느 worktree에든 체크아웃된 브랜치를 지우지 않으므로 worktree를 먼저 지운다.
#      worktree remove는 .gitignore에 걸린 파일(로컬 .env, 빌드 산출물)을 묻지 않고 함께 지운다.
# 선택 설정(도장 확인·의도 diff·전체 검사·병합·상태 기록·기준선 축소)은 줄이 없을 때만 건너뛴다. 줄이 있는데 읽지 못하면 exit 2.
# 끝에 병합 해시를 낸다(상태 기록이 없으면 계획 파일에 적을 해시). 검사가 길 수 있으므로 메인은 백그라운드로 띄우고 종료 코드로 판정한다.
# exit 0  병합·정리 끝
#      1  반영 단계 검사 실패(병합을 되돌림, ap-run 출력 경로를 냄)
#      2  거부(설정 "review env"이 github-pr(PR 모드는 pr-row.sh), 상태·기록·깨끗함·검수 판정 없음·PASS 아님·판정한 트리와 다름·행 브랜치 커밋의 Row 트레일러), 도장 없음, 쓰는 법·설정 오류, git hook run 없음,
#         "병합 안 됨: 원인 확인"(⑤·⑦), 대상 병합 실패, ④를 되돌릴 수 없음(HEAD·MERGE_HEAD가 이 실행의 것이 아님: 수동 확인)
#      3  반영 단계 충돌(병합을 되돌림): 한 번 풀어 볼지 hold-blocked으로 둘지는 메인이 정한다
#      4  ④ 상태 기록·기준선 축소 실패(기록·축소 명령 실패·선언 밖 변경·트레일러 형식·계획 파일 밖 변경·새 untracked·병합 상태 바뀜·기록 뒤 도장 불일치·
#         pre-merge-commit·병합 커밋 hook 거부): 병합을 되돌림(계획 파일 밖 변경은 남기고 보고), 대상 그대로,
#         행은 merge-pending. 출력이 "④ 사용자 승인 필요"면 행을 hold-decision으로 두고 사용자에게 묻는다(승인 줄은 사용자가 쓴다).
#         그 밖에 인수가 통과하지 않으면 행 worktree로 돌려 고친다. 설정·기록 명령 탓이면 고친 뒤 다시 부른다
#      5  ERROR 반영 뒤 환경 준비·진단 실패(병합을 되돌림)
#     10  의도 diff에 --t1-approved가 없거나 T1·비가역 변경에 대상 계획의 사용자 승인 줄이 없다(행은 merge-pending 그대로)
#     11  ESCALATE 반영 검사·인수에 전제 없음 표지(병합을 되돌림)
#   128+n 신호로 멈춤(② 도중이면 병합을 되돌린 뒤)
main() {
set -u
# bash 5.2의 patsub_replacement는 ${v//pat/rep}의 rep 안 &를 매치로 바꾼다: 설정 자리표시 치환 값을 그대로 넣게 끈다(3.2에는 없다)
shopt -u patsub_replacement 2>/dev/null || true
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
# 행 ID는 파일 이름(rowstate)과 트레일러 값(Row:)이 된다: 경로 문자·공백·제어 문자를 못 가진다. 프로젝트의 ID 문법은
#   그 프로젝트의 commit-msg hook이 병합 커밋에서 본다
case "$row" in */*|.*|*[[:space:]]*|*[[:cntrl:]]*) die "행 ID가 올바르지 않다: '$row'" ;; esac

canon() { (cd "$1" 2>/dev/null && pwd -P); }
main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "git 저장소 밖이다: --root <dir>"
main_wt=$(canon "$main_wt") || die "본 worktree로 갈 수 없다"
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }
st() { rs get "$row" "$1" 2>/dev/null || true; }
cfg() { "$here/ap-config.sh" --root "$main_wt" "$@"; }
mg() { git -C "$main_wt" "$@"; }
[ -n "$state_dir" ] || state_dir=$(rs dir) || exit 2
. "$here/aplock.sh"
trap lock_release EXIT
lock_take "$(dirname "$state_dir")/check.lock" 0 "merge-row.sh(행 $row)" || die "검사·병합 잠금을 잡지 못했다"

# 선택 설정: 줄이 없으면 빈 값, 잘못 적었으면 멈춘다
opt() { cfg --optional "$1" || die "설정 \"$1\"을 읽지 못했다(위 출력): CLAUDE.md ## autopilot을 고친 뒤 다시 부른다"; }
# PR 모드: 병합은 PR 검수 job(또는 사람)이 GitHub에서 한다. 로컬 대상 브랜치에 들이면 원격과 갈라진다
[ "$(opt "review env")" != github-pr ] || die "설정 \"review env\"이 github-pr이다: 로컬 병합을 하지 않는다. pr-row.sh submit <행>으로 PR을 낸다(SKILL §3b)"
stamp_cmd=$(opt "stamp check") || exit 2
intent_cmd=$(opt "intent diff") || exit 2
full_cmd=$(opt "full check") || exit 2
merge_opt=$(opt "merge") || exit 2
[ -n "$merge_opt" ] || merge_opt="--no-ff"
record_cmd=$(opt "record status") || exit 2
shrink_cfg=$(opt "shrink baselines") || exit 2
shrink_cmd=""; shrink_in=(); shrink_out=()
if [ -n "$shrink_cfg" ]; then
  shrink_cmd="${shrink_cfg#*: }"
  read -r -a shrink_globs <<< "${shrink_cfg%%: *}"
  for g in "${shrink_globs[@]}"; do shrink_in+=(":(glob)$g"); shrink_out+=(":(exclude,glob)$g"); done
fi
recorded=0
# 상태 기록이 쓸 수 있는 경로: 설정 "plan files"의 glob(git pathspec). 기록 뒤 그 밖이 바뀌었으면 병합하지 않는다
plan_in=(); plan_out=()
if [ -n "$record_cmd" ]; then
  plan_glob=$(cfg "plan files") || exit 2
  read -r -a plan_globs <<< "$plan_glob"
  for g in "${plan_globs[@]}"; do plan_in+=(":(glob)$g"); plan_out+=(":(exclude,glob)$g"); done
fi
# own_in: 이 실행이 병합 트리에 쓸 수 있는 경로(계획 파일·기준선 축소). 되돌릴 때 stage해 merge --abort가 함께 되돌린다
own_in=(${plan_in[@]+"${plan_in[@]}"} ${shrink_in[@]+"${shrink_in[@]}"})
own_out=(${plan_out[@]+"${plan_out[@]}"} ${shrink_out[@]+"${shrink_out[@]}"})
stage_own() { [ "${#own_in[@]}" -eq 0 ] || mg add -u -- "${own_in[@]}"; }
# ④는 병합 커밋 앞에 pre-merge-commit hook을 git hook run으로 부른다(git 2.36 이상)
mg hook run -h 2>&1 | grep -q -e '--ignore-missing' || die "이 git은 'git hook run --ignore-missing'을 지원하지 않는다(git 2.36 이상): 병합 커밋 전에 pre-merge-commit hook을 부를 수 없어 병합하지 않는다"
for k in "record status:$record_cmd" "shrink baselines:$shrink_cmd"; do
  [ -n "${k#*:}" ] || continue
  case " $merge_opt " in
    *" --no-ff "*) ;;
    *) die "설정 \"${k%%:*}\" 값은 병합 커밋에 쓴다: 설정 \"merge\"에 --no-ff가 있어야 한다(지금 '$merge_opt')" ;;
  esac
done

# ① 상태·기록·깨끗함
rs exists "$row" || die "행 $row 의 상태 파일이 없다($state_dir)"
status=$(st status)
case "$status" in
  "merge-pending"|done) ;;
  hold-*) die "행 $row 는 $status 다: 병합하지 않고 브랜치를 그대로 둔다" ;;
  *) die "행 $row 의 상태가 '$status' 다: 'merge-pending'인 행만 병합한다" ;;
esac
if [ "$status" = "merge-pending" ]; then
  probs=$(rs check "$row") || die "행 상태 파일이 스키마에 맞지 않는다:
$probs"
fi
branch=$(st branch); wt=$(st worktree); head=$(st head)
[ -n "$branch" ] || die "행 $row 에 branch 기록이 없다"
target=$(mg symbolic-ref --short -q HEAD) || die "본 worktree $main_wt 가 브랜치에 서 있지 않다(대상 브랜치에 둔다)"
[ "$branch" != "$target" ] || die "행 브랜치($branch)가 대상 브랜치와 같다"
# 지난 실행이 ④ 도중 멈춘 흔적: 본 worktree에 이 행 브랜치 쪽 MERGE_HEAD
if mh=$(mg rev-parse -q --verify MERGE_HEAD); then
  if bt=$(mg rev-parse -q --verify "refs/heads/$branch") && mg merge-base --is-ancestor "$mh" "$bt"; then
    # 그 실행이 만든 병합 상태만 되돌린다: 기록·축소 명령이 쓴 경로는 stage해 merge --abort가 함께 되돌리고,
    #   그 밖의 변경은 누구의 것인지 가를 수 없으므로 남긴다(아래 깨끗함 확인이 멈춘다)
    stage_own >/dev/null 2>&1
    mg merge --abort || die "본 worktree의 지난 대상 병합을 git merge --abort로 되돌리지 못했다: git status로 확인한다"
    say "① 지난 실행이 본 worktree에 남긴 대상 병합(MERGE_HEAD ${mh:0:12})을 되돌렸다"
  else
    die "본 worktree $main_wt 에 이 행 브랜치가 아닌 병합(MERGE_HEAD $mh)이 진행 중이다: 확인한 뒤 git merge --abort"
  fi
fi
[ -z "$(mg status --porcelain --untracked-files=no)" ] || die "본 worktree $main_wt 에 커밋하지 않은 변경이 있다: 대상 브랜치를 깨끗하게 둔 뒤 부른다"
target_sha=$(mg rev-parse HEAD) || die "대상 브랜치를 읽을 수 없다"
if ! tip=$(mg rev-parse -q --verify "refs/heads/$branch"); then
  if [ "$status" = done ]; then say "행 $row 는 이미 완료이고 브랜치 $branch 도 없다: 할 일 없음"; exit 0; fi
  die "행 브랜치 $branch 가 없다"
fi

# gates <tip>: 병합 전 검수 판정 확인. 거부면 die. 끝의 변경을 만들기 전에(빈 행의 빈 커밋 포함) 부른다.
#   요구가 있으면 verdict_f에 판정 파일을 남긴다(② 반영이 검수 미리보기 트리와 대조한다)
verdict_f=""
gates() {
  # ① 검수 요구: 바뀐 파일 종류의 가장 높은 요구(리뷰 강도). 0보다 크면 확정 PASS 판정이 있어야 한다
  levels=$(opt "review levels") || exit 2
  [ -n "$levels" ] || levels="code=2 test=1 docs=0"
  level_of() { local t; for t in $levels; do [ "${t%%=*}" != "$1" ] || { echo "${t#*=}"; return; }; done; echo 0; }
  # change-kind.sh classifies paths using target-side settings. Plans use the documentation review level.
  local kinds
  kinds=$(mg diff --no-renames --name-only "$target_sha...$1" | "$here/change-kind.sh" --root "$main_wt") || die "change-kind.sh가 바뀐 파일을 나누지 못했다"
  need=0; need_why=""; nfiles=0
  while IFS=$'\t' read -r k f; do
    [ -n "$f" ] || continue
    nfiles=$((nfiles + 1))
    [ "$k" != plan ] || k=docs
    case "$k" in docs) n=$(level_of docs) ;; test) n=$(level_of test) ;; code) n=$(level_of code) ;; esac
    if [ "$n" -gt "$need" ]; then need="$n"; need_why="$k $f"; fi
  done <<< "$kinds"
  if [ "$nfiles" -eq 0 ]; then
    for t in $levels; do [ "${t#*=}" -le "$need" ] || need="${t#*=}"; done
    need_why="none (rows without repository changes require the highest review level)"
  fi
  # 검수 판정(verdict.sh가 확정): 요구가 0보다 크면 행 상태 verdict가 이 행의 확정 PASS여야 한다. 0이면(문서만 바꾼 행) 판정 없이 병합한다
  #   판정은 그것을 낸 끝의 트리에 묶인다: 병합할 끝의 트리와 다르면 검수하지 않은 변경이 있다.
  #   끝이 대상 반영 커밋(둘째 부모가 대상에 든 병합: ②가 만든 것)이면 그 첫 부모 쪽으로 내려가 행 자신의 끝과 대조한다
  if [ "$need" -gt 0 ]; then
    local rt c="$1" vv
    verdict_f=$(st verdict)
    [ -n "$verdict_f" ] || die "A review verdict is required (changed files: $need_why, review levels '$levels'). Run review-check.sh $row, then verdict.sh finalize <draft> PASS --review <reviewer JSON>"
    [ -f "$verdict_f" ] || die "행 $row 의 판정 파일 $verdict_f 가 없다: 다시 검수한다(review-check.sh → verdict.sh)"
    vv=$(jq -r --arg r "$row" 'if .final == true and .row == $r then (.value // "없음") else "확정 판정 아님" end' "$verdict_f" 2>/dev/null) || vv="읽을 수 없음"
    [ "$vv" = PASS ] || die "행 $row 의 검수 판정이 PASS가 아니다($vv, $verdict_f): 판정값대로 처리한다(FAIL은 재작업, ESCALATE는 hold-decision, ERROR는 검수 다시)"
    jq -e '(.reversible | type == "boolean") and (.evidence | type == "string" and test("\\S"))' "$verdict_f" >/dev/null ||
      die "행 $row 의 PASS에 검수자 가역성·근거가 없다: 다시 검수한다"
    rt=$(jq -r '.tree // ""' "$verdict_f")
    while [ -z "$rt" ] || [ "$rt" != "$(mg rev-parse "$c^{tree}")" ]; do
      if [ -n "$rt" ] && p2=$(mg rev-parse -q --verify "$c^2") && mg merge-base --is-ancestor "$p2" "$target_sha"; then c=$(mg rev-parse "$c^1"); continue; fi
      die "판정한 트리(${rt:-기록 없음})가 병합할 끝 ${1:0:12} 의 트리와 다르다: 판정 뒤 바뀐 끝을 다시 검수한다(review-check.sh $row → verdict.sh finalize)"
    done
  fi
}

# 끝이 이미 대상에 들어 있는 merge-pending 행: 지난 실행의 ④ 병합 커밋이 있으면 ⑤부터, 끝이 기준 그대로(빈 행)면 빈 커밋을 얹어
#   같은 병합 길로, 그 밖은 거부한다
resume=0
if [ "$status" = "merge-pending" ] && mg merge-base --is-ancestor "$tip" "$target_sha"; then
  for c in $(mg rev-list --merges --ancestry-path "$tip..HEAD"); do
    if [ "$(mg log -1 --format='%(trailers:key=Row,valueonly)' "$c" | head -n 1)" = "$row" ] && mg rev-list --parents -1 "$c" | tr ' ' '\n' | sed 1d | grep -qxF "$tip"; then
      resume=1; break
    fi
  done
  if [ "$resume" -eq 0 ]; then
    base_c=$(mg rev-parse -q --verify "$(st base)^{commit}") || base_c=""
    [ -n "$base_c" ] && [ "$tip" = "$base_c" ] || die "브랜치 끝 ${tip:0:12} 이 merge-row.sh의 병합 커밋(Row: $row) 없이 이미 $target 에 들어 있다(hook 없는 fast-forward 등): 검수 관문과 상태 기록을 거치지 않은 병합이다. 대상 브랜치를 확인한다"
    [ -n "$wt" ] || die "행 $row 에 worktree 기록이 없다"
    wt_c=$(canon "$wt") || die "기록된 worktree $wt 가 없다"
    [ "$wt_c" != "$main_wt" ] || die "기록된 worktree가 본 worktree다: 행은 자기 worktree에서 일한다"
    [ "$(git -C "$wt_c" symbolic-ref --short -q HEAD)" = "$branch" ] || die "worktree $wt_c 가 행 브랜치 $branch 에 서 있지 않다"
    [ "$(git -C "$wt_c" rev-parse HEAD)" = "$tip" ] && [ "$(git -C "$wt_c" rev-parse -q --verify "$head^{commit}")" = "$tip" ] || die "브랜치 끝($tip)이 기록된 head($head)와 다르다"
    [ -z "$(git -C "$wt_c" status --porcelain)" ] || die "행 worktree $wt_c 가 깨끗하지 않다: 빈 행(브랜치 끝 = 기준 커밋)인데 커밋하지 않은 변경이 있다"
    gates "$tip"
    git -C "$wt_c" commit -q --allow-empty -m "행 $row: 저장소 변경 없음(저장소 밖 작업)" || die "행 worktree에 빈 커밋을 만들지 못했다(위 hook 출력)"
    tip=$(git -C "$wt_c" rev-parse HEAD); head="$tip"
    rs set "$row" head="$tip" || exit 2
    say "① 행 브랜치에 커밋이 없다(끝 = 기준 커밋): 빈 커밋 ${tip:0:12} 을 얹어 같은 병합 길로 들인다"
  fi
fi

# stamp_ok <commit>: 설정 "stamp check"을 본 worktree(대상 쪽 판정기)에서 돌린다
stamp_ok() {
  local c="${stamp_cmd//<commit>/$1}"
  c="${c//<target>/$target_sha}"
  (cd "$main_wt" && bash -c "$c")
}

if [ "$status" = "merge-pending" ] && ! mg merge-base --is-ancestor "$tip" "$target_sha"; then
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
  [ "$tip" = "$(git -C "$wt_c" rev-parse "$head" 2>/dev/null)" ] || die "브랜치 끝($tip)이 기록된 head($head)와 다르다: merge-pending 뒤 커밋이 생겼다. changeset.sh로 점검한 뒤 head를 다시 적는다"
  [ -z "$(git -C "$wt_c" status --porcelain)" ] || die "행 worktree $wt_c 가 깨끗하지 않다(커밋하지 않은 변경·untracked): 검사한 트리와 병합할 트리가 달라진다"

  gates "$tip"

  need_approval=0
  # 검수 요구가 0인 행도 이미 받은 T1·비가역 판정은 따른다.
  decision=${verdict_f:-$(st verdict)}
  if [ -n "$decision" ] && jq -e '.t1 == true or .reversible == false' "$decision" >/dev/null; then need_approval=1; fi
  # T1: 대상 쪽 의도 diff. 행 브랜치의 검사·hook이 도장을 쓰므로 그것을 바꾼 행은 반영 검사를 돌리기 전에 멈춘다
  if [ -n "$intent_cmd" ]; then
    c="${intent_cmd//<base>/$target_sha}"
    if ! iout=$(cd "$main_wt" && bash -c "$c \"\$1\"" merge-row "$tip" 2>&1); then
      echo "$iout"
      die "설정 \"intent diff\" 명령이 실패했다($c $tip)"
    fi
    if [ -n "$iout" ]; then
      echo "$iout"
      if [ "$t1_ok" -ne 1 ]; then
        echo "merge-row: 의도 diff: 행 $row 가 의도 검사·검증 장치를 바꿨다(위 출력, 대상 쪽 스크립트로 봄). 반영 검사·병합을 하지 않았다(행은 merge-pending 그대로). 사용자가 대상 계획에 승인 줄을 커밋한 뒤 --t1-approved로 다시 부른다" >&2
        exit 10
      fi
      need_approval=1
    fi
  else
    say "설정 \"intent diff\"가 없다: T1(의도 검사·검증 장치 변경) 확인을 건너뛴다"
  fi

  if [ "$need_approval" -eq 1 ] && ! "$here/verdict.sh" --root "$main_wt" approval "$row" "$target_sha"; then
    echo "merge-row: 대상 브랜치의 행 $row 아래에 사용자 approved: 줄이 필요하다" >&2
    exit 10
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
      echo "merge-row: ② 반영 충돌: 병합을 되돌렸다. 한 번 풀어 보거나 hold-blocked으로 둔다" >&2
      exit 3
    fi
    # probe_ok: 지금 인덱스(반영한 병합 트리)를 커밋 객체로 만들어(브랜치는 그대로) 도장 확인에 묻는다
    probe_ok() {
      local probe
      probe=$(git -C "$wt_c" commit-tree "$(git -C "$wt_c" write-tree)" -p "$tip" -p "$target_sha" -m "merge-row 판정용") || return 1
      stamp_ok "$probe"
    }
    . "$here/gate-lib.bash"
    # reflect_check <명령> <이름> [환경 단계]: 행 worktree에서 ap-run으로 검사하고, 실패하거나 트리를 바꾸면 병합을 되돌리고 끝낸다.
    #   신호가 검사 도중에도 바로 닿도록 ap-run을 뒤에 띄우고 wait한다
    reflect_check() {
      local out_dir rc marker
      out_dir="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-merge-$2"
      say "② 반영한 트리를 검사한다: $1"
      (cd "$wt_c" && exec "$here/ap-run.sh" --root "$main_wt" --out "$out_dir" "time limit" -- bash -c "$1") &
      ar_pid=$!
      wait "$ar_pid"; rc=$?; ar_pid=""
      if [ -n "${3:-}" ]; then
        if [ "$rc" -ne 0 ]; then
          abort_reflect
          gate_environment_error "$3" "$out_dir" >&2
          exit 5
        fi
      elif [ -f "$out_dir/output" ] && marker=$(gate_marker "$out_dir/output") && [ -n "$marker" ]; then
        abort_reflect
        printf 'merge-row: ESCALATE\n%s\n' "$marker" >&2
        exit 11
      elif [ "$rc" -ne 0 ]; then
        abort_reflect
        echo "merge-row: ② 반영한 트리의 검사가 exit $rc: 병합을 되돌렸다(출력 $out_dir)" >&2
        exit 1
      fi
      if ! git -C "$wt_c" diff --quiet || [ -n "$(git -C "$wt_c" ls-files --others --exclude-standard)" ]; then
        abort_reflect
        die "② 검사가 작업 트리를 바꿨다(검사한 트리와 커밋할 트리가 다르다): 병합을 되돌렸다"
      fi
    }
    # 검수가 같은 대상으로 만든 미리보기 트리와 같으면 검수가 거기서 검사·인수를 통과했다: 다시 돌리지 않는다
    v_same=0
    if [ -n "$verdict_f" ] && [ "$(git -C "$wt_c" write-tree)" = "$(jq -r '.preview_tree // ""' "$verdict_f")" ] &&
       [ "$(jq -r '.gates.check.exit' "$verdict_f")" = 0 ]; then v_same=1; fi
    # 같은 트리면 검사·인수 모두 생략한다. 그 밖에는 도장이 있어도 인수를 다시 돌릴 수 있다.
    # A docs-only change can run a docs check or skip the check, including environment setup and diagnosis.
    pick=check; pick_cmd=""
    if [ "$v_same" -eq 0 ]; then
      gate_pick "$main_wt" "$(mg -c core.quotepath=off diff --no-renames --name-only "$target_sha...$tip")" || { abort_reflect; exit 2; }
      if [ "$pick" = check ]; then
        for phase in "env setup" "env doctor"; do
          env_cmd=$(cfg --optional "$phase") || { abort_reflect; exit 2; }
          [ -z "$env_cmd" ] || reflect_check "$env_cmd" "$phase" "$phase"
        done
      fi
    fi
    if [ "$v_same" -eq 1 ]; then
      say "② 반영한 트리가 검수 미리보기 트리와 같다(판정 뒤 대상 그대로): 검수가 그 트리에서 검사·인수를 통과했다. 다시 돌리지 않는다"
    elif [ -n "$stamp_cmd" ] && probe_ok >/dev/null 2>&1; then
      say "② 반영한 트리가 이미 도장 확인을 통과한다(대상 쪽 변경이 도장이 보지 않는 경로뿐): 검사를 다시 돌리지 않는다"
    elif [ "$pick" = skip ]; then
      say "② 행이 문서만 바꿨다(docs check: skip): 검사를 다시 돌리지 않는다"
    elif [ "$pick" = docs ]; then
      reflect_check "$pick_cmd" doc-check
    else
      check=$(cfg "check") || { abort_reflect; exit 2; }
      reflect_check "$check" check
      if [ -n "$stamp_cmd" ] && ! probe_ok >/dev/null 2>&1; then
        if [ -z "$full_cmd" ]; then
          out=$(probe_ok 2>&1); abort_reflect; echo "$out"
          die "② 검사 뒤에도 반영한 트리가 도장 확인을 통과하지 못한다(설정 \"full check\" 없음): 병합을 되돌렸다"
        fi
        say "② 도장 확인이 더 높은 검사를 요구한다: 전체 검사"
        reflect_check "$full_cmd" full-check
        if ! out=$(probe_ok 2>&1); then
          abort_reflect; echo "$out"
          die "② 전체 검사 뒤에도 반영한 트리가 도장 확인을 통과하지 못한다: 병합을 되돌렸다"
        fi
      fi
    fi
    # 인수: 판정 뒤 대상이 움직였으면(반영 트리가 검수 미리보기와 다르면) 반영한 트리에서 행의 인수 명령을 다시 돌린다
    #   (검사는 위에서 다시 돌았다. 검수자의 판단은 패치가 그대로이므로 다시 묻지 않는다). 인수가 명령이 아니거나 계획에 없는 행은 건너뛴다
    if [ "$v_same" -eq 0 ] && [ -n "$verdict_f" ] && acc_cmd=$("$here/ap-status.sh" --root "$main_wt" --accept-cmd "$row" 2>/dev/null) && [ -n "$acc_cmd" ]; then
      reflect_check "$acc_cmd" accept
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

  # ③ 앞: 행 브랜치의 커밋은 Row: 트레일러를 달지 않는다(행은 ④의 병합 커밋이 끝내고, git log의 Row 조회가 그것을 찾는다).
  #   commit-msg hook을 건너뛴 커밋(--no-verify)도 여기서 잡는다
  rowed=""
  for c in $(mg rev-list "$target_sha..$tip"); do
    [ -z "$(mg log -1 --format='%(trailers:key=Row,valueonly)' "$c")" ] || rowed="$rowed ${c:0:12}"
  done
  [ -z "$rowed" ] || die "행 브랜치 커밋에 Row: 트레일러가 있다(${rowed# }): 행은 merge-row.sh의 병합 커밋이 끝낸다. 그 커밋 메시지에서 트레일러를 뺀 뒤 head를 다시 적는다"

  # ③ 브랜치 끝 도장
  if [ -n "$stamp_cmd" ]; then
    if ! out=$(stamp_ok "$tip" 2>&1); then
      echo "$out"
      die "③ 브랜치 끝 ${tip:0:12} 이 도장 확인을 통과하지 못한다: 대상을 그대로 두고 멈춘다"
    fi
    say "③ 브랜치 끝 ${tip:0:12} 도장 확인 통과"
  else
    say "③ 설정 \"stamp check\"이 없다: 브랜치 끝 판정을 건너뛴다(hook을 거치지 않은 끝을 잡지 못한다)"
  fi

  # ④ 대상 병합: 판정한 끝을 --no-commit으로 들이고, 상태 기록을 같은 병합 커밋에 담는다
  [ "$(mg rev-parse HEAD)" = "$target_sha" ] || die "대상 브랜치가 그사이 움직였다: 다시 부른다"
  # ① 뒤 ②·③이 길게 도는 동안 본 worktree가 바뀌었을 수 있다: 병합 직전에 다시 본다(그 변경이 병합 커밋에 섞이지 않게)
  [ -z "$(mg status --porcelain --untracked-files=no)" ] || die "본 worktree $main_wt 에 ① 뒤 커밋하지 않은 변경이 생겼다: 병합하지 않았다(대상 그대로). 대상 브랜치를 깨끗하게 둔 뒤 다시 부른다"
  untracked0=$(mg ls-files --others --exclude-standard)
  rec_pid=""; shr_pid=""; hook_pid=""; work=""
  # same_merge: 본 worktree가 이 실행이 만든 병합 상태 그대로다(HEAD = 대상, MERGE_HEAD = 판정한 끝)
  same_merge() { [ "$(mg rev-parse HEAD)" = "$target_sha" ] && [ "$(mg rev-parse -q --verify MERGE_HEAD)" = "$tip" ]; }
  # undo4: 이 실행이 만든 병합 상태만 되돌린다(git merge --abort). 기록 명령이 쓴 계획 파일은 먼저 stage해 abort가 함께 되돌린다.
  #   계획 파일 밖의 변경은 이 실행의 것인지 가를 수 없으므로 건드리지 않고 보고한다. HEAD나 MERGE_HEAD가 이 실행의 것이 아니면
  #   아무것도 되돌리지 않고 1(수동 확인)
  undo4() {
    local h mh left
    [ -z "$work" ] || rm -rf "$work"
    work=""
    h=$(mg rev-parse HEAD)
    if [ "$h" != "$target_sha" ]; then
      echo "merge-row: 대상 HEAD가 ${target_sha:0:12} 에서 ${h:0:12} 로 움직였다(이 실행이 만든 병합 상태가 아니다): 되돌리지 않았다" >&2
      return 1
    fi
    mh=$(mg rev-parse -q --verify MERGE_HEAD) || return 0
    if [ "$mh" != "$tip" ]; then
      echo "merge-row: MERGE_HEAD가 판정한 끝 ${tip:0:12} 이 아니라 ${mh:0:12} 다: 되돌리지 않았다" >&2
      return 1
    fi
    stage_own >/dev/null 2>&1
    if ! out=$(mg merge --abort 2>&1); then
      echo "$out" >&2
      echo "merge-row: git merge --abort가 실패했다" >&2
      return 1
    fi
    left=$(mg status --porcelain --untracked-files=no)
    [ -z "$left" ] || echo "merge-row: 되돌린 뒤 본 worktree에 남은 변경(이 실행 밖의 것일 수 있어 그대로 두었다):
$left" >&2
    return 0
  }
  manual4() { echo "merge-row: $*: 본 worktree $main_wt 를 확인한다(git status, git log -1, git merge --abort)" >&2; exit 2; }
  fail4() {
    echo "merge-row: $*" >&2
    undo4 || manual4 "④ 대상 병합을 되돌리지 못했다"
    echo "merge-row: 대상 병합을 되돌렸다(대상 그대로, 행은 merge-pending)" >&2
    exit 4
  }
  on_sig4() {
    trap '' INT TERM HUP
    local p
    for p in $rec_pid $shr_pid $hook_pid; do kill -TERM "$p" 2>/dev/null; wait "$p" 2>/dev/null; done
    echo "merge-row: ④ 도중 신호를 받았다" >&2
    undo4 || manual4 "④ 도중 신호를 받았고 대상 병합을 되돌리지 못했다"
    echo "merge-row: 대상 병합을 되돌렸다" >&2
    exit "$1"
  }
  trap 'on_sig4 130' INT; trap 'on_sig4 143' TERM; trap 'on_sig4 129' HUP
  # shellcheck disable=SC2086 # 설정 값은 옵션 여러 개일 수 있다
  if ! out=$(mg merge $merge_opt --no-commit "$tip" 2>&1); then
    echo "$out"
    undo4 || manual4 "④ 대상 병합이 실패했고 되돌리지 못했다"
    die "④ 대상 병합이 실패했다: 대상을 그대로 두었다"
  fi
  if ! mg rev-parse -q --verify MERGE_HEAD >/dev/null; then
    # 설정 "merge"이 fast-forward를 허락했다(상태 기록이 있으면 --no-ff를 요구하므로 여기 오지 않는다): 병합 커밋도 트레일러도 없다
    trap - INT TERM HUP
    say "④ $target 을 fast-forward했다: $(mg rev-parse --short HEAD)(병합 커밋이 없어 Row 트레일러가 없다)"
  else
    # 병합 트리 스냅숏: 기록 뒤·커밋 전에 바뀐 경로를 이것과 대조한다
    snap=$(mg write-tree) || fail4 "④ 병합 트리를 읽지 못했다"
    mg diff --quiet "$snap" -- || fail4 "④ 병합 직후 작업 트리가 병합 트리와 다르다(병합 도중 누가 고쳤다)"
    work=$(mktemp -d) || fail4 "④ 임시 디렉터리를 만들지 못했다"
    : > "$work/trailers"
    if [ -n "$record_cmd" ]; then
      c="${record_cmd//<row>/$row}"; c="${c//<tip>/$tip}"; c="${c//<trailers>/$work/trailers}"
      out_dir="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-merge-record"
      say "④ 병합 트리에 상태를 기록한다: $c"
      (cd "$main_wt" && exec "$here/ap-run.sh" --root "$main_wt" --out "$out_dir" "time limit" -- bash -c "$c") &
      rec_pid=$!
      wait "$rec_pid"; rc=$?; rec_pid=""
      # 기록 명령이 쓴 계획 파일은 곧바로 stage한다: 커밋도 되돌림(undo4)도 이 경로만 다룬다
      mg add -u -- "${plan_in[@]}" || fail4 "④ 기록한 계획 파일을 stage하지 못했다"
      if [ "$rc" -ne 0 ]; then
        # 승인 대기 약속(ap-config 상태 기록): exit 3 또는 출력 줄 "<도구>: 사용자 승인 필요: …"(make를 거치면 exit 3이 2가 된다)
        if [ "$rc" -eq 3 ] || grep -qsE '^([^ :]+: )?사용자 승인 필요:' "$out_dir/output"; then
          fail4 "④ 사용자 승인 필요: 행 $row 아래에 사용자가 승인 줄을 적은 뒤 다시 병합한다(출력 $out_dir)"
        fi
        fail4 "④ 상태 기록이 exit $rc(출력 $out_dir)"
      fi
      same_merge || fail4 "④ 상태 기록 도중 병합 상태(HEAD·MERGE_HEAD)가 바뀌었다: 기록 명령은 git 상태를 바꾸지 않고 계획 파일만 쓴다"
      outside=$({ mg diff --name-only "$snap" -- . "${plan_out[@]}"; mg diff --cached --name-only "$snap" -- . "${plan_out[@]}"; } | sort -u)
      [ -z "$outside" ] || fail4 "④ 상태 기록 뒤 계획 파일(설정 \"plan files\") 밖의 경로가 바뀌었다(기록 명령은 계획 파일만 쓴다. 이 실행 밖의 변경일 수 있어 그 경로는 그대로 둔다): $(echo $outside)"
      fresh=$(mg ls-files --others --exclude-standard | grep -Fvx -f <(printf '%s\n' "$untracked0") || true)
      [ -z "$fresh" ] || fail4 "④ 상태 기록 뒤 새 untracked 파일이 생겼다(커밋에 들어가지 않는다. 지우지 않고 둔다): $(echo $fresh)"
      bad=$(grep -v '^[[:space:]]*$' "$work/trailers" | grep -Ev '^[A-Za-z][A-Za-z0-9-]*: .*[^[:space:]]' || true)
      [ -z "$bad" ] || fail4 "④ 상태 기록이 남긴 트레일러 줄이 '키: 값' 형식이 아니다: $bad"
      if grep -Eiq '^(Row|Accept-Red):' "$work/trailers"; then
        fail4 "④ 상태 기록이 허용되지 않는 트레일러(Row, Accept-Red)를 남겼다"
      fi
    fi
    if [ -n "$shrink_cmd" ]; then
      # 기준선 축소: 기록까지 끝난 트리(계획 파일은 stage됨)를 기준으로 선언한 경로만 바뀌었는지 본다
      snap2=$(mg write-tree) || fail4 "④ 기록 뒤 트리를 읽지 못했다"
      out_dir="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-merge-shrink"
      say "④ 병합 트리의 기준선을 줄인다: $shrink_cmd"
      (cd "$main_wt" && exec "$here/ap-run.sh" --root "$main_wt" --out "$out_dir" "time limit" -- bash -c "$shrink_cmd") &
      shr_pid=$!
      wait "$shr_pid"; rc=$?; shr_pid=""
      # 명령이 쓴 선언 경로는 곧바로 stage한다: 커밋도 되돌림(undo4)도 이 경로를 다룬다
      mg add -u -- "${shrink_in[@]}" || fail4 "④ 줄인 기준선을 stage하지 못했다"
      [ "$rc" -eq 0 ] || fail4 "④ 기준선 축소가 exit $rc: 기준선이 늘었거나 명령이 실패했다(출력 $out_dir)"
      same_merge || fail4 "④ 기준선 축소 도중 병합 상태(HEAD·MERGE_HEAD)가 바뀌었다: 축소 명령은 git 상태를 바꾸지 않고 선언한 경로만 쓴다"
      outside=$({ mg diff --name-only "$snap2" -- . "${shrink_out[@]}"; mg diff --cached --name-only "$snap2" -- . "${shrink_out[@]}"; } | sort -u)
      [ -z "$outside" ] || fail4 "④ 기준선 축소가 선언한 경로(설정 \"shrink baselines\") 밖을 바꿨다(이 실행 밖의 변경일 수 있어 그 경로는 그대로 둔다): $(echo $outside)"
      fresh=$(mg ls-files --others --exclude-standard | grep -Fvx -f <(printf '%s\n' "$untracked0") || true)
      [ -z "$fresh" ] || fail4 "④ 기준선 축소 뒤 새 untracked 파일이 생겼다(커밋에 들어가지 않는다. 지우지 않고 둔다): $(echo $fresh)"
      shrunk=$(mg diff --cached --name-only "$snap2" -- "${shrink_in[@]}")
      if [ -n "$shrunk" ]; then say "④ 기준선 축소가 바꾼 파일(병합 커밋에 넣는다): $(echo $shrunk)"; else say "④ 기준선 축소: 바뀐 파일 없음"; fi
    fi
    if [ -n "$record_cmd$shrink_cmd" ] && [ -n "$stamp_cmd" ]; then
      probe=$(mg commit-tree "$(mg write-tree)" -p "$target_sha" -p "$tip" -m "merge-row 기록 판정용") || fail4 "④ 판정용 커밋 객체를 만들지 못했다"
      if ! out=$(stamp_ok "$probe" 2>&1); then
        echo "$out"
        fail4 "④ 상태 기록·기준선 축소 뒤 병합 트리가 도장 확인을 통과하지 못한다(기록 명령이 검사가 보는 파일을 바꿨거나 축소 명령이 줄인 트리에 도장을 맞추지 않았다)"
      fi
    fi
    {
      printf 'Merge: %s (%s)\n\nRow: %s\n' "$row" "$branch" "$row"
      grep -v '^[[:space:]]*$' "$work/trailers" || true
    } > "$work/msg"
    # 커밋 직전: 병합 상태 그대로, 커밋할 트리는 병합 트리와 계획 파일·축소 경로에서만 다르다(둘 다 없으면 같다)
    same_merge || fail4 "④ 커밋 직전 병합 상태(HEAD·MERGE_HEAD)가 이 실행의 것이 아니다"
    idx=$(mg write-tree) || fail4 "④ 커밋할 트리를 읽지 못했다"
    if [ -n "$record_cmd$shrink_cmd" ]; then
      [ -z "$(mg diff --name-only "$snap" "$idx" -- . "${own_out[@]}")" ] || fail4 "④ 커밋할 트리가 병합 트리와 계획 파일·기준선 축소 경로 밖에서 다르다"
    else
      [ "$idx" = "$snap" ] || fail4 "④ 커밋할 트리가 병합 트리와 다르다"
    fi
    # git commit은 병합을 끝낼 때 pre-merge-commit을 부르지 않는다(git merge만 부른다): 병합 관문이 빠지지 않게 직접 부른다.
    #   신호로 멈출 수 있게 뒤에 띄우고 wait한다
    (cd "$main_wt" && exec git hook run --ignore-missing pre-merge-commit) &
    hook_pid=$!
    wait "$hook_pid"; rc=$?; hook_pid=""
    [ "$rc" -eq 0 ] || fail4 "④ pre-merge-commit hook이 병합을 거부했다(exit $rc, 위 출력)"
    # 커밋 구간: 신호는 표시만 하고 커밋이 끝난 뒤 판정한다. 커밋이 됐으면 되감지 않는다(다시 부르면 ⑤부터).
    #   신호 처리를 무시(SIG_IGN)로 두지 않으므로 git과 hook은 전경 신호(Ctrl-C)를 그대로 받는다
    sig=""
    trap 'sig=130' INT; trap 'sig=143' TERM; trap 'sig=129' HUP
    mg commit -q -F "$work/msg" > "$work/commit.out" 2>&1
    crc=$?
    trap - INT TERM HUP
    if [ "$(mg rev-parse -q --verify HEAD^1)" = "$target_sha" ] && [ "$(mg rev-parse -q --verify HEAD^2)" = "$tip" ]; then
      [ "$crc" -eq 0 ] || { cat "$work/commit.out"; say "경고: git commit이 exit $crc 였지만 병합 커밋은 만들어졌다(post-commit hook 등)"; }
      rm -rf "$work"; work=""
      if [ -n "$sig" ]; then
        echo "merge-row: ④ 병합 커밋 $(mg rev-parse --short HEAD) 을 만드는 동안 신호를 받았다: 병합은 그대로 둔다(다시 부르면 ⑤부터)" >&2
        exit "$sig"
      fi
    else
      cat "$work/commit.out"
      if [ -n "$sig" ]; then
        echo "merge-row: ④ 병합 커밋 도중 신호를 받았다" >&2
        undo4 || manual4 "④ 병합 커밋 도중 신호를 받았고 대상 병합을 되돌리지 못했다"
        echo "merge-row: 대상 병합을 되돌렸다" >&2
        exit "$sig"
      fi
      [ "$crc" -ne 0 ] || manual4 "④ git commit이 통과했는데 HEAD가 이 행의 병합 커밋이 아니다"
      trap 'on_sig4 130' INT; trap 'on_sig4 143' TERM; trap 'on_sig4 129' HUP
      fail4 "④ 병합 커밋이 거부됐다(위 hook 출력)"
    fi
    [ -z "$record_cmd" ] || recorded=1
    say "④ $target 에 병합: $(mg rev-parse --short HEAD)"
  fi
elif [ "$resume" -eq 1 ]; then
  # 지난 실행이 ④ 병합 커밋(끝을 부모로 둔 Row: $row 병합 커밋)까지 만들고 멈췄다: 그 커밋이 기록을 담았다
  say "브랜치 끝 ${tip:0:12} 은 이미 $target 의 병합 커밋(Row: $row)에 들어 있다: ⑤부터"
  [ -z "$record_cmd" ] || recorded=1
fi

# ⑤ 병합 확인: 브랜치의 지금 끝
now=$(mg rev-parse -q --verify "refs/heads/$branch") || now=""
if [ -z "$now" ] || ! mg merge-base --is-ancestor "$now" HEAD; then
  die "병합 안 됨: 원인 확인(브랜치 $branch 의 끝 ${now:-없음}이 $target 에 들어 있지 않다. 병합 뒤 커밋이 생겼을 수 있다)"
fi
merged=$(mg rev-parse --short HEAD)

# ⑥ 행 상태
if [ "$status" != done ]; then rs set "$row" status=done || exit 2; fi
rs unset "$row" pid pid_start >/dev/null 2>&1 || true
# 끝난 행의 인수 명령을 codex 허용 규칙에서 뺀다(그 파일이 있을 때만 다시 쓴다)
"$here/exec-tests.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} codex-rules --if-exists >/dev/null 2>&1 || true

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
if [ "$recorded" -eq 1 ]; then
  echo "계획 파일: 병합 커밋 $merged 가 행 $row 의 상태 기록을 담았다(따로 기록 커밋을 하지 않는다)"
elif [ -n "$record_cmd" ]; then
  echo "계획 파일: 이 실행은 상태 기록을 쓰지 않았다(행이 이미 완료였다): 대상 브랜치에 행 $row 줄이 남았으면 지운다(병합 $merged)"
else
  echo "계획 파일: 설정 \"record status\"이 없다: 대상 브랜치에서 행 $row 줄을 지운다(병합 $merged)"
fi
exit 0
}

main "$@"; exit
