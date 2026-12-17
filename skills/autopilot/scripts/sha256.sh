#!/bin/bash
# sha256.sh [file] prints the 64-character hexadecimal SHA-256 of the file or stdin.
# Choose the first available tool: sha256sum (GNU and macOS 14+), shasum (slower to start), or python3.
# Use this helper for every hash so producers and verifiers agree, including dispatch.sh pending_sha and claude-hook.sh.
# Exit 0 on success or 2 if the file or a hashing tool is missing.
main() {
set -u
[ $# -le 1 ] || { echo "Usage: sha256.sh [file]" >&2; exit 2; }
if [ $# -eq 1 ]; then [ -f "$1" ] || { echo "sha256: File not found: $1" >&2; exit 2; }; exec < "$1"; fi
if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64
elif command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64
elif command -v python3 >/dev/null 2>&1; then python3 -I -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())'
else echo "sha256: No hashing tool found (shasum, sha256sum, or python3)" >&2; exit 2
fi
}

main "$@"; exit
