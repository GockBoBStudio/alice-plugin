#!/bin/bash
# ask.sh sends a question file to one read-only advisory model and prints its answer for consult and adversarial review.
#   ask.sh [--root <dir>] [--out <dir>] [--timeout <seconds>] [--model <model[@effort]>] <tool> <question file>
#     --model replaces the advisory model for this call to try a candidate. It never changes the model table.
#   ask.sh --panel lists eligible tools in model-table order as tool<TAB>model<TAB>invocation (Shell or Agent).
# The model table supplies the advisory model. The executor table supplies the advisory command and answer selector.
# Both agy attempts share the timeout when the first request encounters a refused action.
# Run via ap-run.sh from --root (Git root or cwd by default) with stdin closed and a 600-second default timeout. Save output under --out or a temporary directory.
# Exit 0 after printing an answer to stdout.
#      1 on tool failure (including timeout 142) or empty answer, with the reason and output tail on stderr.
#      2 for usage or configuration errors, including a disabled advisory role, missing CLI or missing question file,
#        and --model for an Agent tool or without the @effort the advisory template needs.
#      20 for a tool the main agent invokes through Agent. Stdout gives model and effort. Send the full question file to the fresh agent.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "ask: $*" >&2; exit 2; }
models() { "$here/models.sh" "$@"; }
command -v jq >/dev/null || die "jq is required"

if [ "${1:-}" = --panel ]; then
  models check >&2 || exit 2
  for n in $(models list --role advisory); do
    t=$(models def "$n" | cut -f6)
    printf '%s\t%s\t%s\n' "$n" "$(models get "$n" advisory)" "$([ "$t" = "-" ] && echo Agent || echo Shell)"
  done
  exit 0
fi

root=""; out=""; secs=600; override=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || die "--out requires a directory"; out="$2"; shift 2 ;;
    --timeout) [ $# -ge 2 ] || die "--timeout requires a duration in seconds"; secs="$2"; shift 2 ;;
    --model) [ $# -ge 2 ] || die "--model requires model[@effort]"
      case "$2" in ''|-*|@*) die "--model requires model[@effort], got '$2'" ;; esac
      override="$2"; shift 2 ;;
    -*) die "Unknown option $1" ;;
    *) break ;;
  esac
done
[ $# -eq 2 ] || die "Usage: ask.sh [--root <dir>] [--out <dir>] [--timeout <seconds>] [--model <model[@effort]>] <tool> <question file> | --panel"
tool="$1"; qf="$2"
[ -f "$qf" ] || die "Question file not found: $qf"
case "$secs" in ''|*[!0-9]*) die "--timeout must be a positive integer in seconds" ;; esac
[ -n "$root" ] || root=$(git rev-parse --show-toplevel 2>/dev/null) || root=$(pwd)
root=$(cd "$root" && pwd -P) || die "Could not enter $root"

cell=$(models get "$tool" advisory) || die "Tool $tool is missing from the model table ($(models file))"
[ -z "$override" ] || cell="$override"
[ "$cell" != "-" ] || die "Advisory role disabled for $tool (model table $(models file))"
model="${cell%@*}"; effort=""; case "$cell" in *@*) effort="${cell#*@}" ;; esac
line=$(models def "$tool") || die "Tool $tool is missing from the executor table"
tpl=$(printf '%s\n' "$line" | cut -f6); res=$(printf '%s\n' "$line" | cut -f7)
if [ -n "$override" ]; then
  [ "$tpl" != "-" ] || die "--model needs an advisory command, and $tool has none. Try the candidate through Agent for Agent tools"
  case "$tpl" in *"{effort}"*) case "$override" in *@?*) ;; *) die "--model '$override' lacks @effort required by the $tool advisory template" ;; esac ;; esac
fi
if [ "$tpl" = "-" ]; then
  printf 'model: %s\n' "$model"; [ -z "$effort" ] || printf 'effort: %s\n' "$effort"
  echo "ask: Invoke $tool through Agent with fresh context, using the model and effort above. Send the full question file $qf." >&2
  exit 20
fi
cli="${tpl%% *}"
command -v "$cli" >/dev/null 2>&1 || die "Command $cli is missing from PATH. Install it or disable the advisory role for $tool in the model table"
[ -n "$out" ] || out=$(mktemp -d "${TMPDIR:-/tmp}/alice-ask.XXXXXX") || die "Could not create a temporary directory"
mkdir -p "$out" || die "Could not create $out"
out=$(cd "$out" && pwd -P)

argv=()
while IFS= read -r t; do
  if [ "$t" = "{prompt}" ]; then prompt_index=${#argv[@]}; argv+=("$(cat "$qf")"); continue; fi
  t="${t//\{model\}/$model}"; t="${t//\{effort\}/$effort}"; t="${t//\{wt\}/$root}"; t="${t//\{out\}/$out}"
  [ "$t" != --settings ] || settings_index=$((${#argv[@]} + 1))
  argv+=("$t")
done <<EOF
$(printf '%s\n' "$tpl" | xargs -n1 printf '%s\n')
EOF

if [ "$tool" = agy ]; then
  if [ -n "${settings_index:-}" ]; then
    commands=$(jq -r '[.permissions.allow[]? | select(startswith("command(")) | .[8:-1]] | join(", ")' <<< "${argv[$settings_index]}")
    [ -z "$commands" ] || argv[$prompt_index]+=$'\n\nAvailable shell commands: '"$commands."
  fi
  argv[$prompt_index]+=$'\nFiles outside the working directory can be read with cat, not with the file reading tool.'
fi

. "$here/review-child.bash"
trap 'stop_review "$review_child"' EXIT
deadline=$((SECONDS + 10#$secs))
for attempt in 1 2; do
  remaining=$((deadline - SECONDS))
  [ "$remaining" -gt 0 ] || exit 1
  run_review "$root" "$here/ap-run.sh" --out "$out/run" --split "$remaining" -- "${argv[@]}" > "$out/ap-run.txt" 2>&1
  rc=$?
  [[ "$tool" == agy && "$tpl" == *"--output-format stream-json"* ]] || break
  # A response before the refused tool can be just a progress update.
  refused=$(jq -rs '
    .[-1].result as $r | select($r.denied_actions | length > 0) |
    reduce .[].step_update as $s ({};
      if $s.step_type == "tool" then {params: $s.tool_info.parameters}
      elif $s.step_type == "agent_response" then
        .done = ($s.state == "DONE") | .text = (.text or (($s.text_delta // "") | test("\\S")))
      else . end) |
    select((.done and .text and (($r.response // "") | test("\\S"))) | not) |
    .params.CommandLine // .params.Path // $r.denied_actions[-1].action // "unknown action"
  ' "$out/run/output" 2>/dev/null)
  [ -n "$refused" ] || break
  refused=$(printf '%s\n' "$refused" | "$here/redact.sh") || exit 1
  echo "ask: agy refused: $refused" >&2
  [ "$attempt" = 1 ] || exit 1
  argv[$prompt_index]+=$'\n\nThe previous request was denied this action: '"$refused"
done
case "$res" in
  file:*) ans=$(cat "$out/${res#file:}" 2>/dev/null) ;;
  json:*) ans=$(jq -r "${res#json:}" "$out/run/output" 2>/dev/null) ;;
  *) ans=$(cat "$out/run/output" 2>/dev/null) ;;
esac
[ "$ans" != null ] || ans=""
if [ "$rc" -ne 0 ] || [ -z "${ans//[[:space:]]/}" ]; then
  echo "ask: $tool($model${effort:+ $effort}) failed: exit $rc, answer $([ -n "${ans//[[:space:]]/}" ] && echo present || echo missing). Output: $out" >&2
  tail -n 20 "$out/ap-run.txt" >&2
  [ ! -f "$out/run/stderr" ] || tail -n 20 "$out/run/stderr" >&2
  exit 1
fi
printf '%s\n' "$ans"
}

main "$@"; exit
