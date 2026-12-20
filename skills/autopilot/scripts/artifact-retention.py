#!/usr/bin/env python3
"""artifact-retention.py ROOT [BASE] HEAD. Without BASE scan all committed uploads.

Compare list items by indentation, discounting each unchanged step once per file.
Recognize block steps and block or inline with mappings, not arbitrary YAML aliases.
Require a literal 1..7 (0 uses the repository default). Exit 1 for violations, 2 for Git errors.
"""
from collections import Counter
import re
import subprocess
import sys
from textwrap import dedent


def git(*args):
    return subprocess.check_output(["git", "-C", sys.argv[1], *args]).decode(errors="surrogateescape")


def uploads(blob):
    lines = git("cat-file", "blob", blob).splitlines()
    literal = None
    for i, line in enumerate(lines):
        if literal is not None and (not line.strip() or line.startswith(" " * (literal + 1))):
            continue
        literal = None
        if re.match(r"^ *(?:- +)?run *: *[|>]", line):
            literal = len(line) - len(line.lstrip())
            continue
        inline = re.match(r"^ *steps: *\[(.*)\]", line)
        if inline:
            for item in re.split(r"(?<=}) *, *(?=\{)", inline[1].strip()):
                yield from upload_step(i + 1, item)
            continue
        item = re.match(r"^( *)-( +|$)(.*)", line)
        if not item:
            continue
        indent = len(item[1])
        body = [" " * item.start(3) + item[3]]
        for j in range(i + 1, len(lines)):
            if not lines[j].strip() or lines[j].lstrip().startswith("#"):
                continue
            if len(lines[j]) - len(lines[j].lstrip()) <= indent:
                break
            body.append(lines[j])
        yield from upload_step(i + 1, dedent("\n".join(body)))


def upload_step(number, step):
    if step.startswith("{"):
        step = re.sub(r"""(?:^\{|,) *(?=["']?(?:uses|with)["']? *:)""", "\n", step)
    if re.search(r"""(?im)^["']?uses["']? *: *["']?actions/upload-artifact@""", step):
        yield number, step


def short_retention(step):
    inputs = re.search(r"""(?m)^["']?with["']? *: *([^\n]*)""", step)
    if not inputs:
        return False
    key = r"""["']?retention-days["']? *: *["']?[1-7]["']?"""
    block = []
    for line in step[inputs.end():].splitlines()[1:]:
        if not line.startswith(" ") and not line.startswith("}"):
            break
        block.append(line)
    if inputs[1].startswith("{"):
        # Mask quoted values so a path containing ", retention-days: 7" cannot pass.
        flow = re.sub(r"""(: *)("[^"]*"|'[^']*')""",
                      lambda m: m[1] + m[2].replace(",", "_").replace("{", "_").replace("#", "_"), " ".join([inputs[1], *block]))
        return re.search(r"[{,] *" + key + r" *(?=[,}])", flow.split("#", 1)[0]) is not None
    return re.search("^" + key + r" *(?:#.*)?$", dedent("\n".join(block)), re.M) is not None


def main():
    head = sys.argv[-1]
    base = sys.argv[2] if len(sys.argv) == 4 else git("hash-object", "-t", "tree", "/dev/null").strip()
    diff = git("diff", "--raw", "--no-abbrev", "--no-renames", "--diff-filter=AMT", "-z",
               base, head, "--", ".github/workflows", ".github/actions").split("\0")
    failed = False
    for meta, path in zip(diff[::2], diff[1::2]):
        if not path.lower().endswith((".yml", ".yaml")):
            continue
        _, _, before, after, status = meta.split()
        old = Counter(step for _, step in uploads(before)) if status != "A" else Counter()
        for number, step in uploads(after):
            old[step] -= 1
            if old[step] < 0 and not short_retention(step):
                print(f"{path}:{number}: actions/upload-artifact requires retention-days: 1..7")
                failed = True
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except subprocess.CalledProcessError:
        sys.exit(2)
