#!/bin/bash
# Claude Code PreToolUse helper (third layer). Git hooks remain the primary enforcement. This hook gives early feedback.
# Read a PreToolUse JSON object from stdin. Print deny or warning JSON when needed. Always exit 0.
# Decision errors or timeouts warn when a row is in progress. The eight-second decision and one-second warning budgets fit the hook's ten-second limit.
# cmdscan.pl tokenizes commands once, respecting quotes, escapes, comments, redirections and here-docs, and emits one fact per simple command.
# Strip leading reserved words and command wrappers using an option table. Rescan command text supplied to bash, sh or zsh -c,
# eval and env -S, and track cd through command segments. Quoted strings remain one word.
# The scanner does not inspect command substitution inside quotes.
# Reject Git hook bypass flags, core.hooksPath overrides on Git writes, and forced branch deletion.
# For Bash with agent_id (subagents), also reject git commit, push and merge, full checks and operations that remove or move protected paths.
# Treat configured check and full check commands in the main worktree as full checks.
# For make, match the configured target and any script path invoked by that target's recipe in the main worktree.
# Resolve make -C and --directory as working directories and -f against the Makefile directory.
# Match path commands by real path in any of the repository's worktrees, including direct, shell and source invocations.
# Match other commands by their core word prefix. bash -n checks syntax without running the script.
# A row executor may run its acceptance command only when the hook agent_id matches the session on an in-progress row.
# Read acceptance via ap-status.sh --accept-cmd against the main plan and scan it from the recorded row worktree.
# Allow only matching kind, directory and full word list. A different agent, missing session or different directory does not qualify.
# Removal protection applies to subagents. Reject cmdscan.pl removal facts that reach protected paths.
# Collect repositories from CLAUDE_PROJECT_DIR, hook cwd, command directory and the nearest existing ancestor of each target.
# For an outside directory, also discover repositories up to three levels below it.
# In repositories with .autopilot/rows, protect the main worktree, recorded row worktrees, their .git entries and .autopilot.
# Match paths case-insensitively. Repositories without row state and unrecorded temporary worktrees are outside this protection.
# The rule checks worktree roots, their ancestors and state paths. It permits edits and cleanup inside worktree subdirectories
# unless those hit a protected path. The main agent uses abort-row.sh or merge-row.sh for worktree cleanup.
# cmdscan resolves literal assignments, for lists and environment variables in supported commands. It cannot resolve other
# variable or command substitutions, xargs stdin targets or removals within Perl, Python or rsync.
# This layer covers Claude subagent Bash calls. It protects against the ancestor deletion that removed three row worktrees
# during a review on 2026-12-09 (02-13).
# Agent and SendMessage warnings compare the prompt against pending and pending_sha written by dispatch.sh on exit 20.
# Warn for a modified brief, a brief sent without pending dispatch, or a pending dispatch with a prompt lacking brief metadata.
# Send the complete prompt.md for an executor dispatch. The row header identifies a brief.
# When there is no pending dispatch, prompts without a brief header pass without warning.
# The alice plugin registers PreToolUse with Bash|Agent|SendMessage. Keep the REPL call outside the matcher.
# Evaluate only when the main worktree for CLAUDE_PROJECT_DIR or hook cwd has ## autopilot in CLAUDE.md.
# After a complete decision in an enabled project, write the timestamp to ${XDG_CACHE_HOME:-~/.cache}/alice/hook-seen.
main() {
set -u
HERE=$(cd "$(dirname "$0")" && pwd)

ap_root() {
  local c m
  for c in "$@"; do
    [ -n "$c" ] && [ -d "$c" ] || continue
    m=$(git -C "$c" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
    [ -n "$m" ] || m="$c"
    if grep -Eq $'^## autopilot\r?$' "$m/CLAUDE.md" 2>/dev/null; then
      printf '%s\n' "$m"
      return 0
    fi
  done
  return 1
}

# Inspect state independently of the decision so a failed or timed-out jq can still be reported.
decision_warning() {
  local cwd root c
  cwd=$(perl -MJSON::PP -MEncode=encode_utf8 -0777 -ne '
    my $v = eval { decode_json($_)->{cwd} };
    print encode_utf8($v) if defined $v && !ref $v;
  ')
  for c in "${CLAUDE_PROJECT_DIR:-}" "$cwd"; do
    root=$(ap_root "$c") || continue
    perl -MJSON::PP -e '
      my ($prior, $reason, @files) = @ARGV;
      for my $file (@files) {
        next unless -f $file;
        open my $fh, "<", $file or next;
        my $row = eval { local $/; decode_json(<$fh>) };
        next unless ref($row) eq "HASH" && ($row->{status} // "") eq "in-progress";
        my $msg = length($prior) ? decode_json($prior) : {hookSpecificOutput => {hookEventName => "PreToolUse"}};
        my $out = $msg->{hookSpecificOutput};
        my $warning = "Autopilot hook $reason while a row is in progress. Command checks may be incomplete.";
        $out->{additionalContext} = join "\n", grep { length } ($out->{additionalContext} // "", $warning);
        print encode_json($msg), "\n";
        exit 0;
      }
      exit 1;
    ' "$@" "$root/.autopilot/rows/"*.json && return 0
  done
  return 1
}

bounded() {
  perl -e '
    my $seconds = shift;
    my $pid = fork;
    exit 1 unless defined $pid;
    if (!$pid) {
      setpgrp(0, 0) or exit 1;
      exec @ARGV or exit 1;
    }
    $SIG{ALRM} = sub { kill "KILL", -$pid; exit 142 };
    alarm $seconds;
    waitpid $pid, 0;
    exit(($? & 127) ? 128 + ($? & 127) : $? >> 8);
  ' "$@"
}

if [ "${1:-}" = --warn ]; then
  decision_warning "$2" "$3"
  exit $?
fi

# Only a complete decision in an enabled project writes the marker.
if [ "${1:-}" != --inner ]; then
  in=$(cat) || exit 0
  out=$(printf '%s' "$in" | bounded "${AP_HOOK_TIMEOUT:-8}" /bin/bash "$0" --inner 2>/dev/null)
  rc=$?
  if [ "$rc" = 0 ]; then
    { mkdir -p "${XDG_CACHE_HOME:-$HOME/.cache}/alice" && date +%s > "${XDG_CACHE_HOME:-$HOME/.cache}/alice/hook-seen"; } 2>/dev/null
  fi
  case "$rc" in
    0|3) ;;
    *)
      [ "$rc" = 2 ] || out=""
      reason="decision failed"
      [ "$rc" != 142 ] || reason="decision timed out"
      warned=$(printf '%s' "$in" | bounded 1 /bin/bash "$0" --warn "$out" "$reason" 2>/dev/null) && out="$warned"
      ;;
  esac
  [ -z "$out" ] || printf '%s\n' "$out"
  exit 0
fi
incomplete=0

emit_deny() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
}
emit_warn() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$r}}'
}

facts() { perl "$HERE/cmdscan.pl" "$1"; }
RS=$'\036'; US=$'\037'; GS=$'\035'

# chk_load <directory> loads CHK_* from main worktree configuration and Makefile. Return failure outside a repository.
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

# allow_set <agent ID> emits kind, directory and full words (separated by RS) for acceptance facts belonging to the agent's in-progress session.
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

deny_msg() { VERDICT="Executors cannot run the full check ($1). Run tests for changed packages (\"executor tests\"), tests required before finishing (\"baseline tests\"), and row acceptance. Report the results. The main agent runs full checks one at a time."; }

# check_verdict <kind> <directory> <core words (US)> <details (US)> sets VERDICT for a configured full check.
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

# protect_add <directory> discovers protected paths once per repository that has .autopilot/rows.
# Return 1 outside a repository. Protect the main and recorded worktrees, their .git entries (PROT_GIT) and .autopilot (PROT_AP).
# Repositories without row state and temporary worktrees outside row state can be cleaned up normally.
# Lowercase paths because macOS filesystems typically resolve case variants to the same location.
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

# protect_below <directory> discovers protected repositories up to three levels below an outside directory.
# This also catches removal of a common outside ancestor when neither the project directory nor hook cwd is in a repository.
protect_below() {
  local g
  [ -d "$1" ] || return 0
  while IFS= read -r g; do [ -z "$g" ] || protect_add "$(dirname -- "$g")"; done <<< "$(find "$1" -maxdepth 3 -name .git -prune -print 2>/dev/null | head -n 64)"
}

under() { [ "$1" = "$2" ] || [ "$2" = / ] || case "$1" in "$2"/*) true ;; *) false ;; esac; }

# remove_verdict <tagged targets (US)> follows cmdscan.pl tags and sets VERDICT if they touch protected paths.
#   =X rejects a protected path, an ancestor of one or a path inside .autopilot.
#   *D\x1dname… rejects selected children that are protected or ancestors of protected paths, and rejects D at or inside .autopilot.
#   <X rejects a strict ancestor of a worktree, or X at or inside .autopilot. Filtered find at the worktree root is allowed.
#   +X rejects an mv destination at or inside .autopilot.
#   Lowercase the full target list once.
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
    # Check known protected paths before scanning outside directories so a slow traversal cannot hide a known match behind the timeout.
    if [ -z "$hit" ] && [ "$inrepo" = 0 ]; then protect_below "$x"; hit=$(remove_hit "$m" "$xl"); fi
    if [ -n "$hit" ]; then
      VERDICT="Subagents cannot remove row worktrees or protected paths. Removing, moving or overwriting $x would affect $hit. Clean up your own mktemp -d directories only. The main agent uses abort-row.sh for row worktree cleanup."
      return 0
    fi
  done
  return 0
}

# remove_hit <tag> <lowercase target> prints the matching protected path or nothing. For *, the target is directory GS name…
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

# git_verdict <subagent 0|1> <directory> <git facts...> prints a denial reason or nothing.
git_verdict() {
  local sub="$1" dir="$2" sc="$3" action="${7:-}" target current dest
  shift 2
  if [ "$2" = 1 ]; then
    case "$sc" in
      commit|merge|push|am|rebase|cherry-pick|revert|pull) echo "git -c core.hooksPath is blocked for writes. Keep verification hooks enabled and run make verify for a stamp before committing."; return 0 ;;
    esac
  fi
  if [ "$3" = 1 ]; then echo "--no-verify is blocked. Run make verify for a stamp and commit with hooks enabled."; return 0; fi
  if [ "$4" = 1 ]; then echo "git branch -D is blocked. Confirm the branch merged and use git branch -d. Ask the user before deleting an unmerged branch."; return 0; fi
  if [ "$sub" = 1 ]; then
    case "$sc" in commit|push|merge) echo "Subagent git $sc is blocked. The main session runs checks and review before committing, pushing or merging. Leave the changes in the worktree and report them."; return 0 ;; esac
  fi
  case "$action" in
    force|delete|all) echo "Unsafe git push ($action) is blocked. Push only the row branch with pr-row.sh."; return ;;
    dest|hard) ;;
    *) return 0 ;;
  esac
  # Protect the remote default branch. The main worktree branch stands in only when origin/HEAD is missing.
  if target=$(git -C "$dir" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null); then
    target="refs/heads/${target#refs/remotes/origin/}"
  else
    target=$(git -C "$dir" worktree list --porcelain 2>/dev/null | awk '/^$/{exit} /^branch /{print substr($0, 8); exit}')
  fi
  [ -n "$target" ] || return 0
  current=$(git -C "$dir" symbolic-ref -q HEAD 2>/dev/null)
  if [ "$action" = hard ]; then
    if [ "$current" = "$target" ]; then echo "git reset --hard is blocked on $target."; fi
    return 0
  fi
  shift 5
  for dest in "$@"; do
    if [ "$dest" = HEAD ]; then
      git -C "$dir" rev-parse --verify -q HEAD >/dev/null 2>&1 || continue
      dest="$current"
    fi
    if [[ "$target" == $dest || "${target#refs/heads/}" == $dest ]]; then
      echo "Direct git push to $target is blocked. Use pr-row.sh or merge-row.sh. For a change with no row, push a separate branch and open a PR."
      return 0
    fi
  done
  return 0
}

# pending_prompts <directory> prints pending Claude sends in main worktree row state as row<TAB>hash<TAB>run directory.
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
  ap_root "${CLAUDE_PROJECT_DIR:-}" "$cwd" >/dev/null || exit 3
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
        if [ "$kind" = admin ]; then emit_deny "gh pr merge --admin is blocked. Use the normal PR review path."; return $?; fi
        if [ "$kind" = git ]; then
          IFS="$US" read -r -a g <<< "$extra"
          why=$(git_verdict "$sub" "$dir" "${g[@]}")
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
          *"<!-- brief.sh row="*|*"<!-- brief.sh 행="*) emit_warn "Prompt differs from dispatch.sh output (pending: $(printf '%s\n' "$pend" | awk -F'\t' '{ printf "%s%s %s/prompt.md", (NR > 1 ? ", " : ""), $1, $3 }')). Send the entire unmodified prompt.md to the executor." ;;
          *) emit_warn "Claude executor dispatch is pending ($(printf '%s\n' "$pend" | awk -F'\t' '{ printf "%s%s %s/prompt.md", (NR > 1 ? ", " : ""), $1, $3 }')). If this is that dispatch, send the full prompt.md. For a review or investigation subagent, ignore this warning." ;;
        esac
      else
        case "$prompt" in
          *"<!-- brief.sh row="*|*"<!-- brief.sh 행="*) emit_warn "A brief.sh brief was supplied without a pending dispatch.sh run. Call dispatch.sh <row>, then send its prompt.md and use --sent after exit 20." ;;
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
