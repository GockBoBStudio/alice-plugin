#!/bin/bash
# plan-row.sh: 계획 파일 글(표준 입력)에서 한 행의 블록과 의존을 다룬다. 행 줄을 읽는 규칙은 ap-status.sh와 같다:
#   "## Rows" 절 안(없으면 파일 전체), 코드 펜스(```) 밖의 "- [ ] [hold-<종류>(<사유>) ]<ID> …" 줄. 블록 = 그 행 줄과 바로 아래 들여 쓴
#   하위 줄들(왜:·decision:·approved: 등, brief.sh와 같은 규칙).
#   plan-row.sh strip <행>     그 행의 블록을 뺀 글을 표준 출력에
#   plan-row.sh dropdep <행>   모든 행의 의존 목록에서 그 ID를 뺀다(비면 없음)
#   plan-row.sh record <행>    PR 완료 기록: 블록이 있으면 strip하고 모든 경우에 dropdep한다
#   plan-row.sh approval <행>  그 행 블록의 "approved:" 하위 줄을 낸다(사람·비용 인수 행의 사용자 승인. 에이전트는 쓰지 않는다)
# exit 0 됨  1 승인 줄 없음(approval)  3 그 행이 없다(strip·approval)  2 쓰는 법 오류
main() {
set -u
[ $# -eq 2 ] || { echo "사용: plan-row.sh strip|dropdep|record|approval <행> < 계획 파일" >&2; exit 2; }
cmd="$1"; row="$2"
case "$cmd" in strip|dropdep|record|approval) ;; *) echo "plan-row: 알 수 없는 명령 $cmd" >&2; exit 2 ;; esac
[ -n "$row" ] || { echo "plan-row: 행이 비었다" >&2; exit 2; }
tmp=$(mktemp "${TMPDIR:-/tmp}/plan-row.XXXXXX") || exit 2
trap 'rm -f "$tmp"' EXIT
cat > "$tmp" || exit 2
# 마지막 줄에 줄바꿈이 없으면 그대로 둔다.
newlines=$(wc -l < "$tmp") || exit 2
awk -v newlines="$newlines" -v id="$row" -v cmd="$cmd" '
  function dropdep(line, self,    mark,i,j,rest,n,d,k,left,removed,seen) {
    mark = " — depends: "
    i = index(line, mark)
    if (!i) return line
    i += length(mark)
    rest = substr(line, i)
    j = index(rest, " — ")
    if (!j) return line
    n = split(substr(rest, 1, j-1), d, ",")
    for (k = 1; k <= n; k++) {
      gsub(/^[ \t]+|[ \t]+$/, "", d[k])
      if (d[k] !~ /^[A-Za-z0-9]+([.-][A-Za-z0-9]+)*$/ || seen[d[k]]++ || d[k] "" == self "") return line
      if (d[k] "" == id "") removed = 1
      else left = left (length(left) ? ", " : "") d[k]
    }
    if (!removed) return line
    return substr(line, 1, i-1) (length(left) ? left : "none") substr(rest, j)
  }
  NR == FNR { if ($0 ~ /^## Rows( |$)/) sect = 1; next }
  FNR == 1 { insect = !sect; fence = 0; inblk = 0 }
  {
    if (FNR > newlines + 0) ORS = ""
    line = $0
    if (inblk) {
      if (line ~ /^[ \t]+[^ \t]/) {
        if (cmd == "approval" && line ~ /^[ \t]+(- )?approved:/) { print line; ap = 1 }
        next
      }
      inblk = 0
    }
    if (line ~ /^```/) { fence = !fence; if (cmd != "approval") print line; next }
    if (!fence && line ~ /^## /) { if (sect) insect = (line ~ /^## Rows( |$)/) }
    if (!fence && insect && line ~ /^- \[ \] /) {
      s = substr(line, 7)
      if (match(s, /^hold-(decision|blocked)(\([^)]*\))? /)) s = substr(s, RLENGTH + 1)
      split(s, w, " "); x = w[1]; gsub(/\*/, "", x); sub(/[:.]$/, "", x)
      if (cmd != "dropdep" && x "" == id "") { found = 1; inblk = 1; next }
      if ((cmd == "record" || cmd == "dropdep") && x ~ /^[A-Za-z0-9]+([.-][A-Za-z0-9]+)*$/) line = dropdep(line, x)
    }
    if (cmd != "approval") print line
  }
  END { if (!found && (cmd == "strip" || cmd == "approval")) exit 3; if (cmd == "approval" && !ap) exit 1 }' "$tmp" "$tmp"
}

main "$@"; exit
