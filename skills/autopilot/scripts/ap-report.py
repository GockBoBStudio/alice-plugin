"""Support ap-report.sh by reading machine settings without executing them and queueing only redacted incidents."""
import argparse
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import time
import uuid

HERE = Path(__file__).resolve().parent
CONF = Path.home() / ".config/alice/reports.conf"
DATA = Path.home() / ".local/share/alice"


def git(root, *args):
    return subprocess.check_output(
        ["git", "-C", root, *args], stderr=subprocess.DEVNULL,
        stdin=subprocess.DEVNULL, timeout=12, text=True).strip()


def optional_git(root, *args):
    try:
        return git(root, *args)
    except subprocess.CalledProcessError:
        return ""


def redact(s):
    s = re.sub(r'(?i)(https?://)[^/\s]+@', r'\1***@', s)
    s = re.sub(r'''(?ix)(?:bearer\s+|(?:token|secret|password|passwd|api[-_]?key|authorization|cookie|access[-_]?key)["']?\s*[:=]\s*).*''',
               '[REDACTED]', s)
    return re.sub(r'(?<![A-Za-z0-9])(?:gh[pousr]_|github_pat_|sk-|xox[baprs]-|AKIA)[\w.-]+|[a-zA-Z0-9_+]{28,}={0,2}',
                  '[REDACTED]', s)


def finding(line):
    return bool(re.match(r"^\| [^|]+ \| (spec|standards|gate|adversarial) \|", line))


def excerpt(path, verdict):
    if not path or Path(path).is_symlink() or not Path(path).is_file():
        return []
    first, hits, tail, findings = [], [], [], []
    with open(path, errors="replace") as stream:
        for line in stream:
            line = redact(line.strip())[:300]
            if not line or line.startswith("<!--"):
                continue
            if verdict and finding(line) and len(findings) < 5:
                findings.append(line)
            if len(first) < 2:
                first.append(line)
            tail = tail[-1:] + [line]
            if len(hits) < 5 and (re.search(r'error|fail|fatal|panic|실패|전제 없음', line, re.I)
                                  or verdict and line.startswith(("- 게이트 오류", "- 판단 항목"))):
                hits.append(line)
    return list(dict.fromkeys(first + findings + hits + tail))[:10]


def event(a, root, queue):
    state = {}
    path = Path(a.state_dir or root / ".autopilot/rows") / (a.row + ".json")
    if "/" not in a.row and path.is_file():
        try:
            state = json.loads(path.read_text())
        except (ValueError, OSError):
            pass
    remote = optional_git(root, "remote", "get-url", "origin")
    project = redact(re.split(r'[:/]', remote.rstrip("/"))[-1].removesuffix(".git"))
    now = datetime.datetime.now(datetime.timezone.utc)
    try:
        lines = excerpt(a.body_file, a.kind == "verdict")
    except OSError:
        lines = []
    introduced = a.introduced_by
    if not re.fullmatch(r"[0-9a-fA-F]{7,40}", introduced):
        introduced = redact(introduced)
    summary = redact(a.summary)
    if lines and a.kind == "verdict":
        summary += " " + " ".join(sorted(lines, key=lambda s: not finding(s))[:3])
    fields = dict(ts=now.isoformat().replace("+00:00", "Z"), project=project,
                  machine=redact(socket.gethostname()), plugin_commit=optional_git(HERE, "rev-parse", "HEAD"),
                  row=redact(a.row), kind=a.kind, stage=redact(a.stage), exit=a.exit,
                  category=redact(a.category), summary=summary[:600],
                  evidence=[redact(e) for e in a.evidence], introduced_by=introduced,
                  could_prevent=a.could_prevent, resolution=redact(a.resolution),
                  rework_count=state.get("rework_count"))
    for key in ("grade", "executor", "model", "reviewer_model"):
        fields[key] = redact(state.get(key) or "")
    # JSON scalars and arrays also parse as YAML.
    header = "".join(f"{k}: {json.dumps(v, ensure_ascii=False)}\n" for k, v in fields.items())

    def slug(value):
        return re.sub(r'[^\w.-]', '_', value)[:35] or "unknown"

    name = f"{now:%Y%m%dT%H%M%S%f}Z-{uuid.uuid4().hex[:12]}-{slug(project)}-{slug(fields['row'])}-{a.kind}.md"
    queue.mkdir(parents=True, exist_ok=True)
    temp = queue / (name + ".tmp")
    temp.write_text("---\n" + header + "---\n\n" + "\n".join("    " + s for s in lines) + "\n")
    temp.rename(queue / name)


def sync(repo, dest, queue, record):
    if not dest.exists() or (dest.is_dir() and not any(dest.iterdir())):
        dest.parent.mkdir(parents=True, exist_ok=True)
        git(dest.parent, "clone", "--", repo, dest)
    if not (dest / ".git").is_dir() or any(
            git(dest, "remote", "get-url", "--all", *opts, "origin") != repo for opts in ([], ["--push"])):
        raise ValueError("origin")
    branch = git(dest, "symbolic-ref", "--short", "HEAD")
    git(dest, "pull", "--rebase", "origin", branch)
    if not record:
        print(dest)
        return
    pending = list(queue.glob("*.md"))
    paths = []
    for src in pending:
        target = dest / "events" / src.name[:4] / src.name[4:6] / src.name
        if target.resolve() != target:
            raise ValueError("symlink")
        target.parent.mkdir(parents=True, exist_ok=True)
        if not target.exists():
            with target.open("xb") as out:
                out.write(src.read_bytes())
        elif target.read_bytes() != src.read_bytes():
            raise ValueError("collision")
        paths.append(str(target.relative_to(dest)))
    if paths:
        git(dest, "add", "--", *paths)
        if git(dest, "diff", "--cached", "--name-only", "--", *paths):
            try:
                git(dest, "commit", "--only", "-m", "alice: 사건 기록", "--", *paths)
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                # Leave the index clean so a pull can proceed after authentication or signing is fixed.
                git(dest, "restore", "--staged", "--", *paths)
                raise
        git(dest, "push", "origin", "HEAD:refs/heads/" + branch)
        for src in pending:
            src.unlink()


def main():
    os.umask(0o077)
    os.environ["GIT_TERMINAL_PROMPT"] = "0"
    for key in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR"):
        os.environ.pop(key, None)
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument("--setup", nargs="?", const="")
    parser.add_argument("--pull", action="store_true")
    parser.add_argument("--root", default=".")
    parser.add_argument("--exit", type=int)
    parser.add_argument("--evidence", action="append", default=[])
    parser.add_argument("--kind", choices="gate-fail verdict executor ops-mistake escaped-bug".split())
    parser.add_argument("--could-prevent", choices="script skill project-check none".split())
    for key in ("row", "state-dir", "stage", "category", "summary", "body-file", "introduced-by", "resolution"):
        parser.add_argument("--" + key, default="")
    a = parser.parse_args()
    record = a.setup is None and not a.pull
    if record:
        root = Path(git(a.root, "worktree", "list", "--porcelain").splitlines()[0][9:])
        if subprocess.check_output([HERE / "ap-config.sh", "--root", root, "--optional", "reports"],
                                   text=True).strip() != "on":
            return
        if not a.kind or not a.row:
            raise ValueError("kind/row")
    if a.setup and not CONF.exists():
        if not re.fullmatch(r'[\w.-]+/[\w.-]+', a.setup):
            raise ValueError("repo")
        CONF.parent.mkdir(parents=True, exist_ok=True)
        with CONF.open("x") as f:
            f.write(f"repo={a.setup}\ndir=~/.local/share/alice/reports\n")
    config = dict(line.strip().split("=", 1) for line in CONF.read_text().splitlines()
                  if line.strip() and not line.lstrip().startswith("#"))
    repo = config["repo"]
    if re.fullmatch(r'[\w.-]+/[\w.-]+', repo):
        repo = f"https://github.com/{repo}.git"
    elif not Path(repo).is_absolute():
        raise ValueError("repo")
    dest = Path(config.get("dir", str(DATA / "reports"))).expanduser().resolve()
    DATA.mkdir(parents=True, exist_ok=True)
    queue = DATA / "reports-queue" / hashlib.sha256(repo.encode()).hexdigest()[:16]
    if record:
        event(a, root, queue)
    with (DATA / "reports.lock").open("a") as lock:
        # Leave the incident queued if another write takes too long so the main process can continue.
        deadline = time.monotonic() + 5
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    raise
                time.sleep(0.1)
        for attempt in range(3):
            try:
                sync(repo, dest, queue, record)
                return
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                if attempt == 2:
                    raise
                time.sleep(1)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print("ap-report:", type(error).__name__, file=sys.stderr)
        sys.exit(1)
