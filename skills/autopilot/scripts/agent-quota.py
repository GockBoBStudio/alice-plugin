#!/usr/bin/env python3
"""Read remaining quota for Codex, agy, grok (Cursor), and Claude to decide whether they can take work now.

User-configured rules
 - agy five-hour window requires at least min_5h percent remaining (90% by default).
 - Weekly usage may reach the elapsed days divided by 7, rounding up to include today.
   For example, on day 4 (three days after reset), allow up to 4/7, or about 57%.
Both rules must pass for eligible=true. A failed lookup sets eligible=false.
grok (Cursor) has a single billing cycle of about a month. Apply the same daily rounding to that cycle.
Claude Max also limits five-hour usage to the hours elapsed in that window, rounded up, divided by five.
  An ineligible result includes recheck_at (epoch seconds) for the next five-hour reset.
  Missing status-line cache or rate_limits data counts as unmetered and passes.
Codex checks the weekly window and includes the five-hour value for display.

Print one JSON object to stdout and always exit 0.
Dispatch prefers higher weekly_remaining_pct values. For grok this is the remaining billing-cycle percentage.
Inspect tools enabled in models.sh list. A missing command in PATH is ineligible. Tools without a quota reader pass as unmetered.
A lookup exception makes only that tool ineligible.
Usage: agent-quota.py [--min-5h 90 (agy only)] [--only <tool> ...]"""
import argparse, calendar, json, math, os, select, shutil, subprocess, sys, time, urllib.request

WEEK = 7 * 86400


FIVE = 5 * 3600
CLAUDE_CACHE = os.path.expanduser("~/.claude/cache/statusline-input.json")


def pace(used_pct, resets_at, window, step, now):
    """Allow usage up to the elapsed fraction of the window, rounded up by step."""
    if not resets_at or resets_at <= now:
        return 0, 0.0, round(step / window * 100, 1), True  # Count usage as zero after a reset.
    elapsed = max(0.0, now - (resets_at - window))
    n = min(window // step, int(elapsed // step) + 1)
    allowed = round(n * step / window * 100, 1)
    return used_pct, elapsed, allowed, used_pct <= allowed


def max_plan(used5, reset5, usedw, resetw, now, weekly_only=False):
    """For Claude and Codex Max plans, limit usage to the elapsed fraction of each window.
    With weekly_only, keep the five-hour values for display and derive eligible, reason, and recheck_at from the weekly window."""
    u5, _, a5, ok5 = pace(used5 or 0, reset5, FIVE, 3600, now)
    uw, _, aw, okw = pace(usedw or 0, resetw, WEEK, 86400, now)
    out = {
        "five_hour_used_pct": u5, "five_hour_allowed_used_pct": a5,
        "five_hour_remaining_pct": round(100 - u5, 1),  # For the status line.
        "five_hour_resets_at": reset5,
        "weekly_used_pct": uw, "weekly_allowed_used_pct": aw,
        "weekly_reset_epoch": resetw, "weekly_remaining_pct": round(100 - uw, 1),
        "ok_5h": ok5, "ok_weekly": okw, "eligible": bool(okw if weekly_only else ok5 and okw),
    }
    why = []
    if not ok5 and not weekly_only:
        why.append(f"Five-hour usage {u5}% exceeds allowance {a5}%")
    if not okw:
        why.append(f"Weekly usage {uw}% exceeds allowance {aw}%")
    out["reason"] = "; ".join(why) if why else "Eligible"
    if not out["eligible"]:
        # Recheck at the next five-hour reset, or at the next daily increase in weekly allowance if the window is inactive.
        if reset5 and reset5 > now and not weekly_only:
            out["recheck_at"] = int(reset5) + 60
        else:
            start = resetw - WEEK
            out["recheck_at"] = int(start + (int((now - start) // 86400) + 1) * 86400) + 60
    return out


def claude_quota(now):
    """Read the Claude Code status-line input saved by statusline-tee.sh."""
    try:
        st = os.stat(CLAUDE_CACHE)
        with open(CLAUDE_CACHE) as f:
            rl = json.load(f).get("rate_limits")
    except FileNotFoundError:
        # Allow users without the wrapper to keep using Claude even if it is their only executor.
        return {"eligible": True, "unmetered": True,
                "reason": "No status-line quota cache. See SETUP.md for how to enable quota checks."}
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"Could not read Claude quota cache: {e}"}
    if rl is None or rl == {}:
        return {"eligible": True, "unmetered": True, "reason": "No Claude quota information. Eligible."}
    fh, sd = rl.get("five_hour") or {}, rl.get("seven_day")
    if not sd or sd.get("resets_at") is None:
        return {"eligible": False, "reason": "No Claude weekly window information"}
    out = max_plan(fh.get("used_percentage"), fh.get("resets_at"),
                   sd.get("used_percentage"), sd["resets_at"], now)
    out["cache_age_sec"] = int(now - st.st_mtime)
    return out


def decide(five_remaining_pct, weekly_used_pct, weekly_reset_epoch, min_5h, now):
    out = {}
    out["five_hour_remaining_pct"] = five_remaining_pct
    out["weekly_used_pct"] = weekly_used_pct
    out["weekly_reset_epoch"] = weekly_reset_epoch
    out["weekly_remaining_pct"] = round(100 - weekly_used_pct, 1)
    elapsed = max(0.0, now - (weekly_reset_epoch - WEEK))
    day_no = min(7, int(elapsed // 86400) + 1)  # Current day in the weekly window (1–7).
    allowed = round(day_no / 7 * 100, 1)
    out["week_day"] = day_no
    out["weekly_allowed_used_pct"] = allowed
    ok5 = five_remaining_pct >= min_5h
    okw = weekly_used_pct <= allowed
    out["ok_5h"] = ok5
    out["ok_weekly"] = okw
    out["eligible"] = bool(ok5 and okw)
    why = []
    if not ok5:
        why.append(f"Five-hour quota remaining {five_remaining_pct}% < {min_5h}%")
    if not okw:
        why.append(f"Weekly usage {weekly_used_pct}% exceeds allowance {allowed}% (day {day_no})")
    out["reason"] = "; ".join(why) if why else "Eligible"
    return out


def codex_quota(now):
    p = None

    def send(o):
        p.stdin.write(json.dumps(o) + "\n")
        p.stdin.flush()

    def recv(i, t=25):
        end = time.time() + t
        while time.time() < end:
            r, _, _ = select.select([p.stdout], [], [], 1)
            if not r:
                continue
            line = p.stdout.readline()
            if not line:
                return None
            try:
                m = json.loads(line)
            except ValueError:
                continue
            if m.get("id") == i:
                return m
        return None

    try:
        p = subprocess.Popen(["codex", "app-server"], stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        send({"id": 1, "method": "initialize",
              "params": {"clientInfo": {"name": "agent-quota", "version": "0.1"}}})
        if recv(1) is None:
            return {"eligible": False, "reason": "No response to codex app-server initialize"}
        send({"method": "initialized"})
        send({"id": 2, "method": "account/rateLimits/read", "params": None})
        m = recv(2)
        if not m or "result" not in m:
            return {"eligible": False, "reason": f"Could not read rateLimits: {str(m)[:200]}"}
        rl = m["result"]["rateLimits"]
        # Identify windows by windowDurationMins. Some plans report only a weekly primary window.
        wins = {w.get("windowDurationMins"): w for w in (rl.get("primary"), rl.get("secondary")) if w}
        w5, ww = wins.get(300) or {}, wins.get(10080)
        if not ww or ww.get("resetsAt") is None:
            return {"eligible": False, "reason": f"No weekly window information: {sorted(k for k in wins if k)}"}
        # pace() treats a missing or already reset five-hour window as 0% used.
        res = max_plan(w5.get("usedPercent"), w5.get("resetsAt"),
                       ww.get("usedPercent"), ww["resetsAt"], now, weekly_only=True)
        res["has_5h_window"] = bool(w5)
        res["plan"] = rl.get("planType")
        res["limit_reached"] = rl.get("rateLimitReachedType")
        if rl.get("rateLimitReachedType"):
            res["eligible"] = False
            res["reason"] += "; usage limit reached"
        return res
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"Exception: {e}"}
    finally:
        if p is not None:
            p.kill()


def agy_quota(min_5h, now, group="Gemini Models"):
    try:
        r = subprocess.run(["agy", "-p", "/usage"], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=60)
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"Could not run agy /usage: {e}"}
    five = weekly = reset = None
    for line in r.stdout.splitlines():
        parts = line.split("\t")
        if len(parts) < 4 or parts[0].strip() != group:
            continue
        pct = int(parts[2].strip().rstrip("%"))
        if parts[1].startswith("Weekly"):
            weekly = pct
            reset = parts[3].strip()
        elif parts[1].startswith("Five Hour"):
            five = pct
            five_reset = parts[3].strip()
    if five is None or weekly is None:
        return {"eligible": False, "reason": f"Could not parse remaining quota for '{group}': {r.stdout[:200]!r}"}
    reset_epoch = int(time.mktime(time.strptime(reset, "%Y-%m-%dT%H:%M:%SZ")) - time.timezone)
    if five_reset and time.mktime(time.strptime(five_reset, "%Y-%m-%dT%H:%M:%SZ")) - time.timezone < now:
        five = 100
    # agy returns the remaining percentage, so subtract it from 100 for weekly usage.
    res = decide(five, 100 - weekly, reset_epoch, min_5h, now)
    res["group"] = group
    return res


def grok_quota(now):
    """Read the internal usage-summary API used by the Cursor dashboard with the CLI login token.
    Apply pace() to the full billing cycle and use totalPercentUsed, which includes base and bonus usage."""
    try:
        tok = subprocess.run(["security", "find-generic-password", "-s", "cursor-access-token", "-w"],
                             capture_output=True, text=True, timeout=15).stdout.strip()
        if not tok.startswith("eyJ"):
            return {"eligible": False, "reason": "Could not read Cursor token from the keychain. Run cursor-agent login."}
        import base64
        payload = tok.split(".")[1]
        payload += "=" * (-len(payload) % 4)
        uid = json.loads(base64.urlsafe_b64decode(payload))["sub"].split("|")[-1]
        req = urllib.request.Request("https://cursor.com/api/usage-summary",
                                     headers={"Cookie": f"WorkosCursorSessionToken={uid}%3A%3A{tok}"})
        with urllib.request.urlopen(req, timeout=20) as resp:
            d = json.load(resp)
        plan = d["individualUsage"]["plan"]
        iso = lambda s: calendar.timegm(time.strptime(s[:19], "%Y-%m-%dT%H:%M:%S"))
        start, end = iso(d["billingCycleStart"]), iso(d["billingCycleEnd"])
        used, _, allowed, ok = pace(plan["totalPercentUsed"], end, end - start, 86400, now)
        out = {
            "cycle_used_pct": round(used, 1), "cycle_allowed_used_pct": allowed,
            "api_pct_used": plan.get("apiPercentUsed"), "auto_pct_used": plan.get("autoPercentUsed"),
            "cycle_reset_epoch": end, "weekly_remaining_pct": round(100 - used, 1),  # Compare billing cycles in place of weekly windows.
            "ok_cycle": ok, "eligible": bool(ok),
            "reason": "Eligible" if ok else f"Billing-cycle usage {round(used, 1)}% exceeds allowance {allowed}%",
        }
        if not ok:
            out["recheck_at"] = int(start + (int((now - start) // 86400) + 1) * 86400) + 60
        return out
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"Could not read Cursor usage: {e}"}


QUOTA_CACHE = os.path.expanduser("~/.claude/cache/agent-quota.json")


def write_cache(out):
    """Update the status-line cache by executor. Keep other executors' last results when using --only."""
    try:
        try:
            with open(QUOTA_CACHE) as f:
                cache = json.load(f)
        except Exception:  # noqa: BLE001
            cache = {}
        for k, v in out.items():
            if k != "checked_at":
                cache[k] = dict(v, checked_at=out["checked_at"])
        cache["checked_at"] = out["checked_at"]
        os.makedirs(os.path.dirname(QUOTA_CACHE), exist_ok=True)
        tmp = f"{QUOTA_CACHE}.{os.getpid()}"
        with open(tmp, "w") as f:
            json.dump(cache, f, ensure_ascii=False)
        os.replace(tmp, QUOTA_CACHE)
    except Exception:  # noqa: BLE001
        pass


def user_min_5h(default=90.0):
    base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    try:
        with open(os.path.join(base, "alice", "quota.json")) as f:
            return float(json.load(f).get("min_5h", default))
    except (OSError, ValueError, TypeError, AttributeError):
        return default


MODELS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "models.sh")


def models(*args):
    """Return the lines from models.sh, or None on failure."""
    try:
        r = subprocess.run([MODELS, *args], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
    except Exception:  # noqa: BLE001
        return None
    return r.stdout.splitlines() if r.returncode == 0 else None


def check_one(name, min_5h, now):
    """Check one tool. A lookup exception leaves the other tools' results unaffected."""
    cli = models("cli", name)
    if cli and not shutil.which(cli[0]):
        return {"eligible": False, "reason": f"Command {cli[0]} is missing from PATH"}
    checker = {"codex": lambda: codex_quota(now), "agy": lambda: agy_quota(min_5h, now),
               "grok": lambda: grok_quota(now), "claude": lambda: claude_quota(now)}.get(name)
    if checker is None:
        return {"eligible": True, "unmetered": True, "reason": "Tool enabled in the model table. Eligible without a quota reader."}
    try:
        return checker()
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"Quota lookup exception: {e}"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--min-5h", type=float, default=user_min_5h(), help="Minimum agy five-hour quota remaining (%%)")
    ap.add_argument("--only", action="append", help="Check only this tool (repeatable). Defaults to the tools enabled in models.sh list.")
    a = ap.parse_args()
    now = time.time()
    out = {"checked_at": int(now)}
    names = a.only or models("list")
    if names is None:
        out["error"] = "Could not read the model table. Run models.sh check."
        names = []
    for n in names:
        out[n] = check_one(n, a.min_5h, now)
    write_cache(out)
    json.dump(out, sys.stdout, ensure_ascii=False, indent=2)
    print()


if __name__ == "__main__":
    main()
