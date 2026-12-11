#!/bin/sh
# init.sh [--root DIR] [--apply] [--name NAME] [--check-cmd CMD] [--executor-tests PREFIXES]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
python3 -I - "$here" "$stage" "$@" <<'PY'
import argparse
import difflib
import re
import subprocess
import sys
from pathlib import Path

here, stage = map(Path, sys.argv[1:3])
parser = argparse.ArgumentParser()
parser.add_argument("--root", default=".")
parser.add_argument("--apply", action="store_true")
parser.add_argument("--name", default="setup")
parser.add_argument("--plan-file")
parser.add_argument("--check-cmd")
parser.add_argument("--executor-tests")
parser.add_argument("--branch", default="ap-{행}")
parser.add_argument("--merge", default="--no-ff")
parser.add_argument("--timeout", default="7200")
parser.add_argument("--guard-title", default="서브에이전트 브리프에 항상 넣을 규칙")
parser.add_argument("--cautions", default="docs/plans/cautions.md")
parser.add_argument("--rule", action="append", default=[], metavar="'| 규칙과 의도 | 검사 |'")
parser.add_argument("--row", action="append", nargs=2, default=[], metavar=("ROW", "WHY"))
args = parser.parse_args(sys.argv[3:])
detected = subprocess.check_output([here / "detect.sh", "--root", args.root], text=True)
config = dict(line.split("=", 1) for line in detected.splitlines())
root = Path(config["git_root"])
cfg = here.parent.parent / "autopilot/scripts/ap-config.sh"


def project_file(name):
    path = Path(name)
    if path.is_absolute() or not path.parts or any(
        p in ("..", ".git", "private-key.pem") or p.startswith(".env") for p in path.parts
    ):
        parser.error(f"프로젝트 파일 경로를 확인하세요: {name}")
    dest = root / path
    if any(p.is_symlink() for p in [dest, *dest.parents] if p != root and root in p.parents):
        parser.error(f"심볼릭 링크 경로: {name}")
    return dest


def read(path):
    return path.read_bytes().decode() if path.exists() else ""


def section(doc, title, addition):
    heading = "## " + title
    match = re.search("^" + re.escape(heading) + r"$(.*?)(?=^#{1,2} |\Z)", doc, re.M | re.S)
    body = match[1] if match else ""
    extra = addition(body)
    if not extra:
        return doc
    if match:
        return doc[:match.end()] + ("" if body.endswith("\n") else "\n") + extra + "\n" + doc[match.end():]
    return doc + ("\n\n" if doc else "") + heading + "\n" + extra


md = project_file("CLAUDE.md")
original = read(md)
check = args.check_cmd if args.check_cmd is not None else config["check_cmd"]
prefixes = args.executor_tests if args.executor_tests is not None else config["executor_tests"]
settings = {"계획 파일": "docs/plans/plan_*.md", "검사": check, "실행자 시험": prefixes,
            "브랜치": args.branch, "병합": args.merge, "시간 한도": args.timeout,
            "보호 원칙": args.guard_title, "주의사항": args.cautions}


def missing(body):
    lines = []
    for key, value in settings.items():
        if re.search(r"^- `" + key + r"`", body, re.M):
            continue
        if key == "실행자 시험" and not value:
            continue
        if not value or any(c in value for c in "\r\n`"):
            parser.error(f"{key}: 한 줄 값을 지정하세요 (--check-cmd 등)")
        lines.append(f"- `{key}`: `{value}`\n")
    return "".join(lines)


doc = section(original, "autopilot", missing)
(stage / "CLAUDE.md").write_text(doc)
subprocess.run([cfg, "--root", stage, "--check"], check=True)


def setting(key):
    return subprocess.check_output([cfg, "--root", stage, key], text=True).rstrip("\n")


header = "| 규칙과 의도 | 지키는 검사 |"


def rules(body):
    rows = []
    for row in args.rule:
        if not re.fullmatch(r'\|\s*\S[^\n]*?\s*\|\s*\S[^\n]*?\s*\|', row):
            parser.error("--rule에는 두 칸의 표 행이 필요합니다")
        if row not in body.splitlines() and row not in rows:
            rows.append(row)
    if body.strip() and not rows:
        return ""
    if not body.rstrip().endswith("|") or header not in body:
        rows[:0] = [header, "|---|---|"]
    return "".join(line + "\n" for line in rows)


doc = section(doc, setting("보호 원칙"), rules)
if not re.fullmatch(r"[\w.-]+", args.name):
    parser.error("--name에는 파일 이름만 지정하세요")
plan = project_file(args.plan_file or f"docs/plans/plan_{args.name}.md")
if not plan.match(str(root / setting("계획 파일"))) or any(c.isspace() for c in str(plan.relative_to(root))):
    parser.error("기존 계획 파일 glob에 맞는 --plan-file을 지정하세요")
cautions = project_file(setting("주의사항"))
ignore = project_file(".gitignore")
if len({md, plan, cautions, ignore}) != 4:
    parser.error("설정 파일 경로가 겹칩니다")


def plan_rows(body):
    lines = []
    for row, why in args.row:
        if not re.fullmatch(r"- \[ \] [\w.-]+ .+ — 인수: .+ — 의존: .+ — 영역: .+ — 등급: [상중]", row):
            parser.error(f"계획 행 형식: {row}")
        if not why.strip() or len(why.splitlines()) != 1:
            parser.error("--row의 둘째 인자에는 이유 한 줄이 필요합니다")
        block = row + "\n  왜: " + why + "\n"
        existing = body + "".join(lines)
        if "\n" + block in "\n" + existing.rstrip("\n") + "\n":
            continue
        if re.search(r"^- \[ \] " + re.escape(row.split()[3]) + r" ", existing, re.M):
            parser.error("계획 행 ID가 겹칩니다: " + row.split()[3])
        lines.append(block)
    return "".join(lines)


plan_doc = read(plan) if plan.exists() else f"# {plan.stem}\n\n## 행\n"
ignore_doc = read(ignore)
if ".autopilot/" not in ignore_doc.splitlines():
    ignore_doc += ("" if not ignore_doc or ignore_doc.endswith("\n") else "\n") + ".autopilot/\n"
files = {md: doc, plan: section(plan_doc, "행", plan_rows), ignore: ignore_doc}
if not cautions.exists():
    files[cautions] = "# 주의사항\n\n## 공통\n\n- [유효] 실행자는 바꾼 범위의 시험과 행 인수를 돌리고, 전체 검사는 메인이 돌린다.\n"

for path, content in files.items():
    before = read(path)
    if before == content:
        continue
    label = str(path.relative_to(root))
    sys.stdout.writelines(difflib.unified_diff(before.splitlines(True), content.splitlines(True),
                                               fromfile=label if path.exists() else "/dev/null", tofile=label))
    if args.apply:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content.encode())
PY
