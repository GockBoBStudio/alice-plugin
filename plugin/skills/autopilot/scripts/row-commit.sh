#!/bin/bash
# row-commit.sh [--root <dir>] [--state-dir <dir>] <row> [--preview] [--exclude <path>]... [-m <subject>]
# In local and PR modes, stage changes in the recorded row worktree, warn about new out-of-scope paths relative to HEAD, then commit.
# Finish a staged merge from the target when MERGE_HEAD is a target commit. Reject other in-progress merges.
# --preview checks warnings using a temporary index. --exclude removes the given repository-relative path from staging, including directories.
# Excluded files stay on disk. Exit 0 on success or 2 for usage, state, staging or commit errors.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "row-commit: $*" >&2; exit 2; }
root=.; state_dir=""; row=""; msg=""; preview=0
exclude=(); paths=(.)
while [ $# -gt 0 ]; do
  case "$1" in --root|--state-dir|-m) [ -n "${2:-}" ] || die "$1 requires a value" ;; esac
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --state-dir) state_dir="$2"; shift 2 ;;
    --preview) preview=1; shift ;;
    --exclude)
      case "${2:-}" in ""|/*|..|../*|*/..|*/../*) die "--exclude requires a path relative to the repository root" ;; esac
      exclude+=("$2"); paths+=(":(exclude,literal)$2"); shift 2 ;;
    -m) msg="$2"; shift 2 ;;
    -*) die "Unknown option $1" ;;
    *) [ -z "$row" ] || die "Specify one row"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "A row is required"
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} get "$row" "$1"; }
wt=$(rs worktree) && branch=$(rs branch) || die "Row $row needs a recorded worktree and branch"
main_wt=$(git -C "$root" worktree list --porcelain | head -1 | cut -c10-)
[ -n "$main_wt" ] && [ "$wt" != "$main_wt" ] || die "Use the row worktree to commit"
pattern=$("$here/ap-config.sh" --root "$main_wt" branch) || exit 2
[ "$branch" = "${pattern//\{row\}/$row}" ] || die "The row branch name differs from the configuration"
git -C "$root" worktree list --porcelain | grep -Fxq "worktree $wt" || die "Worktree is not registered"
cd "$wt" || die "Could not enter the row worktree"
[ "$(git symbolic-ref -q --short HEAD)" = "$branch" ] || die "Expected to be on row branch $branch"
# In PR mode, finish only a staged merge from the target, left by pr-row.sh update when the commit hook declined it.
# In local mode, merge-row rolls back interrupted merges left by phase 2.
merging=0
if mh=$(git rev-parse -q --verify MERGE_HEAD); then
  [ "$("$here/ap-config.sh" --root "$main_wt" --optional "review env")" = github-pr ] || die "A merge is already in progress"
  t=$(git -C "$main_wt" symbolic-ref --short -q HEAD) || die "A merge is in progress and the target branch could not be identified"
  { git merge-base --is-ancestor "$mh" "refs/heads/$t" 2>/dev/null || git merge-base --is-ancestor "$mh" "refs/remotes/origin/$t" 2>/dev/null; } ||
    die "A merge is in progress and MERGE_HEAD is not a commit on target $t"
  [ -z "$(git diff --name-only --diff-filter=U)" ] || die "Merge conflicts remain"
  merging=1
fi
if [ "$preview" -eq 1 ]; then
  tmp=$(mktemp -d) || exit 2
  trap 'rm -rf "$tmp"' EXIT
  cp "$(git rev-parse --git-path index)" "$tmp/index" || exit 2
  export GIT_INDEX_FILE="$tmp/index"
fi
if [ "${#exclude[@]}" -gt 0 ]; then
  git --literal-pathspecs reset -q HEAD -- "${exclude[@]}" || exit 2
fi
git add -A -- "${paths[@]}" || exit 2
outside=$("$here/changeset.sh" --staged-new "$row") || exit 2
if [ -n "$outside" ]; then
  printf 'row-commit: Warning. New paths outside the row scope.\n%s\n' "$outside" >&2
fi
[ "$preview" -eq 0 ] || exit 0
# Run the pre-merge-commit hook first, since git commit skips it when completing a merge. merge-row.sh and pr-row.sh do likewise.
if [ "$merging" -eq 1 ] && git hook run -h 2>&1 | grep -q -e '--ignore-missing'; then
  git hook run --ignore-missing pre-merge-commit || exit 2
fi
git commit -m "${msg:-행 $row}" || exit 2
}

main "$@"; exit
