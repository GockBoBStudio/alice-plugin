#!/bin/bash
# dispatch.sh: 실행자를 부르는 유일한 길(D3·E2). 새 위임·재개·수정·인계가 모두 이 경로로 간다.
#   dispatch.sh [옵션] <행> [--resume <세션>] [--fix <지시 파일>]
#   --root <dir>         행 worktree(기본: 지금 git 루트). 실행자가 도는 곳이다. 설정·브리프 출처(CLAUDE.md·주의사항·계획 행과 등급)는
#                        대상 브랜치에 선 본 worktree에서 읽는다: 행 worktree는 갈라진 뒤 메인이 대상에 고친 행 줄·등급·영역·주의사항을 모른다
#   --start <디렉터리>   새 행을 시작한다: 본 worktree가 선 대상 브랜치 끝에서 설정 "branch" 이름의 행 브랜치와 이 디렉터리의
#                        worktree를 만들고 거기서 위임한다(--root는 저장소 안 아무 곳). 브랜치·디렉터리가 이미 있거나 행 상태가
#                        진행·merge-pending면 거부. 브리프·등급·사전 점검·병렬·실행자 고르기는 본 worktree(같은 트리)에서 먼저 끝내고,
#                        거부(2·30·31·20 전 모든 판정)가 없을 때만 잠금 안에서 만든 뒤 곧바로 행 상태(branch·worktree·base)를 적는다.
#                        만든 뒤 행 상태에 적기 전에 거부·오류·신호로 끝나면 만든 worktree·브랜치를 지운다. 행 상태는 지난 기록(보류 뒤
#                        다시 여는 행 등)을 잇지 않고 새로 쓴다. 그래서 거부되면 아무것도 남지 않고 다시 --start로 부른다. --dry-run이면 만들지 않고 말만 한다
#   --state-dir <dir>    행 상태 디렉터리(기본: rowstate.sh dir). 실행 기록은 그 옆 runs/<행>/ 에 둔다
#   --brief <파일>       brief.sh로 만든 뒤 행 맞춤 지시를 덧붙인 브리프. 머리의 출처 sha256이 지금 출처와 다르면 거부한다.
#                        brief.sh는 브리프에 적힌 경로가 아니라 이 디렉터리의 brief.sh 해시와 비교하고, 없거나 다르면
#                        "brief.sh가 바뀜: brief.sh 다시"로 거부한다.
#                        없으면 brief.sh로 지금 출처에서 새로 만든다
#   --fix <파일>         수정·인계 지시. 기록된 세션이 있으면 같은 실행자의 그 세션을 잇고, 없으면(또는 --skip과 함께면) 새로 고른
#                        실행자에게 인계한다. 인계는 기준 커밋 위에 남은 작업을 이어받아 고친다(깨끗한 트리를 요구하지 않는다)
#   --resume <세션>      기록된 실행자의 이 세션을 잇는다
#   --skip <실행자>      이 실행자를 빼고 새로 고른다(여러 번). 기록된 세션을 잇지 않는다(실행자 교체)
#   --grade high|mid|low     행 줄에 "grade: high|mid|low"가 없을 때만 준다(low는 모델 표의 low 칸, 없으면 mid 칸 모델)
#   --quota-json <파일>  잔량 JSON(시험용). 없으면 python3 -I scripts/agent-quota.py
#   --dry-run            방식·실행자·모델·명령과 보낼 프롬프트 전문을 stdout에 내고 끝낸다(아무것도 띄우거나 쓰지 않음, exit 0)
#   --sent <실행 디렉터리> [--session <id>]
#                        Claude 차례(exit 20) 뒤 메인이 실제로 보냈음을 적는다: 그 실행의 브리프를 "지난 발송"(재개 때 새 주의사항
#                        차이의 기준)으로 삼고, --session이 있으면 세션(agent id)을 적는다. 셸 실행자는 dispatch.sh가 띄운 뒤 스스로 적는다
# 새 위임(인계 포함)은 행이 시작할 수 있어야 한다(ap-status.sh --can-start: 열린 행, 보류 접두 없음, 의존 칸이 있고 의존한 행이
#   모두 닫힘). 설정 "parallel"이 끔이면 다른 행이 진행·merge-pending·pr-pending인 동안 새 위임을 미룬다(exit 31). 재개·수정은 이 둘을 보지 않는다.
# 설정 "preflight"이 있으면 실행자를 띄우기 전에(미리보기 제외) 행 worktree(--start면 본 worktree)에서 돌리고 실패하면 거부한다(exit 2).
# 프롬프트: 브리프 전문. 재개면 앞에 "다시 읽어라" 머리를, 뒤에 지난 발송 뒤 생긴 유효 주의사항을 붙이고, --fix면 그 지시를 붙인다.
#   보내기 전 brief.sh --check를 통과해야 한다.
# 실행자 고르기(새 위임): 모델 표(models.sh)에서 high·mid이 있는 도구를 잔량 JSON의 weekly_remaining_pct(주간 남은 %)가 큰 순서로 보고,
#   잔량 eligible이고 다른 행이 점유하지 않은 첫 실행자. 같으면 모델 표 줄 순서, 잔량 값이 없는 도구(조회기 없음 등)는 맨 뒤.
#   점유: 실행자가 실제로 일하는 동안만이다. 다른 행 상태 파일의 실행자 가운데 그 행의 pid가 살아 있는 dispatch.sh·ap-run.sh이거나
#   (셸 실행자), 상태 진행이고 pending(발송 대기)·agent_at(보낸 뒤 row-check.sh 전)이 있는 것(Claude 실행자, 보낸 지 "time limit"가 지나면
#   서브에이전트가 끊긴 것으로 보고 놓는다). 상태 "in-progress"만으로는 점유하지 않는다:
#   검사·검수·FAIL 수정 대기·pr-pending 중인 행과 끊긴 행(pid가 죽음)은 실행자를 놓고, FAIL 지적을 받은 행은 수정 위임(--fix) 때 다시 잡는다.
#   고르기부터 점유 기록(상태·자기 pid)까지는 전역 잠금(<상태 디렉터리 옆>/dispatch.lock) 안에서 한다.
# 셸 실행자는 ap-run.sh(시간 한도 = 설정 "time limit")로 감싸 행 worktree에서 띄우고 끝날 때까지 기다린다.
#   환경에 GIT_CONFIG_PARAMETERS로 core.hooksPath=<스킬>/executor-githooks를 더해 커밋·병합·푸시를 막는다(E2).
#   hook은 AUTOPILOT_GIT_COMMON_DIR(이 저장소의 git common dir)인 저장소만 지킨다(시험이 만드는 임시 저장소는 그대로 둔다).
#   pre-push는 --no-verify로 건너뛸 수 있어서 이 저장소의 원격 push URL(과 이 저장소 경로)을 막힌 URL로 바꾸는 url.<막힘>.pushInsteadOf
#   (pushurl이 따로 있는 원격은 insteadOf)도 함께 넣는다. 이 장치들은 우발적인 커밋·푸시를 막을 뿐, 일부러 끄는 길은 changeset.sh와
#   merge-row 도장 확인이 잡는다.
#   GIT_CONFIG_COUNT/KEY/VALUE는 쓰지 않는다: Codex는 이름에 KEY가 든 환경 변수를 지우고, 그러면 git이 모든 명령에서 멈춘다.
#   dispatch.sh가 TERM·INT·HUP을 받으면 ap-run.sh(와 그 프로세스 그룹)를 멈추고, 행 상태에 interrupted(신호·시각)와 그때까지 출력에서
#   읽은 세션을 적은 뒤 끝난다. 끊긴 행은 ap-status.sh가 "끊김"으로 보이고, dispatch.sh <행> --fix <지시 파일>로 같은 세션을 잇는다.
#   실행자 환경에는 AUTOPILOT_EXECUTOR·AUTOPILOT_ROW도 넣는다(프로젝트의 검사 스크립트가 실행자 안에서 도는 것을 거부할 수 있게).
#   띄울 명령이 codex면 직전에 exec-tests.sh codex-rules로 설정에 따라 codex 허용 규칙 파일을 갱신하거나 지운다(실패해도 띄운다).
# 행 상태 파일(rowstate.sh)에 status·branch·worktree·base·executor·started_at, 도는 동안 pid, 끝나면 session을 쓴다.
#   새 위임(인계·--start 포함)은 새 시도라 rowstate.sh begin으로 쓴다: 지난 시도의 head·red·reviews·check_fails·session·pending은 남지 않는다.
#   base는 처음 한 번만 정하고 바꾸지 않는다(changeset.sh가 몰래 커밋을 잡는 기준).
# exit 0  실행자가 exit 0으로 끝남(결과 출력)
#      1  실행자가 실패(시간 한도 142 포함, 사유 출력). exit 0이어도 일을 하지 못했으면 1이다: 출력(stdout, 결과 파일·JSON의
#         response/result)이 비었거나 headless 권한 거부(알려진 거부 문구, JSON denied_actions가 있고 응답이 빔). 사유와 거부된 도구를 낸다
#      2  거부·쓰는 법·설정 오류(옛 브리프, 브리프 점검 실패, 이미 실행 중, 행 브랜치 아님, 시작할 수 없는 행, 사전 점검 실패,
#         잠금을 못 잡음 등)
#      20 Claude 차례: 메인이 Agent 도구(재개면 SendMessage)로 프롬프트 파일을 보내고 dispatch.sh <행> --sent <실행 디렉터리>를 부른다.
#         보내기를 기다리는 동안 행 상태에 pending(실행 디렉터리)·pending_sha(프롬프트 sha256, 끝 줄바꿈 뺌)를 적는다: claude-hook.sh가
#         Agent·SendMessage 프롬프트를 이것과 대조한다. --sent가 지운다
#      30 잔량 게이트를 통과한 실행자가 없다(대기, recheck_at 출력)
#      31 통과한 실행자가 모두 다른 행에 점유됨(새 위임), 이어 갈 실행자가 다른 행에 점유됨(재개·수정), 또는 parallel off인데 다른 행이
#         진행·merge-pending(새 위임). 대기다: 행을 포기·보류하지 않고, 다른 작업의 완료 알림이 오면 같은 명령을 다시 부른다
#      128+신호  dispatch.sh가 신호를 받아 실행을 멈춤
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
skill=$(cd "$here/.." && pwd -P)
die() { echo "dispatch: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq가 필요하다"

root=""; state_dir=""; brief_in=""; fix=""; resume=""; skips=" "; grade=""; quota_json=""; dry=0; row=""; sent=""; sent_sess=""; start_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root|--state-dir|--brief|--fix|--resume|--skip|--grade|--quota-json|--sent|--session|--start)
      [ $# -ge 2 ] || die "$1 에 값이 필요하다"
      case "$1" in
        --root) root="$2" ;; --state-dir) state_dir="$2" ;; --brief) brief_in="$2" ;; --fix) fix="$2" ;;
        --resume) resume="$2" ;; --skip) skips="$skips$2 " ;; --grade) grade="$2" ;; --quota-json) quota_json="$2" ;;
        --sent) sent="$2" ;; --session) sent_sess="$2" ;; --start) start_dir="$2" ;;
      esac
      shift 2 ;;
    --dry-run) dry=1; shift ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) [ -z "$row" ] || die "행은 하나만 준다"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "사용: dispatch.sh [옵션] <행> [--resume <세션>] [--fix <지시 파일>]"
case "$row" in */*|.*) die "행 ID가 올바르지 않다: '$row'" ;; esac
case "$grade" in ""|high|mid|low) ;; *) die "--grade는 high·mid·low" ;; esac
[ -z "$resume" ] || [ "$skips" = " " ] || die "--resume과 --skip은 함께 줄 수 없다(이어 가기와 실행자 교체)"
[ -z "$sent_sess" ] || [ -n "$sent" ] || die "--session은 --sent와 함께 준다"
[ -z "$fix" ] || [ -f "$fix" ] || die "수정 지시 파일 $fix 이 없다"
[ -z "$start_dir" ] || { [ -z "$resume" ] && [ -z "$fix" ] && [ -z "$sent" ]; } || die "--start는 새 행에만 준다(--resume·--fix·--sent와 함께 줄 수 없다)"
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: --root <dir>"
fi
root=$(cd "$root" && pwd -P) || die "$root 로 갈 수 없다"
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }
cfg() { "$here/ap-config.sh" --root "$main_wt" "$@"; }
state_dir=$(rs dir) || exit 2
. "$here/aplock.sh"
main_wt=$(git -C "$root" worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "본 worktree를 찾지 못했다"
runs="$(dirname "$state_dir")/runs/$row"
hooks="$skill/executor-githooks"
lock="$(dirname "$state_dir")/dispatch.lock"

# --sent: Claude 차례 뒤 메인이 보냈음을 적는다
if [ -n "$sent" ]; then
  sent_dir=$(cd "$sent" 2>/dev/null && pwd -P) || die "실행 디렉터리 $sent 가 없다"
  runs_p=$(cd "$runs" 2>/dev/null && pwd -P) || die "행 $row 의 실행 기록($runs)이 없다"
  [ "$(dirname "$sent_dir")" = "$runs_p" ] || die "$sent 는 행 $row 의 실행 디렉터리($runs/<시각>-<실행자>)가 아니다"
  [ -f "$sent_dir/brief.md" ] || die "$sent_dir/brief.md 가 없다: dispatch.sh가 만든 실행 디렉터리가 아니다"
  cp "$sent_dir/brief.md" "$runs/sent.md" || die "$runs/sent.md 에 쓰지 못했다"
  if [ -n "$sent_sess" ]; then rs set "$row" session="$sent_sess" || exit 2; fi
  # 보낸 서브에이전트가 도는 동안 Claude를 점유한다(row-check.sh가 지운다)
  rs set "$row" agent_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)" || exit 2
  rs unset "$row" pending pending_sha >/dev/null 2>&1 || true
  echo "dispatch: 행 $row 발송 기록: $sent_dir${sent_sess:+, 세션 $sent_sess}"
  exit 0
fi

[ -x "$hooks/pre-commit" ] && [ -x "$hooks/reference-transaction" ] || die "$hooks 의 hook이 없다"
case "$hooks" in *"'"*) die "hook 경로에 작은따옴표가 있으면 GIT_CONFIG_PARAMETERS에 넣을 수 없다: $hooks" ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/dispatch.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
claimed=0; apr=""; created_wt=""; created_branch=""
# 끝날 때: 잡은 잠금을 풀고, 상태 파일의 pid가 아직 자기 것이면 지운다. --start가 만든 worktree·브랜치를 행 상태에 적기 전에
#   끝났으면(거부·오류·신호) 그 둘을 지운다(만든 직후라 실행자의 작업이 없다)
on_exit() {
  if [ -n "$created_wt" ]; then
    # 만든 직후라 worktree는 깨끗하고 브랜치는 대상 끝이다: --force·-D 없이 지운다. 안 되면 지우지 않고 알린다
    if git -C "$main_wt" worktree remove "$created_wt" >/dev/null 2>&1 && git -C "$main_wt" branch -d "$created_branch" >/dev/null 2>&1; then
      echo "dispatch: 이 실행이 만든 worktree $created_wt 와 브랜치 $created_branch 를 지웠다" >&2
    else
      echo "dispatch: 이 실행이 만든 worktree $created_wt·브랜치 $created_branch 를 지우지 못했다: 확인한 뒤 git worktree remove·git branch -d" >&2
    fi
  fi
  lock_release
  if [ "$claimed" = 1 ] && [ "$(rs get "$row" pid 2>/dev/null || true)" = "$$" ]; then rs unset "$row" pid pid_start >/dev/null 2>&1 || true; fi
  rm -rf "$tmp"
}
trap on_exit EXIT
report_executor() {
  "$here/ap-report.sh" --root "$main_wt" --state-dir "$state_dir" --kind executor --row "$row" --stage orchestration --summary "$1" --exit "$2" --evidence "$out" || true
}
# 신호를 받으면 ap-run.sh에 넘겨(그룹 전체를 멈춘다) 끝나기를 기다린 뒤 128+신호로 끝난다
on_signal() {
  local s=""
  trap '' TERM INT HUP
  if [ -n "$apr" ]; then
    kill -TERM "$apr" 2>/dev/null; wait "$apr" 2>/dev/null; rs unset "$row" pid pid_start >/dev/null 2>&1 || true
    # 끊김 표지와 그때까지 출력에서 읽은 세션(같은 세션을 --fix로 잇는다)
    rs set "$row" interrupted="신호 $1 $(date -u +%Y-%m-%dT%H:%M:%SZ) 실행 $out" >/dev/null 2>&1 || true
    s=$(read_session)
    if [ -n "$s" ]; then rs set "$row" session="$s" >/dev/null 2>&1 || true; fi
    report_executor "신호 $1 끊김, --fix 인계 필요" "$2"
    echo "dispatch: 행 $row 끊김: dispatch.sh $row --fix <지시 파일>로 이어 간다${s:+(세션 $s)}" >&2
  fi
  echo "dispatch: 신호 $1 을 받아 멈췄다${apr:+(ap-run pid $apr 정리)}" >&2
  exit "$2"
}
trap 'on_signal TERM 143' TERM; trap 'on_signal INT 130' INT; trap 'on_signal HUP 129' HUP
# 전역 잠금: 고르기부터 점유 기록까지(aplock.sh). 60초 안에 못 잡으면 거부한다(잠금을 열 수 없으면 aplock이 사유를 낸다)
take_lock() {
  local rc=0
  lock_take "$lock" 60 "dispatch.sh(행 $row)" || rc=$?
  case "$rc" in 0) ;; 1) die "잠금 $lock 을 60초 안에 잡지 못했다(주인 $(lock_owner "$lock"))" ;; *) die "잠금 $lock 을 잡을 수 없다(위 사유)" ;; esac
}
release_lock() { lock_release; }

# 시작할 수 있는 행인가(새 위임): 계획만 보고 ap-status.sh가 판정한다
check_can_start() {
  local why
  why=$("$here/ap-status.sh" --root "$main_wt" --can-start "$row") || die "$why: 실행 가능한 행은 ap-status.sh --next에서 고른다"
}

# --start: 대상 브랜치 끝에서 행 브랜치·worktree를 만든다
if [ -n "$start_dir" ]; then
  check_can_start
  case "$(rs get "$row" status 2>/dev/null || true)" in in-progress|"merge-pending"|"pr-pending") die "행 $row 은 이미 $(rs get "$row" status) 다: 기록된 worktree에서 --root로 부른다" ;; esac
  pattern=$(cfg "branch") || exit 2
  want="${pattern//\{row\}/$row}"
  target=$(git -C "$main_wt" symbolic-ref --short -q HEAD) || die "본 worktree $main_wt 가 브랜치에 서 있지 않다(대상 브랜치에 둔다)"
  git -C "$main_wt" rev-parse -q --verify "refs/heads/$want" >/dev/null && die "행 브랜치 $want 이 이미 있다: 그 worktree에서 --root로 부르거나 abort-row.sh로 정리한다"
  [ ! -e "$start_dir" ] || die "$start_dir 이 이미 있다: 새 디렉터리를 준다"
  [ -z "$(git -C "$main_wt" status --porcelain --untracked-files=no)" ] || die "본 worktree $main_wt 에 커밋하지 않은 변경이 있다: 브리프·사전 점검을 대상 끝 트리에서 하도록 깨끗하게 둔 뒤 부른다"
  # 만들기 전 판정(브리프·등급·사전 점검·병렬·실행자)은 대상 끝과 같은 트리인 본 worktree에서 한다. 만드는 것은 8단계(잠금 안)
  start_target="$target"; start_branch="$want"
  root=$(cd "$main_wt" && pwd -P)
  # 프롬프트에 싣는 행 worktree 경로: 만들기 전이라 아직 없는 디렉터리를, 있는 가장 가까운 윗 디렉터리의 pwd -P에 이어 만든다(8단계가 같은 값인지 확인)
  start_wt="$start_dir"
  case "$start_wt" in /*) ;; *) start_wt="$PWD/$start_wt" ;; esac
  # 정규화: 끝의 / 와 /. , 겹친 / , /./ 를 걷어낸다(git이 만드는 경로와 같게)
  while :; do case "$start_wt" in */.) start_wt="${start_wt%/.}" ;; */) start_wt="${start_wt%/}" ;; *) break ;; esac; done
  slash=/
  while [[ "$start_wt" == *//* ]]; do start_wt=${start_wt//\/\//$slash}; done
  while [[ "$start_wt" == */./* ]]; do start_wt=${start_wt//\/.\//$slash}; done
  start_tail=""
  while [ ! -d "$start_wt" ]; do
    [ "${start_wt##*/}" != .. ] || die "--start 경로 $start_dir 의 없는 부분에 .. 이 있다: .. 없는 경로를 준다"
    start_tail="/${start_wt##*/}$start_tail"; start_wt="${start_wt%/*}"; [ -n "$start_wt" ] || start_wt=/
  done
  start_base=$(cd "$start_wt" && pwd -P) || die "--start 경로의 윗 디렉터리 $start_wt 에 들어갈 수 없다"
  [ "$start_base" != / ] || start_base=""
  start_wt="$start_base$start_tail"
  start_dir="$start_wt"
  [ "$dry" -eq 0 ] || echo "== --start(미리보기): $target 끝에서 행 브랜치 $want 와 worktree $start_dir 를 만든다"
fi

# 1. 브리프: --brief는 출처 표지가 지금 출처와 같아야 한다. 없으면 지금 출처에서 만든다.
stale_sources() { # <브리프>: 바뀐 출처를 줄마다. 표지가 하나도 없으면 1. brief.sh는 $here/brief.sh 해시와 비교
  local h p f cur n=0 saw_self=0 self
  self=$("$here/sha256.sh" "$here/brief.sh")
  while read -r h p; do
    n=$((n+1))
    case "$p" in /*) f="$p" ;; *) f="$main_wt/$p" ;; esac
    case "$f" in
      */brief.sh|brief.sh)
        saw_self=1
        [ "$h" = "$self" ] || echo "brief.sh"
        continue
        ;;
    esac
    if [ ! -f "$f" ]; then echo "$p(없음)"; continue; fi
    cur=$("$here/sha256.sh" "$f")
    [ "$cur" = "$h" ] || echo "$p"
  done <<EOF
$(sed -n -E 's/^<!-- 출처: (.*) sha256:([0-9a-f]{64}) -->$/\2 \1/p' "$1")
EOF
  [ "$saw_self" -eq 1 ] || echo "brief.sh"
  [ "$n" -gt 0 ]
}
if [ -n "$brief_in" ]; then
  [ -f "$brief_in" ] || die "브리프 $brief_in 이 없다"
  grep -qF "<!-- brief.sh 행=$row " "$brief_in" || die "브리프 $brief_in 은 행 $row 를 brief.sh로 만든 것이 아니다(머리 표지 없음)"
  changed=$(stale_sources "$brief_in") || die "브리프 $brief_in 에 출처 표지가 없다: brief.sh $row 로 다시 만든다"
  if [ -n "$changed" ]; then
    selfc="" otherc=""
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      case "$line" in
        brief.sh|*/brief.sh) selfc="${selfc}${line}
" ;;
        *) otherc="${otherc}${line}
" ;;
      esac
    done <<EOF
$changed
EOF
    if [ -n "$selfc" ]; then
      echo "dispatch: brief.sh가 바뀜: brief.sh 다시. 브리프 $brief_in 을 만든 뒤 바뀐 출처:" >&2
      printf '%s' "$selfc" | sed 's/^/- /' >&2
    fi
    if [ -n "$otherc" ]; then
      echo "dispatch: 새 주의사항: brief.sh 다시. 브리프 $brief_in 을 만든 뒤 바뀐 출처:" >&2
      printf '%s' "$otherc" | sed 's/^/- /' >&2
    fi
    echo "brief.sh $row 로 다시 만들고 행 맞춤 지시를 다시 덧붙인다." >&2
    exit 2
  fi
  cp "$brief_in" "$tmp/brief.md"
else
  "$here/brief.sh" --root "$main_wt" "$row" > "$tmp/brief.md" || exit 2
fi

# 2. grade: 행 줄의 "grade: high|mid|low"
row_line=$(awk '/^## Rows \(/ { getline; print; exit }' "$tmp/brief.md")
row_grade=$(printf '%s\n' "$row_line" | awk -F ' — ' '{ for (i=2; i<=NF; i++) if (sub(/^grade: */, "", $i)) { sub(/ +$/, "", $i); print $i; exit } }')
case "$row_grade" in ""|high|mid|low) ;; *) die "행 $row 등급은 high·mid·low" ;; esac
if [ -n "$row_grade" ]; then
  [ -z "$grade" ] || [ "$grade" = "$row_grade" ] || die "행 $row 의 등급은 $row_grade 인데 --grade $grade 를 줬다: 행 줄을 고친다"
  grade="$row_grade"
fi
[ -n "$grade" ] || die "행 $row 줄(본 worktree $main_wt 의 계획 파일)에 'grade: high|mid|low'가 없다: 대상 브랜치의 행 줄에 적는다(high: 엔진·룰셋 구조·저장소·여러 영역에 걸치는 변경·설계 판단, mid: 범위가 분명한 콘텐츠·클라이언트·문서, low: 설정 몇 줄처럼 작고 기계적인 변경). 계획 형식 검사가 없는 프로젝트만 --grade high|mid|low"

# 3. 행 상태와 방식
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null && ps -o command= -p "$1" 2>/dev/null | grep -qE '(ap-run|dispatch)\.sh'; }
st() { rs get "$row" "$1" 2>/dev/null || true; }
read_state() { st_exec=$(st executor); st_sess=$(st session); st_pid=$(st pid); st_base=$(st base); st_wt=$(st worktree); }
read_state
mode=new; executor=""; session=""
if [ -n "$resume" ]; then
  [ -n "$st_exec" ] || die "행 $row 에 기록된 실행자가 없다: --resume은 같은 실행자의 세션을 잇는다"
  mode=resume; executor="$st_exec"; session="$resume"
elif [ -n "$fix" ] && [ "$skips" = " " ] && [ -n "$st_exec" ] && [ -n "$st_sess" ]; then
  mode=resume; executor="$st_exec"; session="$st_sess"
fi
handover=0; [ "$mode" = new ] && [ -n "$fix" ] && handover=1
if [ "$mode" = new ] && [ -z "$start_dir" ]; then check_can_start; fi

# 사전 점검: 실행자를 띄우기 전에 행 worktree(--start면 만들기 전이라 본 worktree)에서(잠금 밖: 느릴 수 있다)
if [ "$dry" -eq 0 ]; then
  pre=$(cfg --optional "preflight") || exit 2
  if [ -n "$pre" ] && ! pout=$(cd "$root" && bash -c "$pre" 2>&1); then
    printf '%s\n' "$pout" | tail -20 >&2
    die "사전 점검 실패($pre): 위 출력대로 고친 뒤 다시 부른다"
  fi
fi

# 4. 모델 표·실행자 표(models.sh가 해석한다): 형식, 켜진 도구의 정의·명령 존재. 실행자 후보는 모델 표에서 high·mid이 -가 아닌 도구(고르는 순서는 주간 남은 %)
models() { "$here/models.sh" "$@"; }
models check >&2 || die "모델 표·실행자 표 문제(위 줄). 모델 표: $(models file)"
tsv_names() { models list --role high; }
# claude_stale <행>: 그 행의 Claude 발송(agent_at, 없으면 started_at)이 시간 한도보다 오래됐으면 0
claude_stale() {
  local t lim
  t=$(rs get "$1" agent_at 2>/dev/null || rs get "$1" started_at 2>/dev/null) || return 1
  lim=$(cfg "time limit" 2>/dev/null) || return 1
  jq -en --arg t "$t" --argjson lim "$lim" '(now - ($t | fromdateiso8601)) > $lim' >/dev/null 2>&1
}
busy_by() { # <실행자>: 점유한 다른 행 ID(실행자가 실제로 일하는 행: pid가 살아 있거나, Claude 발송 대기·보낸 뒤 검사 전)
  local r e p
  for r in $(rs rows); do
    [ "$r" != "$row" ] || continue
    e=$(rs get "$r" executor 2>/dev/null) || continue
    [ "$e" = "$1" ] || continue
    p=$(rs get "$r" pid 2>/dev/null || true)
    if alive "$p"; then echo "$r"; return 0; fi
    # Claude 실행자: 진행 중인 행의 발송 대기·보낸 뒤 검사 전(다른 상태로 옮긴 행은 서브에이전트가 끝났다).
    #   보낸 지(agent_at, 없으면 started_at) 설정 "time limit"가 지났으면 서브에이전트가 끊긴 것으로 보고 점유하지 않는다(중단으로 함께 죽은 경우)
    [ "$(rs get "$r" status 2>/dev/null || true)" = in-progress ] || continue
    if rs get "$r" pending >/dev/null 2>&1 || rs get "$r" agent_at >/dev/null 2>&1; then
      claude_stale "$r" || { echo "$r"; return 0; }
    fi
  done
  return 1
}
# 잔량은 잠금 밖에서 읽는다(조회가 느릴 수 있다)
if [ "$mode" = new ]; then
  if [ -n "$quota_json" ]; then q=$(cat "$quota_json") || die "잔량 파일 $quota_json 을 못 읽는다"
  else q=$(python3 -I "$here/agent-quota.py" 2>/dev/null) || q="{}"; fi
  printf '%s' "$q" | jq -e 'type == "object"' >/dev/null 2>&1 || q="{}"
fi
# 여기부터 점유 기록까지 잠금 안(미리보기는 아무것도 쓰지 않으므로 잡지 않는다)
if [ "$dry" -eq 0 ]; then take_lock; read_state; fi
alive "$st_pid" && die "행 $row 은 이미 실행 중이다(pid $st_pid, 실행자 $st_exec). 같은 행을 두 번 띄우지 않는다"
why=""
# parallel off: 다른 행이 진행·merge-pending면 새 위임을 미룬다
if [ "$mode" = new ] && [ "$(cfg --optional "parallel")" = off ]; then
  for r in $(rs rows); do
    [ "$r" != "$row" ] || continue
    s=$(rs get "$r" status 2>/dev/null || true)
    case "$s" in
      in-progress|"merge-pending"|"pr-pending")
        if [ "$dry" -eq 1 ]; then why="${why}parallel off: 행 $r 이 $s"$'\n'
        else echo "dispatch: parallel off: 행 $r 이 $s 다. 그 행이 끝나면 다시 부른다(가로채지 않는다)"; exit 31; fi ;;
    esac
  done
fi
if [ "$mode" = new ]; then
  any_ok=0
  # 주간 남은 %가 큰 순서(같으면 모델 표 줄 순서, 값 없음은 -1로 맨 뒤)
  by_remaining=$(i=0; for n in $(tsv_names); do
      printf '%s\t%s\t%s\n' "$(printf '%s' "$q" | jq -r --arg n "$n" '.[$n].weekly_remaining_pct // -1 | tostring')" "$i" "$n"; i=$((i+1))
    done | sort -t$'\t' -k1,1gr -k2,2n | cut -f3)
  for n in $by_remaining; do
    case "$skips" in *" $n "*) why="$why$n: --skip"$'\n'; continue ;; esac
    ok=$(printf '%s' "$q" | jq -r --arg n "$n" '.[$n].eligible // false')
    if [ "$ok" != true ]; then
      why="$why$n: 잔량 미달($(printf '%s' "$q" | jq -r --arg n "$n" '.[$n].reason // .[$n].error // "조회 실패"'))"$'\n'; continue
    fi
    any_ok=1
    if b=$(busy_by "$n"); then why="$why$n: 행 $b 이 점유"$'\n'; continue; fi
    executor="$n"; break
  done
  if [ -z "$executor" ] && [ "$dry" -eq 0 ]; then
    printf '%s' "$why" | sed 's/^/- /'
    if [ "$any_ok" -eq 1 ]; then echo "dispatch: 잔량을 통과한 실행자가 모두 다른 행에 점유돼 있다. 비기를 기다린다(가로채지 않는다)"; exit 31; fi
    echo "dispatch: 잔량 게이트를 통과한 실행자가 없다. 진행 중인 행을 정리하고 다시 볼 시각까지 기다린다:"
    printf '%s' "$q" | jq -r 'to_entries[] | select((.value | type) == "object" and .value.recheck_at != null) | "- \(.key).recheck_at \(.value.recheck_at) (\(.value.recheck_at | todate))"'
    exit 30
  fi
else
  tsv_names | grep -qxF "$executor" || die "기록된 실행자 $executor 가 모델 표($(models file))의 실행자(high·mid)에 없다"
  case "$skips" in *" $executor "*) die "기록된 실행자 $executor 를 --skip했다" ;; esac
  if b=$(busy_by "$executor"); then
    echo "dispatch: 실행자 $executor 는 행 $b 이 점유하고 있다. 비면 다시 부른다(가로채지 않는다)"; exit 31
  fi
  [ -n "$session" ] || die "이어 갈 세션 ID가 없다"
fi

# 5. 모델과 명령 틀(칸은 cut으로 읽는다: 빈 칸이 뒤 칸을 밀지 않게)
model=""; effort=""; t_start="-"; t_resume="-"; s_spec="-"; r_spec="-"
if [ -n "$executor" ]; then
  line=$(models def "$executor") || die "실행자 $executor 의 정의가 실행자 표에 없다"
  col() { printf '%s\n' "$line" | cut -f"$1"; }
  t_start=$(col 2); t_resume=$(col 3); s_spec=$(col 4); r_spec=$(col 5)
  cell=$(models get "$executor" "$grade") || die "실행자 $executor 가 모델 표에 없다"
  model="${cell%@*}"; case "$cell" in *@*) effort="${cell#*@}" ;; esac
fi

# 6. 프롬프트
cautions_of() { awk '/^## (Cautions|주의사항)/ { on = 1; next } /^## / { on = 0 } on && /^- / { print }' "$1"; }
prompt="$tmp/prompt.md"
# Claude 실행자(템플릿 "-")는 Agent로 보내져 작업 디렉터리를 프롬프트로만 안다: 행 worktree 경로를 여기서 싣는다.
# --start면 아직 없는 새 worktree의 경로(start_wt)다: 8단계가 만든 경로와 같은지 확인한다
if [ "$mode" = resume ]; then tpl_pre="$t_resume"; else tpl_pre="$t_start"; fi
prompt_wt="${start_wt:-$root}"
wt_section() {
  [ "$tpl_pre" = "-" ] || return 0
  printf '## Working directory (dispatch.sh)\nRow worktree: %s\nWork only in this directory. Run all commands here and read and edit only files beneath it using absolute paths. Do not modify other worktrees or the main repository.\n\n' "$prompt_wt"
}
{
  if [ "$mode" = resume ]; then
    printf '# Resume row %s\n\n' "$row"
    wt_section
    printf 'Continue in the same session. Reread the entire brief below and follow it exactly. See "New cautions" and "Fix instructions" at the end for additions. Never commit, push or merge.\n\n'
  elif [ "$handover" = 1 ]; then
    printf '# Handoff for row %s\n\n' "$row"
    wt_section
    printf 'Take over from the previous executor. Inspect git status and git diff in this worktree. Build on the changes above the base commit without discarding or rewriting them from scratch. Apply the "Fix instructions" at the end. Read the entire brief below and follow it exactly. Never commit, push or merge.\n\n'
  else
    wt_section
  fi
  cat "$tmp/brief.md"
  if [ "$mode" = resume ] && [ -f "$runs/sent.md" ]; then
    cautions_of "$runs/sent.md" > "$tmp/old"
    cautions_of "$tmp/brief.md" | grep -vxF -f "$tmp/old" > "$tmp/new" || true
    printf '\n## New cautions (since last dispatch)\n'
    if [ -s "$tmp/new" ]; then cat "$tmp/new"; else echo "(none)"; fi
  fi
  if [ -n "$fix" ]; then
    printf '\n## Fix instructions (%s)\n' "$(basename "$fix")"
    cat "$fix"
  fi
} > "$prompt"
"$here/brief.sh" --root "$main_wt" --check "$prompt" || die "프롬프트가 brief.sh --check를 통과하지 못했다(위 누락 목록)"

# 7. 명령과 환경
secs=$(cfg "time limit") || exit 2
# {allow_tests}: 시험 설정을 허용 규칙 JSON 조각 ,"command(…)"… 으로. "executor tests"은 명령 앞말이라 "command(<앞말> *)",
# "baseline tests"은 완전한 명령이라 "command(<명령>*)".
# 전체 검사(설정 "check")는 agy에게 주지 않는다: 실행자는 바꾼 패키지 시험과 기준선 시험만 돌리고 전체 검사는 메인이 한 번에 하나씩 돈다.
# allow_rules <키> <명령 뒤 꼬리>: 설정 키(;로 나눈 명령)의 허용 규칙 조각. 명령 나누기는 exec-tests.sh list 하나가 한다.
#   JSON 문자열 안이라 " 나 \ 가 든 값은 그쪽이 거부한다(exit 2)
allow_rules() {
  local key="$1" tail="$2" cmds c out=""
  cmds=$("$here/exec-tests.sh" --root "$main_wt" list "$key") || exit 2
  while IFS= read -r c; do
    [ -z "$c" ] || out="$out,\"command($c$tail)\""
  done <<EOF
$cmds
EOF
  printf '%s' "$out"
}
# codex 발송 직전에 이 프로젝트의 전역 규칙을 동기화한다.
codex_rules() {
  case "$(basename "${argv[0]}")" in codex) ;; *) return 0 ;; esac
  "$here/exec-tests.sh" --root "$main_wt" codex-rules "$@" || echo "dispatch: codex 검사 허용 규칙을 갱신하지 못했다(실행자는 그대로 띄운다)" >&2
}
allow_tests=$(allow_rules "executor tests" " *") || exit 2
allow_tests="$allow_tests$(allow_rules "baseline tests" "*")" || exit 2
# agy 허용 목록에만 그 행의 인수 명령을 더한다.
allow_tests="$allow_tests$("$here/exec-tests.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} accept-allow "$row")"
if [ "$mode" = resume ]; then tpl="$t_resume"; else tpl="$t_start"; fi
argv=()
build_argv() { # <틀> <출력 디렉터리>
  local tpl="$1" o="$2" t
  argv=()
  while IFS= read -r t; do
    if [ "$t" = "{prompt}" ]; then argv+=("$(cat "$prompt")"); continue; fi
    t="${t//\{model\}/$model}"; t="${t//\{effort\}/$effort}"; t="${t//\{wt\}/$root}"
    t="${t//\{out\}/$o}"; t="${t//\{session\}/$session}"; t="${t//\{allow_tests\}/$allow_tests}"
    argv+=("$t")
  done <<EOF
$(printf '%s\n' "$tpl" | xargs -n1 printf '%s\n')
EOF
  [ "${#argv[@]}" -gt 0 ] || die "실행자 $executor 의 명령 틀이 비었다"
}
# 실행자 환경(E2): hook 경로, 지킬 저장소, 이 저장소로의 push 차단. --start는 worktree를 만든 뒤 다시 부른다(root가 바뀐다)
blocked="autopilot-executor-no-push::"
cfg_entry() { case "$1$2" in *"'"*) die "작은따옴표가 든 값은 GIT_CONFIG_PARAMETERS에 넣을 수 없다: $1=$2" ;; esac; printf " '%s=%s'" "$1" "$2"; }
make_env() {
  local r urls key u
  common=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && common=$(cd "$common" && pwd -P) || die "$root 의 git common dir을 읽을 수 없다"
  push_block=""
  for r in $(git -C "$root" remote); do
    urls=$(git -C "$root" config --get-all "remote.$r.pushurl" || true)
    if [ -n "$urls" ]; then key=insteadOf; else key=pushInsteadOf; urls=$(git -C "$root" config --get-all "remote.$r.url" || true); fi
    while IFS= read -r u; do [ -z "$u" ] || push_block="$push_block$(cfg_entry "url.$blocked.$key" "$u")"; done <<EOF
$urls
EOF
  done
  for u in "$root" "$common" ${main_wt:+"$main_wt"}; do push_block="$push_block$(cfg_entry "url.$blocked.pushInsteadOf" "$u")"; done
  hooks_env="${GIT_CONFIG_PARAMETERS:+$GIT_CONFIG_PARAMETERS }'core.hooksPath=$hooks'$push_block"
}
make_env

if [ "$dry" -eq 1 ]; then
  echo "== dispatch --dry-run (아무것도 띄우거나 쓰지 않는다)"
  echo "행: $row  방식: $([ "$mode" = resume ] && echo "재개(세션 $session)" || echo "새 위임$([ "$handover" = 1 ] && echo "(인계)")")  grade: $grade"
  [ -z "$why" ] || { echo "고르는 중 건너뛴 실행자:"; printf '%s' "$why" | sed 's/^/- /'; }
  if [ -z "$executor" ]; then
    echo "실행자: 없음(실제로는 exit 30 또는 31)"
  elif [ "$tpl" = "-" ]; then
    echo "실행자: $executor  모델: $model  (메인이 $([ "$mode" = resume ] && echo SendMessage || echo Agent) 도구로 보낸다, 실제로는 exit 20)"
  else
    build_argv "$tpl" "$runs/<시각>-$executor"
    printf '실행자: %s  모델: %s%s  시간 한도: %s초\n' "$executor" "$model" "${effort:+ ($effort)}" "$secs"
    printf '환경: GIT_CONFIG_PARAMETERS=%s AUTOPILOT_GIT_COMMON_DIR=%s AUTOPILOT_EXECUTOR=%s AUTOPILOT_ROW=%s\n' "$hooks_env" "$common" "$executor" "$row"
    printf '명령(worktree %s):' "$root"
    for a in "${argv[@]}"; do case "$a" in *$'\n'*) printf ' <프롬프트 %s바이트>' "$(printf '%s' "$a" | wc -c | tr -d ' ')" ;; *) printf ' %q' "$a" ;; esac; done
    echo
    codex_rules --dry-run 2>&1
  fi
  echo "== 프롬프트"
  cat "$prompt"
  exit 0
fi

# 8. 실제 발송: (--start면 여기서 만든다) worktree·브랜치·기준 확인 뒤 점유를 기록하고(잠금 해제) 띄운다
if [ -n "$start_dir" ]; then
  git -C "$main_wt" rev-parse -q --verify "refs/heads/$start_branch" >/dev/null && die "행 브랜치 $start_branch 이 그사이 생겼다"
  git -C "$main_wt" worktree add -q -b "$start_branch" "$start_dir" "$start_target" || die "worktree $start_dir 를 만들지 못했다"
  # 이 실행이 만든 것: 행 상태를 새로 쓰기(begin) 전에 끝나면 on_exit가 지운다
  created_wt=$(cd "$start_dir" && pwd -P); created_branch="$start_branch"
  [ "$created_wt" = "$prompt_wt" ] || die "만든 worktree $created_wt 가 프롬프트에 적은 경로 $prompt_wt 와 다르다"
  root="$created_wt"; st_base=""; st_wt=""
  make_env
  echo "dispatch: 행 $row 시작: $start_target 끝에서 브랜치 $start_branch, worktree $root"
fi
# 새 행(--start)은 지난 기록의 worktree를 잇지 않는다(begin이 새로 쓴다)
[ -z "$st_wt" ] || [ "$st_wt" = "$root" ] || die "행 $row 의 기록된 worktree는 $st_wt 다: 그 worktree에서 부른다(--root)"
if [ "$mode" = new ]; then
  pattern=$(cfg "branch") || exit 2
  want="${pattern//\{row\}/$row}"
  branch=$(git -C "$root" symbolic-ref --short -q HEAD || true)
  [ "$branch" = "$want" ] || die "행 브랜치 $want 에서 띄운다(지금 '${branch:-분리된 HEAD}')"
  head=$(git -C "$root" rev-parse HEAD) || die "HEAD를 읽을 수 없다"
  base="${st_base:-$head}"
  [ "$head" = "$(git -C "$root" rev-parse "$base" 2>/dev/null)" ] || die "HEAD($head)가 기록된 기준 커밋($base)과 다르다: changeset.sh로 접거나 abort-row.sh로 되돌린 뒤 부른다"
  if [ "$handover" = 0 ]; then
    [ -z "$(git -C "$root" status --porcelain)" ] || die "작업 트리가 깨끗하지 않다: 새 실행자는 기준 커밋의 깨끗한 트리에서 시작한다(abort-row.sh로 되돌리거나 보존). 남은 작업을 이어받게 하려면 --fix <지시 파일>로 인계한다"
  fi
fi
mkdir -p "$runs" || die "$runs 를 만들 수 없다"
out="$runs/$(date -u +%Y%m%dT%H%M%SZ)-$executor"
mkdir -p "$out" || die "$out 을 만들 수 없다"
cp "$prompt" "$out/prompt.md"
cp "$tmp/brief.md" "$out/brief.md"
reworks=$(st rework_count)
reworks=${reworks:-0}
if [ -n "$fix" ]; then
  reworks=$((reworks + 1))
  if [ -n "$st_pid" ]; then report_executor "실행자 pid 소실 뒤 인계" 1; fi
elif [ "$mode" = new ]; then
  reworks=0
fi
if [ "$mode" = new ]; then
  # 새 시도: 지난 시도의 head·red·reviews·check_fails·session·pending을 넘기지 않는다
  rs begin "$row" status=in-progress branch="$branch" worktree="$root" base="$base" executor="$executor" grade="$grade" model="$model" rework_count="$reworks" started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)" || exit 2
  created_wt=""; created_branch=""
else
  rs set "$row" grade="$grade" model="$model" rework_count="$reworks" || exit 2
fi

if [ "$tpl" = "-" ]; then
  rs set "$row" pending="$out" pending_sha="$(printf '%s' "$(cat "$out/prompt.md")" | "$here/sha256.sh")" || exit 2
  release_lock
  echo "Claude 차례(모델 $model${effort:+, effort $effort}): 프롬프트 $out/prompt.md"
  if [ "$mode" = resume ]; then
    echo "메인이 SendMessage(to: $session)로 이 파일 전문을 보낸 뒤 dispatch.sh $row --sent $out 을 부른다."
  else
    echo "메인이 Agent 도구(model: $model${effort:+, effort: $effort})로 이 파일 전문을 보낸 뒤 dispatch.sh $row --sent $out --session <agent id>를 부른다."
  fi
  exit 20
fi

build_argv "$tpl" "$out"
codex_rules
# read_session: 이 실행의 출력에서 세션 ID(executors.tsv 세션 칸). 끊긴 실행의 앞부분 출력에서도 읽는다
read_session() {
  case "$s_spec" in
    json:*) jq -r "${s_spec#json:} // empty" "$out/output" 2>/dev/null | head -1 ;;
    log:*) cat "$out/output" "$out/stderr" 2>/dev/null | awk -v p="${s_spec#log:}" '{ i = index($0, p); if (i) { s = substr($0, i + length(p)); sub(/^[ \t]+/, "", s); split(s, a, /[ \t]/); if (a[1] != "") { print a[1]; exit } } }' ;;
  esac
  return 0
}
# did_nothing: exit 0으로 끝난 실행자가 일을 하지 못했으면 사유를 내고 0, 했으면 1.
#   판정은 결과가 비었는지로만 한다: JSON 출력이면 response·result, 결과 칸이 file:이면 그 파일(과 stdout), 아니면 stdout.
#   거부 문구(stderr·stdout)와 JSON denied_actions는 사유에만 덧붙인다(문구만으로 실패로 보지 않는다: 시험 로그·읽은 소스에 같은 글이 나올 수 있다)
deny_phrases='headless mode cannot prompt
no output produced
cannot prompt for permission'
did_nothing() {
  local f p d resp empty="" why=""
  if jq -e 'type == "object" and (has("response") or has("result"))' "$out/output" >/dev/null 2>&1; then
    resp=$(jq -r '(.response // .result // "") | tostring' "$out/output" 2>/dev/null | tr -d '[:space:]')
    [ -n "$resp" ] || empty="응답(response·result)이 비었다"
  else
    case "$r_spec" in
      file:*) [ -n "$(tr -d '[:space:]' < "$out/${r_spec#file:}" 2>/dev/null)" ] || [ -n "$(tr -d '[:space:]' < "$out/output" 2>/dev/null)" ] || empty="출력과 결과 파일(${r_spec#file:})이 비었다" ;;
      *) [ -n "$(tr -d '[:space:]' < "$out/output" 2>/dev/null)" ] || empty="출력(stdout)이 비었다" ;;
    esac
  fi
  [ -n "$empty" ] || return 1
  d=$(jq -r 'if type == "object" then [(.denied_actions // [])[] | (.action // .display_name // tostring)] | join(", ") else "" end' "$out/output" 2>/dev/null || true)
  [ -z "$d" ] || why="권한 거부(denied_actions: $d)"
  for f in "$out/stderr" "$out/output"; do
    [ -f "$f" ] && [ -z "$why" ] || continue
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      if grep -qiF -- "$p" "$f"; then why="권한 거부($(basename "$f"): $(grep -iF -m1 -- "$p" "$f" | cut -c1-300))"; break; fi
    done <<EOF
$deny_phrases
EOF
  done
  printf '%s%s' "$empty" "${why:+, $why}"
  return 0
}
# set_pid <pid>: pid와 그 시작 시각(abort-row.sh가 pid 재사용을 가린다)을 함께 적는다
set_pid() {
  local s
  s=$(LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//')
  if [ -n "$s" ]; then rs set "$row" pid="$1" pid_start="$s"; else rs set "$row" pid="$1" && rs unset "$row" pid_start; fi
}
set_pid "$$" || exit 2
claimed=1
rs unset "$row" interrupted >/dev/null 2>&1 || true
release_lock
(
  cd "$root" || exit 2
  export GIT_CONFIG_PARAMETERS="$hooks_env" AUTOPILOT_GIT_COMMON_DIR="$common" AUTOPILOT_EXECUTOR="$executor" AUTOPILOT_ROW="$row"
  exec "$here/ap-run.sh" --out "$out" --split "$secs" -- "${argv[@]}"
) > "$out/ap-run.txt" 2>&1 &
apr=$!
set_pid "$apr" || echo "dispatch: 상태 파일에 pid를 못 썼다" >&2
cp "$tmp/brief.md" "$runs/sent.md"
echo "dispatch: 행 $row → $executor ($model${effort:+ $effort}, $([ "$mode" = resume ] && echo "재개 $session" || echo 새 위임)), ap-run pid $apr, 출력 $out"
wait "$apr"; rc=$?
apr=""
rs unset "$row" pid pid_start || true
cat "$out/ap-run.txt"

new_sess=$(read_session)
if [ -n "$new_sess" ]; then
  rs set "$row" session="$new_sess" && echo "세션: $new_sess"
else
  echo "dispatch: 세션 ID를 읽지 못했다($s_spec). 재개는 --resume <세션>으로 준다" >&2
fi
echo "== 결과"
case "$r_spec" in
  json:*) jq "${r_spec#json:}" "$out/output" 2>/dev/null || echo "(stdout이 JSON이 아니다: $out/output)" ;;
  file:*) cat "$out/${r_spec#file:}" 2>/dev/null || echo "(결과 파일 $out/${r_spec#file:} 없음)" ;;
esac
if [ "$rc" -eq 0 ]; then
  why=$(did_nothing) || exit 0
  report_executor "$why" 1
  echo "dispatch: 실행자 $executor 가 exit 0으로 끝났지만 일을 하지 못했다: $why (출력 $out)"
  case "$executor" in
    agy) echo "dispatch: agy headless(-p)는 물을 수 없는 권한을 거부한다. 거부된 도구를 ~/.config/alice/executors.tsv의 agy 줄 --settings permissions.allow에 \"read_file(<경로>)\"처럼 더한다(사용자 승인 뒤, 비밀 파일은 넣지 않는다). 그 전에는 abort-row.sh $row 뒤 --skip agy 로 다음 실행자에게" ;;
    *) echo "dispatch: 그 실행자의 권한·로그인을 확인한다. 쓸 결과가 아니면 abort-row.sh $row 뒤 --skip $executor 로 다음 실행자에게" ;;
  esac
  exit 1
fi
why=$(did_nothing) || why="실행자 비정상 종료"
report_executor "$why" "$rc"
echo "dispatch: 실행자 $executor 가 exit $rc 로 끝났다($(sed -n 2p "$out/exit" 2>/dev/null)). 쓸 결과가 아니면 abort-row.sh 뒤 --skip $executor 로 다음 실행자에게"
exit 1
}

main "$@"; exit
