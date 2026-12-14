#!/bin/bash
# gh-review.sh: 환경 2(GitHub PR) 검수 어댑터. PR 하나를 검수해 판정을 확정하고 PR 코멘트로 남긴다. 코드를 고치지 않는다.
#   Actions(pull_request)에서: 병합 ref를 체크아웃한 디렉터리에서 부른다. 이벤트(GITHUB_EVENT_PATH)에서 PR 번호·head·base를 읽는다.
#   로컬에서 흉내: --dir <병합 커밋 체크아웃> --head <끝> --base <대상> [--branch <이름>] [--title <글>] [--body-file <파일>] --dry-run
# 쓰는 법
#   gh-review.sh [--dir <미리보기, 기본 .>] [--pr <번호>] [--head <sha> --base <sha>] [--branch <head 브랜치>] [--title <글>]
#                [--base-ref <대상 브랜치 이름>] [--body-file <파일>] [--out <디렉터리>] [--reviewer-cmd <명령>] [--no-prep] [--merge-on-pass] [--dry-run]
# 순서
#   1. 대상(base) 커밋을 임시 worktree로 꺼내 설정·계획을 거기서 읽는다(PR이 고친 검사·계획으로 돌지 않게).
#   2. 행: head 브랜치가 설정 "브랜치" 꼴(예 ap-{행})이면 그 행, 아니면 PR 본문의 "Row: <행>" 줄. 없으면 행 없이(인수·영역 검사 없음).
#   3. review-gates.sh로 게이트 → 판정 초안. 게이트를 돌리지 못했으면(exit 3) 검수자 없이 ERROR. 전제 없음 표지는 검수자 없이 ESCALATE. --no-prep이면 준비·진단 모두 생략.
#   4. 검수자: skills/review/reviewer.md 원문 + 검수 자료를 --reviewer-cmd(표준 입력으로 지시, 표준 출력으로 JSON
#      {value, note, findings})에 준다. 기본은 같은 디렉터리의 claude-reviewer.sh(claude -p, 읽기 도구만).
#   5. verdict.sh finalize --sink none. 검수자가 권한 값이 규칙에 막히면 게이트 실패 → FAIL, T1·판단 항목 → ESCALATE, 그 밖 → ERROR.
#   5'. 가역성: 검수자가 PASS를 권해도 비가역(초안 t1: T1 경로·의도 diff, 또는 검수자 reversible false·답 없음)이면 ESCALATE로 바꾼다.
#       병합은 사람이 정한다: PR에 사유를 코멘트로 남긴다. ESCALATE면(검수자가 처음부터 낸 것도) 라벨 alice:결정-필요를 붙인다.
#   5''. 사용자 승인: 행의 인수가 사람:·비용:이면 PASS여도 ESCALATE로 바꾼다(라벨 alice:결정-필요). 대상 쪽 계획의 그 행 아래에 사용자가 쓴
#       "승인:" 하위 줄이 있으면(plan-row.sh approval) 그대로 PASS다. 에이전트는 승인 줄을 쓰지 않는다. 사람이 확인하고 PR을 병합해도 된다.
#   6. --merge-on-pass면 PASS(=가역·승인됨)일 때 병합한다. 단 검수한 대상(병합 ref의 첫 부모)이 지금 대상 브랜치 끝과 같을 때만
#      (gh api …/branches/<대상>): 다른 PR이 그사이 병합됐으면 병합하지 않는다(merge=held-base). 그 행은 브랜치를 갱신해 다시 검수한다.
#      gh pr merge --merge --match-head-commit <끝>. 병합 명령이 오류를 내면 대상 끝(gh api …/commits/<대상>)의 둘째 부모가 이 끝인지
#      몇 번 다시 보고(병합은 들어갔는데 명령만 실패한 경우), 그렇으면 merged, 아니면 failed(오류 끝 줄을 코멘트에).
#      그 뒤 PR 코멘트(--dry-run이거나 PR 번호가 없으면 표준 출력).
#      코멘트 첫 줄은 기계용 표지 "<!-- alice-verdict value=<판정> head=<끝> base=<검수한 대상> merge=<merged|held-base|failed|off|none> -->"
#      (autopilot PR 모드의 pr-row.sh wait가 읽는다).
#   기록(초안·확정 판정·게이트 실행 기록·검수자 지시)은 --out(없으면 임시, 끝나면 지움) 아래에 남는다. Actions는 이것을 artifact로 올린다.
#   ESCALATE면 PR에 GitHub 자동 병합(auto-merge)이 켜져 있어도 끈다(gh pr merge --disable-auto): ESCALATE job은 성공으로 끝나
#   필수 check를 통과하므로, 누가 켜 둔 자동 병합이 사람 결정 없이 병합하지 않게 한다. 이 스크립트는 PASS일 때만 병합한다.
# exit 0 PASS  10 ESCALATE(사람 결정: 라벨·코멘트로 알린다. workflow는 이것을 성공으로 끝낸다)  1 FAIL  3 ERROR  2 쓰는 법·환경 오류
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
lib=$(cd "$here/../../autopilot/scripts" && pwd) || { echo "gh-review: 플러그인 스크립트를 찾지 못했다" >&2; exit 2; }
die() { echo "gh-review: $*" >&2; exit 2; }
say() { echo "gh-review: $*" >&2; }
command -v jq >/dev/null || die "jq가 필요하다"

dir="."; pr=""; head=""; base=""; base_ref=""; branch=""; title=""; body_file=""; out=""; reviewer_cmd=""; no_prep=""; merge_on_pass=0; dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) dir="${2:-}"; shift 2 ;;
    --pr) pr="${2:-}"; shift 2 ;;
    --head) head="${2:-}"; shift 2 ;;
    --base) base="${2:-}"; shift 2 ;;
    --base-ref) base_ref="${2:-}"; shift 2 ;;
    --branch) branch="${2:-}"; shift 2 ;;
    --title) title="${2:-}"; shift 2 ;;
    --body-file) body_file="${2:-}"; shift 2 ;;
    --out) out="${2:-}"; shift 2 ;;
    --reviewer-cmd) reviewer_cmd="${2:-}"; shift 2 ;;
    --no-prep) no_prep="--no-prep"; shift ;;
    --merge-on-pass) merge_on_pass=1; shift ;;
    --dry-run) dry=1; shift ;;
    *) die "알 수 없는 인자 $1" ;;
  esac
done
dir=$(cd "$dir" && pwd -P) || die "디렉터리 $dir 로 갈 수 없다"
git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || die "$dir 는 git 체크아웃이 아니다"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/gh-review.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
cleanup() { git -C "$dir" worktree remove --force "$tmp/base" >/dev/null 2>&1 || true; rm -rf "$tmp"; git -C "$dir" worktree prune >/dev/null 2>&1 || true; }
trap cleanup EXIT
body=""
# 이벤트에서 PR 정보(주어진 인자가 앞선다)
if [ -n "${GITHUB_EVENT_PATH:-}" ] && [ -f "$GITHUB_EVENT_PATH" ] && jq -e '.pull_request' "$GITHUB_EVENT_PATH" >/dev/null 2>&1; then
  ev="$GITHUB_EVENT_PATH"
  [ -n "$pr" ] || pr=$(jq -r '.pull_request.number' "$ev")
  [ -n "$head" ] || head=$(jq -r '.pull_request.head.sha' "$ev")
  [ -n "$base" ] || base=$(jq -r '.pull_request.base.sha' "$ev")
  [ -n "$branch" ] || branch=$(jq -r '.pull_request.head.ref' "$ev")
  [ -n "$base_ref" ] || base_ref=$(jq -r '.pull_request.base.ref // ""' "$ev")
  [ -n "$title" ] || title=$(jq -r '.pull_request.title' "$ev")
  body=$(jq -r '.pull_request.body // ""' "$ev")
elif [ -n "$pr" ] && { [ -z "$head" ] || [ -z "$base" ]; }; then
  command -v gh >/dev/null || die "gh가 필요하다(--pr로 PR 정보를 읽을 때)"
  pj=$(gh pr view "$pr" --json headRefOid,baseRefOid,baseRefName,headRefName,title,body) || die "PR $pr 을 읽지 못했다"
  [ -n "$base_ref" ] || base_ref=$(printf '%s' "$pj" | jq -r '.baseRefName // ""')
  [ -n "$head" ] || head=$(printf '%s' "$pj" | jq -r '.headRefOid')
  [ -n "$base" ] || base=$(printf '%s' "$pj" | jq -r '.baseRefOid')
  [ -n "$branch" ] || branch=$(printf '%s' "$pj" | jq -r '.headRefName')
  [ -n "$title" ] || title=$(printf '%s' "$pj" | jq -r '.title')
  body=$(printf '%s' "$pj" | jq -r '.body // ""')
fi
[ -z "$body_file" ] || body=$(cat "$body_file") || die "본문 파일 $body_file 을 읽지 못했다"
[ -n "$head" ] && [ -n "$base" ] || die "head·base 커밋이 필요하다(--head/--base, --pr, 또는 Actions pull_request 이벤트)"
head=$(git -C "$dir" rev-parse -q --verify "$head^{commit}") || die "head $head 가 체크아웃에 없다(fetch-depth: 0으로 받는다)"
base=$(git -C "$dir" rev-parse -q --verify "$base^{commit}") || die "base $base 가 체크아웃에 없다(fetch-depth: 0으로 받는다)"
# 미리보기: 체크아웃 HEAD가 head와 base를 둘 다 담아야 한다(병합 ref, 또는 base를 담은 head 자체)
git -C "$dir" merge-base --is-ancestor "$head" HEAD || die "체크아웃 HEAD가 head $head 를 담고 있지 않다: 병합 ref(refs/pull/N/merge)를 체크아웃한다"
git -C "$dir" merge-base --is-ancestor "$base" HEAD || die "체크아웃 HEAD가 base를 담고 있지 않다(병합 미리보기가 아니다)"
[ -z "$(git -C "$dir" status --porcelain --untracked-files=no)" ] || die "체크아웃에 커밋하지 않은 변경이 있다"
merge=clean; git -C "$dir" merge-base --is-ancestor "$base" "$head" && merge=ff
# 검수한 대상: 체크아웃이 head를 둘째 부모로 둔 병합 커밋(병합 ref)이면 그 첫 부모, 아니면 base
rbase="$base"
if [ "$(git -C "$dir" rev-parse -q --verify HEAD^2 2>/dev/null)" = "$head" ]; then rbase=$(git -C "$dir" rev-parse HEAD^1); fi

# 1. 대상 쪽 설정
git -C "$dir" worktree add -q --detach "$tmp/base" "$base" >/dev/null 2>&1 || die "base worktree를 만들지 못했다"
cfg_root="$tmp/base"
# 2. 행
row=""
pat=$("$lib/ap-config.sh" --root "$cfg_root" --optional "브랜치" 2>/dev/null) || pat=""
if [ -n "$pat" ] && [ -n "$branch" ] && [ "${pat#*\{행\}}" != "$pat" ]; then
  pre="${pat%%\{행\}*}"; post="${pat#*\{행\}}"
  case "$branch" in "$pre"*"$post") r="${branch#"$pre"}"; r="${r%"$post"}"; [ -n "$r" ] && row="$r" ;; esac
fi
if [ -z "$row" ]; then row=$(printf '%s\n' "$body" | sed -n -E 's/^Row: *([^ ]+) *$/\1/p' | head -1); fi
if [ -n "$row" ] && ! "$lib/ap-status.sh" --root "$cfg_root" --accept-kind "$row" >/dev/null 2>&1; then
  say "행 $row 이 대상 계획에 열린 행으로 없다: 행 없이 검수한다"; row=""
fi
label="${row:-pr-${pr:-local}}"
[ -n "$out" ] || out="$tmp/out"; mkdir -p "$out" || die "$out 을 만들 수 없다"
out=$(cd "$out" && pwd -P)
draft="$out/verdicts/$label/$(date -u +%Y%m%dT%H%M%SZ)-$$.json"

# 3. 게이트
grc=0
# 게이트는 PR 코드(검사·인수·준비)를 돌린다: 검수자 로그인 토큰·GitHub 토큰을 넘기지 않는다.
env -u CLAUDE_CODE_OAUTH_TOKEN -u ANTHROPIC_API_KEY -u GH_TOKEN -u GITHUB_TOKEN \
  "$lib/review-gates.sh" --dir "$dir" --config-root "$cfg_root" --head "$head" --base "$base" --merge "$merge" \
  ${row:+--row "$row"} --target "PR ${pr:-local}" --runs "$out/runs/$label" --out "$draft" $no_prep >&2 || grc=$?
[ "$grc" -ne 2 ] || die "게이트 코어가 쓰는 법 오류로 끝났다"
[ -f "$draft" ] || die "판정 초안이 없다"
if [ -z "$row" ]; then jq --arg l "$label" '.row = $l' "$draft" > "$draft.t" && mv "$draft.t" "$draft"; fi

# 4. 검수자
value=""; note=""; rev=false; rev_why=""; hold=0; echo '[]' > "$tmp/findings.json"
if [ "$grc" -eq 3 ]; then
  value=ERROR; note=$(jq -r '.error' "$draft")
elif jq -e '.prerequisite' "$draft" >/dev/null; then
  value=ESCALATE; note=$(jq -r '.prerequisite' "$draft")
else
  mbase=$(jq -r '.merge_base' "$draft")
  {
    cat "$here/../reviewer.md"
    printf '\n## 검수 자료\n'
    printf -- '- 대상(base): %s, 끝(head): %s, 병합 기준: %s\n' "$base" "$head" "$mbase"
    printf -- '- diff: git -C %s diff %s..%s (이 디렉터리가 병합 미리보기다. 파일은 여기서 읽는다)\n' "$dir" "$mbase" "$head"
    printf -- '- PR: %s\n' "${title:-(제목 없음)}"
    [ -z "$body" ] || printf '\n### PR 본문 (작성자의 제출 보고)\n%s\n' "$body"
    printf '\n### 판정 초안(기계 게이트)\n'
    jq '{gates_ok, error, t1, needs_judgment, merge: .gates.merge, check: .gates.check, accept: .gates.accept, prep: .gates.prep}' "$draft"
    for g in check accept; do
      o=$(jq -r --arg g "$g" '.gates[$g].out // empty' "$draft")
      if [ -n "$o" ] && [ -f "$o/output" ] && [ "$(jq -r --arg g "$g" '.gates[$g].exit' "$draft")" != 0 ]; then
        printf '\n### %s 출력(끝 60줄)\n' "$g"; tail -60 "$o/output"
      fi
    done
    if [ -n "$row" ]; then
      printf '\n### 행과 프로젝트 규칙(대상 쪽 brief.sh가 작업자에게 준 것)\n'
      if bout=$("$lib/brief.sh" --root "$cfg_root" "$row" 2>/dev/null); then
        printf '%s\n' "$bout" | sed -n '/^## 행 /,/^## 시험$/p' | sed '$d'
      else
        printf '(brief.sh로 조립하지 못했다: 계획 행 원문만 싣는다. 규칙은 %s/CLAUDE.md)\n' "$cfg_root"
        glob=$("$lib/ap-config.sh" --root "$cfg_root" "계획 파일" 2>/dev/null) || glob=""
        (cd "$cfg_root" && for f in $glob; do [ -f "$f" ] && grep -E '^(- \[.\] |\| )' "$f" | grep -F -- "$row"; done) | head -5
      fi
    else
      printf '\n### 프로젝트 규칙\n행에 묶이지 않은 PR이다. 대상 쪽 규칙: %s/CLAUDE.md\n' "$cfg_root"
    fi
  } > "$tmp/prompt.md"
  cp "$tmp/prompt.md" "$out/prompt-$label.md" 2>/dev/null || true
  rcmd="${reviewer_cmd:-$here/claude-reviewer.sh}"
  say "검수자: $rcmd"
  if (cd "$dir" && bash -c "$rcmd") < "$tmp/prompt.md" > "$tmp/reply.json" 2> "$tmp/reply.err" &&
     jq -e 'type == "object" and (.value | type == "string")' "$tmp/reply.json" >/dev/null 2>&1; then
    value=$(jq -r '.value' "$tmp/reply.json"); note=$(jq -r '.note // ""' "$tmp/reply.json")
    rev=$(jq -r 'if .reversible == true then "true" else "false" end' "$tmp/reply.json")
    rev_why=$(jq -r '.reversible_why // (if .reversible == null then "검수자가 가역 여부를 답하지 않았다" else "" end)' "$tmp/reply.json")
    jq '[(.findings // [])[] | {id: (.id // "?" | tostring), axis: (if (.axis == "spec" or .axis == "standards" or .axis == "gate" or .axis == "adversarial") then .axis else "spec" end), block: (.block == true), claim: (.claim // "(설명 없음)"), where, evidence}]' "$tmp/reply.json" > "$tmp/findings.json" || echo '[]' > "$tmp/findings.json"
    cp "$tmp/reply.json" "$out/reply-$label.json" 2>/dev/null || true
  else
    value=ERROR; note="검수자 실행 실패: $(tail -c 400 "$tmp/reply.err")"
  fi
fi

# 5'. 가역성: 비가역이면 PASS를 사람 결정(ESCALATE)으로 바꾼다
t1=$(jq -r '.t1' "$draft")
if [ "$value" = PASS ] && [ "$(jq -r '.gates_ok' "$draft")" = true ] && [ "$(jq '[.[] | select(.block)] | length' "$tmp/findings.json")" -eq 0 ] &&
   { [ "$t1" = true ] || [ "$rev" = false ]; }; then
  why=""
  [ "$t1" != true ] || why="T1 경로·의도 diff: $(jq -r '[.needs_judgment[] | select(startswith("t1:") or startswith("intent_diff"))] | join("; ")' "$draft")"
  [ "$rev" != false ] || why="${why:+$why; }검수자: ${rev_why:-비가역}"
  value=ESCALATE; hold=1
  note="검수는 통과했다. 비가역 변경이라 병합은 사람이 정한다($why).${note:+ 검수자: $note}"
fi

# 5''. 사용자 승인: 사람·비용 인수 행은 승인 줄 없이 자동 병합하지 않는다
acc_kind=""; [ -z "$row" ] || acc_kind=$("$lib/ap-status.sh" --root "$cfg_root" --accept-kind "$row" 2>/dev/null) || acc_kind=""
if [ "$value" = PASS ] && { [ "$acc_kind" = 사람 ] || [ "$acc_kind" = 비용 ]; }; then
  approved=0
  pglob=$("$lib/ap-config.sh" --root "$cfg_root" "계획 파일" 2>/dev/null) || pglob=""
  for f in $(cd "$cfg_root" && for g in $pglob; do [ -f "$g" ] && printf '%s\n' "$g"; done); do
    "$lib/plan-row.sh" approval "$row" < "$cfg_root/$f" >/dev/null 2>&1 && { approved=1; break; }
  done
  if [ "$approved" -eq 0 ]; then
    value=ESCALATE; hold=2
    note="검수는 통과했다. 인수가 ${acc_kind}이라 사용자 승인이 있어야 병합한다: 사람이 인수를 확인하고 이 PR을 병합하거나, 대상 브랜치의 행 아래에 사용자가 \"승인:\" 줄을 적은 뒤 PR을 갱신한다.${note:+ 검수자: $note}"
  fi
fi

# 5. 확정(규칙에 막히면 대체 값)
fin() { "$lib/verdict.sh" --root "$dir" finalize "$draft" "$1" --findings "$tmp/findings.json" ${2:+--note "$2"} --reversible "$rev" ${rev_why:+--reversible-why "$rev_why"} --sink none 2>"$tmp/fin.err"; }
final=$(fin "$value" "$note"); frc=$?
if [ "$frc" -eq 2 ]; then
  why=$(cat "$tmp/fin.err"); asked="$value"
  if [ "$(jq -r '.gates_ok' "$draft")" != true ] && [ "$(jq -r '.error // ""' "$draft")" = "" ]; then value=FAIL
  elif [ "$(jq -r '.t1' "$draft")" = true ] || [ "$(jq '.needs_judgment | length' "$draft")" -gt 0 ]; then value=ESCALATE
  else value=ERROR
  fi
  note="검수자 권고 $asked 가 규칙에 막혔다(${why#verdict: })${note:+. 검수자: $note}"
  final=$(fin "$value" "$note"); frc=$?
  [ "$frc" -ne 2 ] || die "판정을 확정하지 못했다: $(cat "$tmp/fin.err")"
fi
final=$(printf '%s\n' "$final" | tail -1)

# 6. 병합(PASS, --merge-on-pass): 검수한 대상이 지금 대상 끝과 같을 때만
mstate=none; mnote=""
if [ "$value" = PASS ]; then
  if [ "$merge_on_pass" -ne 1 ] || [ "$dry" -eq 1 ] || [ -z "$pr" ]; then mstate=off
  else
    cur=""; [ -z "$base_ref" ] || cur=$(gh api "repos/{owner}/{repo}/branches/$base_ref" --jq .commit.sha 2>/dev/null) || cur=""
    if [ -z "$cur" ]; then mstate=held-base; mnote="대상 브랜치(${base_ref:-?}) 끝을 읽지 못해 병합하지 않았다"
    elif [ "$cur" != "$rbase" ]; then mstate=held-base; mnote="검수한 뒤 대상이 움직였다(검수 ${rbase:0:12}, 지금 ${cur:0:12}): 병합하지 않았다. 행 브랜치를 대상에 맞춰 갱신하면 다시 검수한다"
    elif gh pr merge "$pr" --merge --match-head-commit "$head" >&2 2> "$tmp/merge.err"; then mstate=merged; mnote="병합했다"
    else
      # 병합 명령이 오류를 내도 병합이 들어갔을 수 있다(PR 상태는 몇 분 늦게 MERGED가 된다):
      # 대상 끝이 이 끝을 둘째 부모로 둔 병합 커밋이면 병합된 것이다. 잠깐 간격을 두고 몇 번 본다
      cat "$tmp/merge.err" >&2
      mstate=failed; mnote="PASS지만 병합하지 못했다($(tail -n 1 "$tmp/merge.err" | cut -c1-200))"
      for k in 1 2 3; do
        p2=$(gh api "repos/{owner}/{repo}/commits/$base_ref" --jq '.parents[1].sha // ""' 2>/dev/null) || p2=""
        if [ "$p2" = "$head" ]; then mstate=merged; mnote="병합했다(병합 명령은 오류를 냈지만 대상에 병합 커밋이 있다)"; break; fi
        [ "$k" -eq 3 ] || sleep "${GH_REVIEW_LANDED_SLEEP:-5}"
      done
      say "$mnote"
    fi
  fi
fi

# 6'. 코멘트
{
  printf '<!-- alice-verdict value=%s head=%s base=%s merge=%s -->\n' "$value" "$head" "$rbase" "$mstate"
  if [ "$hold" -eq 1 ]; then printf '### alice 검수: **%s** · 사람 결정 필요(비가역)\n\n' "$value"
  elif [ "$hold" -eq 2 ]; then printf '### alice 검수: **%s** · 사용자 승인 필요(인수 %s)\n\n' "$value" "$acc_kind"
  else printf '### alice 검수: **%s**\n\n' "$value"; fi
  [ -z "$mnote" ] || printf -- '- 병합: %s\n' "$mnote"
  jq -r '"- 끝 \(.head[0:12]) · 대상 \(.base[0:12]) · 병합 \(.gates.merge)\n- 검사\(if (.gates.check.kind // "검사") == "검사" then "" else "(" + .gates.check.kind + ")" end) exit \(.gates.check.exit // "-") · 인수 \(.gates.accept.kind // "-") exit \(.gates.accept.exit // "-") · 게이트 \(if .gates_ok then "통과" else "실패" end)" + (if .error then "\n- 게이트 오류: \(.error)" else "" end) + (if (.needs_judgment | length) > 0 then "\n- 판단 항목: \(.needs_judgment | join("; "))" else "" end)' "$final"
  jq -r 'if .note and .note != .error then "\n\(.note)" else "" end' "$final"
  jq -r 'if (.findings | length) > 0 then "\n| id | 축 | 막음 | 지적 | 위치 |\n|---|---|---|---|---|\n" + ([.findings[] | "| \(.id) | \(.axis) | \(if .block then "예" else "" end) | \(.claim | gsub("\\|"; "\\\\|") | gsub("\n"; " ")) | \(.where // "" | gsub("\\|"; "\\\\|")) |"] | join("\n")) else "" end' "$final"
  printf '\n<sub>판정은 head %s 에 묶인다. 새 커밋을 push하면 다시 검수한다.</sub>\n' "${head:0:12}"
} > "$tmp/comment.md"
cp "$final" "$tmp/comment.md" "$out/" 2>/dev/null || true
if [ "$dry" -eq 1 ] || [ -z "$pr" ]; then
  cat "$tmp/comment.md"
else
  # 판정은 코멘트로만 전한다: 남기지 못하면(병합된 경우 말고) job을 ERROR로 끝낸다. 초록으로 끝나면 wait가 시간 한도까지 기다린다
  gh pr comment "$pr" --body-file "$tmp/comment.md" >&2 || { say "PR 코멘트를 남기지 못했다"; [ "$mstate" = merged ] || comment_failed=1; }
  if [ "$value" = ESCALATE ]; then
    gh label create "alice:결정-필요" --color D93F0B --description "검수가 사람 결정을 요청했다(비가역·T1·계획과 어긋남)" --force >/dev/null 2>&1 || true
    gh pr edit "$pr" --add-label "alice:결정-필요" >&2 || say "라벨을 붙이지 못했다"
    # 켜져 있던 자동 병합을 끈다(켜져 있지 않으면 gh가 실패한다: 무시)
    if ! gh pr merge "$pr" --disable-auto >/dev/null 2>&1; then
      am=$(gh pr view "$pr" --json autoMergeRequest --jq '.autoMergeRequest != null' 2>/dev/null) || am=unknown
      [ "$am" = false ] || { say "자동 병합을 끄지 못했다(상태 $am): 사람 결정 없이 병합될 수 있다"; comment_failed=1; }
    fi
  else
    gh pr edit "$pr" --remove-label "alice:결정-필요" >/dev/null 2>&1 || true
  fi
fi
say "판정 $value (병합 $mstate)"
[ "${comment_failed:-0}" -eq 0 ] || { say "판정 $value 을 PR에 알리지 못했다: ERROR로 끝낸다"; exit 3; }
case "$value" in PASS) exit 0 ;; ESCALATE) exit 10 ;; ERROR) exit 3 ;; *) exit 1 ;; esac
}

main "$@"; exit
