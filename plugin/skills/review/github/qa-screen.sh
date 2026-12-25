#!/bin/bash
# Linux X/Xvfb screen tool for Claude during QA (qa.sh). The Bash allowlist permits only this script.
#   qa-screen.sh shot <name>          Save a full-screen capture to $ALICE_QA_SHOTS/<name>.png and print the path (ASCII letters, digits, - or _, up to 40).
#                                     Save the window list beside it as <name>.txt. qa.sh withholds the capture when that text holds a secret.
#   qa-screen.sh click <x> <y> [1|2|3] Click the coordinates (left button by default).
#   qa-screen.sh double <x> <y>       Double-click.
#   qa-screen.sh move <x> <y>         Move the pointer.
#   qa-screen.sh press [1|2|3]        Press and hold a mouse button at the pointer (left button by default).
#   qa-screen.sh release [1|2|3]      Release a mouse button.
#   qa-screen.sh type <text>          Type text.
#   qa-screen.sh key <key>            Press an xdotool key such as Return, ctrl+s or Tab.
#   qa-screen.sh scroll <up|down> [n] Scroll the mouse wheel n times (default 3).
#   qa-screen.sh windows              List visible windows with ID, geometry and title.
#   qa-screen.sh focus <window ID>     Bring a window forward.
# qa.sh supplies DISPLAY and ALICE_QA_SHOTS. Exit 0 on success, 1 on tool failure or 2 for usage errors.
main() {
set -u
die() { echo "qa-screen: $*" >&2; exit 2; }
[ -n "${DISPLAY:-}" ] || die "DISPLAY is missing. Run through qa.sh."
windows() {
  for w in $(xdotool search --onlyvisible --name '.' 2>/dev/null); do
    g=$(xdotool getwindowgeometry "$w" 2>/dev/null | awk '/Position/ { p = $2 } /Geometry/ { s = $2 } END { print p " " s }')
    printf '%s\t%s\t%s\n' "$w" "$g" "$(xdotool getwindowname "$w" 2>/dev/null)"
  done
}
num() { case "$1" in ''|*[!0-9]*) die "Expected an integer: $1" ;; esac; }
button() { case "$1" in 1|2|3) ;; *) die "Button must be 1, 2 or 3" ;; esac; }
cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  shot)
    [ $# -eq 1 ] || die "shot <name>"
    case "$1" in ''|*[!A-Za-z0-9_-]*) die "Use only ASCII letters, digits, - or _ in the name: $1" ;; esac
    [ ${#1} -le 40 ] || die "Name exceeds 40 characters"
    [ -n "${ALICE_QA_SHOTS:-}" ] && [ -d "$ALICE_QA_SHOTS" ] || die "ALICE_QA_SHOTS directory is missing"
    f="$ALICE_QA_SHOTS/$1.png"
    import -window root "$f" || exit 1
    windows > "$ALICE_QA_SHOTS/$1.txt"
    echo "$f" ;;
  click|double)
    [ $# -ge 2 ] && [ $# -le 3 ] || die "$cmd <x> <y>"
    num "$1"; num "$2"; b="${3:-1}"; button "$b"
    [ "$cmd" = click ] || { xdotool mousemove --sync "$1" "$2" click --repeat 2 --delay 120 1; exit; }
    xdotool mousemove --sync "$1" "$2" click "$b" ;;
  move)
    [ $# -eq 2 ] || die "move <x> <y>"
    num "$1"; num "$2"
    xdotool mousemove --sync "$1" "$2" ;;
  press|release)
    [ $# -le 1 ] || die "$cmd [1|2|3]"
    b="${1:-1}"; button "$b"
    if [ "$cmd" = press ]; then xdotool mousedown "$b"; else xdotool mouseup "$b"; fi ;;
  type)
    [ $# -eq 1 ] || die "type <text> (quote as one argument)"
    xdotool type --delay 30 -- "$1" ;;
  key)
    [ $# -eq 1 ] || die "key <key>"
    case "$1" in ''|*[!A-Za-z0-9_+]*) die "Use only ASCII letters, digits, _ or + in the key name: $1" ;; esac
    xdotool key -- "$1" ;;
  scroll)
    [ $# -ge 1 ] || die "scroll <up|down> [n]"
    n="${2:-3}"; num "$n"; [ "$n" -le 50 ] || die "At most 50 scroll steps"
    case "$1" in up) b=4 ;; down) b=5 ;; *) die "Choose up or down" ;; esac
    xdotool click --repeat "$n" --delay 50 "$b" ;;
  windows) windows ;;
  focus)
    [ $# -eq 1 ] || die "focus <window ID>"; num "$1"
    xdotool windowactivate --sync "$1" 2>/dev/null || xdotool windowraise "$1" ;;
  *) die "Subcommands: shot click double move press release type key scroll windows focus" ;;
esac
}
main "$@"; exit
