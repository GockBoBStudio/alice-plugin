#!/usr/bin/env python3
"""agent-quota 캐시를 읽어 상태줄 꼬리(agy·Codex 잔량)를 한 줄로 출력한다. 조회는 하지 않는다.
표시: <이름> 5h<5시간 남은%> w<주간 남은%> <✓|✗>. 캐시가 30분보다 오래되면 흐리게."""
import json, os, time

CACHE = os.path.expanduser("~/.claude/cache/agent-quota.json")
G, R, D, X = "\033[32m", "\033[31m", "\033[2m", "\033[0m"
try:
    with open(CACHE) as f:
        c = json.load(f)
except Exception:  # noqa: BLE001
    raise SystemExit(0)
now = time.time()
parts = []
for key, name in (("agy", "agy"), ("codex", "cdx")):
    v = c.get(key)
    if not v:
        continue
    stale = now - v.get("checked_at", 0) > 1800
    if "five_hour_remaining_pct" not in v:
        parts.append(f"{D}{name} ?{X}")
        continue
    w = 100 - v.get("weekly_used_pct", 0)
    mark = f"{G}✓{X}" if v.get("eligible") else f"{R}✗{X}"
    s = f"{name} 5h{v['five_hour_remaining_pct']:g} w{w:g} {mark}"
    parts.append(f"{D}{s}{X}" if stale else s)
print("  ".join(parts), end="")
