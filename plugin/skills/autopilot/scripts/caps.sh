#!/bin/bash
# Define the capabilities used to select PR gates and populate CAPS for environment diagnostics.
#   caps.sh vocab                     Print the space-separated capability names.
#   caps.sh norm <text>               Sort and deduplicate comma- or space-separated capabilities. Exit 1 for unknown names.
#   caps.sh row [--root <config root>] [<row>]
#                                     Use the open row's caps field, falling back to the optional caps setting or an empty line.
#   caps.sh platforms <comma list>    Print required gate platforms. Always include linux and add macos for macOS capabilities.
# gui-macos (Aqua session) and ios (Xcode simulator) require macOS. android requires the Android SDK on Linux.
# Exit 0 on success, 1 for unknown capabilities or 2 for usage or configuration errors.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "caps: $*" >&2; exit 2; }
VOCAB="android gui-macos ios"
MACOS="gui-macos ios"
norm() {
  local t out="" bad=""
  for t in $(printf '%s' "$1" | tr ',' ' '); do
    case " $VOCAB " in *" $t "*) out="$out$t"$'\n' ;; *) bad="$bad $t" ;; esac
  done
  [ -z "$bad" ] || { echo "caps: unknown caps:$bad (supported: $VOCAB)" >&2; return 1; }
  printf '%s' "$out" | sed '/^$/d' | sort -u | paste -sd, - | sed 's/^$//'
}
cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  vocab) echo "$VOCAB" ;;
  norm) [ $# -eq 1 ] || die "Usage: caps.sh norm <text>"; out=$(norm "$1") || exit 1; printf '%s\n' "$out" ;;
  platforms)
    [ $# -eq 1 ] || die "Usage: caps.sh platforms <comma list>"
    p=linux
    for t in $(printf '%s' "$1" | tr ',' ' '); do case " $MACOS " in *" $t "*) p="linux macos"; break ;; esac; done
    echo "$p" ;;
  row)
    root=""
    if [ "${1:-}" = --root ]; then [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2; fi
    row="${1:-}"; raw=""; src=""
    if [ -n "$row" ] && raw=$("$here/ap-status.sh" ${root:+--root "$root"} --caps "$row" 2>/dev/null) && [ -n "$raw" ]; then src="row $row"
    else
      raw=$("$here/ap-config.sh" ${root:+--root "$root"} --optional "caps") || exit 2
      src="caps setting"
    fi
    out=$(norm "$raw") || { echo "caps: Could not read capabilities for $src" >&2; exit 1; }
    printf '%s\n' "$out" ;;
  *) die "Usage: caps.sh vocab | norm <text> | row [--root <dir>] [<row>] | platforms <list>" ;;
esac
}
main "$@"; exit
