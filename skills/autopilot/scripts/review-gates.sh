#!/bin/bash
# review-gates.sh: 검수의 기계 게이트 코어(환경에 묶이지 않는다). 이미 만들어진 병합 미리보기 트리 디렉터리에서 게이트를 돌리고
#   판정 초안(skills/review/verdict.md 형식)을 쓴다. 행 상태·잠금·worktree를 다루지 않는다: 그것은 환경 어댑터 몫이다
#   (로컬: review-check.sh, GitHub: skills/review/github/gh-review.sh).
#   review-gates.sh --dir <미리보기 디렉터리> --config-root <설정·계획을 읽을 대상 쪽 worktree> --head <끝 커밋> --base <대상 커밋>
#                   --out <초안 파일> --runs <실행 기록 디렉터리> [--row <행>] [--target <대상 이름>] [--merge ff|clean|conflict]
#                   [--state-dir <행 상태 디렉터리>] [--no-prep] [--no-check] [--no-accept] [--results <게이트 결과 JSON>]
#   --dir: 끝과 대상을 합친 트리가 작업 트리(와 인덱스)로 있는 곳. 그 인덱스 트리가 preview_tree다. conflict면 게이트를 돌리지 않는다.
#   --config-root: "env setup"·"env doctor"·"check"·"full check"·"needs full"와 행의 인수는 여기(대상 쪽)에서 읽는다. 끝이 고친 검사로 돌지 않게 한다.
#   --row가 없으면(행에 묶이지 않은 PR) 인수와 영역·겹침 점검을 건너뛰고(T1 경로·의도 diff는 본다) 초안 row는 --target 이름 대신 "-"가 아닌 주어진 값을 쓴다.
#   --no-prep: "env setup"·"env doctor"을 건너뛴다(환경이 따로 준비했을 때: 예 Actions 단계).
#   --no-check: 검사는 다른 곳(CI(설정 "check runs") 또는 다른 플랫폼 게이트)이 돈다. 검사·통합 필요·문서 검사를 돌리지 않고 check는 {kind: "외부", external: true}.
#     준비·진단은 돌릴 인수가 있을 때만 돈다. 검사 결과가 없으므로 이 초안의 gates_ok는 false다(판정 job이 CI 결과로 다시 만든다).
#   --no-accept: 인수는 다른 게이트(플랫폼)가 돈다. accept는 {kind, cmd: null, elsewhere: true}.
#   --results <파일>: 아무 명령도 돌리지 않고(준비·진단·검사·인수·통합 필요) 파일의 {prep, doctor, check, accept, prerequisite, error, platforms}를
#     게이트 결과로 쓴다. 변경 집합·T1·영역은 여기서 다시 계산한다(PR 검수 판정 job: 게이트 결과는 PR 코드가 돈 곳에서 오므로 실행 결과만 받는다).
# 순서: 환경 준비 → 환경 진단 → 검사(통합 필요가 출력을 내면 전체 검사) → 인수 명령 → changeset.sh --head --base <병합 기준>(읽기 전용) → 초안.
#   병합 기준..끝이 문서만 바꿨으면(gate-lib.bash gate_pick: 설정 "docs check"가 있고 "stamp check"이 없을 때) 준비·진단·검사 대신 문서 검사
#   (계획이 바뀌었으면 plan-lint.sh 먼저), 돌릴 것이 없으면 생략. 초안 gates.check.kind = check·full check·docs·skip(생략은 exit 0, cmd null).
#   명령은 ap-run.sh "time limit"로 --dir에서 돈다. 출력은 마지막 줄에 초안 경로.
# exit 0 게이트 통과·판단 항목 없음  1 게이트 실패  10 전제 없음(초안 prerequisite) 또는 판단 항목 있음  3 게이트를 돌리지 못함(초안 error)  2 쓰는 법 오류(초안 없음)
main() {
set -u
shopt -u patsub_replacement 2>/dev/null || true
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "review-gates: $*" >&2; exit 2; }
say() { echo "review-gates: $*"; }
command -v jq >/dev/null || die "jq가 필요하다"

p=""; cfg_root=""; tip=""; target_sha=""; vf=""; runs=""; row=""; target=""; merge=clean; state_dir=""; no_prep=0; no_check=0; no_accept=0; results=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) p="${2:-}"; shift 2 ;;
    --config-root) cfg_root="${2:-}"; shift 2 ;;
    --head) tip="${2:-}"; shift 2 ;;
    --base) target_sha="${2:-}"; shift 2 ;;
    --out) vf="${2:-}"; shift 2 ;;
    --runs) runs="${2:-}"; shift 2 ;;
    --row) row="${2:-}"; shift 2 ;;
    --target) target="${2:-}"; shift 2 ;;
    --merge) merge="${2:-}"; shift 2 ;;
    --state-dir) state_dir="${2:-}"; shift 2 ;;
    --no-prep) no_prep=1; shift ;;
    --no-check) no_check=1; shift ;;
    --no-accept) no_accept=1; shift ;;
    --results) results="${2:-}"; shift 2 ;;
    *) die "알 수 없는 인자 $1" ;;
  esac
done
[ -n "$p" ] && [ -n "$cfg_root" ] && [ -n "$tip" ] && [ -n "$target_sha" ] && [ -n "$vf" ] && [ -n "$runs" ] ||
  die "사용: review-gates.sh --dir <미리보기> --config-root <대상 쪽> --head <tip> --base <target> --out <초안> --runs <기록> [--row <행>] [--target <이름>] [--merge ff|clean|conflict] [--state-dir <dir>] [--no-prep]"
case "$merge" in ff|clean|conflict) ;; *) die "--merge는 ff·clean·conflict" ;; esac
[ -z "$results" ] || jq -e 'type == "object"' "$results" >/dev/null 2>&1 || die "--results $results 가 JSON 객체가 아니다"
[ -d "$p" ] || die "미리보기 디렉터리 $p 가 없다"
cfg_root=$(cd "$cfg_root" && pwd -P) || die "설정 쪽 $cfg_root 로 갈 수 없다"
tip=$(git -C "$p" rev-parse -q --verify "$tip^{commit}") || die "끝 커밋 $tip 이 없다"
target_sha=$(git -C "$p" rev-parse -q --verify "$target_sha^{commit}") || die "대상 커밋 $target_sha 가 없다"
cfg() { "$here/ap-config.sh" --root "$cfg_root" "$@"; }
acc_kind=""; acc_cmd=""
if [ -n "$row" ]; then
  acc_kind=$("$here/ap-status.sh" --root "$cfg_root" --accept-kind "$row") || die "행 $row 이 대상 계획 파일에 열린 행 줄로 없다"
  [ "$acc_kind" != command ] || acc_cmd=$("$here/ap-status.sh" --root "$cfg_root" --accept-cmd "$row") || die "행 $row 의 인수 명령을 읽지 못했다"
fi
check_cmd=$(cfg "check") || exit 2
full_cmd=$(cfg --optional "full check") || exit 2
need_cmd=$(cfg --optional "needs full") || exit 2
stamp=$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$(dirname "$vf")" "$runs" || die "초안·기록 디렉터리를 만들 수 없다"
tmpd=$(mktemp -d "${TMPDIR:-/tmp}/ap-gates.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
trap 'rm -rf "$tmpd"' EXIT
error=""
preview_tree=""
[ "$merge" = conflict ] || preview_tree=$(git -C "$p" write-tree) || error="미리보기 트리를 읽지 못했다"
mb=$(git -C "$p" merge-base "$target_sha" "$tip")

. "$here/gate-lib.bash"
prep=null; doctor=null; check=null; accept=null; cs=null; marker=""; platforms=null
prefix="$runs/$stamp-review"
if [ -n "$results" ]; then
  # 판정 job: 게이트 결과를 받기만 한다(PR 코드를 돌리지 않는다)
  prep=$(jq -c '.prep // null' "$results"); doctor=$(jq -c '.doctor // null' "$results")
  check=$(jq -c '.check // null' "$results"); accept=$(jq -c '.accept // null' "$results")
  platforms=$(jq -c '.platforms // null' "$results")
  marker=$(jq -r '.prerequisite // ""' "$results")
  [ -n "$error" ] || error=$(jq -r '.error // ""' "$results")
else
# 문서만 바뀐 끝(병합 기준..끝): 설정 "docs check"가 있으면 준비·진단·검사 대신 그것(gate_pick)
pick=check; pick_cmd=""
[ "$no_check" -eq 0 ] || pick=CI
if [ "$merge" != conflict ] && [ -z "$error" ] && [ "$no_check" -eq 0 ]; then
  gate_pick "$cfg_root" "$(git -C "$p" -c core.quotepath=off diff --no-renames --name-only "$mb" "$tip")" || exit 2
fi
if [ "$merge" != conflict ] && [ -z "$error" ] && [ "$no_prep" -eq 0 ] && { [ "$pick" = check ] || { [ "$pick" = CI ] && [ -n "$acc_cmd" ] && [ "$no_accept" -eq 0 ]; }; }; then
  gate_environment "$cfg_root" "$p" "$prefix" || exit 2
fi
if [ "$merge" != conflict ] && [ -z "$error" ] && [ "$pick" = CI ]; then
  say "검사는 다른 곳(CI 또는 다른 게이트)이 돈다: 돌리지 않는다"
  check=$(jq -n '{kind: "외부", cmd: null, exit: null, out: null, external: true}')
elif [ "$merge" != conflict ] && [ -z "$error" ] && [ "$pick" = skip ]; then
  say "문서만 바뀌었다(docs check: skip): 검사를 건너뛴다"
  check=$(gate_skipped)
elif [ "$merge" != conflict ] && [ -z "$error" ] && [ "$pick" = docs ]; then
  check=$(run_gate "$cfg_root" "$p" "$prefix-check" "$pick_cmd" | jq '. + {kind: "docs"}')
  [ "$(printf '%s' "$check" | jq '.exit')" != null ] || error="문서 검사를 띄우지 못했다($(printf '%s' "$check" | jq -r '.out'))"
  [ -n "$error" ] || marker=$(gate_marker "$prefix-check/output")
elif [ "$merge" != conflict ] && [ -z "$error" ]; then
  key_cmd="$check_cmd"; key=check
  if [ -n "$need_cmd" ]; then
    if ! nout=$(cd "$p" && bash -c "${need_cmd//<base>/$mb}" 2>&1) || [ -n "$nout" ]; then
      # 통합 시험이 필요하다: "full check"가 없으면 일반 검사로 대신하지 않는다(통합 시험 없이 병합되지 않게, row-check.sh와 같다)
      if [ -n "$full_cmd" ]; then key_cmd="$full_cmd"; key="full check"
      else error="설정 \"needs full\"가 통합 시험을 요구했는데 \"full check\"가 없다: 대상 쪽 CLAUDE.md ## autopilot에 \"full check\"를 더한다"; fi
    fi
  fi
  if [ -z "$error" ]; then
    check=$(run_gate "$cfg_root" "$p" "$prefix-check" "$key_cmd" | jq --arg k "$key" '. + {kind: $k}')
    [ "$(printf '%s' "$check" | jq '.exit')" != null ] || error="검사를 띄우지 못했다($(printf '%s' "$check" | jq -r '.out'))"
    [ -n "$error" ] || marker=$(gate_marker "$prefix-check/output")
  fi
fi
if [ "$merge" != conflict ] && [ -z "$error" ] && [ -z "$marker" ]; then
  if [ -n "$acc_cmd" ] && [ "$no_accept" -eq 1 ]; then
    accept=$(jq -n --arg k "$acc_kind" '{kind: $k, cmd: null, exit: null, out: null, elsewhere: true}')
  elif [ -n "$acc_cmd" ]; then
    accept=$(run_gate "$cfg_root" "$p" "$prefix-accept" "$acc_cmd" | jq --arg k "$acc_kind" '. + {kind: $k}')
    [ "$(printf '%s' "$accept" | jq '.exit')" != null ] || error="인수를 띄우지 못했다($(printf '%s' "$accept" | jq -r '.out'))"
    [ -n "$error" ] || marker=$(gate_marker "$prefix-accept/output")
  else
    accept=$(jq -n --arg k "$acc_kind" '{kind: (if $k == "" then null else $k end), cmd: null, exit: null, out: null}')
  fi
fi
fi
# 5. 변경 집합(읽기 전용). 행이 없으면 파일·T1(비가역 경로)만 본다
if [ "$merge" != conflict ] && [ -z "$error" ] && [ -z "$marker" ]; then
  [ -n "$state_dir" ] || { state_dir="$tmpd/rows"; mkdir -p "$state_dir"; }
  csj=$("$here/changeset.sh" --root "$cfg_root" --state-dir "$state_dir" --base "$mb" --head "$tip" ${row:+"$row"} 2>"$tmpd/cs.err"); csrc=$?
  if [ "$csrc" -eq 0 ] || [ "$csrc" -eq 10 ]; then cs="$csj"
  else [ -n "$error" ] || error="changeset.sh exit $csrc: $(head -c 400 "$tmpd/cs.err")"
  fi
fi

# 6. 초안
jq -n --arg row "${row:--}" --arg head "$tip" --arg tree "$(git -C "$p" rev-parse "$tip^{tree}")" --arg base "$target_sha" \
  --arg target "$target" --arg preview_tree "$preview_tree" --arg merge_base "$mb" --arg merge "$merge" \
  --arg marker "$marker" --argjson doctor "$doctor" --argjson prep "$prep" --argjson check "$check" --argjson accept "$accept" --argjson cs "$cs" --argjson platforms "$platforms" --arg error "$error" \
  --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
  def ok(g): g == null or g.exit == 0;
  {row: $row, final: false, value: null, created_at: $at,
   head: $head, tree: $tree, base: $base, target: $target, merge_base: $merge_base,
   preview_tree: (if $preview_tree == "" then null else $preview_tree end),
   gates: ({merge: $merge, prep: $prep, doctor: $doctor, check: $check, accept: $accept, changeset: $cs} + (if $platforms == null then {} else {platforms: $platforms} end)),
   prerequisite: (if $marker == "" then null else $marker end),
   error: (if $error == "" then null else $error end),
   needs_judgment: (if $cs == null then [] else $cs.needs_judgment end),
   t1: (if $cs == null then false else ($cs.t1_count > 0 or ($cs.intent_diff != null and ($cs.intent_diff.exit != 0 or $cs.intent_diff.output != ""))) end),
   findings: []}
  | .gates_ok = (.error == null and .prerequisite == null and $merge != "conflict" and ($check != null and $check.exit == 0) and ok($prep) and ok($doctor)
                 and ($accept == null or $accept.cmd == null or $accept.exit == 0))' > "$vf.tmp" && mv "$vf.tmp" "$vf" || die "초안 $vf 를 쓰지 못했다"
summary=$(jq -r '"merge=\(.gates.merge) check=\(.gates.check.exit // "-")\(if (.gates.check.kind // "check") == "check" then "" else "(" + .gates.check.kind + ")" end) accept=\(.gates.accept.kind // "-"):\(.gates.accept.exit // "-") gates_ok=\(.gates_ok) t1=\(.t1) 판단=\(.needs_judgment | length)"' "$vf")
say "행 ${row:--} 끝 ${tip:0:12} · 대상 ${target_sha:0:12} · $summary"
[ -z "$error" ] || say "게이트를 돌리지 못했다: $error"
[ -z "$marker" ] || printf '%s\n' "$marker"
echo "$vf"
[ -z "$marker" ] || exit 10
[ -z "$error" ] || exit 3
[ "$(jq -r '.gates_ok' "$vf")" = true ] || exit 1
[ "$(jq '.needs_judgment | length' "$vf")" -eq 0 ] || exit 10
exit 0
}

main "$@"; exit
