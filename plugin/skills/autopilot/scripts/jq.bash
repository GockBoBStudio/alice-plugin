# Sourced by the scripts that read jq output. On Windows jq ends lines with CRLF unless --binary is set.
case "${OSTYPE:-}" in msys*|cygwin*) jq() { command jq --binary "$@"; } ;; esac
