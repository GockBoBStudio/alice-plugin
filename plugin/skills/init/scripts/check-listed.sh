#!/bin/sh
# check-listed.sh TEST LIST-COMMAND [ARG...]
exec python3 -I - "$@" <<'PY'
import re
import subprocess
import sys

if len(sys.argv) < 3 or not sys.argv[1].strip():
    sys.exit("Usage: check-listed.sh TEST_NAME LIST_COMMAND [ARGS...]")
name = sys.argv[1]
listing = subprocess.check_output(sys.argv[2:], text=True)
if not re.search(r"(?<![\w.-])" + re.escape(name) + r"(?![\w.-])", listing):
    sys.exit(f"Test not found in the list: {name}")
PY
