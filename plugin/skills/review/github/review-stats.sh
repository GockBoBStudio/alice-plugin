#!/bin/bash
# Read-only report on PR review speed and results. It only sends GET requests and keeps no files.
#   review-stats.sh [<owner/repo>] [--limit <recent PR workflow runs, default 30>] [--json]
# Sample: the latest --limit pull_request runs of every workflow, with the jobs of all their attempts.
# A rerun replaces a run's conclusion, so failed and canceled earlier attempts are counted from their jobs.
# Job and step times include failed and canceled jobs. Jobs that never got a runner and skipped steps are left out.
# Head total: first run created to last job finished, over all pull_request runs of that head, including jobs canceled
# before they got a runner. Heads that are unfinished or have no jobs are only counted.
# Verdicts: every verdict comment on a sampled head written by a "review accounts" author (target default branch CLAUDE.md).
# The median averages the two middle values. p90 is the nearest-rank value.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
lib=$(cd "$here/../../autopilot/scripts" && pwd) || { echo "review-stats: Could not find the plugin scripts" >&2; exit 2; }
die() { echo "review-stats: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq is required"
command -v gh >/dev/null || die "gh is required"

repo=""; limit=30; json=0
while [ $# -gt 0 ]; do
  case "$1" in
    --limit) [ $# -ge 2 ] || die "--limit requires a number"; limit="$2"; shift 2 ;;
    --json) json=1; shift ;;
    -*) die "Unknown option $1" ;;
    *) [ -z "$repo" ] || die "Give only one repository"; repo="$1"; shift ;;
  esac
done
case "$limit" in ''|*[!0-9]*|0*) die "--limit must be a positive integer: $limit" ;; esac
[ -n "$repo" ] || repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner) || die "Could not read the current repository. Pass <owner/repo>."
case "$repo" in */*/*|*[!A-Za-z0-9._/-]*) die "Repository must be <owner/repo>: $repo" ;; */*) ;; *) die "Repository must be <owner/repo>: $repo" ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/review-stats.XXXXXX") || die "Could not create a temporary directory"
trap 'rm -rf "$tmp"' EXIT

per=$limit; [ "$per" -le 100 ] || per=100
: > "$tmp/listed"; page=1; n=0
while [ "$n" -lt "$limit" ]; do
  gh api "repos/$repo/actions/runs?event=pull_request&per_page=$per&page=$page" --jq '.workflow_runs[]' > "$tmp/page" || die "Could not list workflow runs"
  got=$(jq -s length "$tmp/page") || die "Could not read the workflow runs"
  cat "$tmp/page" >> "$tmp/listed"
  n=$((n + got)); page=$((page + 1))
  [ "$got" -eq "$per" ] || break
done
# A run created while paging shifts the next page, so a run can be listed twice.
jq -sc --argjson l "$limit" 'group_by(.id) | map(.[0]) | sort_by(.created_at) | reverse | .[:$l][]' "$tmp/listed" > "$tmp/runs" || die "Could not read the workflow runs"

jobs_of() { gh api --paginate "repos/$repo/actions/runs/$1/jobs?filter=all&per_page=100" --jq '.jobs[]'; }
: > "$tmp/jobs"
for id in $(jq -r .id "$tmp/runs"); do
  jobs_of "$id" >> "$tmp/jobs" || die "Could not read the jobs of run $id"
done

# A full sample can cut a head's older runs. Fetch those for the head totals and the start of the comment query.
cp "$tmp/runs" "$tmp/head-runs"; cp "$tmp/jobs" "$tmp/head-jobs"
if [ "$n" -ge "$limit" ]; then
  for sha in $(jq -r .head_sha "$tmp/runs" | sort -u); do
    gh api --paginate "repos/$repo/actions/runs?event=pull_request&head_sha=$sha&per_page=100" --jq '.workflow_runs[]' > "$tmp/page" || die "Could not list the runs of head $sha"
    for id in $(jq -r --slurpfile have "$tmp/runs" 'select(.id as $i | all($have[]; .id != $i)) | .id' "$tmp/page"); do
      jq -c --argjson i "$id" 'select(.id == $i)' "$tmp/page" >> "$tmp/head-runs" || die "Could not read the runs of head $sha"
      jobs_of "$id" >> "$tmp/head-jobs" || die "Could not read the jobs of run $id"
    done
  done
fi

: > "$tmp/comments"; who="github-actions"
if [ -s "$tmp/runs" ]; then
  since=$(jq -rs 'map(.created_at) | min' "$tmp/head-runs")
  gh api --paginate "repos/$repo/issues/comments?since=$since&per_page=100" --jq '.[]' > "$tmp/comments" || die "Could not read PR comments"
  mkdir "$tmp/root" || die "Could not create a temporary directory"
  if gh api -H "Accept: application/vnd.github.raw+json" "repos/$repo/contents/CLAUDE.md" > "$tmp/root/CLAUDE.md" 2> "$tmp/err"; then
    # An absent section or key means the default account, as in gh-review.sh.
    who=$("$lib/ap-config.sh" --root "$tmp/root" --optional "review accounts" 2>/dev/null) || who=""
    who="${who:-github-actions}"
  else
    grep -q 'HTTP 404' "$tmp/err" || die "Could not read CLAUDE.md: $(tail -n 1 "$tmp/err")"
  fi
fi

jq -n --arg repo "$repo" --argjson limit "$limit" --arg who " $who " \
  --slurpfile runs "$tmp/runs" --slurpfile jobs "$tmp/jobs" \
  --slurpfile hruns "$tmp/head-runs" --slurpfile hjobs "$tmp/head-jobs" --slurpfile comments "$tmp/comments" '
  def ts: capture("^(?<t>[0-9-]+T[0-9:]+)([.][0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})$")
    | ((.t + "Z") | fromdateiso8601)
      - (if .z == "Z" then 0 else (if .z[0:1] == "+" then 1 else -1 end) * ((.z[1:3] | tonumber) * 3600 + (.z[-2:] | tonumber) * 60) end);
  def secs($a; $b): [($b | ts) - ($a | ts), 0] | max;
  def stats: sort | length as $n | if $n == 0 then {median: null, p90: null} else
    {median: (if $n % 2 == 1 then .[($n - 1) / 2] else (.[$n / 2 - 1] + .[$n / 2]) / 2 end),
     p90: .[(($n * 9 + 9) / 10 | floor) - 1]} end;
  # Rerunning failed jobs repeats the other jobs in the new attempt with their old times.
  def ran: map(select(.status == "completed" and .conclusion != "skipped" and (.runner_id // 0) > 0
      and .started_at != null and .completed_at != null))
    | group_by([.run_id, .name, .started_at, .completed_at]) | map(min_by(.run_attempt));
  ($jobs | ran) as $ran
  | ($runs | map(.head_sha) | unique) as $shas
  | [ $shas[] as $sha
      | [$hruns[] | select(.head_sha == $sha)] as $r
      | ($r | map(.id)) as $ids
      | [$hjobs[] | select(.completed_at != null and (.run_id as $i | any($ids[]; . == $i))) | .completed_at | ts] as $done
      | {head: $sha, runs: ($r | length), unfinished: any($r[]; .status != "completed"),
         first: ($r | map(.created_at | ts) | min), last: ($done | max)} ] as $heads
  | [ $heads[] | select((.unfinished | not) and .last != null) | {head, runs, seconds: ([.last - .first, 0] | max), first} ]
    as $totals
  | [ $comments[]
      | (.user.login // "") as $login
      | (if .user.type == "Bot" then $login | sub("\\[bot\\]$"; "") else $login end) as $a
      | select($a != "" and ($who | index(" " + $a + " ")) != null)
      | (.body // "") as $body
      | ($body | capture("^<!-- alice-verdict value=(?<value>PASS|FAIL|ESCALATE|ERROR) head=(?<head>[0-9a-f]+) "))
      | select(.head as $h | any($shas[]; . == $h))
      | {value, blocking: [$body | split("\n")[]
          | capture("^[|] [^|]* [|] (?<axis>spec|standards|gate|adversarial) [|](?<block>[^|]*)[|]")
          | select(.block | test("[^ ]")) | .axis]} ] as $verdicts
  | {repo: $repo, limit: $limit,
     runs: (reduce $runs[] as $r ({sampled: 0, success: 0, failed: 0, canceled: 0, other: 0, unfinished: 0};
       .sampled += 1
       | .[if $r.status != "completed" then "unfinished"
           elif $r.conclusion == "success" then "success"
           elif ($r.conclusion | IN("failure", "timed_out", "startup_failure")) then "failed"
           elif $r.conclusion == "cancelled" then "canceled"
           else "other" end] += 1)),
     earlier_attempts: ([$runs[] as $r | [$jobs[] | select(.run_id == $r.id and .run_attempt < $r.run_attempt)]
         | group_by(.run_attempt)[]
         | if any(.[]; .conclusion | IN("failure", "timed_out", "startup_failure")) then "failed"
           elif any(.[]; .conclusion == "cancelled") then "canceled" else empty end]
       | reduce .[] as $k ({failed: 0, canceled: 0}; .[$k] += 1)),
     jobs: ($ran | group_by([.workflow_name, .name]) | map({workflow: .[0].workflow_name, job: .[0].name, count: length,
       wait: (map(secs(.created_at; .started_at)) | stats), run: (map(secs(.started_at; .completed_at)) | stats)})),
     steps: ([$ran[] | . as $j | (.steps // [])[]
         | select(.conclusion != "skipped" and .started_at != null and .completed_at != null)
         | {workflow: $j.workflow_name, job: $j.name, step: .name, s: secs(.started_at; .completed_at)}]
       | group_by([.workflow, .job, .step])
       | map({workflow: .[0].workflow, job: .[0].job, step: .[0].step, count: length} + (map(.s) | stats))
       | sort_by(-.median, -.p90) | .[:10]),
     totals: ({count: ($totals | length), unfinished: ($heads | map(select(.unfinished)) | length),
         no_jobs: ($heads | map(select((.unfinished | not) and .last == null)) | length)}
       + ($totals | map(.seconds) | stats)),
     heads: ($totals | sort_by(-.first) | map(del(.first))),
     verdicts: (reduce $verdicts[] as $v ({PASS: 0, FAIL: 0, ESCALATE: 0, ERROR: 0}; .[$v.value] += 1)),
     blocking: (reduce $verdicts[].blocking[] as $a ({spec: 0, standards: 0, gate: 0, adversarial: 0}; .[$a] += 1))}
  ' > "$tmp/report.json" || die "Could not compute the report"

if [ "$json" -eq 1 ]; then cat "$tmp/report.json"; return 0; fi
jq -r '
  def dur: if . == null then "-" else (. | floor) as $s
    | if $s < 60 then "\(.)s" elif $s < 3600 then "\($s / 60 | floor)m\($s % 60)s" else "\($s / 3600 | floor)h\($s % 3600 / 60 | floor)m" end end;
  def pair: "median \(.median | dur), p90 \(.p90 | dur)";
  "Review stats for \(.repo) (last \(.limit) PR runs; p90 is nearest-rank)",
  "Runs: \(.runs.sampled) sampled, \(.runs.success) success, \(.runs.failed) failed, \(.runs.canceled) canceled, \(.runs.other) other, \(.runs.unfinished) unfinished",
  "Earlier attempts of rerun runs: \(.earlier_attempts.failed) failed, \(.earlier_attempts.canceled) canceled",
  "",
  "Jobs (runner wait, run time)",
  (.jobs[] | "  \(.workflow) / \(.job) [n=\(.count)]: wait \(.wait | pair); run \(.run | pair)"),
  "",
  "Slowest steps",
  (.steps[] | "  \(.workflow) / \(.job) / \(.step) [n=\(.count)]: \(pair)"),
  "",
  "Total time per head: \(.totals | pair) over \(.totals.count) heads (left out: \(.totals.unfinished) unfinished, \(.totals.no_jobs) without jobs)",
  (.heads[] | "  \(.head[0:12]): \(.seconds | dur) (\(.runs) runs)"),
  "",
  "Verdicts: PASS \(.verdicts.PASS), FAIL \(.verdicts.FAIL), ESCALATE \(.verdicts.ESCALATE), ERROR \(.verdicts.ERROR)",
  "Blocking findings: spec \(.blocking.spec), standards \(.blocking.standards), gate \(.blocking.gate), adversarial \(.blocking.adversarial)"
' "$tmp/report.json"
}

main "$@"; exit
