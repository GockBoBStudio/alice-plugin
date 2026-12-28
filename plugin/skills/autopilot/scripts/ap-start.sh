#!/bin/bash
# ap-start.sh [--root <dir>] [--session-pid <pid>] [--no-sleep-guard] [--quota-json <file>] [--state-dir <dir>]
# One autopilot startup check: tools, settings, executor quota, sleep guard, verification hook, Claude hook and ignored state files.
# Then check the review environment (gh, origin, workflow and target synchronization in PR mode) and run ap-status.sh.
#   Exit 0 when all checks pass.
#   Exit 10 for an issue to review, such as missing hooks, tracked state files, incomplete PR setup or inconsistent row state.
# Find claude-hook.sh in hooks.PreToolUse in project or user Claude settings or in an enabled plugin.
# Its matcher must cover Bash, Agent and SendMessage (full regex match; empty and * match everything).
# The ${XDG_CACHE_HOME:-~/.cache}/alice/hook-seen marker must be at most 60 seconds old. Claude runs the Bash hook before ap-start.
#   Exit 3 when the Claude session cannot be found for the sleep guard. Use --session-pid or --no-sleep-guard.
#   Exit 2 for missing tools, model or other settings errors, or invalid usage.
# Sleep guard (B3) uses caffeinate -ims -w <Claude session PID> without a time limit or display assertion.
# A "sleep guard" command gets -w <session PID> appended. Use the default if the configured command includes -t, -d or -w.
# An already guarded session keeps its existing guard.
# models.sh table displays models. Exit 2 if models.sh check rejects configuration or an enabled tool is missing from PATH.
# models.sh outdated reports model updates. Gone or retiring models set exit 10.
# Render agent-quota.py JSON as a quota table for tools with at least one enabled grade, and note any grade with no tool. Tests can supply the JSON with --quota-json.
main() {
set -u
die() { echo "ap-start: $*" >&2; exit 2; }

root=""; session=""; guard=1; quota_json=""; state_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --session-pid) [ $# -ge 2 ] || die "--session-pid requires a PID"; session="$2"; shift 2 ;;
    --no-sleep-guard) guard=0; shift ;;
    --quota-json) [ $# -ge 2 ] || die "--quota-json requires a file"; quota_json="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir requires a directory"; state_dir="$2"; shift 2 ;;
    *) die "Unknown argument $1" ;;
  esac
done
missing=""
for tool in git jq perl python3; do
  command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done
[ -z "$missing" ] || die "Missing required tools:$missing. Install the packages and make them available on PATH."
here=$(cd "$(dirname "$0")" && pwd)
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Outside a Git repository. Specify --root <dir>."
fi
cd "$root" || die "Could not enter $root"
root=$(pwd -P)
rc=0

echo "== Configuration"
"$here/ap-config.sh" --root "$root" --check || exit 2
echo "ok"

echo "== Guardrails"
gt=$("$here/ap-config.sh" --root "$root" "guardrails") || exit 2
if tr -d '\r' < "$root/CLAUDE.md" | awk -v t="## $gt" '$0 == t { f = 1; next } f && /^## / { exit } f && NF { n = 1 } END { exit !n }'; then
  echo "Present (## $gt)"
else
  echo "Guardrails section '## $gt' is missing or empty in CLAUDE.md. Add the rules that every executor brief should include." >&2
  exit 2
fi

echo "== Model table"
"$here/models.sh" table
"$here/models.sh" check || { echo "Fix the model or executor table using the errors above. Use - to disable a single grade or role, or remove the row to disable a tool." >&2; exit 2; }

echo "== Model updates"
"$here/models.sh" outdated
case "$?" in
  0) ;;
  10) rc=10 ;;
  *) echo "Model update lookup failed." ;;
esac

echo "== Executor quota"
quota_unknown=$("$here/ap-config.sh" --root "$root" --optional "quota unknown") || exit 2
if [ -n "$quota_json" ]; then q=$(cat "$quota_json" 2>&1); qrc=$?; else q=$(python3 -I "$here/agent-quota.py" 2>&1); qrc=$?; fi
hi_tools=$("$here/models.sh" list --role high)
mid_tools=$("$here/models.sh" list --role mid)
low_tools=$("$here/models.sh" list --role low)
{
  printf 'Executor\tEligibility\tUsage\tReason\n'
  for name in $("$here/models.sh" list); do
    printf '%s\n%s\n%s\n' "$hi_tools" "$mid_tools" "$low_tools" | grep -qxF "$name" || continue
    printf '%s' "$q" | jq -r --arg n "$name" --arg quota_unknown "$quota_unknown" '
      def pct: if . == null then "?" else tostring + "%" end;
      (.[$n] // null) as $e
      | if $e == null or ($e | type) != "object" or ($e.eligible == null) then
          [$n, "Lookup failed", "-", ($e.error // $e.reason // "Missing from quota response")]
        elif $quota_unknown == "hold" and $e.unmetered == true then
          [$n, "Ineligible", "-", "quota unknown (quota unknown: hold)"]
        else
          [$n, (if $e.eligible then (if $e.unmetered then "Eligible (unmetered)" else "Eligible" end) else "Ineligible" end),
           (if $e.unmetered then "-"
            elif $n == "grok" then "cycle " + ($e.cycle_used_pct | pct) + "/allowed " + ($e.cycle_allowed_used_pct | pct)
            elif $n == "claude" or $n == "codex" then "5h " + ($e.five_hour_used_pct | pct) + " weekly " + ($e.weekly_used_pct | pct) + "/allowed " + ($e.weekly_allowed_used_pct | pct)
            else "5h remaining " + ($e.five_hour_remaining_pct | pct) + " weekly " + ($e.weekly_used_pct | pct) + "/allowed " + ($e.weekly_allowed_used_pct | pct) end),
           ($e.reason // "-")]
        end | @tsv' 2>/dev/null \
      || printf '%s\tLookup failed\t-\tCould not read quota response (exit %s)\n' "$name" "$qrc"
  done
} | sed $'s/\t/  /g'
mf=$("$here/models.sh" file)
for g in high mid low; do
  case "$g" in high) gt="$hi_tools" ;; mid) gt="$mid_tools" ;; low) gt="$low_tools" ;; esac
  [ -n "$gt" ] || echo "No executor enabled for grade $g (model table $mf)."
done

echo "== Sleep guard"
cmd="caffeinate -ims"
if cfg=$("$here/ap-config.sh" --root "$root" "sleep guard" 2>/dev/null); then
  case " $cfg " in
    *" -t "*|*" -d "*|*" -w "*|*"-t"[0-9]*) echo "The configured sleep guard '$cfg' overrides B3 flags (-t, -d or -w). Using '$cmd' instead." ;;
    *) cmd="$cfg" ;;
  esac
fi
if [ "$guard" -eq 0 ]; then
  echo "Skipped (--no-sleep-guard)"
elif ! command -v "${cmd%% *}" >/dev/null 2>&1; then
  # Skip before looking up the session PID when this machine cannot run the guard command.
  echo "Sleep guard command ${cmd%% *} is unavailable. Use system settings or configure another \"sleep guard\" command."
  if [ "$(uname -s)" = Linux ]; then
    echo "On Linux, you can start Claude with systemd-inhibit --what=sleep claude."
  fi
else
  if [ -z "$session" ]; then
    p=$$
    while [ -n "$p" ] && [ "$p" -gt 1 ]; do
      c=$(ps -o comm= -p "$p" 2>/dev/null | sed 's#.*/##')
      if [ "$c" = "claude" ]; then session="$p"; break; fi
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    done
  fi
  [ -n "$session" ] || { echo "Could not find a Claude session ancestor. Use --session-pid <pid> or --no-sleep-guard." >&2; exit 3; }
  kill -0 "$session" 2>/dev/null || die "Session PID $session is not running"
  have=$(ps -axo pid=,command= | awk -v s="$session" '$2 ~ /caffeinate$/ { for (i = 3; i < NF; i++) if ($i == "-w" && $(i+1) == s) { print $1; exit } }')
  if [ -n "$have" ]; then
    echo "Already active: caffeinate PID $have (session $session)"
  else
    $cmd -w "$session" >/dev/null 2>&1 &
    cpid=$!
    disown "$cpid" 2>/dev/null
    sleep 0.3
    kill -0 "$cpid" 2>/dev/null || { echo "caffeinate exited immediately: $cmd -w $session" >&2; exit 3; }
    echo "Started $cmd -w $session (caffeinate PID $cpid, exits with the session)"
  fi
fi

echo "== Main-agent cautions"
if cf=$("$here/ap-config.sh" --root "$root" --optional "cautions" 2>/dev/null) && [ -n "$cf" ] && [ -f "$root/$cf" ]; then
  grep -F -e '- [main-only]' -- "$root/$cf" || echo "None"
else
  echo "Not applicable (no cautions configured)"
fi

echo "== Verification stamp hook"
if [ -d "$root/scripts/git-hooks" ]; then
  hp=$(git -C "$root" config core.hooksPath || true)
  if [ -n "$hp" ] && [ "$(cd "$root/$hp" 2>/dev/null && pwd -P)" = "$(cd "$root/scripts/git-hooks" && pwd -P)" ]; then
    echo "Installed (core.hooksPath=$hp)"
  else
    echo "core.hooksPath ('$hp') does not point to scripts/git-hooks. Install through make verify or make hooks."
    rc=10
  fi
else
  echo "Not applicable (no scripts/git-hooks directory)"
fi

echo "== Claude hook registration"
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
  echo "Registered (Bash, Agent, SendMessage)"
else
  echo "Claude hook has not loaded in this session. Start a new session. Marker ${XDG_CACHE_HOME:-~/.cache}/alice/hook-seen is missing or older than 60 seconds."
  echo "If the hook already loaded, check for decision errors or timeouts and confirm the marker path is writable."
  rc=10
fi
if [ -n "$miss" ]; then
  echo "Tools not covered by claude-hook.sh:$miss. Find the alice ID with claude plugin list and run claude plugin enable <ID>, or add the entry below to hooks.PreToolUse in .claude/settings.json."
  echo "$(jq -cn --arg path "$here/claude-hook.sh" \
    '{matcher:"Bash|Agent|SendMessage",hooks:[{type:"command",command:($path | @sh)}]}')"
  rc=10
fi

echo "== Row state ignore rules"
if git -C "$root" check-ignore -q .autopilot/rows/x.json; then
  echo "Ignored (.autopilot/)"
else
  echo "Git does not ignore .autopilot/. Add .autopilot/ to the project .gitignore."
  rc=10
fi

echo "== Review environment"
renv=$("$here/ap-config.sh" --root "$root" --optional "review env") || exit 2
if [ "$renv" = github-pr ]; then
  echo "github-pr: submit rows with pr-row.sh. The PR review job decides the verdict and merges (SKILL §3b)."
  command -v gh >/dev/null || { echo "PR mode requires the gh CLI and an active login"; rc=10; }
  git -C "$root" remote get-url origin >/dev/null 2>&1 || { echo "Remote origin is missing"; rc=10; }
  wf=$(grep -l 'gh-review\.sh' "$root"/.github/workflows/*.yml "$root"/.github/workflows/*.yaml 2>/dev/null | head -1)
  auto_wf=$(python3 -I "$proot/skills/init/scripts/review-protection.py" "$root")
  if [ -z "$wf" ]; then echo "No PR review workflow calls gh-review.sh. Run /alice:init to set up PR review."; rc=10
  elif [ -z "$auto_wf" ]; then echo "${wf#"$root"/} lacks --merge-on-pass. PASS rows will wait for a human merge (hold-decision)."
  else
    while IFS= read -r file; do echo "workflow $file (--merge-on-pass)"; done <<< "$auto_wf"
  fi
  tb=$(git -C "$root" symbolic-ref --short -q HEAD || true)
  if [ -n "$tb" ] && git -C "$root" rev-parse -q --verify "refs/remotes/origin/$tb" >/dev/null; then
    if ! git -C "$root" merge-base --is-ancestor HEAD "refs/remotes/origin/$tb"; then
      # Local-only plan changes can be submitted via pr-row.sh plan, after rebasing them onto origin if necessary.
      pg=$("$here/ap-config.sh" --root "$root" --optional "plan files" 2>/dev/null) || pg=""
      nonplan=""
      while IFS= read -r f; do
        m=0; set -f; for g in $pg docs/autopilot/roadmap.md; do case "$f" in $g) m=1 ;; esac; done; set +f
        [ "$m" = 1 ] || nonplan="$nonplan$f "
      done < <(git -C "$root" -c core.quotepath=off diff --no-renames --name-only "refs/remotes/origin/$tb...HEAD")
      if [ -n "$pg" ] && [ -z "$nonplan" ]; then
        echo "$tb has local-only plan commits. Submit them with pr-row.sh plan and start new rows after the PR merges."
      else
        echo "$tb has commits absent from origin/$tb. In PR mode, a human must push or submit those commits for review before starting rows."; rc=10
      fi
    fi
  else
    echo "Could not find origin/${tb:-?}. Run git fetch origin and check again."; rc=10
  fi
else
  echo "Local: review with the review skill and merge with merge-row.sh"
fi

echo "== Row status"
"$here/ap-status.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"}
src=$?
[ "$src" -eq 0 ] || { [ "$src" -eq 10 ] && rc=10 || exit "$src"; }
exit "$rc"
}

main "$@"; exit
