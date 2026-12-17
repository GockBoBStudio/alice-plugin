#!/bin/bash
# claude-hook.sh: Claude Code PreToolUse 보조 hook(3차 층). 1차 층은 git hook이고 이 hook은 그 앞에서 실수를 일찍 알려 줄 뿐이다.
#   stdin: PreToolUse JSON. 거부하면 deny JSON을 stdout에 내고, 아니면 아무것도 내지 않는다. 종료는 항상 0.
#   판정 중 오류(jq 없음, 깨진 JSON 등)와 시간 초과(8초, Claude Code의 hook 한도 10초 안)는 통과한다(fail open).
# 명령 판별: cmdscan.pl이 명령 글을 한 번 토큰화해(따옴표·이스케이프·주석·재지정·here-doc) 단순 명령마다 사실 한 줄을 낸다.
#   앞 예약어(if then elif else fi do done while until ! { } esac)와 감싸는 명령(env·sudo·doas·timeout·nice·nohup·caffeinate·
#   xargs·stdbuf·script·xcrun·time·command·exec 등, 값 옵션은 표)을 벗기고, bash|sh|zsh -c·eval·env -S의 글은 다시 보며,
#   토막의 cd를 따라간다. 따옴표 안은 낱말 하나이고(grep -E "git commit|git push"는 통과) 따옴표 안의 명령 치환은 보지 않는다.
# 거부: git ... --no-verify(commit -n 포함), 쓰기 명령(commit·merge·push·am·rebase·cherry-pick·revert·pull)과 함께 쓴
#       git -c core.hooksPath=..., git branch -D, 그리고 agent_id가 있는(서브에이전트) Bash의 git commit|push|merge, 전체 검사,
#       행 worktree·행 상태를 지우거나 옮기는 명령(아래).
#       전체 검사 = 본 worktree(첫 worktree, 대상 쪽) 설정 "check"·"full check"의 명령: make 타깃이면 그 타깃을 부르는 make
#       (-C·--directory는 도는 곳, -f의 Makefile 디렉터리는 저장소를 볼 곳), 경로 명령이면 그 스크립트, 그 밖은 핵심 낱말 앞부분이
#       같은 명령. make 타깃이면 본 worktree Makefile의 그 레시피가 부르는 스크립트(/가 든 첫 낱말)도. 스크립트는 저장소의 어느
#       worktree 경로로 부르든(직접·bash·sh·source·., 상대·절대) 실제 경로로 맞춘다. bash -n(문법 검사)은 돌리는 것이 아니다.
#       단, 그 행의 실행자에게는 행의 인수 명령을 허용한다: hook 입력의 agent_id가 "in-progress" 행 상태의 session(dispatch.sh --sent
#       --session이 적은 agent id)과 같고, 그 행의 인수 명령(ap-status.sh --accept-cmd, 본 worktree 계획 파일)을 행 worktree에서
#       본 사실 가운데 종류·디렉터리·전체 낱말이 같은 것이 있을 때. session이 없는 행, 다른 서브에이전트, 다른 디렉터리는 허용하지 않는다.
# 지움 보호(서브에이전트만): cmdscan.pl의 remove 사실(rm·rmdir·unlink·trash·mv·find -delete|-exec rm·git worktree remove|move·
#       git clean, trap 글 안의 것 포함)이 보호 경로에 닿으면 거부한다. 보호 경로는 명령을 어디서 부르든 같게 모은다: CLAUDE_PROJECT_DIR·
#       hook cwd·명령 디렉터리·대상의 가장 가까운 있는 조상이 든 저장소마다(대상이 저장소 밖 디렉터리면 그 아래 깊이 3의 저장소도),
#       그 저장소가 행 상태(.autopilot/rows)를 가지면 본 worktree, 행 상태 파일에 적힌 worktree, 그 .git 항목, .autopilot/.
#       행 상태 없는 저장소와 행 상태에 없는 worktree(리뷰어가 mktemp 안에 만든 클론·임시 worktree)는 보호하지 않는다. 비교는 대소문자를 가리지 않는다. 판정 표지는 remove_verdict 머리에 있다: worktree 자체·조상을
#       지우거나 비우는 것(rm -rf ., rm -rf ./*, 거르개 없는 find . -delete, worktree 루트의 git clean)은 거부하고, worktree 안의
#       파일·하위 디렉터리(rm -rf server/tmp, git clean -fd server, find . -name '*.orig' -delete)는 통과한다. 행 worktree 정리는 메인이
#       abort-row.sh·merge-row.sh로 한다. 같은 명령 글 안의 NAME=리터럴 대입·for 목록·환경 변수는 풀고, 그 밖의 변수·명령 치환·
#       xargs가 표준 입력으로 받는 대상은 알 수 없어 통과한다(보조 층의 한계. perl·python·rsync --delete 안의 지움도 보지 않는다).
#       Claude 서브에이전트의 Bash만 덮는다(셸 실행자는 이 hook을 거치지 않는다). 2026-12-09 02-13 리뷰 서브에이전트가 scratchpad/ap를
#       rm -rf 해 행 worktree 셋을 지운 사고를 막는다.
# 경고(거부 아님): Agent·SendMessage를 행 상태 파일(본 worktree의 .autopilot/rows)의 Claude 발송 대기(dispatch.sh exit 20이
#       적은 pending·pending_sha)와 대조한다. 대기가 있는데 그 prompt.md와 다른 프롬프트(표지 있음), 대기가 없는데 brief.sh 표지
#       ("<!-- brief.sh 행=")가 든 프롬프트(dispatch.sh를 거치지 않은 실행자 발송), 대기 중에 표지 없는 프롬프트(실행자 발송이면
#       prompt.md 전문을 보낸다)면 경고한다. 대기가 없을 때 표지 없는 프롬프트(리뷰·조사 서브에이전트)는 그대로 둔다.
# 등록: 플러그인 alice의 hooks/hooks.json이 PreToolUse에 matcher "Bash|Agent|SendMessage"로 건다(REPL 호출 자체는 절대 걸지
#       않는다: REPL을 막으면 code mode 전체가 막힌다). CLAUDE_PROJECT_DIR·hook cwd의 본 worktree CLAUDE.md에 "## autopilot" 절이
#       있을 때만 판정한다. 판정 과정이 오류 없이 끝난 뒤 ${XDG_CACHE_HOME:-~/.cache}/alice/hook-seen에 시각을 남긴다.
main() {
set -u
HERE=$(cd "$(dirname "$0")" && pwd)

ap_on() {
  local c m
  for c in "$@"; do
    [ -n "$c" ] && [ -d "$c" ] || continue
    m=$(git -C "$c" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
    [ -n "$m" ] || m="$c"
    tr -d '\r' < "$m/CLAUDE.md" 2>/dev/null | grep -qx '## autopilot' && return 0
  done
  return 1
}

# 바깥: 판정을 시간 한도 안에서 돌린다. 행 기록을 일부 못 읽은 경우(2) 이미 낸 판정은 전달하고 표지는 쓰지 않는다.
if [ "${1:-}" != --inner ]; then
  in=$(cat) || exit 0
  out=$(printf '%s' "$in" | perl -e 'alarm shift; exec @ARGV or exit 1' "${AP_HOOK_TIMEOUT:-8}" /bin/bash "$0" --inner 2>/dev/null)
  rc=$?
  if [ "$rc" = 0 ]; then
    { mkdir -p "${XDG_CACHE_HOME:-$HOME/.cache}/alice" && date +%s > "${XDG_CACHE_HOME:-$HOME/.cache}/alice/hook-seen"; } 2>/dev/null
  fi
  case "$rc" in 0|2) [ -z "$out" ] || printf '%s\n' "$out" ;; esac
  exit 0
fi
incomplete=0

emit_deny() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
}
emit_warn() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$r}}'
}

# facts <cwd>: stdin 명령 글의 사실 줄(cmdscan.pl)
facts() { perl "$HERE/cmdscan.pl" "$1"; }
RS=$'\036'; US=$'\037'; GS=$'\035'

# chk_load <디렉터리>: 그 디렉터리의 저장소에 대해 전체 검사 목록을 CHK_*에 싣는다(본 worktree의 설정·Makefile). 저장소 밖이면 실패
CHK_MAIN=""; CHK_CMDS=""; CHK_TARGETS=""; CHK_SCRIPTS=""; CHK_WTS=""
chk_load() {
  local main k v t w ws x
  main=$(git -C "$1" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
  [ -n "$main" ] || return 1
  main=$(cd "$main" 2>/dev/null && pwd -P) || return 1
  [ "$main" != "$CHK_MAIN" ] || return 0
  CHK_MAIN="$main"; CHK_CMDS=""; CHK_TARGETS=""; CHK_SCRIPTS=""
  CHK_WTS=$(git -C "$main" worktree list --porcelain | awk '/^worktree /{ print substr($0, 10) }' | while IFS= read -r w; do (cd "$w" 2>/dev/null && pwd -P); done)
  for k in "check" "full check"; do
    v=$("$HERE/ap-config.sh" --root "$main" --optional "$k" 2>/dev/null) || continue
    [ -n "$v" ] || continue
    read -r -a ws <<< "$v"
    case "$(basename -- "${ws[0]}")" in
      make|gmake)
        for t in "${ws[@]:1}"; do
          case "$t" in -*|*=*) continue ;; esac
          CHK_TARGETS="$CHK_TARGETS$t"$'\n'
          [ -f "$main/Makefile" ] || continue
          x=$(awk -v t="$t" '
            index($0, t ":") == 1 { on = 1; next }
            on && /^\t/ { w = $1; sub(/^[@+-]+/, "", w); if (index(w, "/")) { sub(/^\.\//, "", w); print w }; next }
            on && !/^\t/ { on = 0 }
          ' "$main/Makefile")
          [ -z "$x" ] || CHK_SCRIPTS="$CHK_SCRIPTS$x"$'\n'
        done ;;
      */*) x="${ws[0]}"; CHK_SCRIPTS="$CHK_SCRIPTS${x#./}"$'\n' ;;
      *) CHK_CMDS="$CHK_CMDS$v"$'\n' ;;
    esac
  done
  return 0
}

# allow_set <agent id>: 그 agent id가 session인 "in-progress" 행의 인수 명령을 행 worktree에서 본 사실의 "종류RS디렉터리RS전체 낱말" 줄
ALLOW=""; ALLOW_DONE=0
allow_set() {
  local f st sess r wt cmd fs
  [ "$ALLOW_DONE" = 0 ] || return 0
  ALLOW_DONE=1
  [ -n "$1" ] && [ -n "$CHK_MAIN" ] || return 0
  for f in "$CHK_MAIN/.autopilot/rows"/*.json; do
    [ -f "$f" ] || continue
    r=${f##*/}
    st=$("$HERE/rowstate.sh" --state-dir "$CHK_MAIN/.autopilot/rows" get "${r%.json}" status 2>&1) || {
      if [ "$?" = 2 ]; then ALLOW=""; VERDICT="$VERDICT $st"; incomplete=1; return 0; fi
      incomplete=1; continue
    }
    [ "$st" = in-progress ] || continue
    sess=$(jq -r '.session // empty' "$f" 2>/dev/null) || { incomplete=1; continue; }
    [ "$sess" = "$1" ] || continue
    r=$(jq -r '.row // empty' "$f" 2>/dev/null) || { incomplete=1; continue; }
    wt=$(jq -r '.worktree // empty' "$f" 2>/dev/null) || { incomplete=1; continue; }
    wt=$(cd "$wt" 2>/dev/null && pwd -P) || continue
    cmd=$("$HERE/ap-status.sh" --root "$CHK_MAIN" --accept-cmd "$r" 2>/dev/null) || continue
    fs=$(set -o pipefail; printf '%s\n' "$cmd" | facts "$wt" | cut -d "$RS" -f 1-3) || { incomplete=1; continue; }
    ALLOW="$ALLOW$fs"$'\n'
  done
}

deny_msg() { VERDICT="실행자(서브에이전트)는 전체 검사($1)를 돌리지 않는다: 바꾼 패키지의 시험(설정 \"executor tests\"), 끝내기 전에 늘 도는 시험(설정 \"baseline tests\"), 행의 인수 명령만 돌리고 결과를 보고한다. 전체 검사는 메인이 한 번에 하나씩 돌린다"; }

# check_verdict <종류> <디렉터리> <핵심 낱말(US)> <덧붙임(US)>: 설정 전체 검사면 VERDICT에 사유
check_verdict() {
  local kind="$1" dir="$2" s w t c n i; local -a core cw xs
  VERDICT=""
  case "$kind" in
    script)
      chk_load "$(dirname -- "$4")" || return 0
      while IFS= read -r s; do
        [ -n "$s" ] || continue
        while IFS= read -r w; do
          [ -n "$w" ] || continue
          if [ "$4" = "$w/$s" ]; then deny_msg "$s"; return 0; fi
        done <<< "$CHK_WTS"
      done <<< "$CHK_SCRIPTS" ;;
    make)
      chk_load "$dir" || return 0
      IFS="$US" read -r -a xs <<< "$4"
      for t in ${xs[@]+"${xs[@]}"}; do
        if printf '%s' "$CHK_TARGETS" | grep -Fxq -- "$t"; then deny_msg "make $t"; return 0; fi
      done ;;
    cmd)
      chk_load "$dir" || return 0
      IFS="$US" read -r -a core <<< "$3"
      while IFS= read -r c; do
        [ -n "$c" ] || continue
        read -r -a cw <<< "$c"; n="${#cw[@]}"
        [ "${#core[@]}" -ge "$n" ] || continue
        for ((i = 0; i < n; i++)); do [ "${core[$i]}" = "${cw[$i]}" ] || continue 2; done
        deny_msg "$c"; return 0
      done <<< "$CHK_CMDS" ;;
  esac
  return 0
}

# protect_add <디렉터리>: 그 디렉터리가 든 저장소가 행 상태(.autopilot/rows)를 가지면 그 보호 경로를 더한다(저장소마다 한 번).
#   저장소가 없으면 1. 보호하는 것은 본 worktree, 행 상태 파일에 적힌 worktree, 그 .git 항목(PROT_GIT), .autopilot/(PROT_AP)뿐이다:
#   행 상태 없는 저장소와 git worktree list의 다른 항목(리뷰어가 mktemp 안에 만든 클론·임시 worktree)은 지워도 된다.
#   모두 소문자로 둔다: macOS 기본 파일 시스템은 대소문자를 가리지 않아 /Users/x/NatCrit과 /users/x/natcrit이 같은 디렉터리다
PROT_MAINS=""; PROT_WT=""; PROT_GIT=""; PROT_AP=""
lc() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
protect_add() {
  local d="$1" main w f rows="" raw=""
  local -a files=()
  while [ -n "$d" ] && [ ! -d "$d" ]; do d=$(dirname -- "$d"); done
  [ -n "$d" ] || return 1
  main=$(git -C "$d" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
  [ -n "$main" ] || return 1
  main=$(cd "$main" 2>/dev/null && pwd -P) || return 1
  case $'\n'"$PROT_MAINS" in *$'\n'"$main"$'\n'*) return 0 ;; esac
  PROT_MAINS="$PROT_MAINS$main"$'\n'
  [ -d "$main/.autopilot/rows" ] || return 0
  for f in "$main/.autopilot/rows"/*.json; do
    [ ! -f "$f" ] || files+=("$f")
  done
  if [ "${#files[@]}" -gt 0 ]; then
    rows=$(jq -r '.worktree // empty' "${files[@]}" 2>/dev/null) || incomplete=1
  fi
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    w=$(cd "$w" 2>/dev/null && pwd -P) && raw="$raw$w"$'\n'
  done <<< "$main"$'\n'"$rows"
  raw=$(lc "$raw")
  PROT_WT="$PROT_WT$raw"$'\n'
  PROT_GIT="$PROT_GIT$(printf '%s\n' "$raw" | sed '/^$/d; s|$|/.git|')"$'\n'
  PROT_AP="$PROT_AP$(lc "$main/.autopilot")"$'\n'
  return 0
}

# protect_below <디렉터리>: 저장소 밖 디렉터리면 그 아래(깊이 3)의 저장소들(.git 항목)에서 보호 경로를 모은다.
#   프로젝트 디렉터리도 hook cwd도 저장소 밖일 때 저장소 밖 조상(scratchpad/ap 등)을 지우는 꼴을 잡는다
protect_below() {
  local g
  [ -d "$1" ] || return 0
  while IFS= read -r g; do [ -z "$g" ] || protect_add "$(dirname -- "$g")"; done <<< "$(find "$1" -maxdepth 3 -name .git -prune -print 2>/dev/null | head -n 64)"
}

# under <a> <b>: a가 b와 같거나 b 아래면 참
under() { [ "$1" = "$2" ] || [ "$2" = / ] || case "$1" in "$2"/*) true ;; *) false ;; esac; }

# remove_verdict <표지 붙은 대상(US)>: 보호 경로에 닿으면 VERDICT에 사유. 표지는 cmdscan.pl의 remove 사실을 따른다
#   =X  X가 worktree·그 .git 항목·.autopilot/과 같거나 그 조상이면, 또는 .autopilot/ 아래면 거부
#   *D\x1d이름…  D의 그 자식 가운데 하나가 보호 경로이거나 그 조상이면, 또는 D가 .autopilot/과 같거나 그 아래면 거부(글롭: 디렉터리마다 한 번)
#   <X  X가 worktree의 진짜 조상이면, 또는 .autopilot/과 같거나 그 아래면 거부(본 worktree 루트의 이름 거르개 find는 통과)
#   +X  (mv 목적지) X가 .autopilot/과 같거나 그 아래면 거부
#   소문자 바꾸기(lc)는 대상 전체에 한 번 한다
remove_verdict() {
  local i m x xl hit inrepo low; local -a ts tl
  VERDICT=""
  low=$(lc "$1")
  IFS="$US" read -r -a ts <<< "$1"
  IFS="$US" read -r -a tl <<< "$low"
  for ((i = 0; i < ${#ts[@]}; i++)); do
    m="${ts[$i]:0:1}"; x="${ts[$i]:1}"; xl="${tl[$i]:1}"
    IFS="$GS" read -r x _ <<< "$x"
    [ -n "$x" ] || continue
    inrepo=1; protect_add "$x" || inrepo=0
    hit=$(remove_hit "$m" "$xl")
    # 저장소 밖 대상만 그 아래를 찾는다. 이미 모은 보호 경로로 먼저 판정해, 큰 트리를 뒤지다 시간 한도로 통과(fail open)하지 않게 한다
    if [ -z "$hit" ] && [ "$inrepo" = 0 ]; then protect_below "$x"; hit=$(remove_hit "$m" "$xl"); fi
    if [ -n "$hit" ]; then
      VERDICT="서브에이전트가 행 worktree를 지우는 길은 막는다: $x 를 지우거나 옮기거나 덮으면 보호 경로 $hit (행 상태가 있는 저장소의 본 worktree·행 worktree와 그 조상·.git 항목, .autopilot/ 행 상태)가 사라진다. 자기 임시 디렉터리는 mktemp -d로 새로 만들어 그것만 지우고, 행 worktree 정리는 메인이 abort-row.sh로 한다"
      return 0
    fi
  done
  return 0
}

# remove_hit <표지> <소문자 대상(* 표지면 디렉터리 GS 이름…)>: 닿는 보호 경로(없으면 빈 출력)
remove_hit() {
  local m="$1" xl="$2" p names rest
  if [ "$m" = "*" ]; then
    names=$'\n'"$(printf '%s' "${xl#*$GS}" | tr '\035' '\n')"$'\n'; IFS="$GS" read -r xl _ <<< "$xl"
  fi
  case "$m" in
    =) while IFS= read -r p; do [ -n "$p" ] && under "$p" "$xl" && { echo "$p"; return; }; done <<< "$PROT_WT$PROT_GIT$PROT_AP" ;;
    "*") while IFS= read -r p; do
           [ -n "$p" ] && [ "$p" != "$xl" ] && under "$p" "$xl" || continue
           rest="${p#"$xl"/}"; [ "$xl" != / ] || rest="${p#/}"
           case "$names" in *$'\n'"${rest%%/*}"$'\n'*) echo "$p"; return ;; esac
         done <<< "$PROT_WT$PROT_GIT$PROT_AP" ;;
    "<") while IFS= read -r p; do [ -n "$p" ] && [ "$p" != "$xl" ] && under "$p" "$xl" && { echo "$p"; return; }; done <<< "$PROT_WT" ;;
  esac
  while IFS= read -r p; do [ -n "$p" ] && under "$xl" "$p" && { echo "$p"; return; }; done <<< "$PROT_AP"
}

# git_verdict <하위 명령> <hooksPath> <no-verify> <branch -D> <서브에이전트 0|1>: 거부 사유(통과면 빈 출력)
git_verdict() {
  local sc="$1"
  if [ "$2" = 1 ]; then
    case "$sc" in
      commit|merge|push|am|rebase|cherry-pick|revert|pull) echo "git -c core.hooksPath 금지: git hook(검사 도장)을 끄는 길이다. 설정을 바꾸지 말고 make verify로 도장을 받아 커밋한다"; return 0 ;;
    esac
  fi
  if [ "$3" = 1 ]; then echo "--no-verify 금지: make verify로 도장을 받아 커밋한다(hook을 건너뛰지 않는다)"; return 0; fi
  if [ "$4" = 1 ]; then echo "git branch -D 금지: 병합 안 된 브랜치를 강제로 지우는 길이다. 병합을 확인한 뒤 git branch -d를 쓰고, 미병합 브랜치를 지워야 하면 사용자에게 묻는다"; return 0; fi
  if [ "$5" = 1 ]; then
    case "$sc" in commit|push|merge) echo "서브에이전트의 git $sc 금지: 커밋·푸시·병합은 메인 세션이 검사와 리뷰를 거쳐 한다. 변경은 작업 트리에 남기고 보고한다"; return 0 ;; esac
  fi
  return 0
}

# pending_prompts <디렉터리>: 본 worktree 행 상태의 Claude 발송 대기를 "행<TAB>sha<TAB>실행 디렉터리" 줄로
pending_prompts() {
  local main f
  main=$(git -C "$1" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
  [ -n "$main" ] && [ -d "$main/.autopilot/rows" ] || return 0
  for f in "$main/.autopilot/rows"/*.json; do
    [ -f "$f" ] || continue
    jq -r 'select(.pending_sha != null) | [.row, .pending_sha, (.pending // "")] | @tsv' "$f" 2>/dev/null || return 1
  done
}

hook_main() {
  command -v jq >/dev/null 2>&1 && command -v git >/dev/null 2>&1 || return 1
  local in tool aid cmd why sub=0 cwd prompt pend sha kind dir full core extra fs; local -a g
  in=$(cat) && [ -n "$in" ] || return 1
  tool=$(printf '%s' "$in" | jq -er '.tool_name | strings | select(length > 0)') || return 1
  cwd=$(printf '%s' "$in" | jq -r '.cwd // empty') || return 1
  ap_on "${CLAUDE_PROJECT_DIR:-}" "$cwd" || return 0
  [ -n "$cwd" ] && [ -d "$cwd" ] || cwd="${CLAUDE_PROJECT_DIR:-$PWD}"
  case "$tool" in
    Bash)
      aid=$(printf '%s' "$in" | jq -r '.agent_id // empty') || return 1
      [ -n "$aid" ] && sub=1
      cmd=$(printf '%s' "$in" | jq -r '.tool_input.command // empty') || return 1
      [ -n "$cmd" ] || return 0
      dir=$(cd "$cwd" && pwd -P) || return 1
      fs=$(printf '%s\n' "$cmd" | facts "$dir") || return 1
      while IFS="$RS" read -r kind dir full core extra; do
        [ -n "$kind" ] || continue
        if [ "$kind" = git ]; then
          IFS="$US" read -r -a g <<< "$extra"
          why=$(git_verdict "${g[0]:-}" "${g[1]:-0}" "${g[2]:-0}" "${g[3]:-0}" "$sub")
          [ -z "$why" ] || { emit_deny "$why"; return $?; }
          continue
        fi
        [ "$sub" = 1 ] || continue
        if [ "$kind" = remove ]; then
          [ -n "$PROT_MAINS" ] || { protect_add "${CLAUDE_PROJECT_DIR:-}"; protect_add "$cwd"; }
          protect_add "$dir"
          remove_verdict "$extra"
          [ -z "$VERDICT" ] || { emit_deny "$VERDICT"; return $?; }
          continue
        fi
        check_verdict "$kind" "$dir" "$core" "$extra"
        [ -n "$VERDICT" ] || continue
        allow_set "$aid"
        if [ -n "$ALLOW" ] && printf '%s' "$ALLOW" | grep -Fxq -- "$kind$RS$dir$RS$full"; then continue; fi
        emit_deny "$VERDICT"; return $?
      done <<< "$fs"
      ;;
    Agent|SendMessage)
      pend=$(pending_prompts "$cwd") || return 1
      prompt=$(printf '%s' "$in" | jq -r '[.tool_input.prompt, .tool_input.message] | map(select(type == "string")) | join("\n")') || return 1
      sha=$(printf '%s' "$prompt" | "$HERE/sha256.sh") || return 1
      if [ -n "$pend" ]; then
        printf '%s\n' "$pend" | cut -f2 | grep -Fxq -- "$sha" && return 0
        case "$prompt" in
          *"<!-- brief.sh 행="*) emit_warn "dispatch.sh가 만든 프롬프트와 다르다(발송 대기: $(printf '%s\n' "$pend" | awk -F'\t' '{ printf "%s%s %s/prompt.md", (NR > 1 ? ", " : ""), $1, $3 }')). 실행자에게는 그 prompt.md 전문을 고치지 않고 보낸다" ;;
          *) emit_warn "Claude 실행자 발송 대기 중이다($(printf '%s\n' "$pend" | awk -F'\t' '{ printf "%s%s %s/prompt.md", (NR > 1 ? ", " : ""), $1, $3 }')). 이 호출이 그 발송이면 prompt.md 전문을 보낸다. 리뷰·조사 서브에이전트면 무시한다" ;;
        esac
      else
        case "$prompt" in
          *"<!-- brief.sh 행="*) emit_warn "dispatch.sh 발송 대기가 없는데 brief.sh 브리프를 보낸다: 실행자는 dispatch.sh <행>으로만 부른다(exit 20이면 그 prompt.md를 보내고 --sent)" ;;
        esac
      fi
      return $?
      ;;
  esac
  return 0
}

hook_main 2>/dev/null || exit 1
[ "$incomplete" = 0 ] || exit 2
exit 0
}

main "$@"; exit
