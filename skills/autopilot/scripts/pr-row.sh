#!/bin/bash
# pr-row.sh: PR 모드(설정 "review env" github-pr)에서 메인이 행을 GitHub PR로 내고 PR 검수 job의 판정을 따르는 한 경로(SKILL §3b).
#   로컬 검수(review 스킬)와 로컬 병합(merge-row.sh)을 대신한다. 검수와 병합은 PR 검수 job(review/github/gh-review.sh --merge-on-pass)이 한다.
#   pr-row.sh [--root <dir>] [--state-dir <dir>] <명령> ...
#     submit <행> --report <파일>   검사(row-check.sh)를 통과해 커밋한 행을 낸다:
#        ⓪ 행이 origin/<target>의 계획에 열린 행으로 있다(계획 행을 로컬 대상에만 커밋했으면 pr-row.sh plan으로 먼저 낸다).
#        ① 행 상태가 in-progress(또는 같은 끝을 낸 pr-pending)이고, 행 worktree가 깨끗하고 행 브랜치("branch" 규칙, 대상 아님)에 서 있다.
#           update가 스테이징해 둔 대상 반영 병합(MERGE_HEAD가 origin/<target>의 조상, 스테이징 밖 변경 없음)은 깨끗한 것으로 보고
#           ②보다 먼저 반영 커밋으로 끝낸다(커밋 hook이 거부하면 병합을 그대로 두고 exit 2: row-check.sh로 그 트리를 검사했는지 본다).
#        ② 완료 기록: 행 브랜치의 계획 파일에 그 행 블록(행 줄과 하위 줄)이 남아 있으면 블록을 지우고 모든 계획의 의존 목록에서 그 ID를 뺀다.
#           커밋 "완료 기록: <행>"(트레일러 Row: <행>)을 행 worktree에 더한다. 실행자는 계획 파일을 고치지 않는다(이 커밋은 메인만 만든다).
#           PR이 병합되면 이 커밋이 대상에서 행 줄을 지우고 Row: 트레일러가 ap-status.sh의 완료 판정이 된다. 검수(changeset.sh)는
#           계획 파일 변경이 꼭 이 블록과 의존 삭제뿐일 때만 영역 밖으로 세지 않는다.
#        ③ git push origin refs/heads/<브랜치>:refs/heads/<브랜치>(force 없음, 대상 브랜치에는 push하지 않는다).
#        ④ 열린 PR이 없으면 gh pr create --base <target> --head <브랜치>, 있으면 gh pr edit로 본문을 새로 쓴다.
#           본문: "Row: <행>", 빈 줄, 제출 보고 파일(바꾼 것·인수 결과·남긴 것).
#        ⑤ 행 상태 status="pr-pending" pr=<번호> pr_head=<tip> head=<tip>.
#     wait <행> [--timeout <초>] [--interval <초>]   pr-pending 행의 검수 판정·병합을 기다린다(기본: 설정 "time limit", 30초 간격).
#        메인은 submit 직후 이것을 백그라운드로 띄우고 턴을 끝낸다: 이 명령의 종료가 곧 PR 결과 알림이다(아래 exit).
#        판정은 gh-review.sh 코멘트의 표지 "<!-- alice-verdict value=… head=<pr_head> … merge=… -->"에서 읽고, 처리한 코멘트 id를
#        pr_comment에 적어 두 번 세지 않는다(압축·재시작 뒤 다시 불러도 같은 판정을 다시 세지 않는다).
#     wait <행> --until-merged [--interval <초>]   사람이 병합할 PR(ESCALATE 뒤 hold-decision, 또는 pr-pending)의 병합 순간을 기다린다.
#        판정 코멘트는 다시 보지 않고 PR 상태만 본다(기본 60초 간격, 시간 한도 없음). 병합되면 finish(완료 기록·worktree 정리) 뒤 exit 0,
#        병합 없이 닫히면 exit 2("병합 없이 닫혔다"). 이미 완료로 적힌 행이면 바로 exit 0. 세션이 닫혀 있던 동안의 병합은 sync가 반영한다.
#     update <행>     대상 반영(병렬 행): origin/<target>을 받아 행 worktree에서 git merge --no-ff(rebase·force push 없음).
#        계획 파일은 대상 쪽 글에서 이 행 블록과 이 행에 대한 의존만 지운 글로 맞춘다(다른 행 PR의 완료 기록과 겹쳐도 풀린다). 그 밖의 충돌이면 되돌리고 exit 3.
#        반영 커밋 뒤 행 상태는 진행: 메인이 row-check.sh 뒤 submit을 다시 한다(push가 PR 검수를 다시 부른다).
#        커밋 hook이 반영 커밋을 거부하면(검사를 통과한 트리만 커밋하는 저장소: 병합한 트리는 아직 검사 전이다) 병합을 되돌리지 않고
#        스테이징한 채 둔다(exit 0, 행 상태 in-progress). row-check.sh가 그 트리를 검사한 뒤 submit이 반영 커밋을 먼저 만든다.
#        반영 병합이 스테이징된 채 다시 부르면: 같은 대상이면 할 일 없음, 대상이 더 움직였으면 되돌리고 새로 반영한다.
#     rerun <행>      판정 ERROR 뒤 재작업 없이 그 끝의 검수 job을 다시 돌린다(gh run rerun). 마지막 판정의 base가 움직였으면 exit 4로 update를 안내한다.
#     plan            본 worktree 대상 브랜치에서 origin에 없는 계획 커밋(계획 파일만 바꾼 커밋)을 PR로 낸다: 끝을 원격 브랜치
#                     alice-plan-<끝 12자>로 push(대상에는 push하지 않는다)하고 Row: 없는 PR을 연다. 검수 job이 행 없이 검수해 PASS면
#                     병합하고, 사람이 병합해도 된다. 병합된 뒤 sync가 대상을 맞추고, 새 행은 그 뒤에 시작한다(submit은 행이
#                     origin/<target> 계획에 열려 있어야 낸다). 계획 파일 밖을 바꾼 커밋이 섞였으면 거부한다.
#     sync            본 worktree의 대상 브랜치를 origin/<target>으로 fast-forward하고, PR이 있는 행(pr-pending·hold-*) 가운데 GitHub에서
#                     병합된 것(PR head 브랜치가 그 행 브랜치인 것만)을 완료로 적는다(사람이 병합한 ESCALATE 행 포함). 다음 행을 고르기 전과 재시작 뒤에 부른다.
#                     세션이 닫혀 있던 동안 사람이 병합한 PR은 여기서 반영된다. 아직 열린 hold-decision PR 행은 wait --until-merged를 다시 띄운다.
#   병합을 확인하면(wait·sync): 본 worktree를 origin/<target>으로 fast-forward(본 worktree가 대상 브랜치에 서 있어야 한다),
#   행 상태 status=done pr_merged=<병합 커밋>, 행 worktree를 지우고(--force 없음) 브랜치를 git branch -d로 지운다.
#   본 worktree는 원격 대상과 갈라지면 안 된다(PR 모드에서 메인은 대상 브랜치에 커밋하지 않는다): fast-forward가 안 되면 exit 2.
#   예외: origin에 없는 대상 커밋이 모두 계획 파일만 바꿨으면(사용자가 더한 계획 행, 아직 plan으로 내지 않았거나 그 PR이 열려 있다)
#   그 커밋들을 origin/<target> 위로 rebase한다(push하지 않은 커밋이라 다시 써도 된다. 계획 PR이 병합되면 같은 패치라 빠진다).
# 원격은 origin, gh는 본 worktree에서 부른다(저장소를 origin에서 안다).
# exit (submit·update·rerun·sync) 0 됨  2 거부·쓰는 법·환경 오류  3 update 충돌(병합을 되돌림)  4 rerun 대신 update 필요
#                                   31 submit 대기: 설정 "serial prs"(없으면 on)인데 다른 행이 pr-pending다. 아무것도 바꾸지 않았다
# exit (wait) 0  병합됨(완료를 적음)
#             1  FAIL(연속 1회): 출력의 지적 파일을 dispatch.sh <행> --fix <파일>로 같은 실행자 세션에 보낸다. 행 상태는 진행
#             12 FAIL이 같은 문제로 두 번(막는 지적의 축·파일이 겹침, fail-sig.sh) 또는 연속 상한(5): 차단기(SKILL §4).
#                행을 hold-blocked으로 두고 abort-row.sh <행> --park
#             10 ESCALATE(전제 없음·비가역·T1·사람·비용 인수의 승인 필요, 또는 --merge-on-pass 없는 PASS): 행 상태 hold-decision. 병합은 사람이 한다.
#                질문을 사용자에게 알리고 wait <행> --until-merged를 백그라운드로 띄운다(병합 순간이 알림으로 온다)
#             4  갱신 필요: PASS였지만 검수 뒤 대상이 움직였거나(merge=held-base) 병합에 실패했거나 PR이 대상과 충돌한다. update
#             3  ERROR(연속 1회, 판정 없이 끝난 job·응답 없음 포함): 재작업 없이 rerun 뒤 다시 wait
#             13 ERROR 연속 2회: 행 상태 hold-blocked. 메인이 hold-blocked(검수 환경)으로 보고한다
#             30 ERROR가 검수자 사용량 한도 탓이다: 세지 않는다. claude 잔량이 돌아온 뒤 rerun
#             2  거부·환경 오류(PR이 병합 없이 닫힘, PR 끝이 기록과 다름 등)
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "pr-row: $*" >&2; exit 2; }
say() { echo "pr-row: $*"; }
command -v jq >/dev/null || die "jq가 필요하다"

root=""; state_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || die "사용: pr-row.sh [--root <dir>] [--state-dir <dir>] submit|wait|update|rerun|plan|sync ..."
cmd="$1"; shift
main_wt=$(git -C "${root:-.}" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "git 저장소 밖이다: --root <dir>"
main_wt=$(cd "$main_wt" && pwd -P) || die "본 worktree로 갈 수 없다"
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }
cfg() { "$here/ap-config.sh" --root "$main_wt" "$@"; }
state_dir=$(rs dir) || exit 2
[ "$(cfg --optional "review env")" = github-pr ] || die "설정 \"review env\"이 github-pr이 아니다: 로컬 모드는 review 스킬과 merge-row.sh를 쓴다"
command -v gh >/dev/null || die "gh가 필요하다"
target=$(git -C "$main_wt" symbolic-ref --short -q HEAD) || die "본 worktree $main_wt 가 브랜치에 서 있지 않다(대상 브랜치에 둔다)"
pattern=$(cfg "branch") || exit 2
pglob=$(cfg "plan files") || exit 2
gh_() { (cd "$main_wt" && gh "$@"); }
reviewers=$(cfg --optional "review accounts"); reviewers="${reviewers:-github-actions}"
# pr_title <글>: PR 제목. GitHub는 256자를 넘는 제목을 거부하므로 200자(문자 수)를 넘으면 199자 + "…"로 자른다
pr_title() { python3 -c 'import sys; t = sys.argv[1]; print(t if len(t) <= 200 else t[:199] + "…")' "$1"; }
# wait와 rerun은 같은 끝에 달린 마지막 판정 코멘트의 첫 줄만 표지로 읽는다.
#   판정 표지는 누구나 코멘트로 흉내 낼 수 있으니 설정 "review accounts"(없으면 github-actions)이 단 것만 읽는다.
latest_verdict() {
  jq -c --arg h "$1" --arg who " $reviewers " '[.comments[]? | (.author.login // "") as $a | select(($who | index(" " + $a + " ")) != null) | {id, body} +
    (.body | capture("^<!-- alice-verdict value=(?<value>[A-Z]+) head=(?<head>[0-9a-f]+) base=(?<base>[0-9a-f]+) merge=(?<merge>[a-z-]+) -->"))
    | select(.head == $h)] | last // empty'
}
review_wf() {
  local f; f=$(grep -l 'gh-review\.sh' "$main_wt"/.github/workflows/*.yml "$main_wt"/.github/workflows/*.yaml 2>/dev/null | head -1)
  basename "${f:-alice-review.yml}"
}

# plan_has <디렉터리> <행>: 그 트리의 계획 파일 가운데 행 블록이 있는 파일(루트 기준)을 낸다
plan_has() {
  local f
  for f in $(cd "$1" && for g in $pglob; do [ -f "$g" ] && printf '%s\n' "$g"; done); do
    "$here/plan-row.sh" strip "$2" < "$1/$f" >/dev/null 2>&1 && { printf '%s\n' "$f"; return 0; }
  done
  return 1
}
# row_recorded <base>: 행 브랜치(wt)에 이 행의 완료 기록 커밋(Row: <행>)이 base 뒤에 있는가. 없으면 아직 한 번도 내지 않은 행이다
row_recorded() { [ -n "$(git -C "$wt" log --format='%(trailers:key=Row,valueonly)' "$1..HEAD" | grep -Fx -- "$row")" ]; }
# merge_commit <메시지>: 행 worktree(wt)의 스테이징한 대상 반영 병합을 커밋한다. git commit은 병합을 끝낼 때
#   pre-merge-commit hook을 부르지 않으므로 먼저 부른다(merge-row.sh와 같다, git hook run이 없는 git이면 pre-commit·commit-msg만)
merge_commit() {
  if git -C "$wt" hook run -h 2>&1 | grep -q -e '--ignore-missing'; then
    (cd "$wt" && git hook run --ignore-missing pre-merge-commit) || return 1
  fi
  git -C "$wt" commit -q --no-edit -m "$1"
}
# pending_merge: 행 worktree(wt)에 update가 스테이징해 둔 대상 반영 병합이 있으면 MERGE_HEAD를 낸다(0).
#   없으면 1. 대상이 아닌 병합이거나 스테이징 밖 변경(충돌·작업 트리 변경·untracked)이 있으면 die
pending_merge() {
  local mh
  mh=$(git -C "$wt" rev-parse -q --verify MERGE_HEAD) || return 1
  git -C "$wt" merge-base --is-ancestor "$mh" "refs/remotes/origin/$target" 2>/dev/null ||
    die "행 worktree $wt 에 대상이 아닌 병합(MERGE_HEAD ${mh:0:12})이 진행 중이다: 사람이 확인한다"
  [ -z "$(git -C "$wt" diff --name-only)" ] && [ -z "$(git -C "$wt" ls-files --others --exclude-standard)" ] ||
    die "행 worktree $wt 에 스테이징한 대상 반영 병합 밖 변경이 있다: row-commit.sh로 함께 커밋하거나 되돌린다"
  printf '%s\n' "$mh"
}
# 깨끗한 행 worktree에서 바뀐 계획만 함께 커밋한다. 실패하면 인덱스와 파일을 모두 복원한다.
commit_record() (
  cd "$wt" || exit 1
  local f tmp
  local -a changed
  changed=()
  tmp=$(mktemp .pr-row.XXXXXX) || exit 1
  trap 'rm -f "$tmp"; if [ "${#changed[@]}" -gt 0 ]; then git checkout -q HEAD -- "${changed[@]}"; fi' EXIT
  for f in $pglob; do
    [ -f "$f" ] || continue
    "$here/plan-row.sh" record "$row" < "$f" > "$tmp" || exit 1
    cmp -s "$tmp" "$f" && continue
    changed+=("$f")
    cat "$tmp" > "$f" || exit 1
  done
  [ "${#changed[@]}" -gt 0 ] || exit 1
  rm -f "$tmp"
  git commit -q -m "완료 기록: $row" -m "Row: $row" -- "${changed[@]}" || exit 1
  trap - EXIT
)
# is_plan_path <경로>: 계획 파일 패턴에 맞는지. 패턴을 파일 이름으로 펼치지 않게 set -f(현재 디렉터리에 계획 파일이 있으면 패턴이 그 이름들로 바뀐다)
is_plan_path() ( set -f; for g in $pglob; do case "$1" in $g) exit 0 ;; esac; done; exit 1 )
need_row() {
  [ -n "${1:-}" ] || die "행이 필요하다"
  rs exists "$1" || die "행 $1 의 상태 파일이 없다(dispatch.sh로 시작한 행만)"
}
# plan_only <a> <b>: a...b(공통 조상부터 b까지)가 바꾼 파일이 모두 계획 파일이면 0
plan_only() {
  local f n=0
  for f in $(git -C "$main_wt" -c core.quotepath=off diff --no-renames --name-only "$1...$2"); do
    is_plan_path "$f" || return 1; n=$((n+1))
  done
  [ "$n" -gt 0 ]
}
# ff_target: 본 worktree의 대상 브랜치를 origin/<target>으로 fast-forward. origin에 없는 커밋이 계획 커밋뿐이면 origin 위로 rebase
ff_target() {
  local ot="refs/remotes/origin/$target" n
  git -C "$main_wt" fetch -q origin "refs/heads/$target:$ot" || die "git fetch origin $target 실패"
  git -C "$main_wt" merge-base --is-ancestor "$ot" HEAD && return 0
  git -C "$main_wt" merge -q --ff-only "$ot" >/dev/null 2>&1 && return 0
  if [ -z "$(git -C "$main_wt" status --porcelain --untracked-files=no)" ] && plan_only "$ot" HEAD; then
    n=$(git -C "$main_wt" rev-list --count "$ot..HEAD")
    if git -C "$main_wt" rebase -q "$ot" >/dev/null 2>&1; then
      say "본 worktree $target 의 계획 커밋 $n 개를 origin/$target 위로 옮겼다(origin에 없다: 아직 내지 않았으면 pr-row.sh plan)"
      return 0
    fi
    git -C "$main_wt" rebase --abort >/dev/null 2>&1
    die "본 worktree $target 의 계획 커밋을 origin/$target 위로 옮기다 충돌했다(되돌렸다): 사람이 계획 파일을 맞춘다"
  fi
  die "본 worktree의 $target 이 origin/$target 으로 fast-forward되지 않는다: PR 모드에서 대상 브랜치에 계획 파일 밖을 바꾼 커밋이 있거나 본 worktree가 깨끗하지 않다. 사람이 확인한다"
}
# origin_open <행>: origin/<target>의 계획 파일에 그 행 블록이 있으면 0
origin_open() {
  local f
  for f in $(git -C "$main_wt" ls-tree -r --name-only "refs/remotes/origin/$target"); do
    is_plan_path "$f" || continue
    git -C "$main_wt" show "refs/remotes/origin/$target:$f" | "$here/plan-row.sh" strip "$1" >/dev/null 2>&1 && return 0
  done
  return 1
}
# landed <tip>: origin/<target>을 받아 그 끝을 둘째 부모로 둔 병합 커밋(대상 first-parent 최근 200개 안)을 낸다. 없으면 1.
#   검수 job의 gh pr merge가 오류를 내도 병합이 들어갔을 수 있고(PR 상태 MERGED는 몇 분 늦게 바뀐다), 끝이 원래 대상의 조상이었던 경우와 구별한다
landed() {
  git -C "$main_wt" fetch -q origin "refs/heads/$target:refs/remotes/origin/$target" 2>/dev/null || return 1
  git -C "$main_wt" rev-list --first-parent --merges --parents -n 200 "refs/remotes/origin/$target" 2>/dev/null |
    awk -v h="$1" '$3 == h { print $1; found = 1; exit } END { exit !found }'
}
# finish <행> <병합 커밋>: 병합된 PR의 행을 완료로 적고 정리한다
finish() {
  local r="$1" mc="$2" wt br ph
  ff_target
  wt=$(rs get "$r" worktree 2>/dev/null || true); br=$(rs get "$r" branch 2>/dev/null || true); ph=$(rs get "$r" pr_head 2>/dev/null || true)
  rs set "$r" status=done ${mc:+pr_merged="$mc"} || exit 2
  rs unset "$r" pid pid_start >/dev/null 2>&1 || true
  "$here/exec-tests.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} codex-rules --if-exists >/dev/null 2>&1 || true
  if [ -n "$ph" ] && ! git -C "$main_wt" merge-base --is-ancestor "$ph" HEAD 2>/dev/null; then
    say "행 $r: PR은 병합됐지만 끝 ${ph:0:12} 이 $target 에 없다(squash·rebase 병합?): worktree·브랜치를 남긴다. Row: 트레일러도 없을 수 있다"
    return 0
  fi
  if [ -n "$wt" ] && [ -d "$wt" ]; then git -C "$main_wt" worktree remove "$wt" || say "행 $r worktree $wt 를 지우지 못했다(깨끗하지 않다): 남긴다"; fi
  if [ -n "$br" ] && git -C "$main_wt" rev-parse -q --verify "refs/heads/$br" >/dev/null; then git -C "$main_wt" branch -q -d "$br" || say "브랜치 $br 를 지우지 못했다"; fi
  say "행 $r 완료: PR #$(rs get "$r" pr 2>/dev/null || echo ?) 병합 ${mc:0:12}"
}

case "$cmd" in
  submit)
    row="${1:-}"; shift || true; report=""
    while [ $# -gt 0 ]; do
      case "$1" in --report) [ $# -ge 2 ] || die "--report에 파일이 필요하다"; report="$2"; shift 2 ;; *) die "알 수 없는 인자 $1" ;; esac
    done
    need_row "$row"
    [ -n "$report" ] && [ -s "$report" ] || die "제출 보고 파일이 필요하다(--report <파일>: 바꾼 것·인수 결과·남긴 것)"
    st=$(rs get "$row" status 2>/dev/null || true)
    wt=$(rs get "$row" worktree) || die "행 $row 에 worktree 기록이 없다"
    branch=$(rs get "$row" branch) || die "행 $row 에 branch 기록이 없다"
    base=$(rs get "$row" base) || die "행 $row 에 base 기록이 없다"
    [ "$branch" = "${pattern//\{row\}/$row}" ] || die "행 브랜치 $branch 가 설정 \"branch\" 규칙과 다르다"
    [ "$branch" != "$target" ] || die "행 브랜치가 대상 브랜치 $target 이다: 대상에는 push하지 않는다"
    [ -d "$wt" ] || die "행 worktree $wt 가 없다"
    [ "$(git -C "$wt" symbolic-ref --short -q HEAD)" = "$branch" ] || die "행 worktree가 $branch 에 서 있지 않다"
    git -C "$main_wt" fetch -q origin "refs/heads/$target:refs/remotes/origin/$target" || die "git fetch origin $target 실패"
    origin_open "$row" || die "행 $row 이 origin/$target 계획에 열린 행으로 없다: 계획 행을 로컬 $target 에만 커밋했으면 pr-row.sh plan으로 내고 병합된 뒤(sync) 낸다"
    if pending=$(pending_merge); then :; else
      pending=""
      [ -z "$(git -C "$wt" status --porcelain)" ] || die "행 worktree $wt 가 깨끗하지 않다: 검사를 통과한 트리를 커밋한 뒤 낸다"
    fi
    tip=$(git -C "$wt" rev-parse HEAD)
    case "$st" in
      in-progress) ;;
      "pr-pending") [ -n "$pending" ] || [ "$(rs get "$row" pr_head 2>/dev/null)" != "$tip" ] || { say "행 $row 은 이미 끝 ${tip:0:12} 을 PR #$(rs get "$row" pr)로 냈다: pr-row.sh wait $row"; exit 0; } ;;
      *) die "행 $row 은 $st 다(진행인 행만 낸다)" ;;
    esac
    [ "$tip" != "$(git -C "$wt" rev-parse "$base")" ] || die "행 브랜치에 기준 뒤 커밋이 없다: 검사를 통과한 트리를 커밋한 뒤 낸다"
    kind=$("$here/ap-status.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} --accept-kind "$row") || die "행 $row 이 대상 계획에 열린 행으로 없다"
    [ "$kind" != none ] || die "행 $row 에 인수 칸이 없다"
    # 제출 줄 세우기(설정 "serial prs", 없으면 on): 다른 행이 pr-pending면 검수 job이 한 번에 하나만 돌도록 미룬다.
    #   앞 PR이 병합되면 그 사이 대상이 움직였으니 update → row-check → submit. 아무것도 바꾸지 않고 끝낸다(완료 기록·push 전)
    #   판정부터 pr-pending 기록까지 제출 잠금을 쥔다: 두 submit이 함께 "pr-pending 없음"을 읽고 둘 다 내지 않게
    . "$here/aplock.sh"
    trap lock_release EXIT
    lock_take "$(dirname "$state_dir")/submit.lock" 600 "pr-row.sh submit(행 $row)" || die "제출 잠금을 잡지 못했다"
    if [ "$(cfg --optional "serial prs")" != off ]; then
      for r in $(rs rows); do
        [ "$r" != "$row" ] || continue
        [ "$(rs get "$r" status 2>/dev/null || true)" = "pr-pending" ] || continue
        echo "pr-row: PR 직렬: 행 $r 이 pr-pending다(PR #$(rs get "$r" pr 2>/dev/null || echo ?)). 그 wait가 끝나면 pr-row.sh update $row → row-check.sh $row → submit(설정 \"serial prs\": 끔이면 바로 낸다)"
        exit 31
      done
    fi
    # ①' update가 스테이징해 둔 반영 병합을 끝낸다(커밋 hook이 이제 검사한 트리를 본다)
    if [ -n "$pending" ]; then
      merge_commit "대상 반영: origin/$target" ||
        die "반영 커밋을 커밋 hook이 거부했다(위 출력): 반영 병합은 스테이징한 채 둔다. row-check.sh $row 로 이 트리를 검사했는지 본다"
      tip=$(git -C "$wt" rev-parse HEAD)
      say "반영 커밋 ${tip:0:12}: 스테이징해 둔 origin/$target 반영 병합을 끝냈다"
    fi
    # ② 완료 기록
    if pf=$(plan_has "$wt" "$row"); then
      commit_record || die "완료 기록 커밋을 만들지 못했다(hook 거부 등, 위 출력)"
      tip=$(git -C "$wt" rev-parse HEAD)
      say "완료 기록 커밋 ${tip:0:12}: $pf 에서 행 $row 블록을 지우고 계획의 의존 목록에서 뺐다"
    else
      row_recorded "$base" ||
        die "행 브랜치의 계획 파일에 행 $row 이 없는데 완료 기록 커밋(Row: $row)도 없다: 행 브랜치가 계획 파일을 고쳤다"
    fi
    # ③ push(행 브랜치만, force 없음)
    git -C "$wt" push -q origin "refs/heads/$branch:refs/heads/$branch" ||
      die "push가 거부됐다(force push는 하지 않는다): origin/$branch 가 이 끝의 조상이 아니면 사람이 확인한다"
    # ④ PR
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/pr-row.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
    trap 'rm -rf "$tmp"; lock_release' EXIT
    { printf 'Row: %s\n\n' "$row"; cat "$report"; } > "$tmp/body.md"
    pr=$(rs get "$row" pr 2>/dev/null || true)
    [ -n "$pr" ] || pr=$(gh_ pr list --head "$branch" --state open --json number --jq '.[0].number // empty' 2>/dev/null || true)
    if [ -z "$pr" ]; then
      goal=$(cd "$main_wt" && for g in $pglob; do [ -f "$g" ] && grep -hF -- " $row " "$g"; done | grep -m1 -E "^- \[ \] (hold-(decision|blocked)(\([^)]*\))? )?$(printf '%s' "$row" | sed 's/[.]/\\./g') " | sed -e 's/^- \[ \] //' -e 's/ — .*//')
      url=$(gh_ pr create --base "$target" --head "$branch" --title "$(pr_title "${goal:-$row}")" --body-file "$tmp/body.md") || die "gh pr create 실패"
      pr=$(printf '%s\n' "$url" | tail -1 | sed -E 's#.*/pull/([0-9]+).*#\1#')
      printf '%s' "$pr" | grep -Eq '^[0-9]+$' || die "PR 번호를 읽지 못했다: $url"
      say "PR #$pr 를 열었다: $(printf '%s\n' "$url" | tail -1)"
    else
      gh_ pr edit "$pr" --body-file "$tmp/body.md" >/dev/null || say "PR #$pr 본문을 고치지 못했다(push는 됐다)"
      say "PR #$pr 에 끝 ${tip:0:12} 을 push했다(다시 검수한다)"
    fi
    rs set "$row" status="pr-pending" pr="$pr" pr_head="$tip" head="$tip" || exit 2
    rs unset "$row" agent_at >/dev/null 2>&1 || true
    # 실행자 일이 끝났다: 이 행의 인수 명령을 codex 허용 규칙에서 뺀다(재작업이면 dispatch가 다시 넣는다)
    "$here/exec-tests.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} codex-rules --if-exists >/dev/null 2>&1 || true
    say "다음: pr-row.sh wait $row 를 백그라운드로 띄우고 턴을 끝낸다(종료가 PR 결과 알림이다)"
    ;;

  wait)
    row="${1:-}"; shift || true; timeout=""; interval=""; until_merged=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --timeout) [ $# -ge 2 ] || die "--timeout에 초가 필요하다"; timeout="$2"; shift 2 ;;
        --interval) [ $# -ge 2 ] || die "--interval에 초가 필요하다"; interval="$2"; shift 2 ;;
        --until-merged) until_merged=1; shift ;;
        *) die "알 수 없는 인자 $1" ;;
      esac
    done
    need_row "$row"
    report_verdict() {
      local file="${3:-}"
      "$here/ap-report.sh" --root "$main_wt" --state-dir "$state_dir" --row "$row" --kind verdict --stage review --resolution "$1" --summary "PR #$pr $1 $2" ${file:+--evidence "$file" --body-file "$file"} || true
    }
    merged_wait() {
      local head actual verdict details="$j"
      finish "$row" "$(jq -r '.mergeCommit.oid // empty' <<< "$j")"
      [ -f "${HOME:-}/.config/alice/reports.conf" ] && [ "$(cfg --optional reports)" = on ] || return 0
      # 사람 병합 대기 중에는 코멘트를 조회하지 않는다. 병합 확정 뒤 통계용으로만 읽는다.
      if [ "$until_merged" -eq 1 ]; then
        details=$(gh_ pr view "$pr" --json headRefOid,comments 2>/dev/null) || return 0
      fi
      head=$(rs get "$row" pr_head 2>/dev/null) || return 0
      actual=$(jq -r '.headRefOid // empty' <<< "$details")
      [ "${actual:-$head}" = "$head" ] || return 0
      verdict=$(latest_verdict "$head" <<< "$details" | jq -r '.value')
      if [ "$verdict" = PASS ]; then report_verdict merged PASS; fi
    }
    if [ "$until_merged" -eq 1 ]; then
      # 사람이 병합할 PR: 판정은 다시 보지 않고 PR 상태만 본다(시간 한도 없음)
      [ -z "$timeout" ] || die "--until-merged에는 시간 한도가 없다(--timeout 빼고 부른다)"
      st=$(rs get "$row" status 2>/dev/null || true)
      case "$st" in
        done) say "행 $row 은 이미 완료다"; exit 0 ;;
        "pr-pending"|hold-decision) ;;
        *) die "행 $row 은 $st 다(--until-merged는 pr-pending·hold-decision인 PR 행만)" ;;
      esac
      pr=$(rs get "$row" pr) || die "행 $row 에 pr 기록이 없다"
      branch=$(rs get "$row" branch) || die "행 $row 에 branch 기록이 없다"
      say "PR #$pr 의 병합을 기다린다(${interval:-60}초 간격, 판정은 다시 보지 않는다)"
      while :; do
        j=$(gh_ pr view "$pr" --json state,mergeCommit,headRefName 2>/dev/null) || j=""
        if [ -n "$j" ]; then
          hb=$(printf '%s' "$j" | jq -r '.headRefName // ""')
          [ -z "$hb" ] || [ "$hb" = "$branch" ] || die "PR #$pr 의 head 브랜치 '$hb' 가 행 브랜치 $branch 가 아니다: 건드리지 않는다"
          case "$(printf '%s' "$j" | jq -r '.state // ""')" in
            MERGED) merged_wait; exit 0 ;;
            CLOSED) echo "pr-row: PR #$pr 이 병합 없이 닫혔다: 사용자에게 알린다(행 기록 $st 그대로)" >&2; exit 2 ;;
          esac
        fi
        sleep "${interval:-60}"
      done
    fi
    [ -n "$interval" ] || interval=30
    [ -n "$timeout" ] || timeout=$(cfg "time limit") || exit 2
    [ "$(rs get "$row" status 2>/dev/null)" = "pr-pending" ] || die "행 $row 은 pr-pending가 아니다($(rs get "$row" status 2>/dev/null || echo 기록 없음))"
    pr=$(rs get "$row" pr) || die "행 $row 에 pr 기록이 없다"
    ph=$(rs get "$row" pr_head) || die "행 $row 에 pr_head 기록이 없다"
    branch=$(rs get "$row" branch) || die "행 $row 에 branch 기록이 없다"
    runs="$(dirname "$state_dir")/runs/$row"; mkdir -p "$runs" || die "$runs 를 만들 수 없다"
    deadline=$(( $(date +%s) + timeout ))
    handled=$(rs get "$row" pr_comment 2>/dev/null || true)
    num() { rs get "$row" "$1" 2>/dev/null || echo 0; }
    save() { local f="$runs/$(date -u +%Y%m%dT%H%M%SZ)-pr$pr-$1.md"; printf '%s\n' "$2" > "$f" && printf '%s' "$f"; }
    error_out() { # <id> <사유>: ERROR 처리(세고 3 또는 13)
      local n; n=$(( $(num review_errors) + 1 ))
      rs set "$row" pr_verdict=ERROR pr_comment="$1" review_errors="$n" || exit 2
      report_verdict ERROR "$2" "${3:-}"
      if [ "$n" -ge 2 ]; then
        rs set "$row" status=hold-blocked || exit 2
        echo "ERROR 연속 ${n}회: $2. 행을 hold-blocked(검수 환경)으로 둔다"; exit 13
      fi
      echo "ERROR(연속 ${n}회): $2. 재작업 없이 pr-row.sh rerun $row 뒤 다시 wait"; exit 3
    }
    # landed_finish <병합 커밋>: PR 상태가 MERGED로 바뀌기 전에 대상에서 병합을 확인한 경우
    landed_finish() {
      finish "$row" "$1"
      [ -f "${HOME:-}/.config/alice/reports.conf" ] && [ "$(cfg --optional reports)" = on ] || return 0
      report_verdict merged PASS
    }
    while :; do
      j=$(gh_ pr view "$pr" --json state,headRefOid,mergeCommit,mergeable,comments 2>/dev/null) || j=""
      if [ -n "$j" ]; then
        state=$(printf '%s' "$j" | jq -r '.state // ""')
        case "$state" in
          MERGED) merged_wait; exit 0 ;;
          CLOSED) die "PR #$pr 이 병합 없이 닫혔다: 사람이 닫았는지 확인한다(행은 pr-pending 그대로)" ;;
        esac
        rh=$(printf '%s' "$j" | jq -r '.headRefOid // ""')
        [ -z "$rh" ] || [ "$rh" = "$ph" ] || die "PR #$pr 의 끝 ${rh:0:12} 이 기록한 pr_head ${ph:0:12} 와 다르다: 누가 push했는지 확인한다"
        v=$(latest_verdict "$ph" <<< "$j")
        if [ -n "$v" ]; then
          cid=$(jq -r '.id' <<< "$v"); val=$(jq -r '.value' <<< "$v"); ms=$(jq -r '.merge' <<< "$v")
          body=$(jq -r '.body' <<< "$v")
          if [ "$cid" != "$handled" ]; then
            case "$val" in
              PASS)
                rs set "$row" pr_verdict=PASS pr_comment="$cid" review_fails=0 review_errors=0 || exit 2; handled="$cid"
                case "$ms" in
                  merged) say "PASS: job이 병합했다. 병합을 확인한다"
                          if mc=$(landed "$ph"); then landed_finish "$mc"; exit 0; fi ;;
                  failed)
                    # 병합 명령은 실패했지만 병합이 들어갔을 수 있다: 대상에서 몇 번 확인한다
                    for k in 1 2 3; do
                      if mc=$(landed "$ph"); then say "PASS: job은 병합 실패(merge=failed)로 적었지만 $target 에 병합 커밋 ${mc:0:12} 이 있다"; landed_finish "$mc"; exit 0; fi
                      [ "$k" -eq 3 ] || sleep "$interval"
                    done
                    echo "PASS지만 job이 병합하지 못했고(merge=failed) $target 에 병합도 없다: pr-row.sh update $row 뒤 검사·submit. 코멘트 $(save pass "$body")"; exit 4 ;;
                  off) rs set "$row" status=hold-decision || exit 2
                       echo "PASS지만 job이 병합하지 않는다(--merge-on-pass 없음): 사람이 병합한다. 행을 hold-decision으로 둔다. 코멘트 $(save pass "$body"). pr-row.sh wait $row --until-merged 를 백그라운드로"; exit 10 ;;
                  *) echo "PASS지만 병합하지 않았다(merge=$ms): 검수 뒤 대상이 움직였다. pr-row.sh update $row 뒤 검사·submit. 코멘트 $(save pass "$body")"; exit 4 ;;
                esac ;;
              FAIL)
                n=$(( $(num review_fails) + 1 ))
                f=$(save fail "$body")
                rs set "$row" pr_verdict=FAIL pr_comment="$cid" review_fails="$n" review_errors=0 status=in-progress || exit 2
                report_verdict FAIL "" "$f"
                # 차단기: 같은 문제(막는 지적의 축·파일이 직전 FAIL과 겹침)로 두 번이거나 연속 상한(fail-sig.sh judge)
                it="$runs/.fail-items"; "$here/fail-sig.sh" comment "$f" > "$it" 2>/dev/null || : > "$it"
                j=$("$here/fail-sig.sh" judge "$runs/review.sig" "$it" "$n"); jrc=$?
                if [ "$jrc" -eq 12 ] || { [ "$jrc" -ne 0 ] && [ "$n" -ge 2 ]; }; then
                  case "$j" in same*) echo "FAIL이 같은 문제로 다시 났다(겹친 지적: ${j#same }, 연속 ${n}회): 차단기(SKILL §4). 지적 $f" ;; *) echo "FAIL 연속 ${n}회(상한): 차단기(SKILL §4). 지적 $f" ;; esac
                  exit 12
                fi
                echo "FAIL: 지적을 dispatch.sh $row --fix $f 로 보낸다(같은 실행자 세션)"; exit 1 ;;
              ESCALATE)
                f=$(save escalate "$body")
                rs set "$row" pr_verdict=ESCALATE pr_comment="$cid" review_errors=0 status=hold-decision || exit 2
                report_verdict ESCALATE "" "$f"
                echo "ESCALATE: 행을 hold-decision으로 둔다. 병합은 사람이 한다(PR #$pr, 라벨 alice:decision-needed). 사유 $f. 질문을 사용자에게 알리고 pr-row.sh wait $row --until-merged 를 백그라운드로"; exit 10 ;;
              ERROR)
                f=$(save error "$body")
                if ! printf '%s' "$body" | grep -q '^- 게이트 오류:' &&
                   printf '%s' "$body" | grep -Eiq 'usage limit|rate limit|limit reached|사용량 한도|사용 한도'; then
                  rs set "$row" pr_verdict=ERROR pr_comment="$cid" || exit 2
                  report_verdict ERROR "사용량 한도" "$f"
                  echo "ERROR: 검수자(claude) 사용량 한도로 보인다. 세지 않는다: 잔량이 돌아온 뒤 pr-row.sh rerun $row. 코멘트 $f"; exit 30
                fi
                error_out "$cid" "검수 job이 판정을 끝내지 못했다(코멘트 $f)" "$f" ;;
              *) die "모르는 판정 $val (코멘트 $cid)" ;;
            esac
          fi
        else
          if [ "$(printf '%s' "$j" | jq -r '.mergeable // ""')" = CONFLICTING ]; then
            echo "PR #$pr 이 대상과 충돌한다: pr-row.sh update $row 뒤 검사·submit"; exit 4
          fi
          # 판정 코멘트 없이 끝난 검수 job(runner 오류 등)
          rj=$(gh_ run list --workflow "$(review_wf)" --branch "$branch" --json databaseId,attempt,headSha,status,conclusion --limit 20 2>/dev/null) || rj=""
          done_run=$(printf '%s' "$rj" | jq -r --arg h "$ph" '[.[]? | select(.headSha == $h and .status == "completed" and .conclusion != "success")] | first
            | if . == null then empty else "run-\(.databaseId)-\(.attempt // 1)\t\(.conclusion)" end' 2>/dev/null)
          if [ -n "$done_run" ] && [ "$(printf '%s' "$done_run" | cut -f1)" != "$handled" ]; then
            error_out "$(printf '%s' "$done_run" | cut -f1)" "검수 job이 판정 코멘트 없이 끝났다($(printf '%s' "$done_run" | cut -f2))"
          fi
        fi
      fi
      if [ "$(date +%s)" -ge "$deadline" ]; then error_out "${handled:-none}" "${timeout}초 안에 판정·병합이 없다(runner가 꺼졌는지 본다)"; fi
      sleep "$interval"
    done ;;

  update)
    row="${1:-}"; need_row "$row"
    st=$(rs get "$row" status 2>/dev/null || true)
    case "$st" in in-progress|"pr-pending") ;; *) die "행 $row 은 $st 다(in-progress·pr-pending인 행만 갱신한다)" ;; esac
    wt=$(rs get "$row" worktree) || die "행 $row 에 worktree 기록이 없다"
    ff_target
    ot="refs/remotes/origin/$target"
    # 지난 update가 스테이징해 둔 반영 병합: 같은 대상이면 할 일 없음, 대상이 더 움직였으면 되돌리고 새로 반영한다
    if mh=$(pending_merge); then
      if [ "$mh" = "$(git -C "$wt" rev-parse "$ot")" ]; then
        rs set "$row" status=in-progress || exit 2
        say "행 $row 에 origin/$target 반영 병합이 이미 스테이징돼 있다. 다음: row-check.sh $row 뒤 pr-row.sh submit $row --report <파일>(submit이 반영 커밋을 먼저 만든다)"
        exit 0
      fi
      git -C "$wt" merge --abort || die "스테이징해 둔 지난 반영 병합을 되돌리지 못했다"
      say "스테이징해 둔 지난 반영 병합(${mh:0:12})을 되돌리고 새 origin/$target 을 반영한다"
    fi
    [ -z "$(git -C "$wt" status --porcelain)" ] || die "행 worktree $wt 가 깨끗하지 않다"
    base=$(rs get "$row" base) || die "행 $row 에 base 기록이 없다"
    # 아직 한 번도 내지 않은 행(PR 직렬로 줄 선 행 등)은 계획의 행 블록이 그대로 있어야 한다: 완료 기록은 첫 submit이 만든다
    if row_recorded "$base"; then recorded=1; else recorded=0; fi
    if git -C "$wt" merge-base --is-ancestor "$ot" HEAD; then say "행 $row 은 이미 origin/$target 을 담고 있다"; exit 0; fi
    git -C "$wt" merge -q --no-ff --no-commit "$ot" >/dev/null 2>&1 || true
    git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null || die "origin/$target 병합을 시작하지 못했다"
    # 계획 파일: 대상 쪽 글에서 이 행 블록과 이 행에 대한 의존만 지운 글(아직 내지 않은 행이면 대상 쪽 글 그대로)
    for f in $( { git -C "$wt" ls-tree -r --name-only "$ot"; git -C "$wt" diff --name-only --diff-filter=U; } | sort -u); do
      is_plan_path "$f" || continue
      if git -C "$wt" cat-file -e "$ot:$f" 2>/dev/null; then
        if ! (set -o pipefail; git -C "$wt" show "$ot:$f" | if [ "$recorded" -eq 1 ]; then "$here/plan-row.sh" record "$row"; else cat; fi > "$wt/$f.pr-row.tmp" &&
              mv "$wt/$f.pr-row.tmp" "$wt/$f" && git -C "$wt" add -- "$f"); then
          rm -f "$wt/$f.pr-row.tmp"
          git -C "$wt" merge --abort
          die "대상 쪽 $f 에 완료 기록을 반영하지 못했다"
        fi
      fi
    done
    left=$(git -C "$wt" diff --name-only --diff-filter=U)
    if [ -n "$left" ]; then
      git -C "$wt" merge --abort
      echo "pr-row: origin/$target 과 충돌한다(되돌렸다): $(echo $left). 한 번 풀어 볼지(dispatch.sh --fix) hold-blocked으로 둘지 메인이 정한다" >&2
      exit 3
    fi
    if ! merge_commit "대상 반영: origin/$target"; then
      # 커밋 hook 거부(검사하지 않은 트리): 병합을 스테이징한 채 두고 검사 뒤 submit이 커밋한다
      if git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null && [ -z "$(git -C "$wt" diff --name-only)" ]; then
        rs set "$row" status=in-progress || exit 2
        say "반영 커밋을 커밋 hook이 거부했다(위 출력, 검사하지 않은 트리): origin/$target 반영 병합을 스테이징한 채 둔다. 다음: row-check.sh $row 로 이 트리를 검사한 뒤 pr-row.sh submit $row --report <파일>(submit이 반영 커밋을 먼저 만든다)"
        exit 0
      fi
      git -C "$wt" merge --abort; die "반영 커밋을 만들지 못했다(hook 거부 등)"
    fi
    rs set "$row" status=in-progress || exit 2
    say "행 $row 에 origin/$target($(git -C "$wt" rev-parse --short "$ot"))을 반영했다. 다음: row-check.sh $row 뒤 pr-row.sh submit $row --report <파일>"
    ;;

  rerun)
    row="${1:-}"; need_row "$row"
    [ "$(rs get "$row" status 2>/dev/null)" = "pr-pending" ] || die "행 $row 은 pr-pending가 아니다"
    ph=$(rs get "$row" pr_head) || die "pr_head 기록이 없다"; branch=$(rs get "$row" branch) || die "branch 기록이 없다"
    pr=$(rs get "$row" pr) || die "PR 번호가 없다"
    j=$(gh_ pr view "$pr" --json headRefOid,baseRefOid,comments) || die "PR #$pr 판정을 읽지 못했다"
    [ "$(jq -r '.headRefOid' <<< "$j")" = "$ph" ] || die "PR 끝이 pr_head와 다르다"
    v=$(latest_verdict "$ph" <<< "$j") || die "판정을 읽지 못했다"
    reviewed=$(jq -r '.base' <<< "$v")
    # 판정 코멘트 없이 끝난 job도 다시 돌릴 수 있다.
    if [ -n "$reviewed" ]; then
      current=$(jq -er '.baseRefOid // empty' <<< "$j") || die "PR 대상 끝을 읽지 못했다"
      if [ "$reviewed" != "$current" ]; then
        say "대상이 움직였다($reviewed → $current). 옛 workflow를 다시 돌리지 않는다. pr-row.sh update $row 뒤 row-check.sh $row → submit"
        exit 4
      fi
    fi
    id=$(gh_ run list --workflow "$(review_wf)" --branch "$branch" --json databaseId,headSha --limit 20 | jq -r --arg h "$ph" '[.[] | select(.headSha == $h)] | first | .databaseId // empty') ||
      die "검수 job 목록을 읽지 못했다"
    [ -n "$id" ] || die "끝 ${ph:0:12} 의 검수 job이 없다"
    gh_ run rerun "$id" >/dev/null || die "gh run rerun $id 실패"
    say "검수 job $id 을 다시 돌린다. 다음: pr-row.sh wait $row" ;;

  plan)
    [ $# -eq 0 ] || die "plan은 인자를 받지 않는다"
    [ -z "$(git -C "$main_wt" status --porcelain --untracked-files=no)" ] || die "본 worktree가 깨끗하지 않다: 계획 행을 커밋한 뒤 낸다"
    ff_target
    ot="refs/remotes/origin/$target"
    n=$(git -C "$main_wt" rev-list --count "$ot..HEAD")
    [ "$n" -gt 0 ] || { say "$target 에 origin/$target 에 없는 커밋이 없다: 낼 계획이 없다"; exit 0; }
    plan_only "$ot" HEAD || die "origin/$target 에 없는 커밋이 계획 파일 밖도 바꿨다: 계획 커밋만 낸다(사람이 확인한다)"
    "$here/plan-lint.sh" --root "$main_wt" >/dev/null 2>&1 || die "계획 파일 형식 오류(plan-lint.sh --root $main_wt): 고친 뒤 낸다"
    # 이미 열린 계획 PR이 있으면 새로 열지 않는다(rebase로 끝이 바뀌면 브랜치 이름도 바뀌어 같은 계획 PR이 둘 생긴다. force push는 하지 않는다)
    open=$(gh_ pr list --state open --json number,headRefName --jq '[.[] | select(.headRefName | startswith("alice-plan-"))] | .[0].number // empty' 2>/dev/null || true)
    if [ -n "$open" ]; then
      say "계획 PR #$open 이 아직 열려 있다: 새로 열지 않는다. 그 PR이 병합된 뒤(sync) 남은 계획 커밋이 있으면 다시 plan"
      exit 0
    fi
    h=$(git -C "$main_wt" rev-parse HEAD); pb="alice-plan-${h:0:12}"
    git -C "$main_wt" push -q origin "$h:refs/heads/$pb" || die "계획 브랜치 $pb push가 거부됐다"
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/pr-row.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
    trap 'rm -rf "$tmp"' EXIT
    { printf '계획 행 추가(pr-row.sh plan). 계획 파일만 바꾼다.\n\n'; git -C "$main_wt" log --reverse --format='- %s' "$ot..$h"; } > "$tmp/body.md"
    url=$(gh_ pr create --base "$target" --head "$pb" --title "$(pr_title "계획: $(git -C "$main_wt" log -1 --format=%s "$h")")" --body-file "$tmp/body.md") || die "gh pr create 실패"
    pr=$(printf '%s\n' "$url" | tail -1 | sed -E 's#.*/pull/([0-9]+).*#\1#')
    say "계획 PR #$pr($pb, 커밋 $n 개)을 냈다. 검수 job(행 없이)이나 사람이 병합하면 pr-row.sh sync가 $target 을 맞춘다. 새 행은 그 뒤 시작한다" ;;

  sync)
    ff_target
    n=0
    for r in $(rs rows); do
      pr=$(rs get "$r" pr 2>/dev/null) || continue
      st=$(rs get "$r" status 2>/dev/null || true)
      case "$st" in "pr-pending"|hold-*) ;; *) continue ;; esac
      j=$(gh_ pr view "$pr" --json state,mergeCommit,headRefName 2>/dev/null) || { say "행 $r: PR #$pr 을 읽지 못했다"; continue; }
      hb=$(printf '%s' "$j" | jq -r '.headRefName // ""')
      if [ "$hb" != "$(rs get "$r" branch 2>/dev/null)" ]; then say "행 $r: PR #$pr 의 head 브랜치 '$hb' 가 행 브랜치가 아니다: 건드리지 않는다"; continue; fi
      case "$(printf '%s' "$j" | jq -r '.state // ""')" in
        MERGED) finish "$r" "$(printf '%s' "$j" | jq -r '.mergeCommit.oid // empty')"; n=$((n+1)) ;;
        CLOSED) say "행 $r: PR #$pr 이 병합 없이 닫혔다(기록 $st 그대로)" ;;
        *) say "행 $r: PR #$pr 열림($st)" ;;
      esac
    done
    say "동기화: $target = $(git -C "$main_wt" rev-parse --short HEAD), 새로 완료 $n 행" ;;

  *) die "알 수 없는 명령 $cmd" ;;
esac
}

main "$@"; exit
