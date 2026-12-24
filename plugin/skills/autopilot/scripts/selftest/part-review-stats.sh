# review-stats suite (sourced by selftest.sh).
t_review-stats() {
  local d="$sandbox/review-stats" script="$here/../../review/github/review-stats.sh"
  rm -rf "$d"; mkdir -p "$d/bin"
  # The fake serves one page without --paginate and every page with it. Any other gh use fails.
  cat > "$d/bin/gh" <<'GH'
#!/bin/bash
[ "$1 $2" != "repo view" ] || { echo acme/app; exit 0; }
[ "$1" = api ] || { echo "fake gh: unexpected command $*" >&2; exit 9; }
shift; url=""; filter="."; all=0
while [ $# -gt 0 ]; do
  case "$1" in
    --paginate) all=1; shift ;;
    -H) shift 2 ;;
    --jq) filter="$2"; shift 2 ;;
    repos/acme/app/*) url="$1"; shift ;;
    *) echo "fake gh: unexpected argument $1" >&2; exit 9 ;;
  esac
done
[ -z "${RS_FAIL:-}" ] || case "$url" in *"$RS_FAIL"*) echo "gh: Server Error (HTTP 500)" >&2; exit 1 ;; esac
arg() { printf '%s' "$url" | sed -n "s/.*[?&]$1=\([^&]*\).*/\1/p"; }
case "$url" in
  */actions/runs\?*head_sha=*) jq -c --arg s "$(arg head_sha)" '{workflow_runs: map(select(.head_sha == $s))}' "$RS/runs.json" | jq -c "$filter" ;;
  */actions/runs\?*) jq -c --argjson n "$(arg per_page)" --argjson p "$(arg page)" '{workflow_runs: .[($p - 1) * $n : $p * $n]}' "$RS/runs.json" | jq -c "$filter" ;;
  */actions/runs/*/jobs\?*)
    id=${url#*/actions/runs/}; id=${id%%/*}
    jq -c --argjson id "$id" --argjson all "$all" 'map(select(.run_id == $id)) | {jobs: (if $all == 1 then . else .[:1] end)}' "$RS/jobs.json" | jq -c "$filter" ;;
  */issues/comments\?*) jq -c --argjson all "$all" --arg since "$(arg since)" 'map(select((.updated_at // "9999") >= $since)) | if $all == 1 then . else .[:1] end' "$RS/comments.json" | jq -c "$filter" ;;
  */contents/CLAUDE.md) [ -f "$RS/CLAUDE.md" ] && cat "$RS/CLAUDE.md" || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; } ;;
  *) echo "fake gh: unexpected URL $url" >&2; exit 9 ;;
esac
GH
  chmod +x "$d/bin/gh"

  local a b c x
  a=$(printf 'a%.0s' {1..40}); b=$(printf 'b%.0s' {1..40}); c=$(printf 'c%.0s' {1..40}); x=$(printf 'd%.0s' {1..40})
  jq -n --arg a "$a" --arg b "$b" --arg c "$c" '
    def r($id; $sha; $status; $conc; $at): {id: $id, head_sha: $sha, status: $status, conclusion: $conc, created_at: $at, run_attempt: 1};
    [r(5; $c; "in_progress"; null; "2026-01-01T00:10:00Z"),
     (r(1; $a; "completed"; "success"; "2026-01-01T00:00:00Z") | .run_attempt = 3),
     r(2; $a; "completed"; "success"; "2026-01-01T00:00:05Z"),
     r(3; $b; "completed"; "failure"; "2025-12-31T23:00:00Z"),
     r(4; $b; "completed"; "cancelled"; "2025-12-31T22:59:00Z"),
     r(6; "e"; "completed"; "startup_failure"; "2025-12-31T22:00:00Z")]' > "$d/runs.json"
  jq -n '
    def s($n; $conc; $from; $to): {name: $n, conclusion: $conc, started_at: $from, completed_at: $to};
    def j($run; $name; $conc; $created; $started; $done; $steps):
      {run_id: $run, run_attempt: 1, workflow_name: "ci", name: $name, status: "completed", conclusion: $conc, runner_id: 7,
       created_at: $created, started_at: $started, completed_at: $done, steps: $steps};
    [(j(1; "test"; "success"; "2026-01-01T00:00:00Z"; "2026-01-01T00:00:10Z"; "2026-01-01T00:01:10Z";
       [s("unit"; "success"; "2026-01-01T09:00:10.000+09:00"; "2026-01-01T09:00:50.000+09:00"),
        s("never"; "skipped"; "2026-01-01T00:00:00Z"; "2026-01-01T01:00:00Z"), s("pending"; null; null; null)]) | .run_attempt = 3),
     (j(1; "macos"; "skipped"; "2026-01-01T00:01:10Z"; "2026-01-01T00:01:10Z"; "2026-01-01T00:01:10Z"; []) | .runner_id = null),
     (j(1; "test"; "failure"; "2026-01-01T00:00:00Z"; null; null; []) | .run_attempt = 2),
     (j(1; "test"; "cancelled"; "2026-01-01T00:00:00Z"; null; null; []) | .run_attempt = 1),
     j(2; "build"; "success"; "2026-01-01T00:00:05Z"; "2026-01-01T00:00:06Z"; "2026-01-01T00:06:06Z";
       [s("compile"; "success"; "2026-01-01T00:00:06Z"; "2026-01-01T00:05:06Z")]),
     j(2; "test"; "success"; "2026-01-01T00:01:40Z"; "2026-01-01T00:03:20Z"; "2026-01-01T00:06:40Z";
       [s("unit"; "success"; "2026-01-01T00:03:20Z"; "2026-01-01T00:04:40Z")]),
     j(3; "test"; "failure"; "2025-12-31T23:00:00Z"; "2025-12-31T23:00:30Z"; "2025-12-31T23:02:30Z";
       [s("unit"; "failure"; "2025-12-31T23:00:30Z"; "2025-12-31T23:02:10Z")]),
     (j(3; "test"; "failure"; "2026-01-01T05:00:00Z"; "2025-12-31T23:00:30Z"; "2025-12-31T23:02:30Z"; []) | .run_attempt = 2),
     j(4; "test"; "cancelled"; "2025-12-31T22:59:00Z"; "2025-12-31T22:59:20Z"; "2025-12-31T23:00:50Z";
       [s("unit"; "cancelled"; "2025-12-31T22:59:20Z"; "2025-12-31T23:00:30Z")]),
     (j(4; "queued"; "cancelled"; "2025-12-31T22:59:00Z"; "2025-12-31T22:59:00Z"; "2025-12-31T23:04:00Z"; []) | .runner_id = 0)]' > "$d/jobs.json"
  jq -n --arg a "$a" --arg b "$b" --arg x "$x" '
    def m($v; $h): "<!-- alice-verdict value=\($v) head=\($h) base=0123abc merge=none -->\n";
    def by($login; $type; $body): {user: {login: $login, type: $type}, body: $body};
    def bot($body): by("github-actions[bot]"; "Bot"; $body);
    "| id | axis | blocking | finding | location |\n|---|---|---|---|---|\n" as $t
    | [bot(m("PASS"; $a)),
       bot(m("FAIL"; $b) + $t + "| G1 | gate | 예 | a \\| b | x |\n| S1 | spec |  | 예 | y |\n"),
       (bot(m("ESCALATE"; $b)) | .updated_at = "2025-12-31T22:59:30Z"), bot(m("ERROR"; $a)),
       by("mallory"; "User"; m("FAIL"; $a) + $t + "| A1 | adversarial | 예 | forged | x |\n"),
       bot(m("PASS"; $x)), bot("> " + m("PASS"; $a))]' > "$d/comments.json"

  rs() { env PATH="$d/bin:$PATH" RS="$d" RS_FAIL="${RS_FAIL:-}" "$script" "$@"; }
  report() { rs "$@" --json > "$d/out.json"; }
  field() { jq -c "$1" "$d/out.json"; }

  expect "The current repository is reported as JSON" 0 "" report
  expect "Runs are counted by result" 0 '{"sampled":6,"success":2,"failed":2,"canceled":1,"other":0,"unfinished":1}' field .runs
  expect "Failed and canceled earlier attempts are counted" 0 '{"failed":1,"canceled":1}' field .earlier_attempts
  expect "Job times include failed and canceled jobs, without skipped, never-started or repeated ones" 0 \
    '[{"workflow":"ci","job":"build","count":1,"wait":{"median":1,"p90":1},"run":{"median":360,"p90":360}},{"workflow":"ci","job":"test","count":4,"wait":{"median":25,"p90":100},"run":{"median":105,"p90":200}}]' field .jobs
  expect "Steps are listed slowest first without skipped or unfinished ones" 0 \
    '[{"workflow":"ci","job":"build","step":"compile","count":1,"median":300,"p90":300},{"workflow":"ci","job":"test","step":"unit","count":4,"median":75,"p90":100}]' field .steps
  expect "Head totals span the first run created to the last job finished, run or not" 0 \
    "[[\"$a\",2,400],[\"$b\",2,300]]" field '[.heads[] | [.head, .runs, .seconds]]'
  expect "Unfinished heads and heads without jobs stay out of the total" 0 '{"count":2,"unfinished":1,"no_jobs":1,"median":350,"p90":400}' field .totals
  expect "Only trusted markers on sampled heads count" 0 '{"PASS":1,"FAIL":1,"ESCALATE":1,"ERROR":1}' field .verdicts
  expect "Only blocking findings count by axis" 0 '{"spec":0,"standards":0,"gate":1,"adversarial":0}' field .blocking

  expect "The text report shows job times" 0 "ci / test [n=4]: wait median 25s, p90 1m40s; run median 1m45s, p90 3m20s" rs acme/app
  expect "The text report shows head totals" 0 "Total time per head: median 5m50s, p90 6m40s over 2 heads (left out: 1 unfinished, 1 without jobs)" rs
  expect "The text report shows verdict counts" 0 "Verdicts: PASS 1, FAIL 1, ESCALATE 1, ERROR 1" rs
  expect "The text report shows blocking findings" 0 "Blocking findings: spec 0, standards 0, gate 1, adversarial 0" rs

  expect "A limit cuts the job sample" 0 "" report --limit 4
  expect "Older runs stay out of the run counts" 0 '[4,0,3]' field '[.runs.sampled, .runs.canceled, (.jobs[] | select(.job == "test") | .count)]'
  expect "A cut head still spans its older runs" 0 '300' field ".heads[] | select(.head == \"$b\") | .seconds"
  expect "A cut head keeps the verdict written before its earliest sampled run" 0 '1' field .verdicts.ESCALATE

  printf '## autopilot\n- `review accounts`: `mallory`\n' > "$d/CLAUDE.md"
  expect "The target's review accounts replace the default" 0 "" report
  expect "Only the configured account's verdict counts" 0 '[0,1,0,0,1,0]' field '[.verdicts[], .blocking.adversarial, .blocking.gate]'
  rm "$d/CLAUDE.md"

  local part
  for part in "actions/runs?" /jobs issues/comments contents/CLAUDE.md; do
    RS_FAIL="$part" expect "A failed $part request fails the report" 2 "review-stats: Could not" rs
  done
  expect "A zero limit is rejected" 2 "positive integer" rs --limit 0
  expect "A non-numeric limit is rejected" 2 "positive integer" rs --limit ten
  expect "A repository without an owner is rejected" 2 "<owner/repo>" rs app

  jq -n '[range(101) | {id: (. + 100), head_sha: "e", status: "completed", conclusion: "success", created_at: "2026-01-01T00:00:00Z"}]' > "$d/runs.json"
  expect "A limit above 100 reads the second page" 0 "" report --limit 101
  expect "Every requested run is sampled" 0 '101' field .runs.sampled
  jq '.[1] = .[0] | .[:3]' "$d/runs.json" > "$d/dup.json" && mv "$d/dup.json" "$d/runs.json"
  expect "A repeated listing entry is read" 0 "" report
  expect "A repeated listing entry counts once" 0 '2' field .runs.sampled
  echo '[]' > "$d/runs.json"
  expect "A repository without PR runs gives an empty report" 0 "Runs: 0 sampled" rs

  local why
  if why=$(wrapped_form "$script"); then echo "ok   review-stats.sh follows the main entry point convention"; else echo "FAIL review-stats.sh: $why"; fails=$((fails+1)); fi
}
