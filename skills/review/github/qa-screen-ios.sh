#!/bin/bash
# qa-screen-ios.sh: AI 실사용 QA(qa.sh, macOS 게이트)의 claude가 쓰는 iOS 시뮬레이터 화면 도구. 셸 대신 이 명령만 허락된다(Bash(<이 파일>:*)).
#   qa-screen-ios.sh ui                       화면 요소 목록(한 줄에 하나: 종류, 이름, 값, id, 가운데 좌표 x,y, 크기. AXe describe-ui를 줄인 것)
#   qa-screen-ios.sh shot <이름>              스크린샷을 $ALICE_QA_SHOTS/<이름>.png로 남기고 경로를 낸다(이름: 영문·숫자·-·_ 40자까지)
#   qa-screen-ios.sh tap <x> <y>              그 좌표(포인트)를 누른다
#   qa-screen-ios.sh tap-label <이름>          접근성 이름이 그것인 요소를 누른다
#   qa-screen-ios.sh type <글>                글을 친다(입력 칸을 먼저 누른다). 한글 음절은 호환 자모로 풀어 친다(시뮬레이터 자판 2SetHangul이 조합한다.
#                                             겹모음·겹받침은 기본 자모 둘로). 붙여넣기(Cmd+V)는 시뮬레이터에서 먹지 않아 쓰지 않는다
#   qa-screen-ios.sh key <return|backspace|tab|space>  키 하나
#   qa-screen-ios.sh swipe <x1> <y1> <x2> <y2> 밀기
#   qa-screen-ios.sh button <home|lock>       하드웨어 버튼
#   qa-screen-ios.sh launch <번들 id>          앱을 끄고 다시 띄운다
# 기기는 qa.sh가 만든 시뮬레이터 하나(ALICE_QA_SIM_UDID)뿐이다. 조작은 AXe(cameroncooke/AXe), 스크린샷은 xcrun simctl io.
# exit 0 성공  1 도구 실패  2 쓰는 법 오류
main() {
set -u
die() { echo "qa-screen-ios: $*" >&2; exit 2; }
u="${ALICE_QA_SIM_UDID:-}"
case "$u" in ''|*[!A-Fa-f0-9-]*) die "ALICE_QA_SIM_UDID가 없다(qa.sh 안에서만 쓴다)" ;; esac
# jamo: 한글 음절(가-힣)을 2벌식 자판으로 칠 호환 자모열로 푼다. 다른 글자는 그대로
jamo() {
  perl -CSD -Mutf8 -pe '
    BEGIN {
      @L = qw(ㄱ ㄲ ㄴ ㄷ ㄸ ㄹ ㅁ ㅂ ㅃ ㅅ ㅆ ㅇ ㅈ ㅉ ㅊ ㅋ ㅌ ㅍ ㅎ);
      @V = qw(ㅏ ㅐ ㅑ ㅒ ㅓ ㅔ ㅕ ㅖ ㅗ ㅗㅏ ㅗㅐ ㅗㅣ ㅛ ㅜ ㅜㅓ ㅜㅔ ㅜㅣ ㅠ ㅡ ㅡㅣ ㅣ);
      @T = ("", qw(ㄱ ㄲ ㄱㅅ ㄴ ㄴㅈ ㄴㅎ ㄷ ㄹ ㄹㄱ ㄹㅁ ㄹㅂ ㄹㅅ ㄹㅌ ㄹㅍ ㄹㅎ ㅁ ㅂ ㅂㅅ ㅅ ㅆ ㅇ ㅈ ㅊ ㅋ ㅌ ㅍ ㅎ));
    }
    s/([\x{AC00}-\x{D7A3}])/my $i = ord($1) - 0xAC00; $L[int($i \/ 588)] . $V[int(($i % 588) \/ 28)] . $T[$i % 28]/ge'
}
num() { case "$1" in ''|*[!0-9.]*) die "숫자가 아니다: $1" ;; esac; }
cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  ui)
    [ $# -eq 0 ] || die "ui"
    # 트리를 평평하게: 이름·값·id 중 하나라도 있는 요소만, 좌표는 가운데(포인트, tap에 그대로 쓴다)
    raw=$(axe describe-ui --udid "$u") || exit 1
    printf '%s' "$raw" | jq -r '[.. | objects | select(has("frame") and (.frame | type) == "object")
        | select(((.AXLabel // "") + (.AXValue // "" | tostring) + (.AXUniqueId // "")) != "")
        | [(.type // .role // "?"), (.AXLabel // ""), (.AXValue // "" | tostring), (.AXUniqueId // ""),
           "\((.frame.x + .frame.width / 2) | floor),\((.frame.y + .frame.height / 2) | floor)",
           "\(.frame.width | floor)x\(.frame.height | floor)"] | @tsv] | .[0:400][]' | head -c 60000 ;;
  shot)
    [ $# -eq 1 ] || die "shot <이름>"
    case "$1" in ''|*[!A-Za-z0-9_-]*) die "이름은 영문·숫자·-·_ 만: $1" ;; esac
    [ ${#1} -le 40 ] || die "이름이 길다(40자까지)"
    [ -n "${ALICE_QA_SHOTS:-}" ] && [ -d "$ALICE_QA_SHOTS" ] || die "ALICE_QA_SHOTS가 없다"
    f="$ALICE_QA_SHOTS/$1.png"
    xcrun simctl io "$u" screenshot --type=png "$f" >/dev/null 2>&1 || exit 1
    echo "$f" ;;
  tap)
    [ $# -eq 2 ] || die "tap <x> <y>"
    num "$1"; num "$2"
    axe tap -x "$1" -y "$2" --udid "$u" ;;
  tap-label)
    [ $# -eq 1 ] && [ -n "$1" ] || die "tap-label <이름>"
    [ ${#1} -le 200 ] || die "이름이 길다(200자까지)"
    axe tap --label "$1" --udid "$u" ;;
  type)
    [ $# -eq 1 ] || die "type <글>(따옴표로 한 인자)"
    [ ${#1} -le 500 ] || die "글이 길다(500자까지)"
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
    case "$1" in home) b=home ;; lock) b=lock ;; *) die "home 또는 lock" ;; esac
    axe button "$b" --udid "$u" ;;
  launch)
    [ $# -eq 1 ] || die "launch <번들 id>"
    case "$1" in ''|*[!A-Za-z0-9.-]*) die "번들 id는 영문·숫자·.·- 만: $1" ;; esac
    xcrun simctl terminate "$u" "$1" >/dev/null 2>&1 || true
    xcrun simctl launch "$u" "$1" ;;
  *) die "하위 명령: ui shot tap tap-label type key swipe button launch" ;;
esac
}
main "$@"; exit
