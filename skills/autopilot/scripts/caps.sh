#!/bin/bash
# caps.sh: 행이 요구하는 플랫폼 능력(PR 검수의 게이트 job 고르기, 환경 진단의 CAPS 환경변수). 어휘와 플랫폼 대응의 정본.
#   caps.sh vocab                      아는 능력을 공백으로 낸다
#   caps.sh norm <글>                  쉼표·공백으로 나눈 목록을 정렬·중복 제거한 쉼표 목록으로 낸다(비면 빈 줄). 모르는 능력이 있으면 exit 1과 사유
#   caps.sh row [--root <설정 루트>] [<행>]
#                                      caps: 열린 행 줄의 "— caps: …" 칸, 칸이 없거나 행이 없으면 설정 선택 키 "caps", 둘 다 없으면 빈 줄
#   caps.sh platforms <쉼표 목록>      그 능력이 요구하는 게이트 플랫폼을 공백으로(linux는 늘, macos는 macOS 능력이 있을 때)
# 어휘: gui-macos(Aqua GUI 세션), ios(Xcode 시뮬레이터) → macOS 게이트. android → Linux 게이트(Android SDK).
# exit 0  1 모르는 능력  2 쓰는 법·설정 오류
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
  [ -z "$bad" ] || { echo "caps: 모르는 caps:$bad (아는 것: $VOCAB)" >&2; return 1; }
  printf '%s' "$out" | sed '/^$/d' | sort -u | paste -sd, - | sed 's/^$//'
}
cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  vocab) echo "$VOCAB" ;;
  norm) [ $# -eq 1 ] || die "사용: caps.sh norm <글>"; out=$(norm "$1") || exit 1; printf '%s\n' "$out" ;;
  platforms)
    [ $# -eq 1 ] || die "사용: caps.sh platforms <쉼표 목록>"
    p=linux
    for t in $(printf '%s' "$1" | tr ',' ' '); do case " $MACOS " in *" $t "*) p="linux macos"; break ;; esac; done
    echo "$p" ;;
  row)
    root=""
    if [ "${1:-}" = --root ]; then [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2; fi
    row="${1:-}"; raw=""; src=""
    if [ -n "$row" ] && raw=$("$here/ap-status.sh" ${root:+--root "$root"} --caps "$row" 2>/dev/null) && [ -n "$raw" ]; then src="행 $row"
    else
      raw=$("$here/ap-config.sh" ${root:+--root "$root"} --optional "caps") || exit 2
      src="설정 능력"
    fi
    out=$(norm "$raw") || { echo "caps: $src 의 능력을 읽지 못했다" >&2; exit 1; }
    printf '%s\n' "$out" ;;
  *) die "사용: caps.sh vocab | norm <글> | row [--root <dir>] [<행>] | platforms <목록>" ;;
esac
}
main "$@"; exit
