#!/bin/bash
# claude-hook.sh: Claude Code PreToolUse 보조 hook(3차 층). 1차 층은 git hook이고 이 hook은 그 앞에서 실수를 일찍 알려 줄 뿐이다.
#   stdin: PreToolUse JSON. 거부하면 deny JSON을 stdout에 내고, 아니면 아무것도 내지 않는다. 종료는 항상 0.
#   판정 중 오류(jq 없음, 깨진 JSON 등)와 시간 초과(8초, Claude Code의 hook 한도 10초 안)는 통과한다(fail open).
# 명령 판별: cmdscan.pl이 명령 글을 한 번 토큰화해(따옴표·이스케이프·주석·재지정·here-doc) 단순 명령마다 사실 한 줄을 낸다.
#   앞 예약어(if then elif else fi do done while until ! { } esac)와 감싸는 명령(env·sudo·doas·timeout·nice·nohup·caffeinate·
#   xargs·stdbuf·script·xcrun·time·command·exec 등, 값 옵션은 표)을 벗기고, bash|sh|zsh -c·eval·env -S의 글은 다시 보며,
#   토막의 cd를 따라간다. 따옴표 안은 낱말 하나이고(grep -E "git commit|git push"는 통과) 따옴표 안의 명령 치환은 보지 않는다.
# 거부: git ... --no-verify(commit -n 포함), 쓰기 명령(commit·merge·push·am·rebase·cherry-pick·revert·pull)과 함께 쓴
#       git -c core.hooksPath=..., git branch -D, 그리고 agent_id가 있는(서브에이전트) Bash의 git commit|push|merge와 전체 검사.
#       전체 검사 = 본 worktree(첫 worktree, 대상 쪽) 설정 "검사"·"전체 검사"의 명령: make 타깃이면 그 타깃을 부르는 make
#       (-C·--directory는 도는 곳, -f의 Makefile 디렉터리는 저장소를 볼 곳), 경로 명령이면 그 스크립트, 그 밖은 핵심 낱말 앞부분이
#       같은 명령. make 타깃이면 본 worktree Makefile의 그 레시피가 부르는 스크립트(/가 든 첫 낱말)도. 스크립트는 저장소의 어느
#       worktree 경로로 부르든(직접·bash·sh·source·., 상대·절대) 실제 경로로 맞춘다. bash -n(문법 검사)은 돌리는 것이 아니다.
#       단, 그 행의 실행자에게는 행의 인수 명령을 허용한다: hook 입력의 agent_id가 "진행" 행 상태의 session(dispatch.sh --sent
#       --session이 적은 agent id)과 같고, 그 행의 인수 명령(ap-status.sh --accept-cmd, 본 worktree 계획 파일)을 행 worktree에서
#       본 사실 가운데 종류·디렉터리·전체 낱말이 같은 것이 있을 때. session이 없는 행, 다른 서브에이전트, 다른 디렉터리는 허용하지 않는다.
# 경고(거부 아님): Agent·SendMessage를 행 상태 파일(본 worktree의 .autopilot/rows)의 Claude 발송 대기(dispatch.sh exit 20이
#       적은 pending·pending_sha)와 대조한다. 대기가 있는데 그 prompt.md와 다른 프롬프트(표지 있음), 대기가 없는데 brief.sh 표지
#       ("<!-- brief.sh 행=")가 든 프롬프트(dispatch.sh를 거치지 않은 실행자 발송), 대기 중에 표지 없는 프롬프트(실행자 발송이면
#       prompt.md 전문을 보낸다)면 경고한다. 대기가 없을 때 표지 없는 프롬프트(리뷰·조사 서브에이전트)는 그대로 둔다.
# 등록: 프로젝트 .claude/settings.json의 hooks.PreToolUse에 matcher "Bash|Agent|SendMessage"로 건다(REPL 호출 자체는 절대 걸지
#       않는다: REPL을 막으면 code mode 전체가 막힌다). ap-start.sh가 등록을 확인한다.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)

# 바깥: 판정을 시간 한도 안에서 돌린다. 넘기거나 실패하면 아무것도 내지 않는다(통과)
if [ "${1:-}" != --inner ]; then
  in=$(cat) || exit 0
  out=$(printf '%s' "$in" | perl -e 'alarm shift; exec @ARGV or exit 0' "${AP_HOOK_TIMEOUT:-8}" /bin/bash "$0" --inner 2>/dev/null) || out=""
  [ -z "$out" ] || printf '%s\n' "$out"
  exit 0
fi

emit_deny() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
}
emit_warn() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$r}}'
}

# facts <cwd>: stdin 명령 글의 사실 줄(cmdscan.pl)
facts() { perl "$HERE/cmdscan.pl" "$1"; }
RS=$'\036'; US=$'\037'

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
  for k in "검사" "전체 검사"; do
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

# allow_set <agent id>: 그 agent id가 session인 "진행" 행의 인수 명령을 행 worktree에서 본 사실의 "종류RS디렉터리RS전체 낱말" 줄
ALLOW=""; ALLOW_DONE=0
allow_set() {
  local f st sess r wt cmd
  [ "$ALLOW_DONE" = 0 ] || return 0
  ALLOW_DONE=1
  [ -n "$1" ] && [ -n "$CHK_MAIN" ] || return 0
  for f in "$CHK_MAIN/.autopilot/rows"/*.json; do
    [ -f "$f" ] || continue
    st=$(jq -r '.status // empty' "$f" 2>/dev/null); [ "$st" = 진행 ] || continue
    sess=$(jq -r '.session // empty' "$f" 2>/dev/null); [ -n "$sess" ] && [ "$sess" = "$1" ] || continue
    r=$(jq -r '.row // empty' "$f" 2>/dev/null)
    wt=$(jq -r '.worktree // empty' "$f" 2>/dev/null)
    wt=$(cd "$wt" 2>/dev/null && pwd -P) || continue
    cmd=$("$HERE/ap-status.sh" --root "$CHK_MAIN" --accept-cmd "$r" 2>/dev/null) || continue
    ALLOW="$ALLOW$(printf '%s\n' "$cmd" | facts "$wt" | cut -d "$RS" -f 1-3)"$'\n'
  done
}

deny_msg() { VERDICT="실행자(서브에이전트)는 전체 검사($1)를 돌리지 않는다: 바꾼 패키지의 시험(설정 \"실행자 시험\"), 끝내기 전에 늘 도는 시험(설정 \"기준선 시험\"), 행의 인수 명령만 돌리고 결과를 보고한다. 전체 검사는 메인이 한 번에 하나씩 돌린다"; }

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
    jq -r 'select(.pending_sha != null) | [.row, .pending_sha, (.pending // "")] | @tsv' "$f" 2>/dev/null
  done
}

main() {
  command -v jq >/dev/null 2>&1 || return 0
  local in tool aid cmd why sub=0 cwd prompt pend sha kind dir full core extra fs; local -a g
  in=$(cat) || return 0
  tool=$(printf '%s' "$in" | jq -r '.tool_name // empty') || return 0
  cwd=$(printf '%s' "$in" | jq -r '.cwd // empty')
  [ -n "$cwd" ] && [ -d "$cwd" ] || cwd="${CLAUDE_PROJECT_DIR:-$PWD}"
  case "$tool" in
    Bash)
      aid=$(printf '%s' "$in" | jq -r '.agent_id // empty') || return 0
      [ -n "$aid" ] && sub=1
      cmd=$(printf '%s' "$in" | jq -r '.tool_input.command // empty') || return 0
      [ -n "$cmd" ] || return 0
      fs=$(printf '%s\n' "$cmd" | facts "$(cd "$cwd" && pwd -P)") || return 0
      while IFS="$RS" read -r kind dir full core extra; do
        [ -n "$kind" ] || continue
        if [ "$kind" = git ]; then
          IFS="$US" read -r -a g <<< "$extra"
          why=$(git_verdict "${g[0]:-}" "${g[1]:-0}" "${g[2]:-0}" "${g[3]:-0}" "$sub")
          [ -z "$why" ] || { emit_deny "$why"; return 0; }
          continue
        fi
        [ "$sub" = 1 ] || continue
        check_verdict "$kind" "$dir" "$core" "$extra"
        [ -n "$VERDICT" ] || continue
        allow_set "$aid"
        if [ -n "$ALLOW" ] && printf '%s' "$ALLOW" | grep -Fxq -- "$kind$RS$dir$RS$full"; then continue; fi
        emit_deny "$VERDICT"; return 0
      done <<< "$fs"
      ;;
    Agent|SendMessage)
      pend=$(pending_prompts "$cwd")
      prompt=$(printf '%s' "$in" | jq -r '[.tool_input.prompt, .tool_input.message] | map(select(type == "string")) | join("\n")')
      sha=$(printf '%s' "$prompt" | shasum -a 256 | cut -c1-64)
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
      ;;
  esac
  return 0
}

main 2>/dev/null
exit 0
