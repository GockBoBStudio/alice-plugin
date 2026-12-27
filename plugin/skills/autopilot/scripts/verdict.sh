#!/bin/bash
# Finalize a review verdict and attach it to row state. See plugin/skills/review/verdict.md for the format.
#   verdict.sh [--root <dir>] [--state-dir <dir>] finalize <draft> <PASS|FAIL|ESCALATE|ERROR> [--review <reviewer JSON>] [--findings <extra findings>] [--note <text>] [--t1-approved]
#                [--sink local|none] (none also accepts [--reversible true|false] [--reversible-why <text>])
#   verdict.sh [--root <dir>] approval <row> <target commit>   Check for approval in the target plan (exit 1 if absent).
#   verdict.sh [--root <dir>] [--state-dir <dir>] show <row>
# finalize adds value, findings and note to the review-check draft, writes <draft>.final.json and records the verdict on the row.
#   Validate the recommendation against these rules.
#   - If the row branch moved after the draft, run review-check.sh again.
#   - PASS requires passing gates without errors or blocking findings. Draft t1 requires --t1-approved.
#     Other needs_judgment entries (out-of-area paths or overlaps) require --note. Out-of-area paths must also appear in the row body.
#     Local PASS requires reversibility and evidence from the reviewer JSON. If reversible=false, --t1-approved is required as for T1.
#     A human decides whether to merge. Without approval use ESCALATE. The final irreversible field covers T1 and reviewer-declared irreversibility.
#   - FAIL requires a gate failure or at least one blocking finding.
#   - A draft error requires ERROR. Next, artifact retention violations force FAIL. Otherwise a prerequisite marker requires ESCALATE. Copy the draft reason into note.
#   - Other ESCALATE (human decision) and ERROR (review could not finish) require a question or reason via --note.
#   Findings use [{id, axis: spec|standards|gate|adversarial, block: bool, claim, where?, evidence?}]. Reject invalid axes and shapes.
#   For row state, increment review_fails on FAIL, reset it on PASS, and keep it for ERROR or ESCALATE.
#   --sink local (default, environment 1) checks row state and branch and writes verdict and review_fails.
#   --sink none (environments 2 and 3) validates and writes the final file without accessing row state. The caller records the result.
#   For sink none, exit 0 PASS, 1 FAIL, 10 ESCALATE or 3 ERROR. There is no circuit breaker.
# Exit 0 for PASS, or 1 for a first FAIL whose findings go to rework.
#      12 when FAIL repeats a blocking axis and file or hits the consecutive failure cap (5).
#         Put the row on hold-blocked with the reason and run abort-row.sh <row> --park.
#      10 for ESCALATE. Put the row on hold-decision and tell the user the question.
#      3 for ERROR. Retry review without rework.
#      2 on rejection or usage errors (missing or final draft, moved head or rule violation).
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "verdict: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq is required"
. "$here/jq.bash"

root="."; state_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir requires a directory"; state_dir="$2"; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || die "Usage: verdict.sh [--root <dir>] [--state-dir <dir>] finalize <draft> <value> [--review <file>] [--findings <file>] [--note <text>] [--t1-approved] | show <row>"
cmd="$1"; shift
main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "Outside a Git repository. Specify --root <dir>."
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }

approved() {
  local glob globs g files spec paths=()
  git -C "$main_wt" diff --quiet "$2" -- CLAUDE.md || return 1
  glob=$("$here/ap-config.sh" --root "$main_wt" "plan files") || return 1
  read -r -a globs <<< "$glob"
  for g in "${globs[@]}"; do paths+=(":(glob)$g"); done
  files=$(git -C "$main_wt" -c core.quotepath=off grep -lF 'approved:' "$2" -- "${paths[@]}") || return 1
  while IFS= read -r spec; do
    git -C "$main_wt" show "$spec" | "$here/plan-row.sh" approval "$1" >/dev/null && return 0
  done <<< "$files"
  return 1
}

case "$cmd" in
  approval)
    [ $# -eq 2 ] || die "Usage: approval <row> <target commit>"
    approved "$1" "$2" ;;
  show)
    [ $# -eq 1 ] || die "Usage: show <row>"
    vf=$(rs get "$1" verdict 2>/dev/null) || { echo "verdict: No finalized verdict for row $1" >&2; exit 1; }
    [ -f "$vf" ] || die "Verdict file $vf is missing"
    jq '{row, value, head, base, tree, gates_ok, t1, t1_approved, reversible, reversible_why, irreversible, evidence, note, error, findings, finalized_at, file: input_filename}' "$vf" ;;
  finalize)
    [ $# -ge 2 ] || die "Usage: finalize <draft> <PASS|FAIL|ESCALATE|ERROR> [--review <file>] [--findings <file>] [--note <text>] [--t1-approved]"
    draft="$1"; value="$2"; shift 2
    findings_f=""; note=""; t1_ok=false; sink=local; rev=""; rev_why=""; review_f=""; review=null; rev_arg=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --review) [ $# -ge 2 ] || die "--review requires a file"; review_f="$2"; shift 2 ;;
        --findings) [ $# -ge 2 ] || die "--findings requires a file"; findings_f="$2"; shift 2 ;;
        --note) [ $# -ge 2 ] || die "--note requires text"; note="$2"; shift 2 ;;
        --t1-approved) t1_ok=true; shift ;;
        --reversible) rev_arg=1; [ $# -ge 2 ] || die "--reversible requires true or false"; rev="$2"; shift 2 ;;
        --reversible-why) rev_arg=1; [ $# -ge 2 ] || die "--reversible-why requires text"; rev_why="$2"; shift 2 ;;
        --sink) [ $# -ge 2 ] || die "--sink requires local or none"; sink="$2"; shift 2 ;;
        *) die "Unknown argument $1" ;;
      esac
    done
    case "$value" in PASS|FAIL|ESCALATE|ERROR) ;; *) die "Verdict must be PASS, FAIL, ESCALATE or ERROR: '$value'" ;; esac
    [ -f "$draft" ] || die "Draft $draft is missing"
    jq -e 'type == "object" and .final == false and (.row | type == "string")' "$draft" >/dev/null 2>&1 || die "Supply an unfinalized verdict draft from review-check.sh. Invalid draft: $draft"
    case "$sink" in local|none) ;; *) die "--sink requires local or none" ;; esac
    case "$rev" in ""|true|false) ;; *) die "--reversible requires true or false" ;; esac
    row=$(jq -r '.row' "$draft")
    if [ "$sink" = local ]; then
    [ -z "$rev_arg" ] || die "For the local sink, specify reversibility in --review"
    if [ -n "$review_f" ]; then
      review=$(jq -cse 'if length == 1 then .[0] | select(type == "object" and (.findings | type == "array")
        and (.reversible | type == "boolean") and (.reversible_why == null or (.reversible_why | type == "string"))) else empty end' "$review_f") ||
        die "Reviewer JSON requires a boolean reversible field and a findings array"
      rev=$(jq -r '.reversible' <<< "$review")
      rev_why=$(jq -r '.reversible_why // ""' <<< "$review")
    fi
    rs exists "$row" || die "No state file for row $row"
    branch=$(rs get "$row" branch 2>/dev/null) || die "No recorded branch for row $row"
    tip=$(git -C "$main_wt" rev-parse -q --verify "refs/heads/$branch") || die "Row branch $branch is missing"
    [ "$tip" = "$(jq -r '.head' "$draft")" ] || die "Row branch head moved after the draft ($(jq -r '.head[0:12]' "$draft") to ${tip:0:12}). Run review-check.sh $row again."
    fi
    findings='[]'
    if [ -n "$findings_f" ]; then
      [ -f "$findings_f" ] || die "Findings file $findings_f is missing"
      findings=$(jq -cse 'select(length == 1) | .[0] | select(type == "array")' "$findings_f" 2>/dev/null) || die "Findings file must contain a JSON array"
    fi
    if [ "$review" != null ]; then
      findings=$(jq -c --argjson extra "$findings" '.findings + $extra' <<< "$review") || die "Could not merge findings"
    fi
    if [ "$findings" != '[]' ]; then
      bad=$(printf '%s' "$findings" | jq -r 'if type != "array" then "Expected an array" else
        (to_entries[] | .key as $i | .value |
          if type != "object" then "\($i): expected an object"
          elif (.id | type) != "string" or .id == "" then "\($i): missing id"
          elif ([.axis] | inside(["spec","standards","gate","adversarial"])) | not then "\($i): axis must be spec, standards, gate or adversarial"
          elif (.block | type) != "boolean" then "\($i): block must be true or false"
          elif (.claim | type) != "string" or .claim == "" then "\($i): missing claim"
          else empty end) end' 2>/dev/null) || die "Could not read the findings file"
      [ -z "$bad" ] || die "Invalid findings format: $bad"
      dup=$(printf '%s' "$findings" | jq -r '[.[].id] | group_by(.) | map(select(length > 1)[0]) | join(", ")')
      [ -z "$dup" ] || die "Duplicate finding id: $dup"
    fi
    gates_ok=$(jq -r '.gates_ok' "$draft"); err=$(jq -r '.error // ""' "$draft"); t1=$(jq -r '.t1' "$draft")
    marker=$(jq -r '.prerequisite // empty' "$draft")
    if [ -n "$err" ]; then
      [ "$value" = ERROR ] || die "Rejected $value: a gate error requires ERROR ($err)"
      note="$err"
    elif retention=$(jq -er '.gates.retention // empty' "$draft"); then
      value=FAIL; note="$retention"
    elif [ -n "$marker" ]; then
      [ "$value" = ESCALATE ] || die "Rejected $value: a missing prerequisite requires ESCALATE ($marker)"
      note="$marker"
    fi
    blocks=$(printf '%s' "$findings" | jq '[.[] | select(.block)] | length')
    others=$(jq -r '[.needs_judgment[] | select(startswith("t1:") or startswith("intent_diff") | not)] | join("; ")' "$draft")
    case "$value" in
      PASS)
        [ "$gates_ok" = true ] || die "Rejected PASS: gates failed. Finalize as FAIL."
        [ "$blocks" -eq 0 ] || die "Rejected PASS: $blocks blocking findings"
        if [ "$sink" = local ]; then
          jq -e '.value == "PASS" and (.evidence | type == "string" and test("\\S"))' <<< "$review" >/dev/null ||
            die "Rejected PASS: --review requires a reviewer PASS with evidence"
        fi
        [ "$t1" != true ] || [ "$t1_ok" = true ] || die "Rejected PASS: T1 candidate or intent diff. Use --t1-approved if the user committed approval in the target plan, or finalize as ESCALATE."
        [ "$rev" != false ] || [ "$t1_ok" = true ] || die "Rejected PASS: reviewer found an irreversible change (${rev_why:-no reason given}). A human decides whether to merge. Use --t1-approved with approval or finalize as ESCALATE."
        if [ "$sink" = local ] && [ "$t1_ok" = true ]; then
          target=$(git -C "$main_wt" symbolic-ref --short -q HEAD) || die "Target branch is missing"
          [ "$target" = "$(jq -r '.target' "$draft")" ] && approved "$row" "$(git -C "$main_wt" rev-parse HEAD)" ||
            die "Rejected PASS: the user must add an approved: line below row $row on the target branch"
        fi
        jq -e '(.gates.changeset // {}) as $cs |
          (($cs.outside_area // []) - ($cs.listed_outside // []) | length == 0) and
          (all(.needs_judgment[]; startswith("outside_area:") | not) or ($cs.outside_area | length > 0))' "$draft" >/dev/null ||
          die "Rejected PASS: out-of-area paths are missing from the plan row body"
        [ -z "$others" ] || [ -n "$note" ] || die "Rejected PASS: pending judgment items ($others). Give the acceptance rationale with --note, or use FAIL for changes outside the delegated scope." ;;
      FAIL) [ "$gates_ok" != true ] || [ "$blocks" -gt 0 ] || die "Rejected FAIL: gates passed and there are no blocking findings (block true). Supply a blocking finding with reproducible evidence." ;;
      ESCALATE|ERROR) [ -n "$note" ] || die "$value requires a question or reason via --note" ;;
    esac
    final="${draft%.json}.final.json"
    [ ! -e "$final" ] || die "$final already exists. The draft is finalized."
    jq --argjson review "$review" --arg v "$value" --argjson f "$findings" --arg note "$note" --argjson t1a "$t1_ok" --arg rev "$rev" --arg rw "$rev_why" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '.final = true | .value = $v | .findings = $f | .note = (if $note == "" then null else $note end) | .t1_approved = $t1a
       | .reversible = (if $rev == "" then null else ($rev == "true") end) | .reversible_why = (if $rw == "" then null else $rw end)
       | if $review == null then . else .evidence = $review.evidence end
       | .irreversible = (.t1 == true or .reversible == false) | .finalized_at = $at' \
      "$draft" > "$final.tmp" && mv "$final.tmp" "$final" || die "Could not write $final"
    if [ "$sink" = none ]; then
      echo "$final"
      case "$value" in PASS) exit 0 ;; FAIL) exit 1 ;; ESCALATE) exit 10 ;; ERROR) exit 3 ;; esac
    fi
    rs set "$row" verdict="$final" || exit 2
    n=$(rs get "$row" review_fails 2>/dev/null || echo 0)
    case "$value" in
      PASS) rs set "$row" review_fails=0 || exit 2; echo "verdict: Row $row finalized as PASS ($final)"; exit 0 ;;
      FAIL)
        n=$((n + 1)); rs set "$row" review_fails="$n" || exit 2
        # Trip the circuit breaker on a repeated blocking axis and file or at the consecutive failure cap.
        sd_=$(rs dir) || exit 2
        it=$(mktemp "${TMPDIR:-/tmp}/verdict-sig.XXXXXX") || exit 2
        "$here/fail-sig.sh" findings "$final" > "$it" 2>/dev/null || : > "$it"
        j=$("$here/fail-sig.sh" judge "$(dirname "$sd_")/runs/$row/review.sig" "$it" "$n"); jrc=$?
        rm -f "$it"
        if [ "$jrc" -eq 12 ] || { [ "$jrc" -ne 0 ] && [ "$n" -ge 2 ]; }; then
          case "$j" in same*) why="FAIL repeated for the same issue (${j#same }, $n consecutive)" ;; *) why="FAIL hit the consecutive limit ($n)" ;; esac
          echo "verdict: Circuit breaker for row $row: $why ($final). Put the row on hold-blocked with the reason and run abort-row.sh $row --park." >&2
          exit 12
        fi
        echo "verdict: Row $row finalized as FAIL ($n consecutive, $final). Send blocking findings for rework with dispatch.sh $row --fix."; exit 1 ;;
      ESCALATE) echo "verdict: Row $row finalized as ESCALATE ($final). Put the row on hold-decision with the question and ask the user."; exit 10 ;;
      ERROR) echo "verdict: Row $row finalized as ERROR ($final). Resolve the review error and retry review without row rework."; exit 3 ;;
    esac ;;
  *) die "Unknown command $cmd" ;;
esac
}

main "$@"; exit
