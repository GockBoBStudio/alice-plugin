"""Look up and report models from the active table supplied by models.sh."""

import argparse
from contextlib import nullcontext
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import NamedTemporaryFile
import unicodedata

COMMANDS = {"grok": ["cursor-agent", "--list-models"], "agy": ["agy", "models"]}
ALIASES = {"opus", "sonnet", "haiku", "fable"}
ROLES = ("high", "mid", "advisory", "low")
EFFORTS = {"minimal", "low", "medium", "standard", "high", "xhigh", "max", "thinking", "fast"}
VERSION = re.compile(r"(?<![a-z0-9])\d+(?:[.-]\d+)*(?![a-z0-9])")
SLUG = re.compile(r"[a-z0-9][a-z0-9_.-]*")
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
CACHE_AGE = 24 * 60 * 60
LIST_TIMEOUT = 20


@dataclass
class Model:
    slug: str
    name: str = ""
    visibility: str = "list"
    replacement: str = ""
    retirement_at: str = ""


def model_version(tool, identifier):
    slug = re.sub(r"[^a-z0-9.]+", "-", identifier.lower()).strip("-")
    if tool == "grok" and slug.startswith("cursor-"):
        slug = slug[len("cursor-"):]
    match = VERSION.search(slug)
    remainder = slug if match is None else slug[:match.start()] + slug[match.end():]
    parts = list(filter(None, remainder.split("-")))
    family = "-".join(part for part in parts if part not in EFFORTS)
    variant = tuple(sorted(part for part in parts if part in EFFORTS))
    version = () if match is None else tuple(map(int, re.split(r"[.-]", match[0])))
    while len(version) > 1 and version[-1] == 0:
        version = version[:-1]
    return family, variant, version


def retirement_time(value):
    if value.endswith("Z"):
        value = value[:-1] + "+00:00"
    stamp = datetime.fromisoformat(value)
    return stamp if stamp.tzinfo else stamp.replace(tzinfo=timezone.utc)


def codex_models(home):
    try:
        rows = json.loads((home / "models_cache.json").read_text(encoding="utf-8"))["models"]
        if not isinstance(rows, list):
            raise ValueError
        models = []
        for row in rows:
            slug = row["slug"]
            if not isinstance(slug, str) or not slug.strip():
                raise ValueError
            upgrade = row.get("upgrade") or {}
            replacement = upgrade.get("model") or ""
            visibility = row.get("visibility") or "list"
            retirement = upgrade.get("retirement_at") or ""
            if not isinstance(replacement, str) or not isinstance(visibility, str):
                raise ValueError
            if retirement:
                retirement_time(retirement)
            models.append(Model(slug, visibility=visibility,
                                replacement=replacement, retirement_at=retirement))
        return models
    except OSError as exc:
        raise ValueError(f"cannot read models_cache.json ({exc.strerror})") from None
    except (ValueError, KeyError, TypeError, AttributeError):
        raise ValueError("invalid models_cache.json") from None


def cli_models(tool):
    command = COMMANDS[tool]
    try:
        result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, text=True, encoding="utf-8",
                                timeout=LIST_TIMEOUT)
    except subprocess.TimeoutExpired:
        raise ValueError(f"{command[0]} timed out after {LIST_TIMEOUT} seconds") from None
    except FileNotFoundError:
        raise ValueError(f"{command[0]} is missing from PATH") from None
    except OSError as exc:
        raise ValueError(f"cannot run {command[0]} ({exc.strerror})") from None
    except UnicodeError:
        raise ValueError(f"invalid output from {command[0]}") from None
    if result.returncode:
        raise ValueError(f"{command[0]} exited {result.returncode}")

    cleaned = "".join(c for c in ANSI.sub("", result.stdout) if unicodedata.category(c) != "Cf")
    models = []
    for line in cleaned.splitlines():
        line = line.strip()
        separator = "\t" if "\t" in line else " - "
        slug, delimiter, name = line.partition(separator)
        if tool == "agy" and not delimiter:
            fields = line.split(maxsplit=1)
            if len(fields) == 2 and "-" in fields[0] and SLUG.fullmatch(fields[0]):
                slug, name = fields
                delimiter = " "
        slug, name = slug.strip(), name.strip()
        if SLUG.fullmatch(slug) and ((delimiter and name) or VERSION.search(slug)):
            models.append(Model(slug, name))
        elif tool == "agy" and not delimiter and re.fullmatch(
            r"(?:Gemini|Claude|GPT)[\w .-]*\d[\w .-]*(?: \([\w-]+\))?", line, re.I
        ):
            models.append(Model(line))
    return models


def read_listing(tool, seen, codex_home):
    try:
        models = codex_models(codex_home) if tool == "codex" else cli_models(tool)
        if not models:
            raise ValueError("empty model listing")
    except ValueError as exc:
        return {"reason": str(exc)}

    families = {model_version(tool, model.slug)[0] for model in models if model.visibility == "list"}
    families.discard("")
    previous = set(seen.get(tool, []))
    notices = [{"tool": tool, "status": "new family", "family": family}
               for family in sorted(families - previous)] if tool in seen else []
    seen[tool] = sorted(families | previous)
    return {"models": [asdict(model) for model in models], "notices": notices,
            "checked_at": datetime.now(timezone.utc).timestamp()}


def cached_listings(path, key, tools, force, codex_home, cached_only):
    if not cached_only:
        path.parent.mkdir(parents=True, exist_ok=True)
    # Atomic replacement lets readers use a complete snapshot without a lock.
    with nullcontext() if cached_only else path.with_suffix(".lock").open("a") as lock:
        if lock is not None:
            fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            state = json.loads(path.read_text(encoding="utf-8"))
            if not isinstance(state, dict) or state.get("version") != 2:
                state = {}
        except (FileNotFoundError, ValueError):
            state = {}
        now = datetime.now(timezone.utc).timestamp()
        same_table = state.get("key") == key
        previous = state.get("entries", {}) if same_table and not force else {}
        seen = state.get("seen", {})
        listings, notices, entries = {}, [], {}
        for tool in tools:
            if tool != "codex" and tool not in COMMANDS:
                continue
            entry = previous.get(tool)
            if entry is None or not 0 <= now - entry["checked_at"] < CACHE_AGE:
                entry = ({"reason": "no fresh cached listing"} if cached_only
                         else read_listing(tool, seen, codex_home))
            listings[tool] = entry
            if "models" in entry:
                entries[tool] = entry
                notices.extend(entry["notices"])

        if cached_only or (same_table and entries == state.get("entries")):
            return listings, notices
        state = {"version": 2, "key": key, "seen": seen, "entries": entries}
        # Replace the cache atomically so an interrupted write leaves the previous baseline intact.
        with NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as tmp:
            try:
                json.dump(state, tmp)
                tmp.close()
                os.replace(tmp.name, path)
            finally:
                Path(tmp.name).unlink(missing_ok=True)
    return listings, notices


def findings_for(tool, role, cell, models, reason, now):
    name, at, effort = cell.partition("@")
    finding = {"tool": tool, "role": role, "model": cell}
    if tool == "claude" and name in ALIASES:
        yield dict(finding, status="alias")
        return
    if reason:
        yield dict(finding, status="not checked", reason=reason)
        return

    model = next((model for model in models if name == model.slug or name == model.name), None)
    if model is None:
        yield dict(finding, status="gone", reason="absent from listing")
    elif model.retirement_at:
        status = "gone" if retirement_time(model.retirement_at) <= now else "retiring"
        yield dict(finding, status=status, retirement_at=model.retirement_at,
                   replacement=model.replacement or None)

    family, variant, version = model_version(tool, model.slug if model else name)
    latest, replacement = version, None
    if version:
        for candidate in models:
            if candidate.visibility != "list" or (
                candidate.retirement_at and retirement_time(candidate.retirement_at) <= now
            ):
                continue
            candidate_family, candidate_variant, candidate_version = model_version(tool, candidate.slug)
            if (candidate_family, candidate_variant) == (family, variant) and candidate_version > latest:
                latest, replacement = candidate_version, candidate.slug
    if replacement:
        yield dict(finding, status="newer", replacement=replacement + at + effort)
    elif model and not model.retirement_at:
        yield dict(finding, status="current")


def print_report(findings):
    for finding in findings:
        if finding["status"] == "new family":
            print(f'{finding["tool"]}: new family {finding["family"]}')
            continue
        line = f'{finding["tool"]} {finding["role"]}: {finding["model"]} — {finding["status"]}'
        if finding.get("reason"):
            line += f' ({finding["reason"]})'
        if finding.get("retirement_at"):
            line += f' ({finding["retirement_at"]})'
        if finding.get("replacement"):
            line += f' → {finding["replacement"]}'
        print(line)


def main():
    parser = argparse.ArgumentParser(prog="models.sh outdated", allow_abbrev=False)
    parser.add_argument("table")
    parser.add_argument("key")
    lookup = parser.add_mutually_exclusive_group()
    lookup.add_argument("--refresh", action="store_true")
    lookup.add_argument("--cached-only", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    rows = {}
    for line in sys.stdin:
        tool, *cells = line.rstrip("\n").split("\t")
        rows[tool] = dict(zip(ROLES, cells if len(cells) == 4 else cells + [cells[1]]))

    cache_home = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    codex_home = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex").absolute()
    tools = [tool for tool, roles in rows.items() if any(cell != "-" for cell in roles.values())]
    key = [args.table, args.key, str(codex_home)]
    try:
        listings, notices = cached_listings(cache_home / "alice" / "model-watch.json",
                                            key, tools, args.refresh, codex_home, args.cached_only)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        print(f"models: cannot use model watch cache ({exc})", file=sys.stderr)
        return 2

    now = datetime.now(timezone.utc)
    findings = []
    for tool, roles in rows.items():
        listing = listings.get(tool, {"reason": "no known listing"})
        models = [Model(**model) for model in listing.get("models", [])]
        for role, cell in roles.items():
            if cell != "-":
                findings.extend(findings_for(tool, role, cell, models, listing.get("reason"), now))
    findings.extend(notices)
    if args.json:
        print(json.dumps({"findings": findings}, ensure_ascii=False))
    else:
        print_report(findings)
    return 10 if any(item["status"] in {"gone", "retiring"} for item in findings) else 0


if __name__ == "__main__":
    sys.exit(main())
