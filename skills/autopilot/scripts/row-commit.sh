#!/bin/bash
# row-commit.sh [--root <dir>] [--state-dir <dir>] <행> [--preview] [--exclude <경로>]... [-m <제목>]
# 로컬·PR 공통. 기록된 행 worktree의 변경을 모두 스테이징하고 HEAD 대비 영역 밖 새 경로를 경고한 뒤 커밋한다.
# 대상 반영 병합(MERGE_HEAD가 대상의 커밋)이 스테이징돼 있으면 그 병합을 이 커밋으로 끝낸다(그 밖의 병합 중이면 거부).
# --preview는 임시 인덱스로 경고만 확인한다. --exclude는 루트 기준 경로(디렉터리 포함)를 이미 staged여도 뺀다.
# 제외한 작업 파일은 지우지 않는다. exit 0 성공, 2 쓰는 법·상태·스테이징·커밋 오류.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "row-commit: $*" >&2; exit 2; }
root=.; state_dir=""; row=""; msg=""; preview=0
exclude=(); paths=(.)
while [ $# -gt 0 ]; do
  case "$1" in --root|--state-dir|-m) [ -n "${2:-}" ] || die "$1 값이 필요하다" ;; esac
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --state-dir) state_dir="$2"; shift 2 ;;
    --preview) preview=1; shift ;;
    --exclude)
      case "${2:-}" in ""|/*|..|../*|*/..|*/../*) die "--exclude에는 저장소 안의 상대 경로를 준다" ;; esac
      exclude+=("$2"); paths+=(":(exclude,literal)$2"); shift 2 ;;
    -m) msg="$2"; shift 2 ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) [ -z "$row" ] || die "행은 하나만 준다"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "행이 필요하다"
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} get "$row" "$1"; }
wt=$(rs worktree) && branch=$(rs branch) || die "행 $row 의 worktree·브랜치 기록이 필요하다"
main_wt=$(git -C "$root" worktree list --porcelain | head -1 | cut -c10-)
[ -n "$main_wt" ] && [ "$wt" != "$main_wt" ] || die "본 worktree에서는 커밋하지 않는다"
pattern=$("$here/ap-config.sh" --root "$main_wt" branch) || exit 2
[ "$branch" = "${pattern//\{row\}/$row}" ] || die "행 브랜치 이름이 설정과 다르다"
git -C "$root" worktree list --porcelain | grep -Fxq "worktree $wt" || die "등록된 worktree가 아니다"
cd "$wt" || die "행 worktree로 갈 수 없다"
[ "$(git symbolic-ref -q --short HEAD)" = "$branch" ] || die "행 브랜치 $branch 에 서 있지 않다"
# 병합 중이면 PR 모드의 대상 반영 병합(pr-row.sh update가 커밋 hook 거부로 스테이징해 둔 것)만 이 커밋으로 끝낸다.
#   로컬 모드의 병합 중(merge-row.sh ②가 멈추며 남긴 것)은 merge-row가 되돌린다
merging=0
if mh=$(git rev-parse -q --verify MERGE_HEAD); then
  [ "$("$here/ap-config.sh" --root "$main_wt" --optional "review env")" = github-pr ] || die "병합 중이다"
  t=$(git -C "$main_wt" symbolic-ref --short -q HEAD) || die "병합 중이다(대상 브랜치를 알 수 없다)"
  { git merge-base --is-ancestor "$mh" "refs/heads/$t" 2>/dev/null || git merge-base --is-ancestor "$mh" "refs/remotes/origin/$t" 2>/dev/null; } ||
    die "병합 중이다(MERGE_HEAD가 대상 $t 의 커밋이 아니다)"
  [ -z "$(git diff --name-only --diff-filter=U)" ] || die "병합 충돌이 남아 있다"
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
  printf 'row-commit: 경고 — 영역 밖 새 경로\n%s\n' "$outside" >&2
fi
[ "$preview" -eq 0 ] || exit 0
# 병합을 끝내는 git commit은 pre-merge-commit hook을 부르지 않는다: 먼저 부른다(merge-row.sh·pr-row.sh와 같다)
if [ "$merging" -eq 1 ] && git hook run -h 2>&1 | grep -q -e '--ignore-missing'; then
  git hook run --ignore-missing pre-merge-commit || exit 2
fi
git commit -m "${msg:-행 $row}" || exit 2
}

main "$@"; exit
