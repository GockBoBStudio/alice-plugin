#!/bin/bash
main() {
python3 - "$(dirname "$0")/rowstate.sh" "$@" <<'PY'
import argparse
import difflib
import glob
import re
import subprocess
import sys
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("--root", type=Path)
parser.add_argument("--state-dir", type=Path)
parser.add_argument("--dry-run", action="store_true")
args = parser.parse_args(sys.argv[2:])
root = (args.root or Path(subprocess.check_output(
    ["git", "rev-parse", "--show-toplevel"], text=True).strip())).resolve()

keys = {
    "계획 파일": "plan files",
    "검사": "check",
    "전체 검사": "full check",
    "codex 규칙": "codex rules",
    "실행자 시험": "executor tests",
    "기준선 시험": "baseline tests",
    "통합 필요": "needs full",
    "환경 준비": "env setup",
    "환경 진단": "env doctor",
    "미리보기 준비": "preview setup",
    "사전 점검": "preflight",
    "브랜치": "branch",
    "병합": "merge",
    "도장 확인": "stamp check",
    "기준선 축소": "shrink baselines",
    "상태 기록": "record status",
    "보호 원칙": "guardrails",
    "주의사항": "cautions",
    "의도 diff": "intent diff",
    "코드 경로": "code paths",
    "문서 검사": "docs check",
    "T1 경로": "t1 paths",
    "리뷰 강도": "review levels",
    "시간 한도": "time limit",
    "병렬": "parallel",
    "검사 목표 시간": "check target",
    "검수 계정": "review accounts",
    "PR 직렬": "serial prs",
    "검수 환경": "review env",
    "검사 check": "check runs",
    "실사용 준비": "qa setup",
    "실사용 준비 ios": "qa setup ios",
    "실사용 주소": "qa url",
    "실사용 시간": "qa timeout",
    "능력": "caps",
    "절전 방지": "sleep guard",
}
fields = {"인수": "accept", "의존": "depends", "영역": "area", "등급": "grade",
          "능력": "caps", "확인": "verify", "종류": "kind"}
grades = {"상": "high", "중": "mid", "하": "low"}
holds = {"결정": "decision", "막힘": "blocked"}
kinds = {"기본": "default", "기능": "feature", "버그": "bug", "리팩터": "refactor", "운영": "ops"}
markers = {"유효": "active", "메인 전용": "main-only", "만료": "expired"}
slots = {
    "branch": {"{행}": "{row}"},
    "needs full": {"<기준 커밋>": "<base>"},
    "intent diff": {"<기준 커밋>": "<base>"},
    "stamp check": {"<커밋>": "<commit>", "<대상>": "<target>"},
    "record status": {"<행>": "<row>", "<끝>": "<tip>", "<트레일러>": "<trailers>"},
}


def config_value(key, value):
    if key in slots:
        for old, new in slots[key].items():
            value = value.replace(old, new)
    elif key in ("parallel", "serial prs", "codex rules"):
        value = {"켬": "on", "끔": "off", "켜기": "on", "끄기": "off"}.get(value, value)
    elif key == "review levels":
        value = value.replace("코드=", "code=").replace("시험=", "test=").replace("문서=", "docs=")
    elif key == "review env" and value == "로컬":
        value = "local"
    elif key == "docs check" and value == "생략":
        value = "skip"
    return value


def field(part):
    name, sep, value = part.partition(":")
    if not sep:
        return part
    name = fields.get(name, name)
    if name == "grade":
        value = re.sub(r"^(\s*)([상중하])(?=\s*$)", lambda m: m[1] + grades[m[2]], value)
    elif name == "kind":
        value = re.sub(r"^(\s*)(\S+)(?=\s*$)", lambda m: m[1] + kinds.get(m[2], m[2]), value)
    elif name == "depends":
        value = re.sub(r"^(\s*)없음(?=\s*$)", r"\1none", value)
    elif name == "accept":
        value = re.sub(r"^(\s*)사람:", r"\1human:", value)
        value = re.sub(r"^(\s*)비용:", r"\1cost:", value)
    return name + sep + value


def visible(lines):
    fenced = False
    for i, line in enumerate(lines):
        if line.startswith("```"):
            fenced = not fenced
        elif not fenced:
            yield i, line


def plan(lines):
    heading = re.compile(r"^## (행|Rows)(?= |\r?$)")
    sectioned = any(heading.match(line) for _, line in visible(lines))
    active = not sectioned
    block = False
    for i, line in visible(lines):
        if sectioned and line.startswith("## "):
            active = bool(heading.match(line))
            lines[i] = heading.sub("## Rows", line)
        if not active:
            continue
        if line.startswith("- [ ] "):
            block = True
            title, *parts = line.split(" — ")
            title = re.sub(r"^(- \[ \] )보류-(결정|막힘)(?=\(| )",
                           lambda m: m[1] + "hold-" + holds[m[2]], title)
            lines[i] = " — ".join([title, *map(field, parts)])
        elif block and re.match(r"^[ \t]+\S", line):
            lines[i] = re.sub(r"^([ \t]+(?:- )?)(결정|승인):",
                              lambda m: m[1] + ("decision:" if m[2] == "결정" else "approved:"), line)
        else:
            block = False


def cautions(lines):
    for i, line in visible(lines):
        lines[i] = re.sub(r"^- \[(유효|메인 전용|만료)(?=[\](])",
                          lambda m: "- [" + markers[m[1]], line)


changes = {}


def read(path):
    if not path.is_file() or root not in path.resolve().parents or path.is_symlink():
        parser.error(str(path))
    original = path.read_bytes().decode()
    lines = original.splitlines(keepends=True)
    changes[path] = original, lines
    return lines


config = root / "CLAUDE.md"
lines = read(config)
active = False
patterns = []
caution_files = []
for i, line in visible(lines):
    if line.startswith("## "):
        active = line.rstrip("\r\n") == "## autopilot"
    match = re.match(r"^- `([^`]+)`: `([^`]*)`", line)
    if active and match:
        key = keys.get(match[1], match[1])
        value = config_value(key, match[2])
        lines[i] = f"- `{key}`: `{value}`" + line[match.end():]
        if key == "plan files":
            patterns.extend(value.split())
        elif key == "cautions":
            caution_files.append(value)
if not patterns:
    parser.error("plan files")
for pattern in patterns:
    if Path(pattern).is_absolute() or ".." in Path(pattern).parts:
        parser.error(pattern)
    for match in sorted(glob.glob(glob.escape(str(root)) + "/" + pattern)):
        path = Path(match)
        if path.is_file() and path not in changes:
            plan(read(path))
for name in caution_files:
    path = root / name
    if Path(name).is_absolute() or ".." in Path(name).parts:
        parser.error(name)
    if path.is_file():
        cautions(changes[path][1] if path in changes else read(path))

command = [sys.argv[1], "--root", root]
if args.state_dir:
    command.extend(["--state-dir", args.state_dir])
elif not (root / ".git").exists():
    command.extend(["--state-dir", root / ".autopilot/rows"])
command.append("migrate-status")
if args.dry_run:
    command.append("--dry-run")
result = subprocess.run(command)
if result.returncode:
    sys.exit(result.returncode)

for path, (original, lines) in changes.items():
    result = "".join(lines)
    if result == original:
        continue
    if args.dry_run:
        name = str(path.relative_to(root))
        for line in difflib.unified_diff(original.splitlines(True), lines, "a/" + name, "b/" + name):
            print(line, end="" if line.endswith("\n") else "\n\\ No newline at end of file\n")
    else:
        path.write_bytes(result.encode())
PY
}

main "$@"; exit
