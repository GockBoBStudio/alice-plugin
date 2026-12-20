#!/bin/bash
# iOS simulator screen tool for Claude during macOS QA (qa.sh). The Bash allowlist permits only this script.
#   qa-screen-ios.sh ui                       List AXe elements, one per line, with type, name, value, ID, center x,y and size.
#   qa-screen-ios.sh shot <name>              Save a capture under $ALICE_QA_SHOTS/<name>.png and print its path (ASCII letters, digits, - or _, up to 40).
#                                             Save the AXe UI tree beside it as <name>.txt. qa.sh withholds the capture when that text holds a secret.
#   qa-screen-ios.sh tap <x> <y>              Tap those coordinates in points.
#   qa-screen-ios.sh tap-label <name>         Tap the element with that accessibility name.
#   qa-screen-ios.sh type <text>              Type into a focused field. Convert Hangul syllables to compatibility jamo for 2SetHangul.
#                                             Split compound vowels and final consonants. Cmd+V does not work in the simulator.
#   qa-screen-ios.sh key <return|backspace|tab|space>  Press one key.
#   qa-screen-ios.sh swipe <x1> <y1> <x2> <y2> Swipe between two points.
#   qa-screen-ios.sh button <home|lock>       Press a hardware button.
#   qa-screen-ios.sh launch <bundle ID>       Restart the app.
# Use only the simulator qa.sh created (ALICE_QA_SIM_UDID). AXe handles input and xcrun simctl io captures the screen.
# Exit 0 on success, 1 on tool failure or 2 for usage errors.
main() {
set -u
die() { echo "qa-screen-ios: $*" >&2; exit 2; }
u="${ALICE_QA_SIM_UDID:-}"
case "$u" in ''|*[!A-Fa-f0-9-]*) die "ALICE_QA_SIM_UDID is missing or invalid. Run through qa.sh." ;; esac
# jamo converts Hangul syllables to compatibility jamo for the two-set keyboard and preserves other characters.
jamo() {
  perl -CSD -Mutf8 -pe '
    BEGIN {
      @L = qw(ㄱ ㄲ ㄴ ㄷ ㄸ ㄹ ㅁ ㅂ ㅃ ㅅ ㅆ ㅇ ㅈ ㅉ ㅊ ㅋ ㅌ ㅍ ㅎ);
      @V = qw(ㅏ ㅐ ㅑ ㅒ ㅓ ㅔ ㅕ ㅖ ㅗ ㅗㅏ ㅗㅐ ㅗㅣ ㅛ ㅜ ㅜㅓ ㅜㅔ ㅜㅣ ㅠ ㅡ ㅡㅣ ㅣ);
      @T = ("", qw(ㄱ ㄲ ㄱㅅ ㄴ ㄴㅈ ㄴㅎ ㄷ ㄹ ㄹㄱ ㄹㅁ ㄹㅂ ㄹㅅ ㄹㅌ ㄹㅍ ㄹㅎ ㅁ ㅂ ㅂㅅ ㅅ ㅆ ㅇ ㅈ ㅊ ㅋ ㅌ ㅍ ㅎ));
    }
    s/([\x{AC00}-\x{D7A3}])/my $i = ord($1) - 0xAC00; $L[int($i \/ 588)] . $V[int(($i % 588) \/ 28)] . $T[$i % 28]/ge'
}
num() { case "$1" in ''|*[!0-9.]*) die "Expected a numeric coordinate: $1" ;; esac; }
cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  ui)
    [ $# -eq 0 ] || die "ui"
    # Flatten elements with a name, value or ID. Use their center coordinates in points for tap.
    raw=$(axe describe-ui --udid "$u") || exit 1
    printf '%s' "$raw" | jq -r '[.. | objects | select(has("frame") and (.frame | type) == "object")
        | select(((.AXLabel // "") + (.AXValue // "" | tostring) + (.AXUniqueId // "")) != "")
        | [(.type // .role // "?"), (.AXLabel // ""), (.AXValue // "" | tostring), (.AXUniqueId // ""),
           "\((.frame.x + .frame.width / 2) | floor),\((.frame.y + .frame.height / 2) | floor)",
           "\(.frame.width | floor)x\(.frame.height | floor)"] | @tsv] | .[0:400][]' | head -c 60000 ;;
  shot)
    [ $# -eq 1 ] || die "shot <name>"
    case "$1" in ''|*[!A-Za-z0-9_-]*) die "Use only ASCII letters, digits, - or _ in the name: $1" ;; esac
    [ ${#1} -le 40 ] || die "Name exceeds 40 characters"
    [ -n "${ALICE_QA_SHOTS:-}" ] && [ -d "$ALICE_QA_SHOTS" ] || die "ALICE_QA_SHOTS directory is missing"
    f="$ALICE_QA_SHOTS/$1.png"
    xcrun simctl io "$u" screenshot --type=png "$f" >/dev/null 2>&1 || exit 1
    axe describe-ui --udid "$u" > "$ALICE_QA_SHOTS/$1.txt" 2>/dev/null || { rm -f "$f" "$ALICE_QA_SHOTS/$1.txt"; exit 1; }
    echo "$f" ;;
  tap)
    [ $# -eq 2 ] || die "tap <x> <y>"
    num "$1"; num "$2"
    axe tap -x "$1" -y "$2" --udid "$u" ;;
  tap-label)
    [ $# -eq 1 ] && [ -n "$1" ] || die "tap-label <name>"
    [ ${#1} -le 200 ] || die "Name exceeds 200 characters"
    axe tap --label "$1" --udid "$u" ;;
  type)
    [ $# -eq 1 ] || die "type <text> (quote as one argument)"
    [ ${#1} -le 500 ] || die "Text exceeds 500 characters"
    axe type "$(printf '%s' "$1" | jamo)" --udid "$u" ;;
  key)
    [ $# -eq 1 ] || die "key <return|backspace|tab|space>"
    case "$1" in return) k=40 ;; backspace) k=42 ;; tab) k=43 ;; space) k=44 ;; *) die "return·backspace·tab·space" ;; esac
    axe key "$k" --udid "$u" ;;
  swipe)
    [ $# -eq 4 ] || die "swipe <x1> <y1> <x2> <y2>"
    num "$1"; num "$2"; num "$3"; num "$4"
    axe swipe --start-x "$1" --start-y "$2" --end-x "$3" --end-y "$4" --udid "$u" ;;
  button)
    [ $# -eq 1 ] || die "button <home|lock>"
    case "$1" in home) b=home ;; lock) b=lock ;; *) die "Choose home or lock" ;; esac
    axe button "$b" --udid "$u" ;;
  launch)
    [ $# -eq 1 ] || die "launch <bundle ID>"
    case "$1" in ''|*[!A-Za-z0-9.-]*) die "Use only ASCII letters, digits, . or - in the bundle ID: $1" ;; esac
    xcrun simctl terminate "$u" "$1" >/dev/null 2>&1 || true
    xcrun simctl launch "$u" "$1" ;;
  *) die "Subcommands: ui shot tap tap-label type key swipe button launch" ;;
esac
}
main "$@"; exit
