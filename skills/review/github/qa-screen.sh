#!/bin/bash
# qa-screen.sh: AI 실사용 QA(qa.sh)의 claude가 쓰는 화면 도구(Linux X, Xvfb). 셸 대신 이 명령만 허락된다(Bash(<이 파일>:*)).
#   qa-screen.sh shot <이름>          화면 전체 스크린샷을 $ALICE_QA_SHOTS/<이름>.png로 남기고 경로를 낸다(이름: 영문·숫자·-·_ 40자까지)
#   qa-screen.sh click <x> <y> [1|2|3] 그 좌표를 누른다(기본 왼쪽 버튼)
#   qa-screen.sh double <x> <y>       두 번 누른다
#   qa-screen.sh type <글>            글을 친다
#   qa-screen.sh key <키>             키를 누른다(xdotool 키 이름, 예: Return, ctrl+s, Tab)
#   qa-screen.sh scroll <up|down> [n] 마우스 휠을 n번(기본 3)
#   qa-screen.sh windows              보이는 창 목록(창 id, 위치·크기, 제목)
#   qa-screen.sh focus <창 id>        그 창을 앞으로
# DISPLAY와 ALICE_QA_SHOTS는 qa.sh가 준다. exit 0 성공  1 도구 실패  2 쓰는 법 오류
main() {
set -u
die() { echo "qa-screen: $*" >&2; exit 2; }
[ -n "${DISPLAY:-}" ] || die "DISPLAY가 없다(qa.sh 안에서만 쓴다)"
num() { case "$1" in ''|*[!0-9]*) die "숫자가 아니다: $1" ;; esac; }
cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  shot)
    [ $# -eq 1 ] || die "shot <이름>"
    case "$1" in ''|*[!A-Za-z0-9_-]*) die "이름은 영문·숫자·-·_ 만: $1" ;; esac
    [ ${#1} -le 40 ] || die "이름이 길다(40자까지)"
    [ -n "${ALICE_QA_SHOTS:-}" ] && [ -d "$ALICE_QA_SHOTS" ] || die "ALICE_QA_SHOTS가 없다"
    f="$ALICE_QA_SHOTS/$1.png"
    import -window root "$f" || exit 1
    echo "$f" ;;
  click|double)
    [ $# -ge 2 ] && [ $# -le 3 ] || die "$cmd <x> <y>"
    num "$1"; num "$2"; b="${3:-1}"; case "$b" in 1|2|3) ;; *) die "버튼은 1·2·3" ;; esac
    [ "$cmd" = click ] || { xdotool mousemove --sync "$1" "$2" click --repeat 2 --delay 120 1; exit; }
    xdotool mousemove --sync "$1" "$2" click "$b" ;;
  type)
    [ $# -eq 1 ] || die "type <글>(따옴표로 한 인자)"
    xdotool type --delay 30 -- "$1" ;;
  key)
    [ $# -eq 1 ] || die "key <키>"
    case "$1" in ''|*[!A-Za-z0-9_+]*) die "키 이름은 영문·숫자·_·+ 만: $1" ;; esac
    xdotool key -- "$1" ;;
  scroll)
    [ $# -ge 1 ] || die "scroll <up|down> [n]"
    n="${2:-3}"; num "$n"; [ "$n" -le 50 ] || die "50번까지"
    case "$1" in up) b=4 ;; down) b=5 ;; *) die "up 또는 down" ;; esac
    xdotool click --repeat "$n" --delay 50 "$b" ;;
  windows)
    for w in $(xdotool search --onlyvisible --name '.' 2>/dev/null); do
      g=$(xdotool getwindowgeometry "$w" 2>/dev/null | awk '/Position/ { p = $2 } /Geometry/ { s = $2 } END { print p " " s }')
      printf '%s\t%s\t%s\n' "$w" "$g" "$(xdotool getwindowname "$w" 2>/dev/null)"
    done ;;
  focus)
    [ $# -eq 1 ] || die "focus <창 id>"; num "$1"
    xdotool windowactivate --sync "$1" 2>/dev/null || xdotool windowraise "$1" ;;
  *) die "하위 명령: shot click double type key scroll windows focus" ;;
esac
}
main "$@"; exit
