#!/bin/bash
# light.sh [branch|A..B|A...B|PR number] prints the resolved diff range and check result.
# Exit 0 for passing or skipped checks, 1 for a check failure, 2 for an input or execution error, or 10 for a missing prerequisite.
main() {
set -u
here=$(cd "$(dirname "$0")/../autopilot/scripts" && pwd) || exit 2
die() { echo "light: $*" >&2; exit 2; }
commit() { git rev-parse --verify --quiet --end-of-options "$1^{commit}"; }
[ "$#" -le 1 ] || die "Specify one review target"
cd "$(git rev-parse --show-toplevel)" || exit 2
arg=${1:-HEAD}
direct=0
if [[ "$arg" =~ ^[0-9]+$ ]]; then
  remote=$(git remote get-url origin) || die "No origin remote"
  case "$remote" in
    https://*|ssh://*) repo=${remote#*://}; repo=${repo#*@} ;;
    git@*:*) repo=${remote#git@}; repo=${repo/:/\/} ;;
    *) die "Could not identify the GitHub repository for origin" ;;
  esac
  repo=${repo%.git}
  [[ "$repo" =~ ^[a-zA-Z0-9.-]+/[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]] || die "Invalid origin URL"
  pr=$(gh pr view "$arg" --repo "$repo" --json baseRefOid,headRefOid) || die "Could not read the PR"
  base=$(jq -er '.baseRefOid' <<< "$pr") || exit 2
  tip=$(jq -er '.headRefOid' <<< "$pr") || exit 2
  for oid in "$base" "$tip"; do
    [[ "$oid" =~ ^[0-9a-f]{40}$ ]] || die "Invalid PR commit ID"
    commit "$oid" >/dev/null || git fetch -q --no-tags --no-write-fetch-head --refmap= origin "$oid" 2>/dev/null || die "Could not fetch the PR commit"
  done
else
  case "$arg" in
    *...*) target=${arg%%...*}; end=${arg#*...} ;;
    *..*) target=${arg%%..*}; end=${arg#*..}; direct=1 ;;
    *)
      target=$(git symbolic-ref -q refs/remotes/origin/HEAD) ||
        target=$(git rev-parse --verify --symbolic-full-name refs/heads/main 2>/dev/null) || target=refs/heads/master
      end=$arg
      if [ "$#" -gt 0 ] && git show-ref --verify -q "refs/heads/$arg"; then end=refs/heads/$arg; fi ;;
  esac
  [ -n "$target" ] && [ -n "$end" ] || die "Specify both ends of the range"
  base=$(commit "$target") || die "Base commit not found. Specify the range as A..B"
  tip=$(commit "$end") || die "Head commit not found"
fi
start=$base
[ "$direct" = 1 ] || start=$(git merge-base "$base" "$tip") || die "No common ancestor"
echo "base=$base"
echo "git diff $start $tip --"
git diff --quiet "$start" "$tip" --; rc=$?
[ "$rc" = 1 ] || die "No changes or could not read the diff"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/alice-light.XXXXXX") || exit 2
trap 'rm -rf "$tmp"' EXIT
cfg() { "$here/ap-config.sh" --root "$tmp" --optional "$1"; }
cmd=""
if git cat-file -e "$base:CLAUDE.md" 2>/dev/null; then
  git show "$base:CLAUDE.md" > "$tmp/CLAUDE.md" || exit 2
  if grep -Eq $'^## autopilot\r?$' "$tmp/CLAUDE.md"; then
    cmd=$(cfg check) || exit 2
  fi
fi
if [ -z "$cmd" ]; then echo "No check configured. Skipping."; exit 0; fi
limit=$(cfg "time limit") || exit 2
git clone -q --shared --no-checkout . "$tmp/tree" && git -C "$tmp/tree" checkout -q --detach "$tip" || exit 2
(cd "$tmp/tree" && "$here/ap-run.sh" --out "$tmp/run" "${limit:-7200}" -- bash -c "$cmd") >/dev/null
rc=$?
[ -f "$tmp/run/exit" ] || die "Could not run the check"
echo "Check exit=$rc"
. "$here/gate-lib.bash"
marker=$(gate_marker "$tmp/run/output")
if [ -n "$marker" ]; then echo "Check prerequisite missing"; exit 10; fi
[ "$rc" = 0 ] || exit 1
}

main "$@"; exit
