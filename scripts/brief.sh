#!/bin/bash
# brief.sh: 실행자 브리프를 출처에서 조립하고, 이미 있는 브리프의 완전성을 본다.
#   brief.sh [--root <dir>] <행>            브리프를 stdout에 낸다. 출처가 없거나 비면 exit 2와 무엇이 없는지
#   brief.sh [--root <dir>] --check <파일>  보호 원칙의 줄·표 행, 전역 코드 형태, 유효 주의사항이 모두 들어 있는지 본다.
#                                           빠지면 exit 2와 누락 목록
# 출처: 프로젝트 CLAUDE.md의 "보호 원칙" 키가 가리키는 절과 "검사" 절, 전역 ~/.claude/CLAUDE.md "## 코드 형태",
#       "주의사항" 키 파일의 유효 줄 전부(절마다 ### 제목으로), "계획 파일" 키의 행 줄과 그 행 ID 제목 절,
#       넘김 메모("<행>로"), 행이 가리키는 문서 경로.
# 머리: "<!-- brief.sh 행=<행> 계획=<계획 파일> -->"과 출처 파일마다 "<!-- 출처: <경로> sha256:<값> -->"(경로는 루트 기준, 루트 밖은 절대).
# 보호 원칙 표의 make 타깃은 루트 Makefile에 있어야 한다(없으면 exit 2).
set -u
here=$(cd "$(dirname "$0")" && pwd)

root=""; mode="build"; arg=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "--root에 디렉터리가 필요하다" >&2; exit 2; }; root="$2"; shift 2 ;;
    --check) [ $# -ge 2 ] || { echo "--check에 브리프 파일이 필요하다" >&2; exit 2; }; mode="check"; arg="$2"; shift 2 ;;
    -*) echo "알 수 없는 옵션 $1" >&2; exit 2 ;;
    *) [ -z "$arg" ] || { echo "행은 하나만 준다" >&2; exit 2; }; arg="$1"; shift ;;
  esac
done
[ -n "$arg" ] || { echo "사용: brief.sh [--root <dir>] <행> | --check <브리프 파일>" >&2; exit 2; }
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "git 저장소 밖이다: --root <dir>로 프로젝트 루트를 준다" >&2; exit 2; }
fi
root=$(cd "$root" && pwd -P) || exit 2
md="$root/CLAUDE.md"
gmd="$HOME/.claude/CLAUDE.md"
TAB=$(printf '\t')

errs=""
err() { errs="$errs$1
"; }
die_if_errs() { [ -z "$errs" ] && return 0; printf '%s' "$errs" >&2; exit 2; }
cfg() { "$here/ap-config.sh" --root "$root" "$@"; }

# section <파일> <제목> [prefix]: "## 제목" 절 본문(앞뒤 빈 줄 제외)을 낸다. prefix면 "제목 …"도 받는다. 절이 없으면 1
section() {
  awk -v t="$2" -v pre="${3:-}" '
    /^# / || /^## / {
      if (insec) exit
      if (substr($0, 1, 3) == "## ") {
        h = substr($0, 4)
        if (h == t || (pre != "" && index(h, t " ") == 1)) { insec = 1; found = 1; next }
      }
    }
    insec { buf[++n] = $0 }
    END {
      if (!found) exit 1
      s = 1; while (s <= n && buf[s] ~ /^[ \t]*$/) s++
      e = n; while (e >= s && buf[e] ~ /^[ \t]*$/) e--
      for (i = s; i <= e; i++) print buf[i]
    }' "$1"
}

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
rel() { case "$1" in "$root"/*) printf '%s\n' "${1#"$root"/}" ;; *) printf '%s\n' "$1" ;; esac; }

# 보호 원칙 절
guard_title=$(cfg "보호 원칙") || err "CLAUDE.md ## autopilot의 보호 원칙 키가 없다"
guard=""
if [ ! -f "$md" ]; then
  err "$md 가 없다"
elif [ -n "$guard_title" ]; then
  if ! guard=$(section "$md" "$guard_title"); then
    err "보호 원칙 절 '## $guard_title'이 CLAUDE.md에 없다"
  elif [ -z "$guard" ]; then
    err "보호 원칙 절 '## $guard_title'이 비었다"
  fi
fi

# 전역 코드 형태
code_shape=""
if [ ! -f "$gmd" ]; then
  err "$gmd 가 없다(코드 형태 절의 출처)"
elif ! code_shape=$(section "$gmd" "코드 형태"); then
  err "$gmd 에 '## 코드 형태' 절이 없다"
elif [ -z "$code_shape" ]; then
  err "$gmd 의 '## 코드 형태' 절이 비었다"
fi

# 주의사항 파일(선택 키)
cautions_file=""
if cpath=$(cfg "주의사항" 2>/dev/null); then
  cautions_file="$root/$cpath"
  [ -f "$cautions_file" ] || err "주의사항 키의 파일 $cpath 가 없다"
fi
# cautions: 유효 줄을 "줄 번호<TAB>절<TAB>원문"으로, 표지가 틀린 줄은 "BAD<TAB>줄 번호"로 낸다
cautions() {
  awk '
    /^# / { inany = 0; next }
    /^## / { s = substr($0, 4); inany = 1; next }
    !inany || $0 ~ /^[ \t]*$/ { next }
    {
      i = index($0, "] ")
      if (substr($0, 1, 3) != "- [" || i == 0) { print "BAD\t" NR; next }
      m = substr($0, 4, i - 4); text = substr($0, i + 2)
      if (m != "유효" && m != "메인 전용" && m !~ /^만료\(.+\)$/) { print "BAD\t" NR; next }
      if (m == "유효") print NR "\t" s "\t" text
    }' "$cautions_file"
}
# load_cautions: cautions_ok에 유효 줄을 담는다. 표지 오류·유효 줄 없음은 err
load_cautions() {
  cautions_ok=""
  [ -n "$cautions_file" ] && [ -f "$cautions_file" ] || return 0
  local out n rest
  out=$(cautions)
  while IFS="$TAB" read -r n rest; do
    case "$n" in
      "") ;;
      BAD) err "주의사항 $(rel "$cautions_file"):$rest: 표지가 없거나 틀리다(- [유효] / - [메인 전용] / - [만료(<날짜>, <대체한 줄>)])" ;;
      *) cautions_ok="$cautions_ok$n$TAB$rest
" ;;
    esac
  done <<EOF
$out
EOF
  [ -n "$cautions_ok" ] || err "주의사항 $(rel "$cautions_file")에 유효 줄이 없다"
}

# guard_items: 보호 원칙에서 브리프에 꼭 있어야 하는 글머리 줄과 표 데이터 행을 "이름<TAB>찾을 글"로 낸다
guard_items() {
  printf '%s\n' "$guard" | awk '
    /^- / { t = substr($0, 3); n = index(t, ":"); print "보호 원칙: " (n ? substr(t, 1, n - 1) : t) "\t" t; next }
    /^\|/ {
      rows++
      if (rows <= 2) next
      c = $0; sub(/^\| */, "", c); n = index(c, "|"); c = substr(c, 1, n - 1); sub(/ +$/, "", c)
      k = index(c, ":"); print "보호 원칙 표: " (k ? substr(c, 1, k - 1) : c) "\t" $0
    }'
}

if [ "$mode" = "check" ]; then
  [ -f "$arg" ] || { echo "브리프 파일 $arg 가 없다" >&2; exit 2; }
  load_cautions
  die_if_errs
  miss=""
  while IFS="$TAB" read -r label text; do
    [ -n "$text" ] || continue
    grep -qF -e "$text" "$arg" || miss="$miss$label
"
  done <<EOF
$(guard_items)
EOF
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    grep -qF -e "$line" "$arg" || { miss="${miss}코드 형태(전역 CLAUDE.md)
"; break; }
  done <<EOF
$code_shape
EOF
  while IFS="$TAB" read -r n sec text; do
    [ -n "$text" ] || continue
    grep -qF -e "$text" "$arg" || miss="${miss}주의사항 $(rel "$cautions_file"):$n
"
  done <<EOF
$cautions_ok
EOF
  [ -z "$miss" ] && exit 0
  echo "브리프 $arg 에 빠진 것:" >&2
  printf '%s' "$miss" | sed 's/^/- /' >&2
  exit 2
fi

# 행 찾기: "- [ ] 행", "- [ ] **행", "| 행", "| **행" 다음이 공백·.·:·|·* 인 줄
row="$arg"
glob=$(cfg "계획 파일") || err "CLAUDE.md ## autopilot의 계획 파일 키가 없다"
plan_files=""
if [ -n "$glob" ]; then
  plan_files=$(cd "$root" && for f in $glob; do [ -f "$f" ] && printf '%s\n' "$f"; done)
  [ -n "$plan_files" ] || err "계획 파일 $glob 에 맞는 파일이 없다"
fi
hits=""
if [ -n "$plan_files" ]; then
  hits=$(cd "$root" && printf '%s\n' "$plan_files" | while IFS= read -r f; do
    awk -v id="$row" '
      function rowmatch(s,   c) {
        if (substr(s, 1, 3) == "- [" && substr(s, 5, 2) == "] ") s = substr(s, 7)
        else if (substr(s, 1, 2) == "| ") s = substr(s, 3)
        else return 0
        if (substr(s, 1, 2) == "**") s = substr(s, 3)
        if (index(s, id) != 1) return 0
        c = substr(s, length(id) + 1, 1)
        return c == "" || c == " " || c == "." || c == ":" || c == "|" || c == "*"
      }
      rowmatch($0) { print FILENAME "\t" FNR }' "$f"
  done)
fi
nhits=$(printf '%s' "$hits" | grep -c .)
plan_file=""; row_line=""
if [ -n "$plan_files" ]; then
  if [ "$nhits" -eq 0 ]; then
    err "행 $row 를 계획 파일($glob)에서 찾지 못했다"
  elif [ "$nhits" -gt 1 ]; then
    err "행 $row 가 여러 곳에 있다: $(printf '%s' "$hits" | tr '\t\n' ': ')"
  else
    plan_file=$(printf '%s' "$hits" | cut -f1); row_line=$(printf '%s' "$hits" | cut -f2)
  fi
fi
load_cautions

# 보호 원칙 표가 적은 make 타깃이 루트 Makefile에 있어야 한다
targets=$(printf '%s\n' "$guard" | grep '^|' | grep -o '`make [A-Za-z0-9_.-]*' | sed 's/^`make //' | sort -u)
for t in $targets; do
  if [ ! -f "$root/Makefile" ] || ! grep -q "^$t:" "$root/Makefile"; then
    err "보호 원칙 표의 \`make $t\`: 루트 Makefile에 그 타깃이 없다"
  fi
done
die_if_errs

row_text=$(sed -n "${row_line}p" "$root/$plan_file")
# 행 ID로 시작하는 ### 이하 제목 절
detail=$(awk -v id="$row" '
  /^#+ / {
    lv = index($0, " ") - 1
    if (cur && lv <= cur) cur = 0
    if (!cur && lv >= 3) {
      h = substr($0, lv + 2); c = substr(h, length(id) + 1, 1)
      if (index(h, id) == 1 && (c == "" || c == " " || c == "." || c == ":")) cur = lv
    }
  }
  cur { print }' "$root/$plan_file")
# 넘김 메모: "<행>로"(앞이 ID 글자가 아니고 뒤가 "부터"가 아닌 것), 행 줄 자신은 뺀다
handoff=$(cd "$root" && printf '%s\n' "$plan_files" | while IFS= read -r f; do
  awk -v id="$row" -v skipf="$plan_file" -v skipn="$row_line" '
    {
      t = id "로"; s = $0; off = 0; hit = 0
      while ((i = index(s, t)) > 0) {
        p = off + i; pre = p > 1 ? substr($0, p - 1, 1) : ""
        if (pre !~ /[A-Za-z0-9-]/ && substr(s, i + length(t), 6) != "부터") { hit = 1; break }
        s = substr(s, i + length(t)); off += i + length(t) - 1
      }
      if (hit && !(FILENAME == skipf && FNR == skipn)) print FILENAME ":" FNR ": " $0
    }' "$f"
done)
plan_dir=$(dirname "$root/$plan_file")
docs=$(printf '%s\n%s\n' "$row_text" "$detail" | grep -o '[A-Za-z0-9_./-]*\.md' | sort -u | while IFS= read -r p; do
  if [ -f "$root/$p" ]; then printf '%s\n' "$p"
  elif [ -f "$plan_dir/$p" ]; then rel "$(cd "$(dirname "$plan_dir/$p")" && pwd -P)/$(basename "$p")"
  fi
done | sort -u)
check_cmd=$(cfg "검사" 2>/dev/null)
check_sec=$(section "$md" "검사" prefix 2>/dev/null)

printf '<!-- brief.sh 행=%s 계획=%s -->\n' "$row" "$plan_file"
for f in "$md" "$gmd" ${cautions_file:+"$cautions_file"} "$root/$plan_file"; do
  printf '<!-- 출처: %s sha256:%s -->\n' "$(rel "$f")" "$(sha "$f")"
done
printf '# 작업 브리프: %s\n\n' "$row"
printf '목표: `%s`의 행 %s. 커밋·푸시·병합 금지. 끝나면 보고한다.\n\n' "$plan_file" "$row"
printf '## 행 (%s:%s)\n%s\n' "$plan_file" "$row_line" "$row_text"
[ -z "$detail" ] || printf '\n%s\n' "$detail"
printf '\n## 넘김 메모 (`%s로`)\n%s\n' "$row" "${handoff:-(없음)}"
printf '\n## 먼저 읽을 문서\n'
if [ -n "$docs" ]; then printf '%s\n' "$docs" | sed 's/^/- /'; else echo "(없음)"; fi
printf '\n## 보호 원칙 (CLAUDE.md `## %s`)\n%s\n' "$guard_title" "$guard"
printf '\n## 검사\n'
[ -z "$check_cmd" ] || printf -- '- 검사 명령: `%s`\n' "$check_cmd"
[ -z "$check_sec" ] || printf '%s\n' "$check_sec"
printf '\n## 코드 형태 (%s `## 코드 형태`)\n%s\n' "$gmd" "$code_shape"
if [ -n "$cautions_file" ]; then
  printf '\n## 주의사항 (%s, 표지 유효만)\n' "$(rel "$cautions_file")"
  printf '%s' "$cautions_ok" | awk -F '\t' '$2 != last { printf "\n### %s\n", $2; last = $2 } { print "- " substr($0, length($1) + length($2) + 3) }'
fi
