#!/bin/sh
# init.sh [--root DIR] --upgrade [--template split|hosted]
# init.sh [--root DIR] [--apply] [--name NAME] [--check-cmd CMD] [--env-prep CMD] [--env-doctor CMD] [--executor-tests PREFIXES] [--review-env local|github-pr]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
python3 -I - "$here" "$stage" "$@" <<'PY'
import argparse
import difflib
import json
import os
import re
import shlex
import subprocess
import sys
from pathlib import Path

here, stage = map(Path, sys.argv[1:3])
parser = argparse.ArgumentParser()
parser.add_argument("--root", default=".")
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--apply", action="store_true")
mode.add_argument("--upgrade", action="store_true")
parser.add_argument("--template", choices=["split", "hosted"])
parser.add_argument("--name", default="setup")
parser.add_argument("--plan-file")
parser.add_argument("--check-cmd")
parser.add_argument("--env-prep")
parser.add_argument("--env-doctor")
parser.add_argument("--executor-tests")
parser.add_argument("--branch", default="ap-{row}")
parser.add_argument("--merge", default="--no-ff")
parser.add_argument("--timeout", default="7200")
parser.add_argument("--guard-title", default="Rules for every subagent brief")
parser.add_argument("--cautions", default="docs/plans/cautions.md")
parser.add_argument("--review-env", choices=["local", "github-pr"])
parser.add_argument("--rule", action="append", default=[], metavar="'| Rule and intent | Enforcing check |'")
parser.add_argument("--row", action="append", nargs=2, default=[], metavar=("ROW", "WHY"))
args = parser.parse_args(sys.argv[3:])
detected = subprocess.check_output([here / "detect.sh", "--root", args.root], text=True)
config = dict(line.split("=", 1) for line in detected.splitlines())
root = Path(config["git_root"])
plugin_root = here.resolve().parents[2]
scripts = plugin_root / "skills/autopilot/scripts"
cfg = scripts / "ap-config.sh"


def project_file(name):
    path = Path(name)
    if path.is_absolute() or not path.parts or any(
        p in ("..", ".git", "private-key.pem") or p.startswith(".env") for p in path.parts
    ):
        parser.error(f"Use a path inside the project: {name}")
    dest = root / path
    if any(p.is_symlink() for p in [dest, *dest.parents] if p != root and root in p.parents):
        parser.error(f"Path contains a symbolic link: {name}")
    return dest


def read(path):
    if path.exists() and not path.is_file():
        parser.error(f"Expected a regular file: {path}")
    return path.read_bytes().decode() if path.exists() else ""


def section(doc, title, addition):
    heading = "## " + title
    match = re.search("^" + re.escape(heading) + r"(?=\r?$)(.*?)(?=^#{1,2} |\Z)", doc, re.M | re.S)
    body = match[1] if match else ""
    extra = addition(body)
    if not extra:
        return doc
    newline = "\r\n" if "\r\n" in (body or doc) else "\n"
    extra = extra.replace("\n", newline)
    if match:
        separator = "" if body.endswith("\n") else newline
        return doc[:match.end()] + separator + extra + newline + doc[match.end():]
    return doc + (newline * 2 if doc else "") + heading + newline + extra


def retention_advice():
    print("Set the GitHub Actions artifact and log retention limit to 7 days or less in repository or organization settings.", file=sys.stderr)
    retention = subprocess.run([sys.executable, "-I", scripts / "artifact-retention.py", root],
                               stdout=subprocess.PIPE, text=True, errors="replace")
    if retention.returncode == 1:
        print("Warning: Existing Actions uploads need shorter retention.", file=sys.stderr)
    elif retention.returncode:
        print("Warning: Could not scan Actions artifact retention.", file=sys.stderr)
    if retention.stdout:
        print(retention.stdout, end="", file=sys.stderr)


def protection_advice():
    subprocess.run([sys.executable, "-I", here / "review-protection.py", root],
                   stdout=subprocess.DEVNULL)


def review_template(content):
    jobs = set(re.findall(r"^  ([\w-]+):[ \t]*(?:#.*)?\r?$", content.partition("\njobs:")[2], re.M))
    runners = re.findall(r"^ +runs-on: +([^#\r\n]+)", content, re.M)
    if "gh-review.sh" in content and runners:
        if all("self-hosted" in runner for runner in runners):
            if {"route", "judge"} <= jobs:
                return "split"
            if jobs == {"review"}:
                return "legacy"
        if {"route", "judge"} <= jobs and all(re.match(r"(ubuntu|macos)-", r) for r in runners):
            return "hosted"
    return "unknown"


def preview_lines(diff):
    sensitive = re.compile(r"""(?i)(?:token|key|secret|password|authorization|credential)s?["']?\s*[:=]|\bbearer\s|\b(?:gh[pousr]_|github_pat_|sk-)""")
    private_key = False
    for line in diff:
        if not line.startswith("-"):
            yield line
            continue
        if "-----BEGIN " in line and "PRIVATE KEY-----" in line:
            private_key = True
        if private_key or sensitive.search(line):
            yield "-[redacted]\n"
        else:
            yield line
        if "-----END " in line and "PRIVATE KEY-----" in line:
            private_key = False


def review_upgrade():
    workflows = project_file(".github/workflows")
    candidates = {}
    for path in sorted(workflows.glob("*.y*ml")):
        if path.suffix not in (".yaml", ".yml"):
            continue
        content = read(project_file(path.relative_to(root)))
        if path.stem.startswith("alice-review") or "gh-review.sh" in content:
            candidates[path.relative_to(root)] = content
    if not candidates:
        print("No alice review workflow installed")
        return
    if len(candidates) > 1:
        parser.error("Multiple review workflows: " + ", ".join(map(str, candidates)))
    path, content = candidates.popitem()
    source = review_template(content)
    print(f"{path}: {source}")
    target = "split" if source == "legacy" else source
    if source == "unknown":
        if not args.template:
            print("Choose --template split or --template hosted to compare")
            return
        target = args.template
    template = Path(f"skills/review/github/alice-review-{target}.yml")
    current = (plugin_root / template).read_bytes().decode()
    print(f"Compare with {template}")
    if content == current:
        print("Already current")
    else:
        diff = difflib.unified_diff(content.splitlines(True), current.splitlines(True),
                                    fromfile=str(path), tofile=str(template))
        sys.stdout.writelines(preview_lines(diff))


if args.upgrade:
    retention_advice()
    print("Completion records in active plans: finished rows stay as [x]. "
          "The completion commit is titled Record completion: <row> and has a Row: <row> trailer. "
          "Project plan checks, commit hooks and CI must accept both the checked rows and the completion commit format.",
          file=sys.stderr)
    protection_advice()
    review_upgrade()
    sys.exit(0)
if args.template:
    parser.error("--template requires --upgrade")

md = project_file("CLAUDE.md")
original = read(md)
check = args.check_cmd if args.check_cmd is not None else config["check_cmd"]
prefixes = args.executor_tests if args.executor_tests is not None else config["executor_tests"]
settings = {"plan files": "docs/plans/plan_*.md", "check": check, "executor tests": prefixes,
            "env setup": args.env_prep, "env doctor": args.env_doctor,
            "branch": args.branch, "merge": args.merge, "time limit": args.timeout,
            "guardrails": args.guard_title, "cautions": args.cautions, "review env": args.review_env}


def missing(body):
    lines = []
    for key, value in settings.items():
        if re.search(r"^- `" + key + r"`", body, re.M):
            continue
        if key in ("executor tests", "review env", "env setup", "env doctor") and not value:
            continue
        if not value or any(c in value for c in "\r\n`"):
            parser.error(f"{key}: supply a single-line value (for example, with --check-cmd)")
        lines.append(f"- `{key}`: `{value}`\n")
    return "".join(lines)


doc = section(original, "autopilot", missing)
(stage / "CLAUDE.md").write_text(doc)
subprocess.run([cfg, "--root", stage, "--check"], check=True)


def setting(key):
    return subprocess.check_output([cfg, "--root", stage, key], text=True).rstrip("\n")


header = "| Rule and intent | Enforcing check |"


def rules(body):
    rows = []
    for row in args.rule:
        if not re.fullmatch(r'\|\s*\S[^\n]*?\s*\|\s*\S[^\n]*?\s*\|', row):
            parser.error("--rule requires a table row with two cells")
        if row not in body.splitlines() and row not in rows:
            rows.append(row)
    if body.strip() and not rows:
        return ""
    if not body.rstrip().endswith("|") or (header not in body and "| 규칙과 의도 | 지키는 검사 |" not in body):
        rows[:0] = [header, "|---|---|"]
    return "".join(line + "\n" for line in rows)


doc = section(doc, setting("guardrails"), rules)
if not re.fullmatch(r"[\w. -]+", args.name):
    parser.error("--name requires a filename")
plan = project_file(args.plan_file or f"docs/plans/plan_{args.name}.md")
plan_glob = setting("plan files")
project_file(plan_glob)
if not plan.match(str(root / plan_glob)) or any(c in str(plan) for c in "\t\r\n"):
    parser.error("Supply a --plan-file that matches the existing plan glob")
cautions = project_file(setting("cautions"))
ignore = project_file(".gitignore")
if len({md, plan, cautions, ignore}) != 4:
    parser.error("Configuration file paths overlap")


def scan_plan(path, content):
    lines = content.splitlines(keepends=True)
    has_section = any(re.match(r"^## Rows(?: |$)", line) for line in lines)
    active = not has_section
    fenced = False
    insert = None if has_section else 0
    for i, line in enumerate(lines):
        if line.startswith("```"):
            fenced = not fenced
        elif not fenced:
            if has_section and line.startswith("## "):
                active = bool(re.match(r"^## Rows(?: |$)", line))
            if active:
                match = re.match(r"^- \[ \] (?:hold-(?:decision|blocked)(?:\([^)]*\))? )?\s*(\S+)", line)
                if match:
                    row_id = re.sub(r"[:.]$", "", match[1].replace("*", ""))
                    if row_id in rows:
                        parser.error(f"Duplicate plan row ID: {row_id}")
                    rows[row_id] = (path, "".join(lines[i:i + 2]).rstrip("\n"))
        if active and not fenced:
            insert = i + 1
    return lines, insert


rows = {}
for other in root.glob(plan_glob):
    if other != plan and other.is_file():
        project_file(other.relative_to(root))
        scan_plan(other, read(other))

plan_doc = read(plan) if plan.exists() else f"# {plan.stem}\n\n## Rows\n"
lines, insert = scan_plan(plan, plan_doc)
blocks = []
for row, why in args.row:
    match = re.fullmatch(r"- \[ \] ([^./\s-][^/\s]*) .+ — accept: .+ — depends: .+ — area: .+ — grade: (high|mid|low)", row)
    if not match or any(ord(c) < 32 or ord(c) == 127 for c in row):
        parser.error(f"Invalid plan row format: {row}")
    row_id = match[1]
    if "*" in row_id or row_id.endswith((".", ":")):
        parser.error(f"The plan parser cannot read this row ID as written: {row_id}")
    if not why.strip() or len(why.splitlines()) != 1 or "\n" in why or "\r" in why:
        parser.error("The second argument to --row must give a one-line reason")
    block = row + "\n  why: " + why
    if row_id in rows:
        if rows[row_id] in ((plan, block), (plan, row + "\n  왜: " + why)):
            continue
        parser.error(f"Duplicate plan row ID: {row_id}")
    rows[row_id] = (plan, block)
    blocks.append(block + "\n")
if blocks:
    if insert is None:
        parser.error("The plan file needs a Rows section outside any code fence")
    staged_plan = stage / plan.relative_to(root)
    staged_plan.parent.mkdir(parents=True, exist_ok=True)
    staged_plan.write_text("## Rows\n" + "".join(blocks))
    if subprocess.run([scripts / "plan-lint.sh", "--root", stage], stdout=sys.stderr).returncode:
        parser.error("Check the plan row to be added")
    prefix = "".join(lines[:insert])
    plan_doc = prefix + ("\n" if prefix and not prefix.endswith("\n") else "") + "".join(blocks + lines[insert:])

ignore_doc = read(ignore)
probe = subprocess.run(["git", "-C", root, "check-ignore", "-q", "--", ".autopilot/"])
if probe.returncode == 1:
    ignore_doc += ("" if not ignore_doc or ignore_doc.endswith("\n") else "\n") + ".autopilot/\n"
elif probe.returncode:
    parser.error("git check-ignore failed")

files = {md: doc, plan: plan_doc, ignore: ignore_doc}
if not cautions.exists():
    files[cautions] = "# Cautions\n\n## General\n\n- [active] Executors run tests for the changed scope and row acceptance. The main agent runs the full check.\n"
else:
    read(cautions)

changes = {}
directories = set()
for path, content in files.items():
    before = read(path)
    if before == content:
        continue
    parent = path.parent
    while not parent.exists():
        directories.add(parent)
        parent = parent.parent
    if (not parent.is_dir() or not os.access(parent, os.X_OK)
            or (not path.exists() and not os.access(parent, os.W_OK))
            or (path.exists() and not os.access(path, os.W_OK))):
        parser.error(f"Cannot write to path: {path}")
    changes[path] = before if path.exists() else None
    label = str(path.relative_to(root))
    sys.stdout.writelines(difflib.unified_diff(before.splitlines(True), content.splitlines(True),
                                               fromfile=label if path.exists() else "/dev/null", tofile=label))
if directories.intersection(files):
    parser.error("Configuration file and directory paths overlap")

if args.apply:
    created = []
    written = []
    try:
        for directory in sorted(directories, key=lambda p: len(p.parts)):
            directory.mkdir()
            created.append(directory)
        for path, before in changes.items():
            with path.open("xb" if before is None else "r+b") as output:
                written.append(path)
                output.write(files[path].encode())
                output.truncate()
    except OSError:
        for path in reversed(written):
            if changes[path] is None:
                path.unlink()
            else:
                path.write_bytes(changes[path].encode())
        for directory in reversed(created):
            directory.rmdir()
        raise

retention_advice()
protection_advice()
print(f"Plugin root: {plugin_root}", file=sys.stderr)
print("Suggested Claude Code settings for this machine (the status line is optional)", file=sys.stderr)
claude_settings = {
    "permissions": {"allow": [
        f"Bash({shlex.quote(str(script))} *)" for script in sorted(scripts.glob("*.sh")) if script.is_file()
    ]},
    "statusLine": {"type": "command", "command": shlex.quote(str(scripts / "statusline-tee.sh"))},
}
print(json.dumps(claude_settings, ensure_ascii=False), file=sys.stderr)
PY
