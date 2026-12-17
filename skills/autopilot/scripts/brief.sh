#!/bin/bash
# brief.sh: 실행자 브리프를 출처에서 조립하고, 이미 있는 브리프의 완전성을 본다.
#   brief.sh [--root <dir>] <행>            브리프를 stdout에 낸다. 출처가 없거나 비면 exit 2와 무엇이 없는지
#   brief.sh [--root <dir>] --check <파일>  보호 원칙의 줄·표 행, 유효 주의사항, 일하는 법이 모두 들어 있는지 본다.
#                                           빠지면 exit 2와 누락 목록
# 출처: 프로젝트 CLAUDE.md의 "guardrails" 키가 가리키는 절,
#       "cautions" 키 파일의 유효 줄 전부(절마다 ### 제목으로), "plan files" 키의 행 줄과 그 아래 들여 쓴 하위 줄(왜·인계·결정)과
#       그 행 ID 제목 절, 행이 가리키는 문서 경로, "executor tests"·"baseline tests" 키(시험 절). 전체 검사("check"·"full check")는 메인 몫이라 싣지 않는다.
#       고정 절 "일하는 법"(설계 순서·의도 검사·경계·영역·주석·보고)은 이 파일의 work_rules가 정본이다.
#       "작업 절차" 절은 skills/work/executor.md(작업 스킬의 실행자 몫), "원칙" 절은 skills/work/principles.tsv에서 행의
#       "kind:" 값(없으면 기본)과 "공통" 묶음의 원칙 파일 본문(머리 제외). 이 파일들도 출처다.
# 머리: "<!-- brief.sh 행=<행> 계획=<계획 파일> -->"과 출처 파일마다 "<!-- 출처: <경로> sha256:<값> -->"(경로는 루트 기준, 루트 밖은 절대).
#       brief.sh 자신도 출처다.
# 보호 원칙 표의 make 타깃은 루트 Makefile에 있어야 한다(없으면 exit 2).
main() {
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
TAB=$(printf '\t')

errs=""
err() { errs="$errs$1
"; }
die_if_errs() { [ -z "$errs" ] && return 0; printf '%s' "$errs" >&2; exit 2; }
cfg() { "$here/ap-config.sh" --root "$root" "$@"; }
work_dir=$(cd "$here/../../work" 2>/dev/null && pwd -P) || work_dir="$here/../../work"
executor_md="$work_dir/executor.md"; principles_tsv="$work_dir/principles.tsv"
[ -f "$executor_md" ] || err "작업 절차 $executor_md 가 없다(플러그인 설치가 깨졌다)"
[ -f "$principles_tsv" ] || err "원칙 표 $principles_tsv 가 없다(플러그인 설치가 깨졌다)"
# bundle <종류>: 실을 원칙 이름을 줄마다(공통 먼저, 중복 없이). 표에 없는 종류는 기본
bundle() {
  awk -F '\t' -v k="$1" '
    /^#/ || NF < 2 { next }
    { m[$1] = $2 }
    END {
      if (!(k in m)) k = "기본"
      n = split(m["공통"] "," m[k], a, ",")
      for (i = 1; i <= n; i++) if (a[i] != "" && !seen[a[i]]++) print a[i]
    }' "$principles_tsv"
}

# section <파일> <제목> [prefix]: "## 제목" 절 본문(앞뒤 빈 줄 제외)을 낸다. prefix면 "제목 …"도 받는다. 절이 없으면 1
section() {
  awk -v t="$2" -v pre="${3:-}" '
    { sub(/\r$/, "") }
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

sha() { "$here/sha256.sh" "$1"; }
rel() { case "$1" in "$root"/*) printf '%s\n' "${1#"$root"/}" ;; *) printf '%s\n' "$1" ;; esac; }

# 보호 원칙 절
guard_title=$(cfg "guardrails") || err "CLAUDE.md ## autopilot의 guardrails 키가 없다"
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

# 주의사항 파일(선택 키)
cautions_file=""
if cpath=$(cfg "cautions" 2>/dev/null); then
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

# work_rules: 모든 브리프에 싣는 고정 절 "일하는 법"의 줄(--check가 줄마다 본다)
work_rules() {
  cat <<'EOF'
- Design: Start with the row goal and acceptance criteria. Find equivalent mechanisms (schema languages, renderers, checkers and execution paths) across the codebase. Design the simplest unified end state before implementing.
- Intent checks: Interfaces may change while intent checks pass. On failure fix the code. Never change checks or exception markers. If a check blocks a correct change, stop before implementing that part. Report a proposed check diff, revised intent statement, rationale and recommendation.
- Scope: Report out-of-row work for handoff. For ambiguous choices proceed with the default and flag it in the report.
- Area: Never edit outside the row "area:". Report any necessary exceptions without making them.
- Never commit, push or merge. Leave changes in the working tree.
- Keep limitations and follow-ups in the report and out of comments.
- Report: changed files, decisions with proposed tiers (T1, T2 or T3 each), remaining work and reasons, tests and results, pending decisions and options.
EOF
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
  while IFS="$TAB" read -r n sec text; do
    [ -n "$text" ] || continue
    grep -qF -e "$text" "$arg" || miss="${miss}주의사항 $(rel "$cautions_file"):$n
"
  done <<EOF
$cautions_ok
EOF
  while IFS= read -r line; do
    l="${line#- }"; grep -qF -e "$line" "$arg" || miss="${miss}일하는 법: ${l%%:*}
"
  done <<EOF
$(work_rules)
EOF
  grep -qxF "## Work procedure" "$arg" || miss="${miss}작업 절차 절
"
  grep -qE "^## Principles" "$arg" || miss="${miss}원칙 절
"
  [ -z "$miss" ] && exit 0
  echo "브리프 $arg 에 빠진 것:" >&2
  printf '%s' "$miss" | sed 's/^/- /' >&2
  exit 2
fi

# 행 찾기: "- [ ] 행", "- [ ] **행"(체크리스트 행, 보류 접두 포함), "| 행", "| **행"(표 행) 다음이 공백·.·:·|·* 인 줄.
#   같은 ID의 체크리스트 행이 어느 계획 파일에든 있으면 표 행은 후보에서 뺀다(설명용 표의 첫 칸이 우연히 행 ID로 시작해도 잡히지 않게).
#   표 행은 체크리스트 행이 없을 때만 쓴다(표 형식 계획). 줄은 ap-status.sh·plan-row.sh와 같이 "## Rows" 절 안(절이 없으면 파일 전체),
#   코드 펜스(```) 밖에서만 찾는다(설명·예시 블록의 줄은 행이 아니다).
row="$arg"
glob=$(cfg "plan files") || err "CLAUDE.md ## autopilot의 plan files 키가 없다"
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
        if (substr(s, 1, 3) == "- [" && substr(s, 5, 2) == "] ") {
          kind = "c"; s = substr(s, 7)
          if (match(s, /^hold-(decision|blocked)(\([^)]*\))? /)) s = substr(s, RLENGTH + 1)
        }
        else if (substr(s, 1, 2) == "| ") { kind = "t"; s = substr(s, 3) }
        else return 0
        if (substr(s, 1, 2) == "**") s = substr(s, 3)
        if (index(s, id) != 1) return 0
        c = substr(s, length(id) + 1, 1)
        return c == "" || c == " " || c == "." || c == ":" || c == "|" || c == "*"
      }
      NR == FNR { if ($0 ~ /^## Rows( |$)/) sect = 1; next }
      FNR == 1 { insect = !sect; fence = 0 }
      /^```/ { fence = !fence; next }
      !fence && /^## / { if (sect) insect = ($0 ~ /^## Rows( |$)/); next }
      !fence && insect && rowmatch($0) { print FILENAME "\t" FNR "\t" kind }' "$f" "$f"
  done)
  if printf '%s\n' "$hits" | awk -F'\t' '$3 == "c" { f = 1 } END { exit !f }'; then
    hits=$(printf '%s\n' "$hits" | awk -F'\t' -v OFS='\t' '$3 == "c" { print $1, $2 }')
  else
    hits=$(printf '%s\n' "$hits" | awk -F'\t' -v OFS='\t' 'NF { print $1, $2 }')
  fi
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
# 원칙 묶음: 행 줄의 "kind: <값>"(없으면 기본)
kind=$(awk -v n="$row_line" 'NR == n' "$root/$plan_file" 2>/dev/null | grep -o 'kind: *[^ ,—|*]*' | head -1 | sed 's/^kind: *//')
[ -n "$kind" ] || kind="기본"
principle_files=""
if [ -f "$principles_tsv" ]; then
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -f "$work_dir/principles/$p.md" ]; then principle_files="$principle_files$work_dir/principles/$p.md
"
    else err "원칙 표의 $p: $work_dir/principles/$p.md 가 없다"; fi
  done <<EOF
$(bundle "$kind")
EOF
fi
die_if_errs

# 행 줄과 그 아래 들여 쓴 하위 줄(왜·인계·결정): 들여 쓰지 않은 줄이 나오면 끝
row_text=$(awk -v n="$row_line" 'NR == n { print; on = 1; next } on && /^[ \t]+[^ \t]/ { print; next } on { exit }' "$root/$plan_file")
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
plan_dir=$(dirname "$root/$plan_file")
docs=$(printf '%s\n%s\n' "$row_text" "$detail" | grep -o '[A-Za-z0-9_./-]*\.md' | sort -u | while IFS= read -r p; do
  if [ -f "$root/$p" ]; then printf '%s\n' "$p"
  elif [ -f "$plan_dir/$p" ]; then rel "$(cd "$(dirname "$plan_dir/$p")" && pwd -P)/$(basename "$p")"
  fi
done | sort -u)
exec_tests=$(cfg --optional "executor tests") || exit 2
base_tests=$(cfg --optional "baseline tests") || exit 2
# cmd_list <;로 나눈 명령>: `명령`, `명령` 꼴 한 줄
cmd_list() { printf '%s' "$1" | tr ';' '\n' | sed -e 's/^ *//' -e 's/ *$//' -e '/^$/d' -e 's/.*/`&`/' | paste -sd ',' - | sed 's/,/, /g'; }

printf '<!-- brief.sh 행=%s 계획=%s -->\n' "$row" "$plan_file"
printf '<!-- 출처: %s sha256:%s -->\n' "$(rel "$here/brief.sh")" "$(sha "$here/brief.sh")"
for f in "$md" ${cautions_file:+"$cautions_file"} "$root/$plan_file" "$executor_md" "$principles_tsv"; do
  printf '<!-- 출처: %s sha256:%s -->\n' "$(rel "$f")" "$(sha "$f")"
done
while IFS= read -r f; do
  [ -n "$f" ] && printf '<!-- 출처: %s sha256:%s -->\n' "$(rel "$f")" "$(sha "$f")"
done <<EOF
$principle_files
EOF
printf '# Work brief for %s\n\n' "$row"
printf 'Complete the task in `%s`, row %s. Never commit, push or merge. Report when finished.\n\n' "$plan_file" "$row"
printf '## Rows (%s:%s)\n%s\n' "$plan_file" "$row_line" "$row_text"
[ -z "$detail" ] || printf '\n%s\n' "$detail"
printf '\n## Read first\n'
if [ -n "$docs" ]; then printf '%s\n' "$docs" | sed 's/^/- /'; else echo "(none)"; fi
printf '\n## Guardrails (CLAUDE.md `## %s`)\n%s\n' "$guard_title" "$guard"
printf '\n## Tests\n'
if [ -n "$exec_tests" ]; then
  printf -- '- Allowed test commands (`executor tests`): %s. Run these only for changed packages or files. Run row acceptance and report results.\n' "$(cmd_list "$exec_tests")"
else
  printf -- '- Run only tests for changed packages or files and the row acceptance command.\n'
fi
[ -z "$base_tests" ] || printf -- '- Always run before finishing regardless of changed packages (`baseline tests`): %s.\n' "$(cmd_list "$base_tests")"
[ -z "$exec_tests$base_tests" ] || printf -- '- Run the listed tests exactly as written, without leading `cd` or `&&`, pipes or redirections. Executor permissions allow only these forms. Sandboxed executors can run only these commands outside the sandbox for port and browser tests.\n'
printf -- '- Do not run full checks. The main agent runs them one at a time.\n'
printf '\n## Working rules\n'
work_rules
printf '\n## Work procedure\n'
cat "$executor_md"
printf '\n## Principles (kind: %s)\n' "$kind"
printf 'Earlier sections take precedence in case of conflict.\n'
while IFS= read -r f; do
  [ -n "$f" ] || continue
  printf '\n'
  awk 'NR == 1 && /^---$/ { fm = 1; next } fm && /^---$/ { fm = 0; next } fm { next } { sub(/^# /, "### ") } { print }' "$f" | sed '/./,$!d'
done <<EOF
$principle_files
EOF
if [ -n "$cautions_file" ]; then
  printf '\n## Cautions (%s, active entries only)\n' "$(rel "$cautions_file")"
  printf '%s' "$cautions_ok" | awk -F '\t' '$2 != last { printf "\n### %s\n", $2; last = $2 } { print "- " substr($0, length($1) + length($2) + 3) }'
fi
}

main "$@"; exit
