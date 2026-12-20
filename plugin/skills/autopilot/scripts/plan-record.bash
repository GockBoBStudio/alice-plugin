# Apply completion from a clean snapshot, including when a legacy status command stripped the row.
. "$here/glob-lib.bash"
roadmap=docs/autopilot/roadmap.md
tree_plans() (
  set -o pipefail
  git -c core.quotepath=off ls-tree -r --name-only "$1" | gfilter match "$2"
)
record_plans() {
  local tree=$1 glob=$2 row=$3 tmp=$4 f rc finished="" plans
  plans=$(tree_plans "$tree" "$glob") || return 1
  while IFS= read -r f; do
    [ -n "$f" ] && [ "$f" != "$roadmap" ] || continue
    [ ! -L "$f" ] || return 1
    git show "$tree:$f" > "$tmp.base" || return 1
    rc=0
    "$here/plan-row.sh" record "$row" < "$tmp.base" > "$tmp" || rc=$?
    case "$rc" in
      0)
        cmp -s "$tmp.base" "$tmp" && continue
        changed+=("$f")
        cat "$tmp" > "$f" || return 1 ;;
      4)
        finished=$f
        changed+=("$f")
        rm -f -- "$f" || return 1 ;;
      *) return 1 ;;
    esac
  done <<< "$plans"
  if [ -n "$finished" ] && git ls-files --error-unmatch -- "$roadmap" >/dev/null 2>&1; then
    [ ! -L "$roadmap" ] && [ -z "$(git ls-files -u -- "$roadmap")" ] || return 1
    "$here/plan-row.sh" roadmap "$finished" < "$roadmap" > "$tmp" || return 1
    if ! cmp -s "$tmp" "$roadmap"; then
      changed+=("$roadmap")
      cat "$tmp" > "$roadmap" || return 1
    fi
  fi
  return 0
}
