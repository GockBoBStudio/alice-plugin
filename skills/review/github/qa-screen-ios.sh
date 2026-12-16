#!/bin/bash
# qa-screen-ios.sh: AI 실사용 QA(qa.sh, macOS 게이트)의 claude가 쓰는 iOS 시뮬레이터 화면 도구. 셸 대신 이 명령만 허락된다(Bash(<이 파일>:*)).
#   qa-screen-ios.sh ui                       화면 요소 목록(접근성 트리: 이름·종류·좌표, AXe describe-ui)
#   qa-screen-ios.sh shot <이름>              스크린샷을 $ALICE_QA_SHOTS/<이름>.png로 남기고 경로를 낸다(이름: 영문·숫자·-·_ 40자까지)
#   qa-screen-ios.sh tap <x> <y>              그 좌표(포인트)를 누른다
#   qa-screen-ios.sh type <글>                글을 친다(입력 칸을 먼저 누른다)
#   qa-screen-ios.sh swipe <x1> <y1> <x2> <y2> 밀기
#   qa-screen-ios.sh button <home|lock>       하드웨어 버튼
#   qa-screen-ios.sh launch <번들 id>          앱을 (다시) 띄운다
# 기기는 qa.sh가 만든 시뮬레이터 하나(ALICE_QA_SIM_UDID)뿐이다. 조작은 AXe(cameroncooke/AXe), 스크린샷은 xcrun simctl io.
# exit 0 성공  1 도구 실패  2 쓰는 법 오류
main() {
set -u
die() { echo "qa-screen-ios: $*" >&2; exit 2; }
u="${ALICE_QA_SIM_UDID:-}"
case "$u" in ''|*[!A-Fa-f0-9-]*) die "ALICE_QA_SIM_UDID가 없다(qa.sh 안에서만 쓴다)" ;; esac
num() { case "$1" in ''|*[!0-9.]*) die "숫자가 아니다: $1" ;; esac; }
cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  ui)
    [ $# -eq 0 ] || die "ui"
    axe describe-ui --udid "$u" | head -c 60000 ;;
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
  type)
    [ $# -eq 1 ] || die "type <글>(따옴표로 한 인자)"
    [ ${#1} -le 500 ] || die "글이 길다(500자까지)"
    axe type "$1" --udid "$u" ;;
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
    xcrun simctl launch "$u" "$1" ;;
  *) die "하위 명령: ui shot tap type swipe button launch" ;;
esac
}
main "$@"; exit
