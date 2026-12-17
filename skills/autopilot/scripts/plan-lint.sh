#!/bin/bash
# plan-lint.sh [--root <설정 루트>] [--dir <계획을 읽을 트리>]: 계획 파일 행 줄 형식 검사(플러그인 내장). 형식의 정의자가 플러그인이라
#   프로젝트 "check"와 별개로 돈다. 문서만 바뀐 변경의 검사 고르기(gate-lib.bash gate_pick)가 계획 파일이 바뀌었을 때 부른다.
#   계획 파일 glob은 --root(대상 쪽)의 설정 "plan files", 파일은 --dir(기본 --root)에서 읽는다.
#   행 줄을 읽는 규칙은 ap-status.sh와 같다: "## Rows" 절 안(없으면 파일 전체), 코드 펜스 밖의 "- [ ] " 줄.
#   영역은 필수다. 문서·계획 외 영역에서 무의미한 인수를 거부하고 설정 검사와 같은 인수는 경고한다.
#     보류 접두 형식("hold-<종류>[(<사유>)] "), 행 ID(비거나 . / - 로 시작하거나 * 또는 끝 : . 이 붙음, init.sh와 같다),
#     계획 파일 사이 ID 중복, "— accept: " 칸 없음(merge-row.sh가 거부), "— depends: " 칸 없음(ap-status.sh --can-start가 거부),
#     의존 목록의 ID 형식(쉼표 나열 또는 없음), "— caps: " 칸의 값이 caps.sh 어휘, "— grade: " 칸이 있으면 값이 high·mid·low(칸이 없는 것은 dispatch.sh --grade로 대신할 수 있어 거부하지 않는다).
# 출력: 틀린 줄마다 "<파일>:<줄>: <사유>" (stderr). glob에 맞는 파일이 없으면 볼 것이 없어 통과(계획이 저장소 밖에 있는 프로젝트).
# exit 0 통과  1 형식 오류  2 설정 오류
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "plan-lint: $*" >&2; exit 2; }
root=""; dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --dir) [ $# -ge 2 ] || die "--dir에 디렉터리가 필요하다"; dir="$2"; shift 2 ;;
    *) die "알 수 없는 인자 $1" ;;
  esac
done
[ -n "$root" ] || root=$(git rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: --root <dir>"
[ -n "$dir" ] || dir="$root"
cd "$dir" 2>/dev/null || die "$dir 로 갈 수 없다"
glob=$("$here/ap-config.sh" --root "$root" "plan files") || exit 2
local_files=()
local IFS=
shopt -s nullglob
for f in $glob; do [ -f "$f" ] && local_files+=("$f"); done
shopt -u nullglob
[ "${#local_files[@]}" -gt 0 ] || { echo "plan-lint: 계획 파일($glob)이 $dir 에 없다: 통과 없음" >&2; exit 0; }
check=$("$here/ap-config.sh" --root "$root" --optional check) || exit 2
suspects=$(CHECK="$check" awk -v vocab="$("$here/caps.sh" vocab)" '
  function bad(msg) { printf "%s:%d: %s\n", FILENAME, FNR, msg > "/dev/stderr"; errs++ }
  function noop(cmd,   count, commands, j, part) {
    sub(/[[:space:]]+#.*/, "", cmd)
    count = split(cmd, commands, /;|&&|\|\|/)
    for (j = 1; j <= count; j++) {
      part = commands[j]
      sub(/[[:space:]]*>[[:space:]]*\/dev\/null[[:space:]]*$/, "", part)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", part)
      if (part ~ /^#/) break
      if (part != "" && part !~ /^(((\/usr)?\/bin\/)?(true|:|echo|printf)([[:space:]][^|<>]*)?|exit([[:space:]]+0+)?)$/) return 0
    }
    return 1
  }
  function idok(x) { return x != "" && x != "none" && x !~ /^[.\/-]/ && x !~ /[ \/*]/ && x !~ /[:.]$/ }
  FNR == 1 { sect = 0; fence = 0; while ((getline l < FILENAME) > 0) if (l ~ /^## Rows( |$)/) { sect = 1; break }; close(FILENAME); insect = !sect }
  /^```/ { fence = !fence; next }
  fence { next }
  /^## 행( |$)/ { bad("## Rows"); next }
  /^## / { if (sect) insect = ($0 ~ /^## Rows( |$)/); next }
  !insect { next }
  /^- \[ \] / {
    s = substr($0, 7)
    if (s ~ /^보류-/) { bad("hold-decision / hold-blocked"); next }
    if (s ~ /^hold-($| |decision|blocked)/) {
      if (match(s, /^hold-(decision|blocked)(\([^)]*\))? /)) s = substr(s, RLENGTH + 1)
      else { bad("보류 접두 형식: \"hold-<종류>(<사유>) <ID> …\""); next }
    }
    split(s, w, " "); raw = w[1]
    if (!idok(raw)) { bad("행 ID를 그대로 읽을 수 없다: \"" raw "\""); next }
    if (raw in seen) bad("행 ID " raw " 가 겹친다(" seen[raw] ")")
    else seen[raw] = FILENAME ":" FNR
    n = split($0, parts, " — "); has_dep = has_acc = 0; acc = area = ""
    for (i = 2; i <= n; i++) {
      p = parts[i]
      if (p ~ /^(인수|의존|영역|등급|능력|확인|종류):/ || p ~ /^accept: *(사람|비용):/ || p ~ /^depends: *없음 *$/) bad("migrate-en.sh")
      if (sub(/^depends: */, "", p)) {
        has_dep = 1
        gsub(/ +$/, "", p)
        if (p != "none") {
          m = split(p, d, ",")
          for (k = 1; k <= m; k++) { gsub(/^ +| +$/, "", d[k]); if (!idok(d[k])) bad("의존 ID 형식: \"" d[k] "\"(쉼표로 나열하거나 없음)") }
        }
      } else if (sub(/^accept:[[:space:]]*/, "", p)) {
        sub(/[[:space:]]+$/, "", p)
        if (has_acc) bad("인수 칸 중복")
        has_acc = 1
        if (p == "") bad("행 " raw " 의 인수가 비었다")
        acc = p
      } else if (sub(/^area: +/, "", p)) {
        if (area != "") bad("영역 칸 중복")
        area = p
      }
      else if (sub(/^caps: */, "", p)) { gsub(/ +$/, "", p); m = split(p, c, /[, ]+/); for (k = 1; k <= m; k++) if (c[k] != "" && index(" " vocab " ", " " c[k] " ") == 0) bad("능력 \"" c[k] "\" 을 모른다(" vocab ")") }
      else if (sub(/^verify: */, "", p)) { gsub(/ +$/, "", p); if (p == "") bad("행 " raw " 의 \"— verify: \" 칸이 비었다(AI 실사용 QA로 화면에서 볼 것을 적는다)") }
      else if (sub(/^grade: */, "", p)) { gsub(/ +$/, "", p); if (p != "high" && p != "mid" && p != "low") bad("등급은 high·mid·low: \"" p "\"(dispatch.sh가 읽지 못한다)") }
    }
    if (area !~ /[^,[:space:]]/) bad("행 " raw " 에 영역 경로가 없다")
    if (acc != "" && acc == ENVIRON["CHECK"]) printf "%s:%d: 경고: 행 %s 인수가 설정 검사와 같다\n", FILENAME, FNR, raw > "/dev/stderr"
    if (acc != "" && noop(acc)) {
      # 중괄호 안의 쉼표는 영역 구분자가 아니다.
      depth = 0; path = ""
      for (i = 1; i <= length(area)+1; i++) {
        ch = substr(area, i, 1)
        if (ch == "{") depth++
        if (ch == "}") depth--
        if (ch == "" || (ch == "," && !depth)) {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", path)
          if (path != "") print FILENAME ":" FNR ": 행 " raw "\t" path
          path = ""
        } else path = path ch
      }
    }
    if (!has_acc) bad("행 " raw " 에 \"— accept: <명령|human: …|cost: …>\" 칸이 없다")
    if (!has_dep) bad("행 " raw " 에 \"— depends: <ID, …|none>\" 칸이 없다")
  }
  END { exit errs ? 1 : 0 }' "${local_files[@]}") || { echo "plan-lint: 계획 행 형식 오류" >&2; exit 1; }
if [ -n "$suspects" ]; then
  . "$here/glob-lib.bash"
  tracked=$(git -c core.quotepath=off ls-files 2>/dev/null || git -C "$root" -c core.quotepath=off ls-files 2>/dev/null) || tracked=""
  while IFS=$'\t' read -r label path; do
    paths="$path"
    case "$path" in
      *[\*\?\[\{]*) paths="$path"$'\n'"$(gfilter match "$path" <<< "$tracked")" || exit 2 ;;
    esac
    kinds=$("$here/change-kind.sh" --root "$root" <<< "$paths") || exit 2
    if grep -qE '^(code|test)' <<< "$kinds"; then
      echo "$label 의 인수가 동작을 확인하지 않는다 ($path)" >&2
      exit 1
    fi
  done <<< "$suspects"
fi
echo "plan-lint: 계획 파일 ${#local_files[@]}개 통과"
}
main "$@"; exit
