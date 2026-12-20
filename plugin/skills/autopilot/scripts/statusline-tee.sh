#!/bin/sh
# Cache status-line input (including rate_limits) and append agy and Codex quota to the original status line.
# agent-quota.py reads Claude quota from this cache without an extra API call.
# Looking up agy and Codex quota takes seconds, so the status line uses cached results.
# Refresh in the background when QUOTA_REFRESH_SEC (600 seconds by default) has elapsed since the last lookup.
main() {
here=$(cd "$(dirname "$0")" && pwd)
input=$(cat)
dir="$HOME/.claude/cache"
mkdir -p "$dir"
tmp="$dir/.statusline-input.$$"
printf '%s' "$input" > "$tmp" && mv -f "$tmp" "$dir/statusline-input.json"

refresh=${QUOTA_REFRESH_SEC:-600}
qc="$dir/agent-quota.json"
lock="$dir/agent-quota.lock"
now=$(date +%s)
age=$refresh
mtime() { perl -e 'print +(stat shift)[9]' "$1"; }   # Use Perl for portability across BSD and GNU stat.
[ -f "$qc" ] && age=$(( now - $(mtime "$qc") ))
# Remove locks older than two minutes, assuming the lookup died.
[ -d "$lock" ] && [ $(( now - $(mtime "$lock") )) -gt 120 ] && rmdir "$lock" 2>/dev/null
if [ "$age" -ge "$refresh" ] && mkdir "$lock" 2>/dev/null; then
  ( python3 -I "$here/agent-quota.py" >/dev/null 2>&1; rmdir "$lock" ) </dev/null >/dev/null 2>&1 &
fi

# ALICE_STATUSLINE_BASE runs the original shell command with status-line JSON on stdin. If unset, show only the quota.
base=""
[ -z "${ALICE_STATUSLINE_BASE:-}" ] || base=$(printf '%s' "$input" | sh -c "$ALICE_STATUSLINE_BASE" 2>/dev/null)
tail=$(python3 -I "$here/statusline-quota.py" 2>/dev/null)
if [ -n "$tail" ] && [ -n "$base" ]; then printf '%s   %s\n' "$base" "$tail"; else printf '%s\n' "$base$tail"; fi
}

main "$@"; exit
