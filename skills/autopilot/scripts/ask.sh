#!/bin/bash
# ask.sh: 모델 표의 자문 모델 하나에게 질문 파일을 읽기 전용으로 한 번 묻고 답 글을 stdout에 낸다(consult 스킬, 검수의 적대적 갈래).
#   ask.sh [--root <dir>] [--out <dir>] [--timeout <초>] <도구> <질문 파일>
#   ask.sh --panel                      자문 칸이 있는 도구(모델 표 순서)를 "도구<TAB>모델<TAB>부르는 법(셸|Agent)"으로 낸다
# 도구의 자문 모델은 모델 표(models.sh get <도구> 자문), 명령 틀은 실행자 표의 자문·자문결과 칸이다. 명령은 --root(기본: git 최상위,
#   밖이면 현재 디렉터리)에서 ap-run.sh로 돌고(stdin /dev/null, 시간 한도 기본 600초), 출력은 --out(기본: 새 임시 디렉터리)에 남는다.
# exit 0  답을 stdout에 냈다
#      1  도구가 실패했거나(시간 한도 142 포함) 답이 비었다: 사유와 출력 끝을 stderr에
#      2  쓰는 법·설정 오류(자문 칸이 -, 명령이 없음, 질문 파일 없음)
#      20 메인이 Agent로 물을 도구(claude): stdout에 model·effort. 메인이 새 문맥 서브에이전트에 질문 파일 전문을 보낸다
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "ask: $*" >&2; exit 2; }
models() { "$here/models.sh" "$@"; }
command -v jq >/dev/null || die "jq가 필요하다"

if [ "${1:-}" = --panel ]; then
  models check >&2 || exit 2
  for n in $(models list --role 자문); do
    t=$(models def "$n" | cut -f6)
    printf '%s\t%s\t%s\n' "$n" "$(models get "$n" 자문)" "$([ "$t" = "-" ] && echo Agent || echo 셸)"
  done
  exit 0
fi

root=""; out=""; secs=600
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || die "--out에 디렉터리가 필요하다"; out="$2"; shift 2 ;;
    --timeout) [ $# -ge 2 ] || die "--timeout에 초가 필요하다"; secs="$2"; shift 2 ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) break ;;
  esac
done
[ $# -eq 2 ] || die "사용: ask.sh [--root <dir>] [--out <dir>] [--timeout <초>] <도구> <질문 파일> | --panel"
tool="$1"; qf="$2"
[ -f "$qf" ] || die "질문 파일 $qf 이 없다"
case "$secs" in ''|*[!0-9]*) die "--timeout은 양의 정수(초)" ;; esac
[ -n "$root" ] || root=$(git rev-parse --show-toplevel 2>/dev/null) || root=$(pwd)
root=$(cd "$root" && pwd -P) || die "$root 로 갈 수 없다"

cell=$(models get "$tool" 자문) || die "도구 $tool 이 모델 표($(models file))에 없다"
[ "$cell" != "-" ] || die "도구 $tool 의 자문 칸이 -다(모델 표 $(models file))"
model="${cell%@*}"; effort=""; case "$cell" in *@*) effort="${cell#*@}" ;; esac
line=$(models def "$tool") || die "도구 $tool 의 정의가 실행자 표에 없다"
tpl=$(printf '%s\n' "$line" | cut -f6); res=$(printf '%s\n' "$line" | cut -f7)
if [ "$tpl" = "-" ]; then
  printf 'model: %s\n' "$model"; [ -z "$effort" ] || printf 'effort: %s\n' "$effort"
  echo "ask: $tool 은 메인이 Agent 도구(새 문맥 서브에이전트, 위 model·effort)로 질문 파일 $qf 전문을 보내 묻는다" >&2
  exit 20
fi
cli="${tpl%% *}"
command -v "$cli" >/dev/null 2>&1 || die "명령 $cli 이 PATH에 없다(모델 표에서 $tool 의 자문 칸을 -로 하거나 설치한다)"
[ -n "$out" ] || out=$(mktemp -d "${TMPDIR:-/tmp}/alice-ask.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
mkdir -p "$out" || die "$out 을 만들 수 없다"
out=$(cd "$out" && pwd -P)

argv=()
while IFS= read -r t; do
  if [ "$t" = "{prompt}" ]; then argv+=("$(cat "$qf")"); continue; fi
  t="${t//\{model\}/$model}"; t="${t//\{effort\}/$effort}"; t="${t//\{wt\}/$root}"; t="${t//\{out\}/$out}"
  argv+=("$t")
done <<EOF
$(printf '%s\n' "$tpl" | xargs -n1 printf '%s\n')
EOF

(cd "$root" && "$here/ap-run.sh" --out "$out/run" --split "$secs" -- "${argv[@]}") > "$out/ap-run.txt" 2>&1
rc=$?
case "$res" in
  file:*) ans=$(cat "$out/${res#file:}" 2>/dev/null) ;;
  json:*) ans=$(jq -r "${res#json:}" "$out/run/output" 2>/dev/null) ;;
  *) ans=$(cat "$out/run/output" 2>/dev/null) ;;
esac
[ "$ans" != null ] || ans=""
if [ "$rc" -ne 0 ] || [ -z "${ans//[[:space:]]/}" ]; then
  echo "ask: $tool($model${effort:+ $effort}) 실패: exit $rc, 답 $([ -n "${ans//[[:space:]]/}" ] && echo 있음 || echo 없음). 출력 $out" >&2
  tail -n 20 "$out/ap-run.txt" >&2
  [ ! -f "$out/run/stderr" ] || tail -n 20 "$out/run/stderr" >&2
  exit 1
fi
printf '%s\n' "$ans"
}

main "$@"; exit
