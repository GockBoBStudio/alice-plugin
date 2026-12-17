#!/bin/bash
# models.sh: 어떤 도구를 어떤 모델로 쓰는지(모델 표)와 도구를 부르는 법(실행자 표)을 읽는다. 둘 다 이 스크립트 하나가 해석한다.
#   models.sh list                     켜진 도구 이름(모델 표 줄 순서, 한 줄에 하나)
#   models.sh list --role high|mid|low|자문  그 역할 칸이 -가 아닌 도구만
#   models.sh get <도구> <high|mid|low|자문>  칸 값(모델 또는 모델@effort, 또는 -). 표에 없는 도구면 exit 1. low 칸이 없는 줄의 low는 mid 칸
#   models.sh def <도구>                실행자 표의 그 도구 줄(탭 7칸). 없으면 exit 1
#   models.sh cli <도구>                그 도구가 부르는 명령 이름(시작 틀의 첫 낱말, 메인이 Agent로 부르는 도구면 빈 출력)
#   models.sh file                      쓰는 모델 표 파일 경로
#   models.sh check                     두 표의 형식, 켜진 도구의 정의·명령 존재를 검사한다. 문제마다 한 줄, 하나라도 있으면 exit 2
#   models.sh table                     켜진 도구·모델·명령 표(사람용)
#   models.sh detect                    이 기계에 있는 도구 CLI로 만든 모델 표 제안(init용, 아무것도 쓰지 않는다)
# 모델 표: ${XDG_CONFIG_HOME:-~/.config}/alice/models.tsv, 없으면 플러그인 models.default.tsv(claude만).
#   칸은 탭으로 나눈 4개(도구 high mid 자문) 또는 5개(끝에 low). #으로 시작하는 줄과 첫 칸이 "도구"인 머리 줄은 설명이다.
#   줄이 있는 도구만 쓴다. 실행자는 주간 남은 사용량(%)이 가장 많은 도구부터 쓰고, 줄 순서는 같을 때만 본다. 칸 값은 모델 또는 모델@effort, 쓰지 않을 역할은 -.
#   high·mid·low는 행 등급별 실행자 모델이고 모두 쓰거나 모두 -다(low 칸이 없으면 low 등급 행은 mid 모델을 쓴다). 자문은 consult 스킬과 검수의 적대적 갈래가 쓰는 모델이다.
#   claude는 메인이 Agent 도구로 부르므로 모델은 Agent model 별칭(opus·sonnet·haiku 등)이고 effort는 Agent effort로 넘어간다.
# 실행자 표: 플러그인 executors.tsv 위에 ${XDG_CONFIG_HOME:-~/.config}/alice/executors.tsv의 같은 이름 줄을 덮어쓰고, 새 이름은 끝에 붙인다.
#   칸은 탭 7개: 실행자 시작 재개 세션 결과 자문 자문결과(형식은 executors.tsv 머리 주석). 도구를 정의만 하고 켜지는 않는다.
# exit 0 성공  1 없음(get·def)  2 형식·설정 오류
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
skill=$(cd "$here/.." && pwd)
cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}/alice"
die() { echo "models: $*" >&2; exit 2; }

models_file() { if [ -f "$cfg_dir/models.tsv" ]; then echo "$cfg_dir/models.tsv"; else echo "$skill/models.default.tsv"; fi; }
mf=$(models_file)
tsv="$skill/executors.tsv"
user_tsv="$cfg_dir/executors.tsv"; [ -f "$user_tsv" ] || user_tsv=""

body() { grep -v '^#' "$1" | awk -F'\t' -v h="$2" 'NF == 0 || $1 == h { next } { print }'; }
def_rows() { # 실행자 표를 합친 줄들(기본 표 순서, 사용자 표의 같은 이름 줄이 그 자리를 바꾸고 새 이름은 끝)
  { body "$tsv" 실행자; [ -z "$user_tsv" ] || body "$user_tsv" 실행자; } |
    awk -F'\t' '!($1 in o) { ord[++n] = $1 } { o[$1] = $0 } END { for (i = 1; i <= n; i++) print o[ord[i]] }'
}
model_rows() { body "$mf" 도구; }
def_of() { def_rows | awk -F'\t' -v n="$1" '$1 == n { print; f = 1; exit } END { exit !f }'; }
cli_of() { local d t; d=$(def_of "$1") || return 1; t=$(printf '%s\n' "$d" | cut -f2); [ "$t" = "-" ] || printf '%s\n' "${t%% *}"; }

check() {
  local bad="" f n line i
  for f in "$tsv" ${user_tsv:+"$user_tsv"}; do
    n=$(body "$f" 실행자 | awk -F'\t' '{ if (NF != 7) { print NR ": 칸 " NF "개"; next } for (i = 1; i <= 7; i++) if ($i == "") { print NR ": " i "번째 칸이 비었다"; next }
      if ($2 != "-" && index($2, "{prompt}") == 0) { print NR ": 시작 칸에 {prompt}가 없다(옛 형식이면 high·mid 칸을 빼고 models.tsv로 옮긴다)"; next } }')
    [ -z "$n" ] || bad="$bad$f 형식 오류(주석·머리 줄을 뺀 줄 번호, 칸은 탭 7개 · 빈 칸 없음, 없는 값은 -): $n"$'\n'
  done
  n=$(model_rows | awk -F'\t' '{ if (NF != 4 && NF != 5) { print NR ": 칸 " NF "개"; next } for (i = 1; i <= NF; i++) if ($i == "") { print NR ": " i "번째 칸이 비었다"; next }
    if (($2 == "-") != ($3 == "-") || (NF == 5 && ($2 == "-") != ($5 == "-"))) print NR ": high·mid(·low)은 모두 쓰거나 모두 -" ; if (seen[$1]++) print NR ": 도구 " $1 " 이 두 번 있다" }')
  [ -z "$n" ] || bad="$bad$mf 형식 오류(주석·머리 줄을 뺀 줄 번호, 칸은 탭 4개 도구 high mid 자문 또는 끝에 low를 더한 5개): $n"$'\n'
  if [ -z "$bad" ]; then
    [ -n "$(model_rows)" ] || bad="$bad$mf 에 켜진 도구가 없다"$'\n'
    [ -n "$(model_rows | awk -F'\t' '$2 != "-"')" ] || bad="$bad$mf 에 실행자(high·mid)로 쓰는 도구가 없다"$'\n'
    while IFS=$'\t' read -r n hi mid adv low; do
      [ -n "$n" ] || continue
      [ -n "$low" ] || low="$mid"
      if ! line=$(def_of "$n"); then bad="$bad$n: 실행자 표에 정의가 없다(플러그인 executors.tsv나 $cfg_dir/executors.tsv에 줄을 더한다)"$'\n'; continue; fi
      f=$(cli_of "$n")
      if [ -n "$f" ] && ! command -v "$f" >/dev/null 2>&1; then bad="$bad$n: 명령 $f 이 PATH에 없다(설치하거나 $mf 에서 그 줄을 지운다)"$'\n'; fi
      if [ "$adv" != "-" ] && [ "$(printf '%s\n' "$line" | cut -f6)" = "-" ] && [ "$(printf '%s\n' "$line" | cut -f2)" != "-" ]; then
        bad="$bad$n: 자문 모델이 있는데 실행자 표에 자문 틀이 없다(자문 칸을 -로)"$'\n'
      fi
      for i in "high:$hi:2" "mid:$mid:3" "low:$low:4" "자문:$adv:6"; do
        local role="${i%%:*}" rest="${i#*:}"; local cell="${rest%:*}" c="${rest##*:}" tpl
        [ "$cell" != "-" ] || continue
        if [ "$c" = 6 ]; then tpl=$(printf '%s\n' "$line" | cut -f6); else tpl=$(printf '%s\n' "$line" | cut -f4); fi
        case "$tpl" in *"{effort}"*) case "$cell" in *@?*) ;; *) bad="$bad$n: $role 칸 '$cell' 에 @effort가 없다(명령 틀이 {effort}를 쓴다)"$'\n' ;; esac ;; esac
      done
    done < <(model_rows)
  fi
  [ -z "$bad" ] || { printf '%s' "$bad" >&2; return 2; }
}

[ $# -ge 1 ] || die "사용: models.sh list [--role high|mid|low|자문] | get <도구> <역할> | def <도구> | cli <도구> | file | check | table | detect"
case "$1" in
  list)
    if [ "${2:-}" = --role ]; then
      case "${3:-}" in high) c=2 ;; mid) c=3 ;; low) c=5 ;; 자문) c=4 ;; *) die "--role은 high·mid·low·자문" ;; esac
      model_rows | awk -F'\t' -v c="$c" '{ v = (c == 5 && NF < 5) ? $3 : $c } v != "-" { print $1 }'
    else model_rows | cut -f1; fi ;;
  get)
    [ $# -eq 3 ] || die "사용: models.sh get <도구> <high|mid|low|자문>"
    case "$3" in high) c=2 ;; mid) c=3 ;; low) c=5 ;; 자문) c=4 ;; *) die "역할은 high·mid·low·자문" ;; esac
    model_rows | awk -F'\t' -v n="$2" -v c="$c" '$1 == n { print ((c == 5 && NF < 5) ? $3 : $c); f = 1; exit } END { exit !f }' ;;
  def) [ $# -eq 2 ] || die "사용: models.sh def <도구>"; def_of "$2" ;;
  cli) [ $# -eq 2 ] || die "사용: models.sh cli <도구>"; cli_of "$2" ;;
  file) echo "$mf" ;;
  check) check ;;
  table)
    echo "모델 표: $mf"
    { printf '도구\thigh\tmid\tlow\t자문\t명령\n'
      while IFS=$'\t' read -r n hi mid adv low; do
        [ -n "$n" ] || continue
        [ -n "$low" ] || low="$mid(mid)"
        f=$(cli_of "$n" 2>/dev/null) || f="(정의 없음)"
        if [ -z "$f" ]; then f="(Agent 도구)"; elif ! command -v "$f" >/dev/null 2>&1; then f="$f(없음)"; fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$n" "$hi" "$mid" "$low" "$adv" "$f"
      done < <(model_rows); } | sed $'s/\t/  /g' ;;
  detect)
    # 실행자 표에 정의된 도구 가운데 명령이 이 기계에 있는 것. 모델 칸은 사람이 채울 자리(<...>)로 둔다. claude는 늘 있다
    printf '도구\thigh\tmid\t자문\n'
    def_rows | cut -f1 | while IFS= read -r n; do
      f=$(cli_of "$n")
      if [ -z "$f" ]; then printf '%s\topus@high\tsonnet@medium\topus@high\n' "$n"
      elif command -v "$f" >/dev/null 2>&1; then printf '%s\t<모델@effort>\t<모델@effort>\t<모델@effort 또는 ->\n' "$n"; fi
    done ;;
  *) die "알 수 없는 명령 $1" ;;
esac
}

main "$@"; exit
