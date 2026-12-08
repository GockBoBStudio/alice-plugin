#!/bin/bash
# claude-hook.sh: Claude Code PreToolUse 보조 hook(3차 층). 1차 층은 git hook이고 이 hook은 그 앞에서 실수를 일찍 알려 줄 뿐이다.
#   stdin: PreToolUse JSON. 거부하면 deny JSON을 stdout에 내고, 아니면 아무것도 내지 않는다. 종료는 항상 0.
#   판정 중 오류(jq 없음, 깨진 JSON 등)는 통과한다(fail open).
# 거부: git ... --no-verify(commit -n 포함), 쓰기 명령(commit·merge·push·am·rebase·cherry-pick·revert·pull)과 함께 쓴
#       git -c core.hooksPath=..., git branch -D, 그리고 agent_id가 있는(서브에이전트) Bash의 git commit|push|merge.
# 명령은 셸처럼 낱말로 나눈다: 따옴표 안은 낱말 하나이고 명령 구분(; | & 괄호 등)으로 보지 않는다
#   (grep -E "git commit|git push" 같은 문자열은 통과. "$(git commit)"처럼 따옴표 안의 명령 치환도 보지 않는다).
# 경고(거부 아님): .autopilot/active 표지가 있을 때 Agent·SendMessage 프롬프트에 brief.sh 표지("<!-- brief.sh 행=")가 없으면.
# 등록은 matcher를 Bash로만 건다(REPL 호출 자체는 절대 걸지 않는다). SETUP.md 참고.
set -u

emit_deny() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
}
emit_warn() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$r}}'
}

lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }

# segments: stdin의 명령을 토막(줄마다)으로 나누고 토막 안 낱말은 \037로 잇는다.
#   따옴표('…' "…")와 \ 이스케이프를 셸처럼 푼다. 따옴표 밖의 ; | & ( ) { } ` 줄바꿈이 토막을 나눈다.
segments() {
  awk '
    { s = s (NR > 1 ? "\n" : "") $0 }
    function word() { if (have) { line = line (nt++ ? "\037" : "") tok }; tok = ""; have = 0 }
    function cut() { word(); if (nt) print line; line = ""; nt = 0 }
    END {
      n = length(s); q = ""; tok = ""; have = 0; line = ""; nt = 0
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\n" && q != "") c = " "
        if (q == "\047") { if (c == "\047") q = ""; else tok = tok c; continue }
        if (q == "\"") {
          if (c == "\\" && i < n && index("\"\\$`", substr(s, i + 1, 1))) { tok = tok substr(s, i + 1, 1); i++; continue }
          if (c == "\"") q = ""; else tok = tok c
          continue
        }
        if (c == "\047" || c == "\"") { q = c; have = 1; continue }
        if (c == "\\" && i < n) { tok = tok substr(s, i + 1, 1); have = 1; i++; continue }
        if (c == " " || c == "\t") { word(); continue }
        if (index(";|&(){}`\n", c)) { cut(); continue }
        tok = tok c; have = 1
      }
      cut()
    }'
}

# git_verdict <토막(낱말을 \037로 이음)> <서브에이전트 여부 0|1>: 거부 사유를 stdout에 낸다(통과면 빈 출력)
git_verdict() {
  local seg="$1" sub="$2" tok sc="" hooks=0 nv=0 bD=0 words
  IFS=$'\037' read -r -a words <<< "$seg"
  [ "${#words[@]}" -gt 0 ] || return 0
  set -- "${words[@]}"
  # 앞의 환경 변수·래퍼를 건너뛴다
  while [ $# -gt 0 ]; do
    case "$1" in
      *=*|command|exec|env|sudo|nohup|time) shift ;;
      *) break ;;
    esac
  done
  [ "${1:-}" = "git" ] || return 0
  shift
  # 전역 옵션을 건너뛰어 하위 명령을 찾는다
  while [ $# -gt 0 ]; do
    tok="$1"
    case "$tok" in
      -c) shift; case "$(lower "${1:-}")" in core.hookspath*) hooks=1 ;; esac; shift ;;
      -c?*) case "$(lower "${tok#-c}")" in core.hookspath*) hooks=1 ;; esac; shift ;;
      -C|--git-dir|--work-tree|--namespace|--exec-path) shift 2 ;;
      -*) shift ;;
      *) sc="$tok"; shift; break ;;
    esac
  done
  if [ "$hooks" = 1 ]; then
    case "$sc" in
      commit|merge|push|am|rebase|cherry-pick|revert|pull) echo "git -c core.hooksPath 금지: git hook(검사 도장)을 끄는 길이다. 설정을 바꾸지 말고 make verify로 도장을 받아 커밋한다"; return 0 ;;
    esac
  fi
  for tok in "$@"; do
    case "$tok" in
      --no-verify) nv=1 ;;
      -n) [ "$sc" = commit ] && nv=1 ;;
      -D) [ "$sc" = branch ] && bD=1 ;;
      -[a-zA-Z]*) [ "$sc" = branch ] && case "$tok" in -*D*) bD=1 ;; esac ;;
    esac
  done
  if [ "$nv" = 1 ]; then echo "--no-verify 금지: make verify로 도장을 받아 커밋한다(hook을 건너뛰지 않는다)"; return 0; fi
  if [ "$bD" = 1 ]; then echo "git branch -D 금지: 병합 안 된 브랜치를 강제로 지우는 길이다. 병합을 확인한 뒤 git branch -d를 쓰고, 미병합 브랜치를 지워야 하면 사용자에게 묻는다"; return 0; fi
  if [ "$sub" = 1 ]; then
    case "$sc" in commit|push|merge) echo "서브에이전트의 git $sc 금지: 커밋·푸시·병합은 메인 세션이 검사와 리뷰를 거쳐 한다. 변경은 작업 트리에 남기고 보고한다"; return 0 ;; esac
  fi
  return 0
}

main() {
  command -v jq >/dev/null 2>&1 || return 0
  local in tool aid cmd segs seg why sub=0 root prompt
  in=$(cat) || return 0
  tool=$(printf '%s' "$in" | jq -r '.tool_name // empty') || return 0
  case "$tool" in
    Bash)
      aid=$(printf '%s' "$in" | jq -r '.agent_id // empty') || return 0
      [ -n "$aid" ] && sub=1
      cmd=$(printf '%s' "$in" | jq -r '.tool_input.command // empty') || return 0
      [ -n "$cmd" ] || return 0
      segs=$(printf '%s\n' "$cmd" | segments)
      while IFS= read -r seg; do
        why=$(git_verdict "$seg" "$sub")
        [ -n "$why" ] && { emit_deny "$why"; return 0; }
      done <<< "$segs"
      ;;
    Agent|SendMessage)
      root=$(printf '%s' "$in" | jq -r '.cwd // empty')
      [ -n "$root" ] || root="${CLAUDE_PROJECT_DIR:-$PWD}"
      root=$(git -C "$root" rev-parse --show-toplevel 2>/dev/null) || return 0
      [ -f "$root/.autopilot/active" ] || return 0
      prompt=$(printf '%s' "$in" | jq -r '[.tool_input.prompt, .tool_input.message] | map(select(type == "string")) | join("\n")')
      case "$prompt" in
        *"<!-- brief.sh 행="*) ;;
        *) emit_warn "autopilot 중이다: 실행자 프롬프트에 brief.sh 표지(<!-- brief.sh 행=...)가 없다. brief.sh <행>이 만든 브리프(보호 원칙·주의사항 포함)를 쓴다" ;;
      esac
      ;;
  esac
  return 0
}

main 2>/dev/null
exit 0
