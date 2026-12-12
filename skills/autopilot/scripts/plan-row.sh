#!/bin/bash
# plan-row.sh: 계획 파일 글(표준 입력)에서 한 행의 블록을 다룬다. 행 줄을 읽는 규칙은 ap-status.sh와 같다:
#   "## 행" 절 안(없으면 파일 전체), 코드 펜스(```) 밖의 "- [ ] [보류-<종류>(<사유>) ]<ID> …" 줄. 블록 = 그 행 줄과 바로 아래 들여 쓴
#   하위 줄들(왜:·결정:·승인: 등, brief.sh와 같은 규칙).
#   plan-row.sh strip <행>     그 행의 블록을 뺀 글을 표준 출력에(PR 모드의 완료 기록: pr-row.sh가 행 브랜치에서, changeset.sh가 검수에서 쓴다)
#   plan-row.sh approval <행>  그 행 블록의 "승인:" 하위 줄을 낸다(사람·비용 인수 행의 사용자 승인. 에이전트는 쓰지 않는다)
# exit 0 됨  1 승인 줄 없음(approval)  3 그 행이 없다  2 쓰는 법 오류
main() {
set -u
[ $# -eq 2 ] || { echo "사용: plan-row.sh strip|approval <행> < 계획 파일" >&2; exit 2; }
cmd="$1"; row="$2"
case "$cmd" in strip|approval) ;; *) echo "plan-row: 알 수 없는 명령 $cmd" >&2; exit 2 ;; esac
[ -n "$row" ] || { echo "plan-row: 행이 비었다" >&2; exit 2; }
tmp=$(mktemp "${TMPDIR:-/tmp}/plan-row.XXXXXX") || exit 2
trap 'rm -f "$tmp"' EXIT
cat > "$tmp"
awk -v id="$row" -v cmd="$cmd" '
  NR == FNR { if ($0 ~ /^## 행( |$)/) sect = 1; next }
  FNR == 1 { insect = !sect; fence = 0; inblk = 0 }
  {
    line = $0
    if (inblk) {
      if (line ~ /^[ \t]+[^ \t]/) {
        if (cmd == "approval" && line ~ /^[ \t]+(- )?승인:/) { print line; ap = 1 }
        next
      }
      inblk = 0
    }
    if (line ~ /^```/) { fence = !fence; if (cmd == "strip") print line; next }
    if (!fence && line ~ /^## /) { if (sect) insect = (line ~ /^## 행( |$)/) }
    if (!fence && insect && line ~ /^- \[ \] /) {
      s = substr(line, 7)
      if (match(s, /^보류-[^ (]+(\([^)]*\))? /)) s = substr(s, RLENGTH + 1)
      split(s, w, " "); x = w[1]; gsub(/\*/, "", x); sub(/[:.]$/, "", x)
      if (x "" == id "") { found = 1; inblk = 1; next }
    }
    if (cmd == "strip") print line
  }
  END { if (!found) exit 3; if (cmd == "approval" && !ap) exit 1 }' "$tmp" "$tmp"
}

main "$@"; exit
