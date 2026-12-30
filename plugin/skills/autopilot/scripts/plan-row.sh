#!/bin/bash
# plan-row.sh operates on a plan row's block and dependency references from stdin, using the same row syntax as ap-status.sh.
#   Look in the "## Rows" section (or the whole file if absent), outside fenced code, for "- [ ] [hold-<kind>(<reason>) ]<ID> …".
#   The block includes the row and its indented metadata (why, decision, approved, etc.), as in brief.sh.
#   plan-row.sh show <row> prints the open row, its indented metadata and detail sections.
#   plan-row.sh strip <row> prints the plan with that row block removed.
#   plan-row.sh dropdep <row> removes that ID from every dependency list. Empty lists become "none".
#   plan-row.sh record <row> checks the row and drops open dependencies. Exit 4 means delete the finished plan.
#   plan-row.sh roadmap <path> checks the matching roadmap item. Use "-" to list open links.
#   plan-row.sh roadmap --items lists all items as checkbox, normalized plan path and title (TSV).
#   plan-row.sh approval <row> prints the "approved:" line for the human or cost acceptance. Only users write that line.
# Exit 0 on success, 1 for no approval line, 3 for a missing row (show, strip or approval), or 2 for invalid usage.
main() {
set -u
[ $# -eq 2 ] || { echo "Usage: plan-row.sh show|strip|dropdep|record|roadmap|approval <row> < plan-file" >&2; exit 2; }
cmd="$1"; row="$2"
case "$cmd" in show|strip|dropdep|record|roadmap|approval) ;; *) echo "plan-row: Unknown command $cmd" >&2; exit 2 ;; esac
[ -n "$row" ] || { echo "plan-row: Row ID is empty" >&2; exit 2; }
tmp=$(mktemp "${TMPDIR:-/tmp}/plan-row.XXXXXX") || exit 2
trap 'rm -f "$tmp"' EXIT
cat > "$tmp" || exit 2
# Preserve an unterminated final line.
newlines=$(wc -l < "$tmp") || exit 2
awk -v newlines="$newlines" -v id="$row" -v cmd="$cmd" '
  BEGIN { list_roadmap = cmd == "roadmap" && (id == "-" || id == "--items") }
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
        if (cmd == "show") print line
        if (cmd == "approval" && line ~ /^[ \t]+(- )?approved:/) { print line; ap = 1 }
        next
      }
      inblk = 0
    }
    if (line ~ /^```/) { fence = !fence; if (cmd != "approval" && cmd != "show" && !list_roadmap) print line; next }
    if (cmd == "roadmap") {
      if (!fence && match(line, /^- \[[ x]\] .* — plan:/) && (id == "--items" || substr(line, 4, 1) == " ")) {
        path = substr(line, RLENGTH + 1); sub(/^ */, "", path); sub(/[[:space:]]+$/, "", path)
        if (!index(path, "/")) path = "docs/autopilot/" path
        if (id == "--items") print substr(line, 4, 1) "\t" path "\t" substr(line, 7, RLENGTH - 6 - length(" — plan:"))
        else if (id == "-") print path
        else if (path == id) sub(/^- \[ \]/, "- [x]", line)
      }
      if (!list_roadmap) print line
      next
    }
    if (!fence && line ~ /^## /) { if (sect) insect = (line ~ /^## Rows( |$)/) }
    if (!fence && insect && line ~ /^- \[ \] /) {
      s = substr(line, 7)
      if (match(s, /^hold-(decision|blocked)(\([^)]*\))? /)) s = substr(s, RLENGTH + 1)
      split(s, w, " "); x = w[1]; gsub(/\*/, "", x); sub(/[:.]$/, "", x)
      if (cmd != "dropdep" && x "" == id "") {
        found = 1
        if (cmd == "show") print line
        if (cmd != "record") { inblk = 1; next }
        sub(/^- \[ \]/, "- [x]", line)
        print line; next
      }
      openrows++
      if ((cmd == "record" || cmd == "dropdep") && x ~ /^[A-Za-z0-9]+([.-][A-Za-z0-9]+)*$/) line = dropdep(line, x)
    }
    if (cmd != "approval" && cmd != "show") print line
  }
  END { if (cmd == "record" && found && !openrows) exit 4; if (!found && (cmd == "show" || cmd == "strip" || cmd == "approval")) exit 3; if (cmd == "approval" && !ap) exit 1 }' "$tmp" "$tmp" || return $?
if [ "$cmd" = show ]; then
  . "$(dirname "$0")/plan-detail.bash"
  plan_detail "$row" < "$tmp"
fi
}

main "$@"; exit
