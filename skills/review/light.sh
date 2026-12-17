#!/bin/bash
# light.sh [브랜치|A..B|A...B|PR번호] — 확정한 diff 범위와 검사 결과만 출력한다.
# exit 0 통과·생략, 1 검사 실패, 2 자료·실행 오류, 10 전제 없음
main() {
set -u
here=$(cd "$(dirname "$0")/../autopilot/scripts" && pwd) || exit 2
die() { echo "light: $*" >&2; exit 2; }
commit() { git rev-parse --verify --quiet --end-of-options "$1^{commit}"; }
[ "$#" -le 1 ] || die "검수 대상은 하나만 준다"
cd "$(git rev-parse --show-toplevel)" || exit 2
arg=${1:-HEAD}
direct=0
if [[ "$arg" =~ ^[0-9]+$ ]]; then
  remote=$(git remote get-url origin) || die "origin이 없다"
  case "$remote" in
    https://*|ssh://*) repo=${remote#*://}; repo=${repo#*@} ;;
    git@*:*) repo=${remote#git@}; repo=${repo/:/\/} ;;
    *) die "origin의 GitHub 저장소를 확인할 수 없다" ;;
  esac
  repo=${repo%.git}
  [[ "$repo" =~ ^[a-zA-Z0-9.-]+/[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]] || die "origin 주소 형식 오류"
  pr=$(gh pr view "$arg" --repo "$repo" --json baseRefOid,headRefOid) || die "PR을 읽지 못했다"
  base=$(jq -er '.baseRefOid' <<< "$pr") || exit 2
  tip=$(jq -er '.headRefOid' <<< "$pr") || exit 2
  for oid in "$base" "$tip"; do
    [[ "$oid" =~ ^[0-9a-f]{40}$ ]] || die "PR 커밋 형식 오류"
    commit "$oid" >/dev/null || git fetch -q --no-tags --no-write-fetch-head --refmap= origin "$oid" 2>/dev/null || die "PR 커밋을 받지 못했다"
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
  [ -n "$target" ] && [ -n "$end" ] || die "범위 양쪽을 지정한다"
  base=$(commit "$target") || die "대상이 없다. A..B로 범위를 지정한다"
  tip=$(commit "$end") || die "끝 커밋이 없다"
fi
start=$base
[ "$direct" = 1 ] || start=$(git merge-base "$base" "$tip") || die "공통 조상이 없다"
echo "base=$base"
echo "git diff $start $tip --"
git diff --quiet "$start" "$tip" --; rc=$?
[ "$rc" = 1 ] || die "변경이 없거나 diff를 읽지 못했다"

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
if [ -z "$cmd" ]; then echo "검사 설정 없음 — 건너뜀"; exit 0; fi
limit=$(cfg "time limit") || exit 2
git clone -q --shared --no-checkout . "$tmp/tree" && git -C "$tmp/tree" checkout -q --detach "$tip" || exit 2
(cd "$tmp/tree" && "$here/ap-run.sh" --out "$tmp/run" "${limit:-7200}" -- bash -c "$cmd") >/dev/null
rc=$?
[ -f "$tmp/run/exit" ] || die "검사를 실행하지 못했다"
echo "검사 exit=$rc"
. "$here/gate-lib.bash"
marker=$(gate_marker "$tmp/run/output")
if [ -n "$marker" ]; then echo "검사 전제 없음"; exit 10; fi
[ "$rc" = 0 ] || exit 1
}

main "$@"; exit
