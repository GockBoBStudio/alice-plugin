#!/bin/sh
# 상태줄 입력(rate_limits 포함)을 캐시에 남기고 원래 상태줄 뒤에 agy·Codex 잔량을 붙인다.
# - Claude 잔량: agent-quota.py가 이 입력 캐시에서 읽는다(별도 API 호출 없음).
# - agy·Codex 잔량: 조회가 느려(수 초) 상태줄에서는 캐시만 읽고,
#   마지막 조회 뒤 QUOTA_REFRESH_SEC(기본 600초)가 지났으면 뒤에서 한 번 다시 조회한다.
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
mtime() { perl -e 'print +(stat shift)[9]' "$1"; }   # BSD·GNU stat의 옵션이 달라 perl로 읽는다
[ -f "$qc" ] && age=$(( now - $(mtime "$qc") ))
# 2분 넘게 남은 잠금은 죽은 조회로 보고 치운다
[ -d "$lock" ] && [ $(( now - $(mtime "$lock") )) -gt 120 ] && rmdir "$lock" 2>/dev/null
if [ "$age" -ge "$refresh" ] && mkdir "$lock" 2>/dev/null; then
  ( python3 -I "$here/agent-quota.py" >/dev/null 2>&1; rmdir "$lock" ) </dev/null >/dev/null 2>&1 &
fi

# 원래 상태줄 명령: ALICE_STATUSLINE_BASE(셸 명령, 표준 입력으로 상태줄 JSON). 없으면 잔량만 낸다
base=""
[ -z "${ALICE_STATUSLINE_BASE:-}" ] || base=$(printf '%s' "$input" | sh -c "$ALICE_STATUSLINE_BASE" 2>/dev/null)
tail=$(python3 -I "$here/statusline-quota.py" 2>/dev/null)
if [ -n "$tail" ] && [ -n "$base" ]; then printf '%s   %s\n' "$base" "$tail"; else printf '%s\n' "$base$tail"; fi
}

main "$@"; exit
