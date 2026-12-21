#!/bin/bash
# Filter stdin (--json: parse stdin as JSON and mask its strings), or publish a sanitized copy of a review directory.
main() {
exec python3 -I - "$@" 3<&0 <<'PY'
import json
import re
import sys
from pathlib import Path

private = re.compile(r"-----BEGIN [A-Z0-9 -]*PRIVATE KEY-----.*?(?:-----END [A-Z0-9 -]*PRIVATE KEY-----|\Z)", re.S)
assignment = re.compile(
    r"""(?i)(\b(?:(?:[\w-]+_)?(?:KEY|TOKEN)|[\w-]*(?:PASSWORD|PASSWD|SECRET|CREDENTIALS))[ \t]*=[ \t]*)"""
    r"""(?:(["'\x60])(?:\\[^\r\n]?|(?!\2)[^\\\r\n])*\2?|[^\s,;'"\x60]+)"""
)
authorization = re.compile(r"(?i)(?<![\w-])(Authorization:[ \t]*(?:Bearer|Basic)[ \t]+)[a-z0-9._~+/=-]+")
token = re.compile(r"\b(?:gh[pousr]_|github_pat_|sk-)[a-zA-Z0-9_-]{8,}|(?:AKIA|ASIA)[A-Z0-9]{16}")

def redact(text):
    text = private.sub("[REDACTED]", text)
    text = authorization.sub(r"\1[REDACTED]", text)
    text = assignment.sub(r"\1[REDACTED]", text)
    return token.sub("[REDACTED]", text)

root = dest = None

def sanitize(value):
    if isinstance(value, str):
        if root and value.startswith(str(root) + "/"):
            value = str(dest) + value[len(str(root)):]
        return redact(value)
    if isinstance(value, list):
        return [sanitize(v) for v in value]
    if isinstance(value, dict):
        return {redact(k): sanitize(v) for k, v in value.items()}
    return value

if sys.argv[1:] in ([], ["--json"]):
    with open(3, encoding="utf-8", errors="replace") as source:
        data = source.read()
    if len(sys.argv) == 2:
        data = json.dumps(sanitize(json.loads(data)), ensure_ascii=False) + "\n"
    else:
        data = redact(data)
    sys.stdout.buffer.write(data.encode(errors="replace"))
else:
    root, dest = map(Path, sys.argv[1:])
    for path in root.rglob("*"):
        if path.is_symlink():
            sys.exit("Unexpected link in review artifacts")
        if not path.is_file():
            continue
        target = dest / path.relative_to(root)
        target.parent.mkdir(parents=True, exist_ok=True)
        data = path.read_text(encoding="utf-8", errors="replace")
        if path.suffix == ".json":
            data = json.dumps(sanitize(json.loads(data)), ensure_ascii=False, indent=2) + "\n"
        else:
            data = redact(data)
        target.write_text(data, encoding="utf-8")
PY
}
main "$@"; exit
