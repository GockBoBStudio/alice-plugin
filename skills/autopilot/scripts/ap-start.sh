#!/bin/bash
# ap-start.sh [--root <dir>] [--session-pid <pid>] [--no-sleep-guard] [--quota-json <파일>] [--state-dir <dir>]
# autopilot 시작 점검 한 번: 필수 도구 → 설정 검사 → 실행자 잔량 표 → 절전 방지(B3) → 도장 hook 설치 확인 → claude-hook 등록·상태 무시 확인
#   → 검수 환경(PR 모드면 gh·origin·검수 workflow·대상 브랜치가 origin에 앞서지 않음) → ap-status.sh.
#   exit 0  전부 통과
#   exit 10 사람이 볼 것이 있다(도장 hook 미설치, claude-hook 미등록, .autopilot/이 git에 무시되지 않음, PR 모드 준비 부족, 행 상태 어긋남)
# claude-hook 등록: 프로젝트 .claude/settings.json·settings.local.json, ~/.claude/settings.json·켜진 플러그인 hooks/hooks.json의 hooks.PreToolUse 가운데
#   명령이 claude-hook.sh인 항목의 matcher가 Bash·Agent·SendMessage를 모두 받아야 하고(정규식 전체 일치, 빈 값·*는 모두), 이 세션에서
#   판정 완료 표지 ${XDG_CACHE_HOME:-~/.cache}/alice/hook-seen이 60초 안이어야 한다(Bash로 부른 ap-start 직전에 hook이 돈다).
#   exit 3  절전 방지를 걸 Claude 세션을 못 찾음(--session-pid <pid> 또는 --no-sleep-guard)
#   exit 2  필수 도구 누락 또는 설정·쓰는 법 오류(모델 표 포함)
# 절전 방지(B3): caffeinate -ims -w <Claude 세션 pid>. 세션이 끝나면 같이 끝나고 만료가 없다. 시간(-t)·-d는 쓰지 않는다.
#   설정 "sleep guard"의 명령이 있으면 그 명령에 -w <세션 pid>를 덧붙여 건다(-t·-d·-w가 든 설정은 무시하고 기본 명령).
#   같은 세션에 이미 걸려 있으면 다시 걸지 않는다.
# 모델 표: models.sh table로 보이고 models.sh check가 실패하면(형식, 켠 도구의 명령이 PATH에 없음 등) exit 2.
# 잔량: python3 -I scripts/agent-quota.py 의 JSON을 모델 표의 실행자(상·중) 행 표로. --quota-json은 그 JSON 대신 읽을 파일(시험용).
main() {
set -u
die() { echo "ap-start: $*" >&2; exit 2; }

root=""; session=""; guard=1; quota_json=""; state_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --session-pid) [ $# -ge 2 ] || die "--session-pid에 pid가 필요하다"; session="$2"; shift 2 ;;
    --no-sleep-guard) guard=0; shift ;;
    --quota-json) [ $# -ge 2 ] || die "--quota-json에 파일이 필요하다"; quota_json="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir에 디렉터리가 필요하다"; state_dir="$2"; shift 2 ;;
    *) die "알 수 없는 인자 $1" ;;
  esac
done
missing=""
for tool in git jq perl python3; do
  command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done
[ -z "$missing" ] || die "필수 도구 없음:$missing. 해당 패키지를 설치하고 PATH에서 실행할 수 있게 한다"
here=$(cd "$(dirname "$0")" && pwd)
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: --root <dir>"
fi
cd "$root" || die "$root 로 갈 수 없다"
root=$(pwd -P)
rc=0

echo "== 설정"
"$here/ap-config.sh" --root "$root" --check || exit 2
echo "ok"

echo "== 보호 원칙"
gt=$("$here/ap-config.sh" --root "$root" "guardrails") || exit 2
if tr -d '\r' < "$root/CLAUDE.md" | awk -v t="## $gt" '$0 == t { f = 1; next } f && /^## / { exit } f && NF { n = 1 } END { exit !n }'; then
  echo "있음(## $gt)"
else
  echo "CLAUDE.md에 보호 원칙 절 '## $gt'이 없거나 비었다: 실행자 브리프에 항상 넣을 규칙을 그 절에 적는다" >&2
  exit 2
fi

echo "== 모델 표"
"$here/models.sh" table
"$here/models.sh" check || { echo "모델 표·실행자 표를 고친다(위 줄). 도구를 빼려면 모델 표에서 그 줄을 지운다" >&2; exit 2; }

echo "== 실행자 잔량"
if [ -n "$quota_json" ]; then q=$(cat "$quota_json" 2>&1); qrc=$?; else q=$(python3 -I "$here/agent-quota.py" 2>&1); qrc=$?; fi
{
  printf '실행자\t판정\t사용\t사유\n'
  for name in $("$here/models.sh" list --role high); do
    printf '%s' "$q" | jq -r --arg n "$name" '
      def pct: if . == null then "?" else tostring + "%" end;
      (.[$n] // null) as $e
      | if $e == null or ($e | type) != "object" or ($e.eligible == null) then
          [$n, "조회 실패", "-", ($e.error // $e.reason // "응답에 없음")]
        else
          [$n, (if $e.eligible then (if $e.unmetered then "가능(조회 없음)" else "가능" end) else "불가" end),
           (if $e.unmetered then "-"
            elif $n == "grok" then "주기 " + ($e.cycle_used_pct | pct) + "/허용 " + ($e.cycle_allowed_used_pct | pct)
            elif $n == "claude" or $n == "codex" then "5h " + ($e.five_hour_used_pct | pct) + " 주간 " + ($e.weekly_used_pct | pct) + "/허용 " + ($e.weekly_allowed_used_pct | pct)
            else "5h 잔량 " + ($e.five_hour_remaining_pct | pct) + " 주간 " + ($e.weekly_used_pct | pct) + "/허용 " + ($e.weekly_allowed_used_pct | pct) end),
           ($e.reason // "-")]
        end | @tsv' 2>/dev/null \
      || printf '%s\t조회 실패\t-\t잔량 응답을 읽을 수 없다(exit %s)\n' "$name" "$qrc"
  done
} | sed $'s/\t/  /g'

echo "== 절전 방지"
cmd="caffeinate -ims"
if cfg=$("$here/ap-config.sh" --root "$root" "sleep guard" 2>/dev/null); then
  case " $cfg " in
    *" -t "*|*" -d "*|*" -w "*|*"-t"[0-9]*) echo "설정 절전 방지 '$cfg' 는 쓰지 않는다(-t·-d·-w는 B3가 정한다): 기본 '$cmd' 로 건다" ;;
    *) cmd="$cfg" ;;
  esac
fi
if [ "$guard" -eq 0 ]; then
  echo "건너뜀(--no-sleep-guard)"
elif ! command -v "${cmd%% *}" >/dev/null 2>&1; then
  # 명령이 없는 기계(Linux 등)는 세션을 찾기 전에 건너뛴다: 어차피 걸 수 없으니 세션 pid를 요구하지 않는다
  echo "절전 방지 명령 ${cmd%% *} 이 이 기계에 없다: 건너뛴다(잠들지 않게는 기계 설정으로 둔다. 다른 명령은 설정 \"sleep guard\")"
else
  if [ -z "$session" ]; then
    # 조상 중 comm이 claude인 첫 프로세스
    p=$$
    while [ -n "$p" ] && [ "$p" -gt 1 ]; do
      c=$(ps -o comm= -p "$p" 2>/dev/null | sed 's#.*/##')
      if [ "$c" = "claude" ]; then session="$p"; break; fi
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    done
  fi
  [ -n "$session" ] || { echo "Claude 세션을 조상에서 찾지 못했다: --session-pid <pid> 또는 --no-sleep-guard" >&2; exit 3; }
  kill -0 "$session" 2>/dev/null || die "세션 pid $session 이 없다"
  have=$(ps -axo pid=,command= | awk -v s="$session" '$2 ~ /caffeinate$/ { for (i = 3; i < NF; i++) if ($i == "-w" && $(i+1) == s) { print $1; exit } }')
  if [ -n "$have" ]; then
    echo "이미 걸려 있다: caffeinate pid $have (세션 ${session}에 묶임)"
  else
    $cmd -w "$session" >/dev/null 2>&1 &
    cpid=$!
    disown "$cpid" 2>/dev/null
    sleep 0.3
    kill -0 "$cpid" 2>/dev/null || { echo "caffeinate가 바로 끝났다: $cmd -w $session" >&2; exit 3; }
    echo "걸었다: $cmd -w $session (caffeinate pid $cpid, 세션이 끝나면 풀림)"
  fi
fi

echo "== 메인 전용 주의사항"
if cf=$("$here/ap-config.sh" --root "$root" --optional "cautions" 2>/dev/null) && [ -n "$cf" ] && [ -f "$root/$cf" ]; then
  grep -F -- '- [메인 전용]' "$root/$cf" || echo "없음"
else
  echo "해당 없음(설정 주의사항 없음)"
fi

echo "== 검사 도장 hook"
if [ -d "$root/scripts/git-hooks" ]; then
  hp=$(git -C "$root" config core.hooksPath || true)
  if [ -n "$hp" ] && [ "$(cd "$root/$hp" 2>/dev/null && pwd -P)" = "$(cd "$root/scripts/git-hooks" && pwd -P)" ]; then
    echo "설치됨(core.hooksPath=$hp)"
  else
    echo "scripts/git-hooks 가 있는데 core.hooksPath 가 가리키지 않는다(현재 '$hp'): 검사 명령(make verify 또는 make hooks)으로 설치"
    rc=10
  fi
else
  echo "해당 없음(scripts/git-hooks 없음)"
fi

echo "== claude-hook 등록"
settings=("$root/.claude/settings.local.json" "$root/.claude/settings.json" "$HOME/.claude/settings.json")
sources=("${settings[@]}")
proot=$(cd "$here/../../.." && pwd -P)
pname=$(jq -r '.name // empty' "$proot/.claude-plugin/plugin.json" 2>/dev/null)
if [ -n "$pname" ] && [ -f "$proot/hooks/hooks.json" ]; then
  on=true
  for sf in "${settings[@]}"; do
    v=$(jq -r --arg p "$pname@" '[.enabledPlugins // {} | to_entries[] | select(.key | startswith($p)) | .value | tostring] | first // empty' "$sf" 2>/dev/null)
    [ -z "$v" ] || { on="$v"; break; }
  done
  [ "$on" = false ] || sources+=("$proot/hooks/hooks.json")
fi
miss=""
for tool in Bash Agent SendMessage; do
  hit=0
  for sf in "${sources[@]}"; do
    [ -f "$sf" ] || continue
    ms=$(jq -r '.hooks.PreToolUse[]? | select(any(.hooks[]?; (.command // "") | test("claude-hook\\.sh"))) | .matcher // "" | if . == "" then "*" else . end' "$sf" 2>/dev/null)
    [ -n "$ms" ] || continue
    while IFS= read -r m; do
      if [ -z "$m" ] || [ "$m" = "*" ] || [[ "$tool" =~ ^($m)$ ]]; then hit=1; break; fi
    done <<EOF
$ms
EOF
    [ "$hit" -eq 0 ] || break
  done
  [ "$hit" -eq 1 ] || miss="$miss $tool"
done
seen=$(cat "${XDG_CACHE_HOME:-$HOME/.cache}/alice/hook-seen" 2>/dev/null)
if [ -n "$miss" ]; then
  :
elif [[ "$seen" =~ ^[0-9]+$ ]] && [ $(( $(date +%s) - seen )) -le 60 ]; then
  echo "등록됨(Bash·Agent·SendMessage)"
else
  echo "hook이 이 세션에 로드되지 않았다: 새 세션을 열어라(claude-hook.sh 표지 ${XDG_CACHE_HOME:-~/.cache}/alice/hook-seen이 없거나 60초보다 낡았다)"
  echo "이미 로드했다면 hook 판정 오류·시간 초과와 표지 경로의 쓰기 권한을 확인한다"
  rc=10
fi
if [ -n "$miss" ]; then
  echo "claude-hook.sh가 받지 않는 도구:$miss. claude plugin list에서 alice의 ID를 확인해 claude plugin enable <ID>를 실행하거나, .claude/settings.json의 hooks.PreToolUse에 아래 항목을 더한다"
  echo "$(jq -cn --arg path "$here/claude-hook.sh" \
    '{matcher:"Bash|Agent|SendMessage",hooks:[{type:"command",command:($path | @sh)}]}')"
  rc=10
fi

echo "== 행 상태 파일 무시"
if git -C "$root" check-ignore -q .autopilot/rows/x.json; then
  echo "무시됨(.autopilot/)"
else
  echo ".autopilot/ 가 git에 무시되지 않는다: 프로젝트 .gitignore에 .autopilot/ 줄을 더한다"
  rc=10
fi

echo "== 검수 환경"
renv=$("$here/ap-config.sh" --root "$root" --optional "review env") || exit 2
if [ "$renv" = github-pr ]; then
  echo "github-pr: 행은 pr-row.sh로 PR을 내고 PR 검수 job이 판정·병합한다(로컬 검수·merge-row.sh 없음, SKILL §3b)"
  command -v gh >/dev/null || { echo "gh가 없다: PR 모드는 gh CLI(로그인)가 필요하다"; rc=10; }
  git -C "$root" remote get-url origin >/dev/null 2>&1 || { echo "원격 origin이 없다"; rc=10; }
  wf=$(grep -l 'gh-review\.sh' "$root"/.github/workflows/*.yml "$root"/.github/workflows/*.yaml 2>/dev/null | head -1)
  if [ -z "$wf" ]; then echo "PR 검수 workflow(gh-review.sh를 부르는 .github/workflows/*.yml)가 없다: review/github/alice-review.yml을 둔다"; rc=10
  elif ! grep -q -- '--merge-on-pass' "$wf"; then echo "${wf#"$root"/}에 --merge-on-pass가 없다: PASS여도 job이 병합하지 않아 모든 행이 사람 병합(hold-decision)을 기다린다"
  else echo "workflow ${wf#"$root"/}(--merge-on-pass)"; fi
  tb=$(git -C "$root" symbolic-ref --short -q HEAD || true)
  if [ -n "$tb" ] && git -C "$root" rev-parse -q --verify "refs/remotes/origin/$tb" >/dev/null; then
    if ! git -C "$root" merge-base --is-ancestor HEAD "refs/remotes/origin/$tb"; then
      # origin에 없는 커밋이 계획 파일만 바꿨으면(계획 PR을 기다리는 계획 행) 막지 않는다: pr-row.sh가 origin 위로 옮기고 plan으로 낸다
      pg=$("$here/ap-config.sh" --root "$root" --optional "plan files" 2>/dev/null) || pg=""
      nonplan=""
      while IFS= read -r f; do
        m=0; set -f; for g in $pg; do case "$f" in $g) m=1 ;; esac; done; set +f
        [ "$m" = 1 ] || nonplan="$nonplan$f "
      done < <(git -C "$root" -c core.quotepath=off diff --no-renames --name-only "refs/remotes/origin/$tb...HEAD")
      if [ -n "$pg" ] && [ -z "$nonplan" ]; then
        echo "$tb 에 origin/$tb 에 없는 계획 커밋이 있다(계획 파일만): pr-row.sh plan으로 내고, 새 행은 그 PR이 병합된 뒤 시작한다"
      else
        echo "$tb 에 origin/$tb 에 없는 커밋이 있다: PR 모드에서 메인은 대상 브랜치에 쓰지 않는다. 사람이 push하거나 PR로 낸 뒤 시작한다"; rc=10
      fi
    fi
  else
    echo "origin/${tb:-?} 을 모른다: git fetch origin 뒤 다시 본다"; rc=10
  fi
else
  echo "로컬: review 스킬로 검수하고 merge-row.sh로 병합한다"
fi

echo "== 행 상태"
"$here/ap-status.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"}
src=$?
[ "$src" -eq 0 ] || { [ "$src" -eq 10 ] && rc=10 || exit "$src"; }
exit "$rc"
}

main "$@"; exit
