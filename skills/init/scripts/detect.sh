#!/bin/sh
# detect.sh [--root DIR]
exec python3 -I - "$@" <<'PY'
import argparse
import json
import os
import re
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("--root", default=".")
args = parser.parse_args()
root = subprocess.check_output(["git", "-C", args.root, "rev-parse", "--show-toplevel"], text=True).rstrip("\n")
os.chdir(root)


def present(name):
    path = Path(name)
    return path.is_file() and not path.is_symlink()


def read(name):
    return Path(name).read_text() if present(name) else ""


languages, builds, checks, tests, candidates = [], [], [], [], []
if present("go.mod"):
    languages.append("Go")
    builds.append("go")
    checks.extend(['files=$(gofmt -l .) && test -z "$files"', "go vet ./...", "go test ./..."])
    tests.append("go test")

if present("pubspec.yaml"):
    flutter = bool(re.search(r"(?m)^\s+(?:sdk:\s*flutter\b|flutter:\s*$)", read("pubspec.yaml")))
    tool = "flutter" if flutter else "dart"
    languages.append("Flutter/Dart" if flutter else "Dart")
    builds.append(tool)
    checks.extend([tool + " analyze", "dart format --output=none --set-exit-if-changed .", tool + " test"])
    tests.append(tool + " test")

gradle_files = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
if any(map(present, gradle_files)):
    languages.append("Kotlin/Android")
    gradle = "./gradlew" if present("gradlew") else "gradle"
    builds.append(gradle)
    checks.append(gradle + " check")
    build_text = "\n".join(read(name) for name in gradle_files)
    for plugin, task in [("org.jlleitschuh.gradle.ktlint", "ktlintCheck"),
                         ("com.diffplug.spotless", "spotlessCheck"),
                         ("com.android.", "lint")]:
        if plugin in build_text:
            checks.append(gradle + " " + task)
    candidates.extend([gradle + " ktlintCheck", gradle + " test"])

if present("package.json"):
    languages.append("Node/TS")
    package = json.loads(read("package.json"))
    manager = package.get("packageManager", "").partition("@")[0]
    if manager not in ("npm", "pnpm", "yarn", "bun"):
        manager = next((m for f, m in [("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"),
                                       ("bun.lock", "bun"), ("bun.lockb", "bun")] if present(f)), "npm")
    builds.append(manager)
    scripts = package.get("scripts", {})
    if "no test specified" in scripts.get("test", ""):
        scripts.pop("test")
    known = ["lint", "format:check", "typecheck", "test"]
    selected = next(([k] for k in ("verify", "check") if k in scripts), [k for k in known if k in scripts])
    checks.extend(manager + " run " + k for k in selected)
    candidates.extend(manager + " run " + k for k in known)
    if "test" in scripts:
        tests.append(manager + " run test")

requirements = [p for p in Path(".").glob("requirements*.txt") if present(p)]
if present("pyproject.toml") or requirements:
    languages.append("Python")
    config = read("pyproject.toml")
    builds.append("uv" if present("uv.lock") else "python")
    prefix = "uv run " if present("uv.lock") else "python -m "
    deps = "\n".join([config] + [p.read_text() for p in requirements])
    for name, commands in [("ruff", ["ruff check .", "ruff format --check ."]), ("pytest", ["pytest"])]:
        candidates.extend(prefix + cmd for cmd in commands)
        if re.search(r"\b" + name + r"\b", deps) or (name == "ruff" and present("ruff.toml")):
            checks.extend(prefix + cmd for cmd in commands)
            if name == "pytest":
                tests.append(prefix + name)

if present("Cargo.toml"):
    languages.append("Rust")
    builds.append("cargo")
    checks.extend(["cargo fmt -- --check", "cargo clippy --all-targets -- -D warnings", "cargo test"])
    tests.append("cargo test")

makefile = read("Makefile")
targets = [name for name in ("verify", "check", "lint", "format-check", "test")
           if re.search(r"^" + name + r"\s*:(?!=)", makefile, re.M)]
if targets:
    builds.append("make")
    if targets[0] in ("verify", "check"):
        checks = ["make " + targets[0]]
    else:
        checks.extend("make " + name for name in targets)

for key, value in {
    "git_root": root, "languages": ", ".join(languages), "build_tools": ", ".join(builds),
    "check_cmd": " && ".join(checks), "executor_tests": "; ".join(tests),
    "candidates": "; ".join(dict.fromkeys(checks + candidates)),
    "claude_sections": " | ".join(re.findall(r"^## (.+)$", read("CLAUDE.md"), re.M)),
}.items():
    print(f"{key}={value}")
PY
