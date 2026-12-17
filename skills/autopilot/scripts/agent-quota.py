#!/usr/bin/env python3
"""Codex·agy·grok(Cursor)·Claude 남은 사용량을 읽어 '지금 작업을 맡겨도 되는가'를 판정한다.

규칙(사용자 지정):
  - 5시간 창(agy): 남은 비율이 min_5h(기본 90%) 이상일 때만 통과.
  - 주간 창: 이번 주 사용 비율이 '오늘까지 지난 일수/7'(오늘 포함, 일 단위 올림) 이하일 때만 통과.
    예) 주 4일째(리셋 후 3일 지남)면 사용 4/7≈57%까지 허용.
둘 다 통과해야 eligible=true. 조회 실패는 eligible=false(알 수 없으면 쓰지 않는다).
grok(Cursor)은 5시간 창이 없고 결제 주기(약 한 달) 하나뿐이라, 그 창을 같은 방식(일 단위 올림)으로 본다.
Claude(Max 요금제)는 5시간 창도 주간처럼 '창 시작 뒤 지난 시간(시간 단위 올림)/5시간'까지만 허용한다.
  미달이면 recheck_at(epoch)에 다시 확인할 시각을 준다(다음 5시간 창 리셋).
  상태줄 캐시나 rate_limits 정보가 없으면 잔량 확인 없이 통과한다(unmetered).
Codex는 주간 창만 판정한다(5시간 창 값은 표시용으로만 남긴다).

출력: JSON 한 덩어리(stdout). 종료코드는 항상 0.
weekly_remaining_pct: 도구 사이 비교용 주간 남은 %(grok은 결제 주기 남은 %). dispatch.sh가 이 값이 큰 실행자부터 쓴다.
조회할 도구는 모델 표(models.sh list)의 켜진 도구다. 명령이 PATH에 없으면 불가, 조회기가 없는 도구는 통과(unmetered)로 본다.
한 도구의 조회 예외는 그 도구만 불가로 만든다.
사용: agent-quota.py [--min-5h 90(agy만)] [--only <도구> ...]"""
import argparse, calendar, json, math, os, select, shutil, subprocess, sys, time, urllib.request

WEEK = 7 * 86400


FIVE = 5 * 3600
CLAUDE_CACHE = os.path.expanduser("~/.claude/cache/statusline-input.json")


def pace(used_pct, resets_at, window, step, now):
    """창 시작 뒤 지난 시간(step 단위 올림)의 비율만큼만 사용을 허용한다."""
    if not resets_at or resets_at <= now:
        return 0, 0.0, round(step / window * 100, 1), True  # 창이 리셋됨 → 사용 0으로 본다
    elapsed = max(0.0, now - (resets_at - window))
    n = min(window // step, int(elapsed // step) + 1)
    allowed = round(n * step / window * 100, 1)
    return used_pct, elapsed, allowed, used_pct <= allowed


def max_plan(used5, reset5, usedw, resetw, now, weekly_only=False):
    """Max 요금제(Claude·Codex): 5시간·주간 모두 '경과 비율만큼만 사용' 기준.
    weekly_only면 5시간 창은 값만 남기고 판정(eligible·reason·recheck_at)은 주간 창만 본다."""
    u5, _, a5, ok5 = pace(used5 or 0, reset5, FIVE, 3600, now)
    uw, _, aw, okw = pace(usedw or 0, resetw, WEEK, 86400, now)
    out = {
        "five_hour_used_pct": u5, "five_hour_allowed_used_pct": a5,
        "five_hour_remaining_pct": round(100 - u5, 1),  # 상태줄 표시용
        "five_hour_resets_at": reset5,
        "weekly_used_pct": uw, "weekly_allowed_used_pct": aw,
        "weekly_reset_epoch": resetw, "weekly_remaining_pct": round(100 - uw, 1),
        "ok_5h": ok5, "ok_weekly": okw, "eligible": bool(okw if weekly_only else ok5 and okw),
    }
    why = []
    if not ok5 and not weekly_only:
        why.append(f"5시간 사용 {u5}% > 허용 {a5}%")
    if not okw:
        why.append(f"주간 사용 {uw}% > 허용 {aw}%")
    out["reason"] = "; ".join(why) if why else "통과"
    if not out["eligible"]:
        # 다시 확인할 시각: 다음 5시간 창 리셋. 활성 창이 없으면 주간 허용치가 오르는 다음 날 경계.
        if reset5 and reset5 > now and not weekly_only:
            out["recheck_at"] = int(reset5) + 60
        else:
            start = resetw - WEEK
            out["recheck_at"] = int(start + (int((now - start) // 86400) + 1) * 86400) + 60
    return out


def claude_quota(now):
    """값은 상태줄 래퍼(statusline-tee.sh)가 남긴 Claude Code 상태줄 입력에서 읽는다."""
    try:
        st = os.stat(CLAUDE_CACHE)
        with open(CLAUDE_CACHE) as f:
            rl = json.load(f).get("rate_limits")
    except FileNotFoundError:
        # 상태줄 래퍼를 두지 않은 사용자: 잔량을 알 길이 없으니 막지 않는다(막으면 claude만 쓰는 사용자가 영원히 기다린다)
        return {"eligible": True, "unmetered": True,
                "reason": "상태줄 잔량 캐시 없음: 잔량을 보지 않고 쓴다(SETUP.md 상태줄을 두면 잔량을 본다)"}
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"Claude 잔량 캐시 읽기 실패: {e}"}
    if rl is None or rl == {}:
        return {"eligible": True, "unmetered": True, "reason": "Claude 잔량 정보 없음: 통과"}
    fh, sd = rl.get("five_hour") or {}, rl.get("seven_day")
    if not sd or sd.get("resets_at") is None:
        return {"eligible": False, "reason": "Claude 주간 창 정보 없음"}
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
    day_no = min(7, int(elapsed // 86400) + 1)  # 오늘이 이번 주 몇 일째인가(1~7)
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
        why.append(f"5시간 잔량 {five_remaining_pct}% < {min_5h}%")
    if not okw:
        why.append(f"주간 사용 {weekly_used_pct}% > 허용 {allowed}%({day_no}일째)")
    out["reason"] = "; ".join(why) if why else "통과"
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
            return {"eligible": False, "reason": "codex app-server initialize 응답 없음"}
        send({"method": "initialized"})
        send({"id": 2, "method": "account/rateLimits/read", "params": None})
        m = recv(2)
        if not m or "result" not in m:
            return {"eligible": False, "reason": f"rateLimits 조회 실패: {str(m)[:200]}"}
        rl = m["result"]["rateLimits"]
        # 창은 길이(windowDurationMins)로 고른다. 요금제에 따라 5시간 창 없이 주간 창만 primary로 오기도 한다.
        wins = {w.get("windowDurationMins"): w for w in (rl.get("primary"), rl.get("secondary")) if w}
        w5, ww = wins.get(300) or {}, wins.get(10080)
        if not ww or ww.get("resetsAt") is None:
            return {"eligible": False, "reason": f"주간 창 정보 없음: {sorted(k for k in wins if k)}"}
        # 이미 리셋된 창·없는 5시간 창은 pace()가 사용 0%로 본다.
        res = max_plan(w5.get("usedPercent"), w5.get("resetsAt"),
                       ww.get("usedPercent"), ww["resetsAt"], now, weekly_only=True)
        res["has_5h_window"] = bool(w5)
        res["plan"] = rl.get("planType")
        res["limit_reached"] = rl.get("rateLimitReachedType")
        if rl.get("rateLimitReachedType"):
            res["eligible"] = False
            res["reason"] += "; 한도 도달 상태"
        return res
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"예외: {e}"}
    finally:
        if p is not None:
            p.kill()


def agy_quota(min_5h, now, group="Gemini Models"):
    try:
        r = subprocess.run(["agy", "-p", "/usage"], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=60)
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"agy /usage 실행 실패: {e}"}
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
        return {"eligible": False, "reason": f"'{group}' 잔량 파싱 실패: {r.stdout[:200]!r}"}
    reset_epoch = int(time.mktime(time.strptime(reset, "%Y-%m-%dT%H:%M:%SZ")) - time.timezone)
    if five_reset and time.mktime(time.strptime(five_reset, "%Y-%m-%dT%H:%M:%SZ")) - time.timezone < now:
        five = 100
    # agy는 '남은 %'를 주므로 주간 사용 = 100 - 남은
    res = decide(five, 100 - weekly, reset_epoch, min_5h, now)
    res["group"] = group
    return res


def grok_quota(now):
    """Cursor(grok 실행자): cursor.com 대시보드가 쓰는 usage-summary(비공개 내부 API)를 CLI 로그인 토큰으로 읽는다.
    5시간 창이 없으므로 결제 주기 전체를 pace()로 본다. 사용률은 totalPercentUsed(포함분+보너스)를 쓴다."""
    try:
        tok = subprocess.run(["security", "find-generic-password", "-s", "cursor-access-token", "-w"],
                             capture_output=True, text=True, timeout=15).stdout.strip()
        if not tok.startswith("eyJ"):
            return {"eligible": False, "reason": "Cursor 토큰을 키체인에서 못 읽음(cursor-agent login 필요)"}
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
            "cycle_reset_epoch": end, "weekly_remaining_pct": round(100 - used, 1),  # 주간 창이 없어 결제 주기 잔량으로 비교한다
            "ok_cycle": ok, "eligible": bool(ok),
            "reason": "통과" if ok else f"결제 주기 사용 {round(used, 1)}% > 허용 {allowed}%",
        }
        if not ok:
            out["recheck_at"] = int(start + (int((now - start) // 86400) + 1) * 86400) + 60
        return out
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"Cursor 사용량 조회 실패: {e}"}


QUOTA_CACHE = os.path.expanduser("~/.claude/cache/agent-quota.json")


def write_cache(out):
    """상태줄이 읽는 캐시. 실행자별로 마지막 결과를 합쳐 둔다(--only로 일부만 봐도 나머지는 유지)."""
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
    """models.sh 출력 줄들. 실패하면 None."""
    try:
        r = subprocess.run([MODELS, *args], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
    except Exception:  # noqa: BLE001
        return None
    return r.stdout.splitlines() if r.returncode == 0 else None


def check_one(name, min_5h, now):
    """도구 하나의 판정. 한 도구의 예외가 다른 도구의 판정을 막지 않는다."""
    cli = models("cli", name)
    if cli and not shutil.which(cli[0]):
        return {"eligible": False, "reason": f"명령 {cli[0]} 이 PATH에 없다"}
    checker = {"codex": lambda: codex_quota(now), "agy": lambda: agy_quota(min_5h, now),
               "grok": lambda: grok_quota(now), "claude": lambda: claude_quota(now)}.get(name)
    if checker is None:
        return {"eligible": True, "unmetered": True, "reason": "잔량 조회기 없음: 모델 표에 켠 도구라 잔량을 보지 않고 쓴다"}
    try:
        return checker()
    except Exception as e:  # noqa: BLE001
        return {"eligible": False, "reason": f"잔량 조회 예외: {e}"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--min-5h", type=float, default=user_min_5h(), help="agy 5시간 창 최소 잔량(%%)")
    ap.add_argument("--only", action="append", help="이 도구만 본다(여러 번). 없으면 모델 표(models.sh list)의 켜진 도구")
    a = ap.parse_args()
    now = time.time()
    out = {"checked_at": int(now)}
    names = a.only or models("list")
    if names is None:
        out["error"] = "모델 표를 읽지 못했다(models.sh check)"
        names = []
    for n in names:
        out[n] = check_one(n, a.min_5h, now)
    write_cache(out)
    json.dump(out, sys.stdout, ensure_ascii=False, indent=2)
    print()


if __name__ == "__main__":
    main()
