#!/bin/bash
# sha256.sh [파일]: 파일(없으면 표준 입력)의 SHA-256 16진 64자를 낸다. OS마다 있는 도구가 달라
#   sha256sum(GNU, macOS 14부터 /sbin에도 있다) → shasum(perl이라 한 번에 몇 ms 더 든다) → python3 순으로 고른다. 만드는 쪽과 확인하는 쪽이 같은 값을 내야 하니(예: dispatch.sh의
#   pending_sha와 claude-hook.sh) 해시는 모두 이것으로 낸다.
# exit 0 낸 값  2 쓸 도구가 없다·파일이 없다
main() {
set -u
[ $# -le 1 ] || { echo "사용: sha256.sh [파일]" >&2; exit 2; }
if [ $# -eq 1 ]; then [ -f "$1" ] || { echo "sha256: $1 이 없다" >&2; exit 2; }; exec < "$1"; fi
if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64
elif command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64
elif command -v python3 >/dev/null 2>&1; then python3 -I -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())'
else echo "sha256: shasum·sha256sum·python3가 모두 없다" >&2; exit 2
fi
}

main "$@"; exit
