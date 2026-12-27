#!/bin/bash
# Filter stdin (--json: parse stdin as JSON and mask its strings), or publish a sanitized copy of a review directory.
main() {
exec python3 -I "$(dirname "$0")/redact.py" "$@"
}
main "$@"; exit
