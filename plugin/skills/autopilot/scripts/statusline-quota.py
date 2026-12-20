#!/usr/bin/env python3
"""Read the agent-quota cache and print a one-line suffix for the agy and Codex status line without querying quota.
Format: <name> 5h<five-hour % remaining> w<weekly % remaining> <✓|✗>. Dim the output when the cache is over 30 minutes old."""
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
