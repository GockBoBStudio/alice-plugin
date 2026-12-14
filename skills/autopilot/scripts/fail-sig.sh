#!/bin/bash
# fail-sig.sh: 실패가 "같은 문제"인지 가리는 서명. 차단기(row-check.sh 검사 실패, verdict.sh·pr-row.sh 검수 FAIL)가 쓴다.
#   차단기는 연속 실패 수만 세지 않는다: 서로 다른 문제를 하나씩 고쳐 가는 행을 두 번째 실패에서 멈추지 않게,
#   같은 문제로 두 번 실패하면 멈추고, 문제가 계속 바뀌어도 연속 실패가 상한(5)에 이르면 멈춘다.
#
#   fail-sig.sh check <출력 파일>      검사 출력에서 실패 항목을 한 줄에 하나씩 낸다(정렬·중복 제거):
#        test:<시험 이름>   Go "--- FAIL: T", pytest "FAILED a.py::t", TAP "not ok N - t", jest "● A › t"
#        at:<파일>: <메시지>  "파일:줄[:열]: 메시지"(컴파일·lint). 줄·열 번호와 메시지 안 숫자는 지운다(고치면 줄이 밀린다)
#        tail:<체크섬>      위 형식이 하나도 없으면 출력 끝 20줄(숫자·공백 정규화)의 체크섬. 러너마다 형식을 늘리지 않고도 같은 출력의 반복을 잡는다
#   fail-sig.sh findings <판정 JSON>   막는 지적(block)의 "<축> <파일>"(where의 줄 번호를 뗀 경로)
#   fail-sig.sh comment <코멘트 파일>  gh-review.sh 코멘트 표(| id | 축 | 막음 | 지적 | 위치 |)에서 막음=예인 줄의 "<축> <파일>"
#   fail-sig.sh judge <서명 파일> <새 항목 파일> <연속 실패 수>
#        직전 실패의 서명(서명 파일)과 새 항목을 비교해 한 줄을 내고 새 항목을 서명 파일에 쓴다:
#        same <겹친 항목>  같은 문제로 두 번째 실패: exit 12(차단기)
#        cap               연속 실패가 상한(ALICE_FAIL_CAP, 기본 5)에 이르렀다: exit 12
#        new               다른 문제다(또는 첫 실패): exit 0
#        연속 실패 수가 1이면(직전 실패 없음) 늘 new. 어느 쪽이든 항목이 없으면(빈 출력, 막는 지적 없는 FAIL) 같은 문제인지 모른다:
#        same으로 보지 않고 연속 상한만 적용한다.
# exit 0 new·뽑기 완료  12 멈춤(same·cap)  2 쓰는 법
main() {
set -u
die() { echo "fail-sig: $*" >&2; exit 2; }
[ $# -ge 2 ] || die "사용: fail-sig.sh check|findings|comment <파일> | judge <서명 파일> <새 항목 파일> <연속 실패 수>"
strip_ansi() { sed -e $'s/\x1b\\[[0-9;]*[A-Za-z]//g' -e 's/\r$//'; }
case "$1" in
  check)
    [ -f "$2" ] || die "출력 파일 $2 이 없다"
    tmpf=$(mktemp "${TMPDIR:-/tmp}/fail-sig.XXXXXX") || die "임시 파일을 만들 수 없다"
    trap 'rm -f "$tmpf"' EXIT
    strip_ansi < "$2" | awk '
      function norm(s) { gsub(/[0-9]+/, "#", s); gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
      /--- FAIL: / { s = $0; sub(/.*--- FAIL: /, "", s); sub(/ \(.*$/, "", s); print "test:" s; next }
      /^FAILED [^ ]+::/ { s = $2; print "test:" s; next }
      /^not ok [0-9]+/ { s = $0; sub(/^not ok [0-9]+ *-? */, "", s); sub(/ *#.*$/, "", s); if (s != "") print "test:" norm(s); next }
      /^ *● / { s = $0; sub(/^ *● /, "", s); print "test:" s; next }
      match($0, /[A-Za-z0-9_.\/-]+\.[A-Za-z0-9]+:[0-9]+(:[0-9]+)?:/) {
        loc = substr($0, RSTART, RLENGTH); msg = substr($0, RSTART + RLENGTH)
        f = loc; sub(/:[0-9]+(:[0-9]+)?:$/, "", f); sub(/^\.\//, "", f)
        if (f ~ /^\/\//) next
        print "at:" f ": " norm(msg)
      }' | sort -u > "$tmpf"
    if [ -s "$tmpf" ]; then cat "$tmpf"
    else
      # 형식을 모르는 출력: 끝 20줄(숫자·공백 정규화)의 체크섬 한 줄. 같은 실패가 반복되면 같고, 다른 실패면 대개 다르다
      t=$(strip_ansi < "$2" | sed -e 's/[0-9][0-9]*/#/g' -e 's/[[:space:]][[:space:]]*/ /g' -e 's/^ //' -e 's/ $//' | grep -v '^$' | tail -20 | cksum | cut -d' ' -f1)
      [ -z "$(strip_ansi < "$2" | tr -d '[:space:]')" ] || echo "tail:$t"
    fi ;;
  findings)
    [ -f "$2" ] || die "판정 파일 $2 이 없다"
    jq -r '[(.findings // [])[] | select(.block == true) | "\(.axis // "?") \((.where // "") | split(" ")[0] | sub(":[0-9].*$"; "") | sub("#.*$"; ""))"] | unique | .[]' "$2" ;;
  comment)
    [ -f "$2" ] || die "코멘트 파일 $2 이 없다"
    awk -F'|' 'NF >= 6 { b = $4; gsub(/ /, "", b); if (b != "예") next
      a = $3; gsub(/ /, "", a); w = $6; sub(/^ +/, "", w); sub(/ .*$/, "", w); sub(/:[0-9].*$/, "", w); sub(/#.*$/, "", w)
      print a " " w }' "$2" | sort -u ;;
  judge)
    [ $# -eq 4 ] || die "사용: fail-sig.sh judge <서명 파일> <새 항목 파일> <연속 실패 수>"
    sig="$2"; new="$3"; n="$4"; cap="${ALICE_FAIL_CAP:-5}"
    case "$n" in ''|*[!0-9]*) die "연속 실패 수는 정수" ;; esac
    [ -f "$new" ] || die "새 항목 파일 $new 이 없다"
    verdict=new; shared=""
    if [ "$n" -ge 2 ]; then
      if [ ! -s "$sig" ] || [ ! -s "$new" ]; then shared="(실패 항목을 뽑지 못했다: 연속 상한만 본다)"
      else
        shared=$(grep -Fxf "$sig" "$new" | head -3 | tr '\n' ';' | sed 's/;$//')
        [ -z "$shared" ] || verdict=same
      fi
      [ "$verdict" = same ] || [ "$n" -lt "$cap" ] || verdict=cap
    fi
    mkdir -p "$(dirname "$sig")" && cp "$new" "$sig" || die "$sig 에 쓰지 못했다"
    case "$verdict" in
      same) echo "same $shared"; exit 12 ;;
      cap) echo "cap"; exit 12 ;;
      *) echo "new"; exit 0 ;;
    esac ;;
  *) die "알 수 없는 명령 $1" ;;
esac
}
main "$@"; exit
