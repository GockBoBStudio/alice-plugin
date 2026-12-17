#!/bin/bash
# check-time.sh: 통과한 검사의 걸린 시간을 남기고, 느려졌으면 알린다(row-check.sh가 통과 뒤 부른다).
#   절대 기준(예: 10분) 대신 그 프로젝트의 과거 통과를 기준선으로 쓴다: 같은 종류(검사·전체 검사) 최근 통과 5개의 중앙값.
#   check-time.sh record <기록 파일> <종류> <초> <행> [--target <초>]
#     기록 파일(TSV: 시각, 종류, 초, 행)에 한 줄 더한다. 그 전에 기준선(앞선 통과 3개 이상일 때)과 비교해
#     이번이 기준선의 1.5배 이상이면서 60초 이상 늘었으면 "경고: 검사 시간이 늘었다" 한 줄을 낸다(짧은 검사의 흔들림은 울리지 않는다).
#     --target(설정 "check target")을 주면 이번 시간이 그보다 길 때 "경고: 검사 목표 시간을 넘었다" 한 줄을 낸다.
#   경고는 stdout 한 줄씩이고 exit 0이다(검사 결과를 바꾸지 않는다). 메인은 제출 보고와 최종 보고에 옮긴다(SKILL §3·§6).
# exit 0 기록함   2 쓰는 법·기록 실패
main() {
set -u
die() { echo "check-time: $*" >&2; exit 2; }
[ "${1:-}" = record ] || die "사용: check-time.sh record <기록 파일> <종류> <초> <행> [--target <초>]"
[ $# -ge 5 ] || die "사용: check-time.sh record <기록 파일> <종류> <초> <행> [--target <초>]"
f="$2"; kind="$3"; secs="$4"; row="$5"; shift 5; target=""
while [ $# -gt 0 ]; do
  case "$1" in --target) [ $# -ge 2 ] || die "--target에 초가 필요하다"; target="$2"; shift 2 ;; *) die "알 수 없는 인자 $1" ;; esac
done
case "$secs" in ''|*[!0-9]*) die "초는 0 이상의 정수" ;; esac
case "$target" in ''|*[!0-9]*) [ -z "$target" ] || die "--target은 양의 정수(초)" ;; esac
base=""
if [ -f "$f" ]; then
  base=$(awk -F'\t' -v k="$kind" '$2 == k { v[++n] = $3 } END {
      if (n < 3) exit; m = (n > 5) ? 5 : n
      for (i = 1; i <= m; i++) w[i] = v[n - m + i]
      for (i = 1; i <= m; i++) for (j = i + 1; j <= m; j++) if (w[j] < w[i]) { t = w[i]; w[i] = w[j]; w[j] = t }
      print (m % 2) ? w[(m + 1) / 2] : int((w[m / 2] + w[m / 2 + 1]) / 2) }' "$f")
fi
if [ -n "$base" ] && [ "$secs" -ge $(( base * 3 / 2 )) ] && [ $(( secs - base )) -ge 60 ]; then
  echo "경고: 검사 시간이 늘었다($kind): 이번 ${secs}초, 기준선(최근 통과 중앙값) ${base}초. 행 $row 이 느린 시험(고정 대기, 무거운 통합 시험)을 더했는지 보고 제출 보고에 적는다"
fi
if [ -n "$target" ] && [ "$secs" -gt "$target" ]; then
  echo "경고: 검사 목표 시간을 넘었다($kind): 이번 ${secs}초, 목표 ${target}초(설정 \"check target\"). 최종 보고에 검사 시간 줄이기 행을 제안한다"
fi
mkdir -p "$(dirname "$f")" || die "$(dirname "$f") 를 만들 수 없다"
printf '%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$kind" "$secs" "$row" >> "$f" || die "$f 에 쓰지 못했다"
}
main "$@"; exit
