#!/bin/sh
# check-listed.sh TEST LIST-COMMAND [ARG...]
exec python3 -I - "$@" <<'PY'
import re
import subprocess
import sys

if len(sys.argv) < 3 or not sys.argv[1].strip():
    sys.exit("사용법: check-listed.sh 시험이름 목록명령 [인자...]")
name = sys.argv[1]
listing = subprocess.check_output(sys.argv[2:], text=True)
if not re.search(r"(?<![\w.-])" + re.escape(name) + r"(?![\w.-])", listing):
    sys.exit(f"검사 목록에서 찾지 못했습니다: {name}")
PY
