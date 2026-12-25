# selftest.sh sources this part inside main(): helpers and t_ suites share its globals ($here, $sandbox, $fails, expect).

# Test dispatch failures, timeout, occupancy, signals, parallelism, and Claude in a separate sandbox.
t_dispatch-run() {
  local d="$sandbox/dp" st="$sandbox/dpst" out="$sandbox/dry.txt" fx="$sandbox/fix.md" base l bg
  dp_box || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  base=$(git -C "$d" rev-parse HEAD)
  printf 'Review finding: fix the test name.\n' > "$fx"

  # Only the timeout case needs a short limit. Later cases must survive a loaded machine.
  dpreset
  FAKE_SLEEP=14 expect "A ten-second timeout exits 1 and reports the reason" 1 "Stopped after exceeding the 10s time limit" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  expect "Clear PID after timeout" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 pid
  dpreset
  sed -i.bak -e 's/^- `time limit`: `10`/- `time limit`: `120`/' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  git -C "$d" commit -qam "Raise the time limit"; base=$(git -C "$d" rev-parse HEAD)
  "$here/rowstate.sh" --state-dir "$st" set R5 base="$base"
  dpreset
  FAKE_EXIT=7 expect "Executor failure exits 1" 1 "exit 7" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  # Exit 0 with an empty permission-denied response must count as failure.
  dpreset
  FAKE_OUT=deny expect "Headless denial with empty output and denied actions exits 1" 1 "permission denied" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  dpreset
  FAKE_OUT=deny expect "An agy denial reports allow-rule guidance" 1 "permissions.allow" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  dpreset
  FAKE_OUT=denyjson expect "Report denied actions from an empty JSON response" 1 "denied_actions: read_file" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  dpreset
  FAKE_OUT=denytext expect "Report a denial that appears only on stderr" 1 "permission denied (jetski" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  dpreset
  FAKE_OUT=empty expect "Treat empty executor output as failure" 1 "is empty" dp R5 --skip codex --quota-json "$(quota grok)"
  dpreset
  FAKE_OUT=noisy expect "A successful result wins over incidental denial text" 0 "stub Codex final message" dp R5 --quota-json "$(quota codex)"
  dpreset
  FAKE_OUT=progress expect "Codex progress text without the marker last exits 1" 1 "does not end with ALICE_DONE" dp R5 --quota-json "$(quota codex)"
  dpreset
  FAKE_OUT=early expect "A marker followed by more text exits 1" 1 "does not end with ALICE_DONE" dp R5 --skip codex --quota-json "$(quota grok)"
  # List the commands the executor could not run, for finished and unfinished runs.
  dpreset
  FAKE_OUT=notrun expect "List the commands Codex could not run" 0 "unless the PR checks cover it:
- npx playwright test a.spec.ts
- ps -ax
- flutter test" dp R5 --quota-json "$(quota codex)"
  dpreset
  FAKE_OUT=notrun expect "List them from a JSON result too" 0 "- npx playwright test a.spec.ts
- ps -ax
- flutter test" dp R5 --skip codex --quota-json "$(quota grok)"
  dpreset
  FAKE_OUT=notrun-progress expect "List them for an unfinished run" 1 "- ps -ax" dp R5 --quota-json "$(quota codex)"
  dpreset
  dp R5 --quota-json "$(quota codex)" > "$sandbox/allrun" 2>&1
  expect "Print no list when every command ran" 1 "" grep -qF "could not run these commands" "$sandbox/allrun"
  # An agy run that a refused action ended resumes its session once.
  local runs_of='ls "$1"/agy.* | grep -vc "\.prompt$"'
  fresh() { dpreset; rm -f "$sandbox/fakelog"/agy.*; }
  fresh
  # The first run creates the hold file, so only the resumed run waits for the probe.
  local hold="$sandbox/hold"; rm -f "$hold"
  ( FAKE_OUT=recovers FAKE_HOLD="$hold" dp R5 --skip codex --skip grok --quota-json "$(quota agy)" > "$sandbox/recovers" 2>&1 ) & bg=$!
  for l in $(seq 1 300); do [ "$(sh -c "$runs_of" _ "$sandbox/fakelog" 2>/dev/null)" != 2 ] || break; sleep 0.2; done
  expect "A resumed run keeps its executor occupied" 0 "agy: busy with row R5" dp --dry-run R6 --grade mid --quota-json "$(quota agy)"
  rm -f "$hold"; wait "$bg"; l=$?
  expect "A refused run that finishes after one resume exits 0" 0 "" test "$l" = 0
  expect "Resume the refused run in the same session" 0 "resume conv-agy-1" cat "$sandbox/recovers"
  expect "Keep the commands listed before the resume" 0 "
- ps -ax" cat "$sandbox/recovers"
  expect "The refused run launches twice" 0 "2" sh -c "$runs_of" _ "$sandbox/fakelog"
  expect "Clear PID after a resumed run" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 pid
  fresh
  FAKE_OUT=refused expect "A second refusal exits 1 with the command" 1 "exited 0 unfinished: the final text does not end with ALICE_DONE, permission denied (denied_actions: sed -n 1p a.txt)" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  expect "Resume a refused run only once" 0 "2" sh -c "$runs_of" _ "$sandbox/fakelog"
  fresh
  FAKE_OUT=continued expect "Name the refused command, not a later successful one" 1 "(denied_actions: sed -n 1p a.txt)" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  fresh
  FAKE_OUT=around expect "A finished report counts despite a refused action" 0 "Report" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  expect "Do not resume a finished run" 0 "1" sh -c "$runs_of" _ "$sandbox/fakelog"
  fresh
  FAKE_OUT=progress expect "Agy progress text only exits 1" 1 "does not end with ALICE_DONE" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  expect "Do not resume without a refused action" 0 "1" sh -c "$runs_of" _ "$sandbox/fakelog"
  # Occupied executors and duplicate dispatches.
  dpreset
  wait_for_r5_pid() { for l in $(seq 1 300); do "$here/rowstate.sh" --state-dir "$st" get R5 pid >/dev/null 2>&1 && break; sleep 0.2; done; }
  : > "$hold"; ( FAKE_HOLD="$hold" dp R5 --skip codex --quota-json "$(quota grok)" >/dev/null 2>&1 ) & bg=$!
  wait_for_r5_pid
  expect "If all eligible executors are occupied, exit 31" 31 "busy" dp R6 --grade mid --quota-json "$(quota grok)"
  expect "Do not launch the same row twice" 2 "already running" dp R5 --fix "$fx" --quota-json "$(quota grok)"
  rm -f "$hold"; wait "$bg"
  dpreset
  : > "$hold"; ( FAKE_HOLD="$hold" dp R5 --skip codex --quota-json "$(quota grok)" >/dev/null 2>&1 ) & bg=$!
  wait_for_r5_pid
  expect "Another row skips the occupied executor" 0 "grok: busy with row R5" dp --dry-run R6 --grade mid --quota-json "$(quota grok claude)"
  rm -f "$hold"; wait "$bg"
  expect "An inactive in-progress row releases its executor" 0 "Executor: grok" dp --dry-run R6 --grade mid --quota-json "$(quota grok claude)"
  expect "No eligible executor exits 30 with recheck_at" 30 "claude.recheck_at 1796725200" dp R6 --grade mid --quota-json "$(quota)"
  # A signal stops ap-run and the executor and clears the PID and lock.
  dpreset
  ( exec env PATH="$sandbox/fakebin:$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" FAKE_LOG="$sandbox/fakelog" FAKE_SLEEP=23 FAKE_REMOTE="$sandbox/dp-remote.git" \
      "$here/dispatch.sh" --root "$d" --state-dir "$st" R5 --skip codex --skip grok --quota-json "$(quota agy)" >/dev/null 2>&1 ) & bg=$!
  for l in $(seq 1 50); do p=$("$here/rowstate.sh" --state-dir "$st" get R5 pid 2>/dev/null || true); [ -z "$p" ] || [ "$p" = "$bg" ] || break; sleep 0.2; done
  sleep 1; kill -TERM "$bg"; wait "$bg"; l=$?
  [ "$l" = 143 ] && echo "ok   Dispatch exits 143 on TERM" || { echo "FAIL Signal yielded exit $l"; fails=$((fails+1)); }
  sleep 0.3
  if pgrep -f 'sleep 23' >/dev/null; then echo "FAIL The executor survived dispatch termination"; fails=$((fails+1)); pkill -f 'sleep 23'; else echo "ok   Dispatch termination stops the executor"; fi
  expect "Clear PID after a signal" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 pid
  expect "Record the signal on interrupted row state" 0 "signal TERM" "$here/rowstate.sh" --state-dir "$st" get R5 interrupted
  expect "An interrupted row releases its executor" 0 "Executor: agy" dp --dry-run R6 --grade mid --quota-json "$(quota agy)"
  if bash -c '. "$1/aplock.sh"; lock_take "$2" 1 probe 2>/dev/null' _ "$here" "$sandbox/dispatch.lock"; then echo "ok   Dispatch termination releases the lock"; else echo "FAIL Could not acquire the lock within one second after termination"; fails=$((fails+1)); fi
  # Concurrent dispatches must select different executors under the selection lock.
  dpreset; "$here/rowstate.sh" --state-dir "$st" set R5 status=hold-blocked
  git -C "$d" worktree add -q -b srd-R6 "$sandbox/dp-R6" "$base"
  ( FAKE_SLEEP=2 dpr "$d" R5 --quota-json "$(quota agy grok)" > "$sandbox/race5" 2>&1 ) &
  ( FAKE_SLEEP=2 dpr "$sandbox/dp-R6" R6 --grade mid --quota-json "$(quota agy grok)" > "$sandbox/race6" 2>&1 ) &
  wait
  e5=$("$here/rowstate.sh" --state-dir "$st" get R5 executor); e6=$("$here/rowstate.sh" --state-dir "$st" get R6 executor)
  expect "Redispatch clears the interruption marker" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 interrupted
  expect "Record each new row once in the run ledger" 0 "" sh -c 'grep -qx R5 "$1" && grep -qx R6 "$1" && [ "$(grep -c . "$1")" = "$(sort -u "$1" | grep -c .)" ]' _ "$sandbox/run-rows"
  [ -n "$e5" ] && [ -n "$e6" ] && [ "$e5" != "$e6" ] && echo "ok   Concurrent dispatches use different executors ($e5, $e6)" || { echo "FAIL Concurrent dispatch executors R5=$e5 R6=$e6: $(cat "$sandbox/race5" "$sandbox/race6")"; fails=$((fails+1)); }
  git -C "$d" worktree remove --force "$sandbox/dp-R6"; git -C "$d" branch -q -D srd-R6
  rm -rf "$st/R6.json" "$sandbox/runs/R6"; "$here/rowstate.sh" --state-dir "$st" set R5 status=in-progress
  # parallel off defers new work while another row is active. Resume and fix can proceed.
  sed -i.bak -e 's/^- `parallel`: `on`/- `parallel`: `off`/' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  expect "parallel off exits 31 when another row is active" 31 "parallel off: row R5 is in-progress" dp R6 --grade mid --quota-json "$(quota agy grok codex claude)"
  expect "Dry run explains why parallel off blocks dispatch" 0 "parallel off: row R5 is in-progress" dp --dry-run R6 --grade mid --quota-json "$(quota agy grok codex claude)"
  "$here/rowstate.sh" --state-dir "$st" set R5 status="merge-pending" head="$base"
  expect "parallel off exits 31 when a row is merge-pending" 31 "parallel off: row R5 is merge-pending" dp R6 --grade mid --quota-json "$(quota agy grok codex claude)"
  "$here/rowstate.sh" --state-dir "$st" set R5 status=in-progress
  git -C "$d" checkout -q -- CLAUDE.md
  # Run budget: max parallel, max rows and quota unknown.
  dcfg() { printf '%s\n' "$1" > "$sandbox/dcfg.tmp"; sed -i.bak -e '/^- .parallel./r '"$sandbox/dcfg.tmp" "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"; }
  dcfg '- `max parallel`: `1`'
  expect "max parallel exits 31 at the limit" 31 "max parallel 1: row R5 is in-progress" dp R6 --grade mid --quota-json "$(quota agy grok codex claude)"
  git -C "$d" checkout -q -- CLAUDE.md; dcfg '- `max parallel`: `2`'
  out=$(dp --dry-run R6 --grade mid --quota-json "$(quota agy grok codex claude)" 2>&1)
  case "$out" in *"max parallel"*) echo "FAIL max parallel 2 blocked with one active row: $out"; fails=$((fails+1)) ;; *"Executor: codex"*) echo "ok   max parallel below the limit allows dispatch" ;; *) echo "FAIL max parallel 2 preview: $out"; fails=$((fails+1)) ;; esac
  git -C "$d" checkout -q -- CLAUDE.md; dcfg '- `max rows`: `2`'
  printf 'X1\nX2\n' > "$sandbox/run-rows"
  expect "max rows exits 32 once the run dispatched that many rows" 32 "max rows reached: 2 of 2" dp R6 --grade mid --quota-json "$(quota agy grok codex claude)"
  expect "max rows leaves row state alone" 1 "" "$here/rowstate.sh" --state-dir "$st" get R6 status
  expect "Dry run explains the max rows limit" 0 "max rows: 2 of 2" dp --dry-run R6 --grade mid --quota-json "$(quota agy grok codex claude)"
  printf 'X1\nR6\n' > "$sandbox/run-rows"
  out=$(dp --dry-run R6 --grade mid --quota-json "$(quota agy grok codex claude)" 2>&1)
  case "$out" in *"max rows"*) echo "FAIL A row already counted this run was blocked: $out"; fails=$((fails+1)) ;; *"Executor: codex"*) echo "ok   A row already counted this run is not blocked again" ;; *) echo "FAIL max rows recount preview: $out"; fails=$((fails+1)) ;; esac
  printf 'X1\nX2\n' > "$sandbox/run-rows"
  expect "--new-run starts a new run" 0 "new run" dp --new-run
  expect "--new-run clears the run ledger" 0 "" test ! -e "$sandbox/run-rows"
  expect "A new run dispatches again" 0 "Executor: codex" dp --dry-run R6 --grade mid --quota-json "$(quota agy grok codex claude)"
  expect "--new-run takes no row" 2 "takes no row" dp --new-run R6
  git -C "$d" checkout -q -- CLAUDE.md
  printf '{"agy":{"eligible":true,"unmetered":true,"reason":"no reader"},"checked_at":0}\n' > "$sandbox/q-unmetered.json"
  expect "quota unknown defaults to allow" 0 "Executor: agy" dp --dry-run R6 --grade mid --quota-json "$sandbox/q-unmetered.json"
  dcfg '- `quota unknown`: `hold`'
  expect "quota unknown hold makes an unmetered executor ineligible" 0 "agy: quota ineligible(quota unknown (quota unknown: hold))" dp --dry-run R6 --grade mid --quota-json "$sandbox/q-unmetered.json"
  expect "quota unknown hold exits 30 and says to stop without a recheck" 30 "quota unknown is hold" dp R6 --grade mid --quota-json "$sandbox/q-unmetered.json"
  git -C "$d" checkout -q -- CLAUDE.md
  # Refuse quotes or backslashes in executor commands before writing JSON allow rules.
  sed -i.bak -e 's/^- `executor tests`: `go test; dart format`/- `executor tests`: `go test -run "X"`/' "$d/CLAUDE.md"; rm -f "$d/CLAUDE.md.bak"
  expect "Reject quotes in executor test rules" 2 "JSON allow rule" dp --dry-run R5 --quota-json "$(quota agy)"
  git -C "$d" checkout -q -- CLAUDE.md
  # Apply the same rule to baseline commands.
  sed -i.bak -e 's#^- `baseline tests`: .*#- `baseline tests`: `go test ./x -run "X"`#' "$d/CLAUDE.md"; rm -f "$d/CLAUDE.md.bak"
  expect "Reject quotes in baseline test rules" 2 "JSON allow rule" dp --dry-run R5 --quota-json "$(quota agy)"
  sed -i.bak -e 's#^- `baseline tests`: .*#- `baseline tests`: `go test ./x -run a\\\\b`#' "$d/CLAUDE.md"; rm -f "$d/CLAUDE.md.bak"
  expect "Reject backslashes in baseline test rules" 2 "JSON allow rule" dp --dry-run R5 --quota-json "$(quota agy)"
  git -C "$d" checkout -q -- CLAUDE.md
  # The main agent dispatches Claude through Agent.
  "$here/rowstate.sh" --state-dir "$st" set R5 status=done
  git -C "$d" checkout -q -b srd-R6 "$base"; dpreset
  expect "Claude selection exits 20 with prompt path and model" 20 "Agent (model: sonnet, effort: medium)" dp R6 --grade mid --quota-json "$(quota claude)"
  expect "Claude selection writes row state" 0 "claude" "$here/rowstate.sh" --state-dir "$st" get R6 executor
  expect "Write the Claude prompt file" 0 "" sh -c 'ls "$1"/*-claude/prompt.md' _ "$sandbox/runs/R6"
  expect "A new Claude prompt includes the absolute row worktree path" 0 "Row worktree: $(cd "$d" && pwd -P)" cat "$(ls -d "$sandbox/runs/R6"/*-claude | tail -1)/prompt.md"
  expect "Constrain Claude to the row worktree" 0 "Work only in this directory" cat "$(ls -d "$sandbox/runs/R6"/*-claude | tail -1)/prompt.md"
  expect "Claude selection does not record a PID" 1 "" "$here/rowstate.sh" --state-dir "$st" get R6 pid
  [ ! -f "$sandbox/runs/R6/sent.md" ] && echo "ok   No sent.md before recording dispatch" || { echo "FAIL Claude selection wrote sent.md early"; fails=$((fails+1)); }
  "$here/rowstate.sh" --state-dir "$st" set R6 started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"   # The sandbox time limit is 120 seconds
  expect "A pending Claude send occupies the executor" 0 "claude: busy with row R6" dp --dry-run R5 --quota-json "$(quota claude)"
  expect "Require a row run directory for --sent" 2 "run directory" dp R6 --sent "$sandbox" --session agent-1
  expect "--sent records Claude dispatch and session" 0 "Recorded send" dp R6 --sent "$(ls -d "$sandbox/runs/R6"/*-claude | tail -1)" --session agent-1
  expect "--sent writes sent.md" 0 "brief.sh row=R6" cat "$sandbox/runs/R6/sent.md"
  expect "--sent records the session" 0 "agent-1" "$here/rowstate.sh" --state-dir "$st" get R6 session
  expect "--sent records agent_at while the subagent is active" 0 "T" "$here/rowstate.sh" --state-dir "$st" get R6 agent_at
  "$here/rowstate.sh" --state-dir "$st" set R6 agent_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  expect "Claude dispatch occupies the slot until checks start" 0 "claude: busy with row R6" dp --dry-run R5 --quota-json "$(quota claude)"
  "$here/rowstate.sh" --state-dir "$st" set R6 agent_at=2026-01-01T00:00:00Z
  expect "An expired Claude dispatch no longer occupies the slot" 0 "Executor: claude" dp --dry-run R5 --quota-json "$(quota claude)"
  "$here/rowstate.sh" --state-dir "$st" set R6 agent_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  expect "Claude resume uses SendMessage" 20 "SendMessage(to: agent-1)" dp R6 --grade mid --fix "$fx" --quota-json "$(quota)"
  expect "Claude resume puts the worktree path after its header" 0 "# Resume row R6

## Working directory (dispatch.sh)
Row worktree: $(cd "$d" && pwd -P)" cat "$(ls -d "$sandbox/runs/R6"/*-claude | tail -1)/prompt.md"
  # Refuse dispatch from a different branch.
  expect "Reject dispatch from the wrong branch" 2 "row branch srd-R5b" dp R5b --grade mid --quota-json "$(quota agy)"
}

# Test executor tables, models, ask, quota, and --start in a separate sandbox.
t_dispatch-start() {
  local d="$sandbox/dp" st="$sandbox/dpst" out="$sandbox/dry.txt" fx="$sandbox/fix.md" base l bg
  dp_box || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  base=$(git -C "$d" rev-parse HEAD)
  printf 'Review finding: fix the test name.\n' > "$fx"
  # Reject empty TSV fields without shifting later columns.
  rm -rf "$sandbox/skillcopy"; mkdir -p "$sandbox/skillcopy"; cp -R "$here" "$here/../executor-githooks" "$here/../executors.tsv" "$sandbox/skillcopy/" && rm -rf "$sandbox/work" && cp -R "$here/../../work" "$sandbox/work"
  awk -F'\t' -v OFS='\t' '$1 == "grok" { $3 = "" } { print }' "$here/../executors.tsv" > "$sandbox/skillcopy/executors.tsv"
  expect "Reject an empty TSV cell with its column number" 2 "column 3 is empty" env PATH="$sandbox/fakebin:$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" \
    "$sandbox/skillcopy/scripts/dispatch.sh" --root "$d" --state-dir "$st" --dry-run R5 --quota-json "$(quota grok)"
  mkdir -p "$sandbox/home/.config/alice"
  local mt="$sandbox/home/.config/alice/models.tsv"
  # Read the model from the model table.
  awk -F'\t' -v OFS='\t' '$1 == "grok" { $2 = "grok-user-model" } { print }' "$mt" > "$mt.new" && mv "$mt.new" "$mt"
  expect "Read the executor model from the model table" 0 "--model grok-user-model" dp R5 --dry-run --quota-json "$(quota grok)"
  models_fixture > "$mt"
  mkdir -p "$sandbox/mten/alice" && printf 'tool\thigh\tmid\tadvisory\nclaude\topus@medium\tsonnet@medium\topus@high\n' > "$sandbox/mten/alice/models.tsv"
  expect "Accept the English model table header" 0 "" env XDG_CONFIG_HOME="$sandbox/mten" "$here/models.sh" check
  expect "List only tools, not the English header" 0 "" sh -c 'test "$(XDG_CONFIG_HOME="$1" "$2" list --role advisory)" = claude' _ "$sandbox/mten" "$here/models.sh"
  expect "Read the advisory role by its English name" 0 "opus@high" env XDG_CONFIG_HOME="$sandbox/mten" "$here/models.sh" get claude advisory
  expect "Suggest a table with the English header" 0 "" sh -c '"$1" detect | head -1 | grep -qx "$(printf "tool\thigh\tmid\tadvisory")"' _ "$here/models.sh"
  printf 'executor\tstart\tresume\tsession\tresult\tadvisory\tadvisory result\n' > "$sandbox/mten/alice/executors.tsv"
  expect "Skip the English executor table header" 0 "" env XDG_CONFIG_HOME="$sandbox/mten" "$here/models.sh" check
  printf 'other\tstart\tresume\tsession\tresult\tadvisory\tadvisory result\n' > "$sandbox/mten/alice/executors.tsv"
  expect "Treat any other first column as an executor row" 2 "lacks {prompt}" env XDG_CONFIG_HOME="$sandbox/mten" "$here/models.sh" check
  rm -f "$sandbox/mten/alice/executors.tsv"
  # User executor entries override only the command template.
  awk -F'\t' -v OFS='\t' '$1 == "grok" { sub(/--trust/, "--trust --user-override", $2); print }' "$here/../executors.tsv" > "$sandbox/home/.config/alice/executors.tsv"
  expect "A same-name user executor overrides the built-in row" 0 "--user-override" dp R5 --dry-run --quota-json "$(quota grok)"
  expect "Keep built-in entries without user overrides" 0 "Model: Gemini 4 Neon (Medium)" dp R5 --dry-run --quota-json "$(quota agy)"
  # A new executor must be defined and enabled in the model table.
  printf 'newx\techo {prompt}\techo {session}\tjson:.s\tjson:.\t-\t-\n' >> "$sandbox/home/.config/alice/executors.tsv"
  printf '{"agy":{"eligible":false,"reason":"r"},"grok":{"eligible":false,"reason":"r"},"codex":{"eligible":false,"reason":"r"},"claude":{"eligible":false,"reason":"r"},"newx":{"eligible":true,"reason":"r"}}\n' > "$sandbox/q-newx.json"
  expect "Reject selection when enabled tools cannot pass quota" 30 "No executor passed the quota gate" dp R5 --quota-json "$sandbox/q-newx.json"
  printf 'newx\ta\tb\t-\n' >> "$mt"
  expect "Consider enabled custom tools in model-table order" 0 "- agy: quota ineligible(r)
Executor: newx" dp R5 --dry-run --quota-json "$sandbox/q-newx.json"
  printf 'nox\techo {prompt}\t-\t-\t-\t-\t-\n' >> "$sandbox/home/.config/alice/executors.tsv"
  printf 'nox\ta\tb\t-\n' >> "$mt"
  sed -i.bak 's/^nox\techo /nox\tno-such-cli-x /' "$sandbox/home/.config/alice/executors.tsv" && rm -f "$sandbox/home/.config/alice/executors.tsv.bak"
  expect "Reject an enabled tool missing its command" 2 "command no-such-cli-x is missing from PATH" dp R5 --dry-run --quota-json "$sandbox/q-newx.json"
  printf 'ghost\ta\tb\t-\n' >> "$mt"
  expect "Reject an enabled tool missing its definition" 2 "ghost: no executor definition" dp R5 --dry-run --quota-json "$sandbox/q-newx.json"
  models_fixture > "$mt"
  printf 'bad\tonly\n' >> "$sandbox/home/.config/alice/executors.tsv"
  expect "Name the invalid user executor table" 2 ".config/alice/executors.tsv format error" dp R5 --dry-run --quota-json "$(quota grok)"
  rm -f "$sandbox/home/.config/alice/executors.tsv"
  # Reject the old seven-column table with high and mid entries.
  printf 'grok\tgrok-4.7-xhigh\tgrok-4.7-high\tcursor-agent -p {prompt}\t-\tjson:.s\tjson:.\n' > "$sandbox/home/.config/alice/executors.tsv"
  expect "Reject an old executor table without {prompt}" 2 "start column lacks {prompt}" dp R5 --dry-run --quota-json "$(quota grok)"
  rm -f "$sandbox/home/.config/alice/executors.tsv"
  expect "Use the plugin's command template without an override" 0 "--workspace $(cd "$d" && pwd -P) --model grok-4.7-xhigh" dp R5 --dry-run --quota-json "$(quota grok)"
  # Without a model table, only Claude is available.
  mv "$mt" "$mt.off"
  expect "Use only Claude when the user model table is absent" 0 "Executor: claude  Model: opus" dp R5 --dry-run --quota-json "$(quota agy grok codex claude)"
  mv "$mt.off" "$mt"
  printf '{"min_5h": 75}\n' > "$sandbox/home/.config/alice/quota.json"
  expect "~/.config/alice/quota.json min_5h overrides the default quota threshold" 0 "75.0" env HOME="$sandbox/home" python3 -I -B -c 'import importlib.util, sys; s = importlib.util.spec_from_file_location("q", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); print(m.user_min_5h())' "$here/agent-quota.py"
  rm -f "$sandbox/home/.config/alice/quota.json"
  # ask uses the advisor's model and command template for one request.
  local ak="$sandbox/askroot"; rm -rf "$ak"; mkdir -p "$ak"; printf 'Question\n' > "$sandbox/ask-q.md"
  askx() { env PATH="$sandbox/fakebin:$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" FAKE_LOG="$sandbox/fakelog" "$here/ask.sh" "$@"; }
  expect "ask: show advisory tools and invocation methods" 0 "codex	gpt-6.3-astra@low	Shell" askx --panel
  expect "ask: reject a disabled advisory role" 2 "Advisory role disabled" askx --root "$ak" grok "$sandbox/ask-q.md"
  expect "ask: exit 20 and print model settings for Claude through Agent" 20 "effort: high" askx --root "$ak" claude "$sandbox/ask-q.md"
  expect "ask: return the advisory result from a shell tool" 0 "stub Codex final message" askx --root "$ak" codex "$sandbox/ask-q.md"
  expect "ask: invoke the advisory command in read-only mode" 0 "arg=read-only" cat "$(lastlog codex)"
  expect "ask: extract the advisory result from JSON" 0 "stub agy response" askx --root "$ak" agy "$sandbox/ask-q.md"
  FAKE_OUT=empty expect "ask: empty answer exits 1" 1 "answer missing" askx --root "$ak" agy "$sandbox/ask-q.md"
  # Check enabled tools. A missing command disqualifies only that tool, and Claude may run without the status-line cache.
  env PATH="$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" python3 -I "$here/agent-quota.py" > "$sandbox/aq.json" 2>&1
  expect "Quota: a missing command disqualifies only that tool" 0 "true" jq -e '.codex.eligible == false and (.codex.reason | test("missing from PATH")) and .agy.eligible == false' "$sandbox/aq.json"
  expect "Quota: Claude without a status-line cache is eligible without a lookup" 0 "true" jq -e '.claude.eligible == true and .claude.unmetered == true' "$sandbox/aq.json"
  expect "Quota: check only tools in the model table" 0 "true" jq -e '(keys - ["checked_at"] | sort) == (["agy","claude","codex","grok"])' "$sandbox/aq.json"
  expect "Quota: without an override the threshold is 90" 0 "90" env HOME="$sandbox/home" python3 -I -B -c 'import importlib.util, sys; s = importlib.util.spec_from_file_location("q", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); print(m.user_min_5h())' "$here/agent-quota.py"
  # --start creates the branch and worktree from the target tip, then dispatches.
  dpreset; git -C "$d" checkout -q main
  expect "--start dry run creates nothing" 0 "--start preview" dp --dry-run R5b --grade mid --start "$sandbox/dp-R5b" --quota-json "$(quota agy)"
  expect "Claude dry run points to the planned worktree" 0 "Row worktree: $(cd "$sandbox" && pwd -P)/dp-R5b" dp --dry-run R5b --grade mid --start "$sandbox/dp-R5b" --quota-json "$(quota claude)"
  local pw; pw="$(cd "$sandbox" && pwd -P)"
  expect "Normalize a trailing slash for --start" 0 "Row worktree: $pw/dp-n1
" dp --dry-run R5b --grade mid --start "$sandbox/dp-n1/" --quota-json "$(quota claude)"
  expect "Normalize a trailing dot for --start" 0 "Row worktree: $pw/dp-n1
" dp --dry-run R5b --grade mid --start "$sandbox/dp-n1/." --quota-json "$(quota claude)"
  expect "Normalize redundant slash and dot segments for --start" 0 "Row worktree: $pw/dp-n1/a/b
" dp --dry-run R5b --grade mid --start "$sandbox//dp-n1/./a//b" --quota-json "$(quota claude)"
  expect "Normalize a parent segment in an existing path for --start" 0 "Row worktree: $pw/dp-n1
" dp --dry-run R5b --grade mid --start "$sandbox/dp/../dp-n1" --quota-json "$(quota claude)"
  expect "Reject a parent segment in the missing path before creating anything" 2 "contains '..'" dp --dry-run R5b --grade mid --start "$sandbox/dp-n1/../dp-n2" --quota-json "$(quota claude)"
  expect "Resolve relative paths from the current directory" 0 "Row worktree: $pw/dp-rel
" sh -c 'cd "$1" && shift && "$@"' _ "$sandbox" env PATH="$sandbox/fakebin:$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" "$here/dispatch.sh" --root "$d" --state-dir "$st" --dry-run R5b --grade mid --start dp-rel/ --quota-json "$(quota claude)"
  [ ! -e "$sandbox/dp-n1" ] && [ ! -e "$sandbox/dp-rel" ] || { echo "FAIL Dry run created a directory"; fails=$((fails+1)); }
  [ ! -e "$sandbox/dp-R5b" ] && echo "ok   Dry run created no worktree" || { echo "FAIL --start dry run created a worktree"; fails=$((fails+1)); }
  expect "Reject an unstartable row before creating its worktree" 2 "dependencies still open: R5" dp R7 --grade mid --start "$sandbox/dp-R7" --quota-json "$(quota agy)"
  [ ! -e "$sandbox/dp-R7" ] && echo "ok   A refusal created no worktree" || { echo "FAIL Refusal left a worktree"; fails=$((fails+1)); }
  expect "Dispatch a new row with --start" 0 "Started row R5b from main: branch srd-R5b" dp R5b --grade mid --start "$sandbox/dp-R5b" --quota-json "$(quota agy)"
  expect "Check out the row branch in the new worktree" 0 "srd-R5b" git -C "$sandbox/dp-R5b" symbolic-ref --short HEAD
  expect "Record the new worktree in row state" 0 "$(cd "$sandbox/dp-R5b" && pwd -P)" "$here/rowstate.sh" --state-dir "$st" get R5b worktree
  expect "Set the new base to the target tip" 0 "$(git -C "$d" rev-parse main)" "$here/rowstate.sh" --state-dir "$st" get R5b base
  expect "Run the executor in the new worktree" 0 "cwd=$(cd "$sandbox/dp-R5b" && pwd -P)" cat "$(lastlog agy)"
  expect "Reject --start for an active row" 2 "already in-progress" dp R5b --grade mid --start "$sandbox/dp-R5b2" --quota-json "$(quota agy)"
  "$here/rowstate.sh" --state-dir "$st" set R5b status=hold-blocked
  expect "Reject --start when the branch already exists" 2 "Row branch srd-R5b already exists" dp R5b --grade mid --start "$sandbox/dp-R5b2" --quota-json "$(quota agy)"
  expect "Reject combining --start with --fix" 2 "--start is for a new row" dp R5b --grade mid --start "$sandbox/x" --fix "$fx" --quota-json "$(quota agy)"
  git -C "$d" worktree remove --force "$sandbox/dp-R5b"
  # Run preflight before creating a branch, worktree, or state entry.
  printf '%s\n' '- [ ] R10 New row without a grade — depends: none' >> "$d/docs/plans/plan_a.md"
  grep -qF 'preflight' "$d/CLAUDE.md" || { printf '%s\n' '- `preflight`: `test ! -e NOPRE`' > "$sandbox/pre.tmp"; sed -i.bak -e '/^- .parallel./r '"$sandbox/pre.tmp" "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"; }
  git -C "$d" -c user.name=t -c user.email=t@t commit -qam "R10"
  nothing_left() {
    if [ ! -e "$sandbox/dp-R10" ] && ! git -C "$d" rev-parse -q --verify refs/heads/srd-R10 >/dev/null && ! "$here/rowstate.sh" --state-dir "$st" exists R10; then
      echo "ok   $1 created no worktree, branch, or state"
    else echo "FAIL --start created state or Git objects after $1"; fails=$((fails+1)); fi
  }
  expect "Reject missing grade before creating a worktree" 2 "grade: high|mid" dp R10 --start "$sandbox/dp-R10" --quota-json "$(quota agy)"
  nothing_left "Grade rejection"
  touch "$d/NOPRE"
  expect "Reject failing preflight before creating a worktree" 2 "Preflight failed" dp R10 --grade mid --start "$sandbox/dp-R10" --quota-json "$(quota agy)"
  rm -f "$d/NOPRE"; nothing_left "Preflight failed"
  expect "Stop before creation if no executor passes quota" 30 "quota gate" dp R10 --grade mid --start "$sandbox/dp-R10" --quota-json "$(quota)"
  nothing_left "exit 30"
  "$here/rowstate.sh" --state-dir "$st" set R6 status=in-progress   # Another active row blocks serial dispatch
  sed -i.bak -e 's/^- `parallel`: `on`/- `parallel`: `off`/' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  git -C "$d" -c user.name=t -c user.email=t@t commit -qam "parallel off"
  expect "Check parallel off before creating the worktree" 31 "parallel off" dp R10 --grade mid --start "$sandbox/dp-R10" --quota-json "$(quota agy)"
  nothing_left "exit 31"
  git -C "$d" reset -q --hard HEAD~1
  printf '%s\n' '- `max rows`: `1`' > "$sandbox/mr.tmp"; sed -i.bak -e '/^- .parallel./r '"$sandbox/mr.tmp" "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  git -C "$d" -c user.name=t -c user.email=t@t commit -qam "max rows"
  printf 'X1\n' > "$sandbox/run-rows"
  expect "Check max rows before creating the worktree" 32 "max rows reached: 1 of 1" dp R10 --grade mid --start "$sandbox/dp-R10" --quota-json "$(quota agy)"
  nothing_left "exit 32"
  git -C "$d" reset -q --hard HEAD~1; rm -f "$sandbox/run-rows"
  echo x > "$d/CLAUDE.md.dirty"; echo "# Local edit" >> "$d/CLAUDE.md"
  expect "Reject --start with a dirty main worktree" 2 "has local changes" dp R10 --grade mid --start "$sandbox/dp-R10" --quota-json "$(quota agy)"
  git -C "$d" checkout -q -- CLAUDE.md; rm -f "$d/CLAUDE.md.dirty"
  # Exit 20 records the pending Claude dispatch and its hash. --sent clears it.
  "$here/rowstate.sh" --state-dir "$st" set R6 status=done
  expect "--start with Claude selected exits 20" 20 "Started row R10" dp R10 --grade mid --start "$sandbox/dp-R10" --quota-json "$(quota claude)"
  expect "Record the worktree even when dispatching to Claude" 0 "$(cd "$sandbox/dp-R10" && pwd -P)" "$here/rowstate.sh" --state-dir "$st" get R10 worktree
  local pd
  pd=$("$here/rowstate.sh" --state-dir "$st" get R10 pending)
  expect "The Claude prompt points to the newly created worktree" 0 "Row worktree: $(cd "$sandbox/dp-R10" && pwd -P)
" cat "$pd/prompt.md"
  expect "Hash prompt.md without the trailing newline" 0 "$(printf '%s' "$(cat "$pd/prompt.md")" | shasum -a 256 | cut -c1-64)" "$here/rowstate.sh" --state-dir "$st" get R10 pending_sha
  expect "Record a pending dispatch with --sent" 0 "Recorded send" dp R10 --sent "$pd" --session agent-9
  expect "--sent clears pending dispatch state" 1 "" "$here/rowstate.sh" --state-dir "$st" get R10 pending_sha
  git -C "$d" worktree remove --force "$sandbox/dp-R10"
  # Reopen a row with records from an old held attempt whose branch and worktree are gone.
  printf '%s\n' '- [ ] R11 Reopened row — depends: none — grade: mid' >> "$d/docs/plans/plan_a.md"
  git -C "$d" -c user.name=t -c user.email=t@t commit -qam "R11"
  "$here/rowstate.sh" --state-dir "$st" set R10 status=cancelled
  "$here/rowstate.sh" --state-dir "$st" set R11 status=hold-blocked worktree=/nowhere/old branch=srd-R11 base="$base" check_fails=1 session=old-sess
  expect "Start a fresh attempt for a previously held row" 20 "Started row R11" dp R11 --start "$sandbox/dp-R11" --quota-json "$(quota claude)"
  expect "Record the new attempt's worktree" 0 "$(cd "$sandbox/dp-R11" 2>/dev/null && pwd -P)" "$here/rowstate.sh" --state-dir "$st" get R11 worktree
  expect "A fresh start clears the earlier check failure count" 1 "" "$here/rowstate.sh" --state-dir "$st" get R11 check_fails
  expect "A fresh start clears the earlier session" 1 "" "$here/rowstate.sh" --state-dir "$st" get R11 session
  git -C "$d" worktree remove --force "$sandbox/dp-R11" 2>/dev/null; git -C "$d" branch -D srd-R11 >/dev/null 2>&1
  "$here/rowstate.sh" --state-dir "$st" set R11 status=cancelled
  # If corrupt state causes begin to fail, clean up the new branch and worktree.
  printf '%s\n' '- [ ] R12 Failure after creation — depends: none — grade: mid' >> "$d/docs/plans/plan_a.md"
  git -C "$d" -c user.name=t -c user.email=t@t commit -qam "R12"
  printf '[]\n' > "$st/R12.json"
  expect "State write failure exits 2 and reports cleanup" 2 "Removed unused worktree" dp R12 --start "$sandbox/dp-R12" --quota-json "$(quota claude)"
  if [ ! -e "$sandbox/dp-R12" ] && ! git -C "$d" rev-parse -q --verify refs/heads/srd-R12 >/dev/null; then echo "ok   Post-creation failure removes the worktree and branch"
  else echo "FAIL Post-creation failure left a worktree or branch"; fails=$((fails+1)); fi
  rm -f "$st/R12.json"
}

t_claude-quota() {
  local home="$sandbox/quota-home" input data
  input="$home/.claude/cache/statusline-input.json"
  mkdir -p "$(dirname "$input")"
  check_claude_quota() (
    set -o pipefail
    HOME="$home" XDG_CONFIG_HOME="$home/.config" python3 -I "$here/agent-quota.py" --only claude | jq -e "$1"
  )
  for data in '{}' '{"rate_limits":null}' '{"rate_limits":{}}'; do
    printf '%s\n' "$data" > "$input"
    expect "Claude is eligible without quota information ($data)" 0 "true" check_claude_quota \
      '.claude | .eligible and .unmetered and (has("recheck_at") | not) and (.reason | contains("No Claude quota information"))'
  done
  printf '%s\n' '{"rate_limits":{"five_hour":{}}}' > "$input"
  expect "Claude is ineligible when quota data lacks a weekly window" 0 "true" check_claude_quota '.claude.eligible == false'
  printf '{"rate_limits":{"seven_day":{"used_percentage":95,"resets_at":%s}}}\n' \
    "$(( $(date +%s) + 7 * 86400 ))" > "$input"
  expect "Reject Claude quota measurements beyond the weekly limit" 0 "true" check_claude_quota \
    '.claude | .eligible == false and .weekly_remaining_pct == 5 and .recheck_at > 0'
}

t_claude-hook() {
  local h="$here/claude-hook.sh" d="$sandbox/hook-proj" real_jq
  real_jq=$(command -v jq) || { echo "FAIL jq is missing"; fails=$((fails+1)); return; }
  # hk <tool> <agent ID or -> <command or prompt>: Run the PreToolUse hook and print its result.
  hk() {
    local tool="$1" aid="$2" body="$3" json out rc
    json=$("$real_jq" -n --arg t "$tool" --arg a "$aid" --arg b "$body" --arg cwd "${HKCWD:-$d}" \
      '{tool_name:$t, cwd:$cwd} + (if $a == "-" then {} else {agent_id:$a} end)
       + (if $t == "Bash" then {tool_input:{command:$b}} elif $t == "REPL" then {tool_input:{code:$b}} else {tool_input:{prompt:$b}} end)')
    # A five-second alarm catches hangs before the hook's own limit.
    # Use a separate process group so no surviving child can keep the output pipe open.
    out=$(printf '%s' "$json" | perl -e 'my $t = shift; my $p = fork; if (!$p) { setpgrp(0, 0); exec @ARGV } $SIG{ALRM} = sub { kill "KILL", -$p; exit 142 }; alarm $t; waitpid $p, 0; exit($? >> 8)' 5 "$h" 2>&1); rc=$?
    printf 'exit=%s %s' "$rc" "$out"
  }
  # chk <description> <expected fragment or empty> <hook result>
  chk() {
    local desc="$1" frag="$2" got="$3"
    case "$got" in exit=0*) ;; *) echo "FAIL $desc: expected exit 0: $got"; fails=$((fails+1)); return ;; esac
    if [ -z "$frag" ]; then
      if [ "$got" = "exit=0 " ]; then echo "ok   $desc"; else echo "FAIL $desc: expected no output: $got"; fails=$((fails+1)); fi
    else
      case "$got" in *"$frag"*) echo "ok   $desc" ;; *) echo "FAIL $desc: output lacks '$frag': $got"; fails=$((fails+1)) ;; esac
    fi
  }
  rm -rf "$d"; mkdir -p "$d" && git -C "$d" init -q && printf '## autopilot\n' > "$d/CLAUDE.md"
  mkdir -p "$sandbox/apdir" && printf '## autopilot\n' > "$sandbox/apdir/CLAUDE.md"
  export CLAUDE_PROJECT_DIR="$sandbox/apdir"
  rm -f "$XDG_CACHE_HOME/alice/hook-seen"
  chk "Skip when neither project directory nor cwd identifies an autopilot project" '' "$(CLAUDE_PROJECT_DIR= HKCWD=/ hk Bash sub1 'git commit --no-verify -m x')"
  expect "Skipped evaluation writes no hook-seen marker" 0 "" test ! -e "$XDG_CACHE_HOME/alice/hook-seen"
  mkdir -p "$sandbox/apcrlf" && printf '# x\r\n\r\n## autopilot\r\n' > "$sandbox/apcrlf/CLAUDE.md"
  chk "Find the autopilot section in a CRLF CLAUDE.md" '--no-verify is blocked' "$(CLAUDE_PROJECT_DIR="$sandbox/apcrlf" HKCWD=/ hk Bash - 'git commit --no-verify -m x')"
  rm -rf "$sandbox/apcrlf"
  local other="$sandbox/hook-other" plain="$sandbox/hook-plain"
  rm -rf "$other" "$plain"; mkdir -p "$other/sub" "$plain" && git -C "$other" init -q
  chk "Skip projects without CLAUDE.md" '' "$(CLAUDE_PROJECT_DIR="$other" HKCWD="$other" hk Bash sub1 'git commit --no-verify -m x')"
  printf '# Other project\n\n## Build\n- No autopilot settings\n' > "$other/CLAUDE.md"
  chk "Skip projects without an autopilot section" '' "$(CLAUDE_PROJECT_DIR="$other" HKCWD="$other/sub" hk Bash sub1 'git commit --no-verify -m x')"
  chk "Skip a non-repository project directory without autopilot settings" '' "$(CLAUDE_PROJECT_DIR="$plain" HKCWD="$plain" hk Bash sub1 'git commit --no-verify -m x')"
  chk "Apply the hook to a project with autopilot settings" '--no-verify is blocked' "$(CLAUDE_PROJECT_DIR="$d" HKCWD="$d" hk Bash sub1 'git commit --no-verify -m x')"
  chk "Apply the hook when cwd is an autopilot repository" '--no-verify is blocked' "$(CLAUDE_PROJECT_DIR="$other" HKCWD="$d" hk Bash sub1 'git commit --no-verify -m x')"
  printf '## autopilot\n' > "$plain/CLAUDE.md"
  chk "Apply the hook to a configured project directory outside Git" '--no-verify is blocked' "$(CLAUDE_PROJECT_DIR="$plain" HKCWD=/ hk Bash - 'git commit --no-verify -m x')"
  rm -rf "$other" "$plain"

  chk "Refuse git commit --no-verify" '"permissionDecision": "deny"' "$(hk Bash - 'git commit --no-verify -m x')"
  local failed_cache="$sandbox/failed-hook-cache" real_perl
  real_perl=$(command -v perl)
  mkdir -p "$sandbox/badscan"
  printf '#!/bin/bash\ncase "$1" in */cmdscan.pl) exit 1 ;; esac\nexec "$REAL_PERL" "$@"\n' > "$sandbox/badscan/perl"
  chmod +x "$sandbox/badscan/perl"
  chk "Allow the command when the Perl scanner fails" '' "$(XDG_CACHE_HOME="$failed_cache" REAL_PERL="$real_perl" PATH="$sandbox/badscan:$PATH" hk Bash - 'git commit --no-verify -m x')"
  expect "A failed Perl command check writes no hook-seen marker" 0 "" test ! -e "$failed_cache/alice/hook-seen"
  rm -f "$XDG_CACHE_HOME/alice/hook-seen"
  chk "The denial explains how to obtain a stamp" 'make verify for a stamp' "$(hk Bash - 'git commit -m x --no-verify')"
  expect "A deny decision still writes hook-seen" 0 "" test -s "$XDG_CACHE_HOME/alice/hook-seen"
  chk "Refuse git commit -n" '--no-verify is blocked' "$(hk Bash - 'git commit -n -m x')"
  chk "Refuse git push --no-verify" '--no-verify is blocked' "$(hk Bash - 'git -C /x push --no-verify origin main')"
  chk "Refuse changing core.hooksPath for commit" 'core.hooksPath is blocked' "$(hk Bash - 'git -c core.hooksPath=/dev/null commit -m x')"
  chk "Match core.hooksPath regardless of case" 'core.hooksPath is blocked' "$(hk Bash - 'git -c core.hookspath=/x merge y')"
  chk "Refuse a quoted core.hooksPath override" 'core.hooksPath is blocked' "$(hk Bash - 'git -c "core.hooksPath=/dev/null" commit -m x')"
  chk "Refuse changing core.hooksPath for push" 'core.hooksPath is blocked' "$(hk Bash - 'git -c core.hooksPath=/dev/null push origin x')"
  chk "Allow read-only Git configuration queries" '' "$(hk Bash sub1 'git -c core.hooksPath=/x config --get core.hooksPath')"
  chk "Allow status with a core.hooksPath override" '' "$(hk Bash - 'git -c core.hooksPath=/x status')"
  chk "Ignore a pipe inside quoted grep text" '' "$(hk Bash sub1 'grep -E "foo|git commit|bar" a.txt')"
  chk "Ignore a Git command inside single-quoted search text" '' "$(hk Bash sub1 "rg -n 'x; git merge y' . | head")"
  chk "Detect commit despite a quoted semicolon in its message" 'Subagent git commit is blocked' "$(hk Bash sub1 'git commit -m "a; b"')"
  chk "Detect a blocked command following quoted text and &&" '--no-verify is blocked' "$(hk Bash - 'echo "x|y" && git commit --no-verify')"
  chk "Inspect the second line of a multiline command" 'Subagent git push is blocked' "$(hk Bash sub1 'echo a
git push origin x')"
  chk "Refuse git branch -D" 'git branch -D is blocked' "$(hk Bash - 'git branch -D srd-06-11')"
  chk "Refuse git branch -fD" 'git branch -D is blocked' "$(hk Bash - 'git branch -fD srd-06-11')"
  chk "Inspect commands following &&" '--no-verify is blocked' "$(hk Bash - 'cd /x && git commit --no-verify')"
  chk "Inspect commands after a command separator" 'git branch -D is blocked' "$(hk Bash - 'git branch -d a; git branch -D b')"
  chk "Recognize commands with environment prefixes" '--no-verify is blocked' "$(hk Bash - 'FOO=1 git commit --no-verify')"
  chk "Refuse subagent git commit" 'Subagent git commit is blocked' "$(hk Bash sub1 'git commit -m x')"
  chk "Refuse subagent git push" 'Subagent git push is blocked' "$(hk Bash sub1 'git push origin main')"
  chk "Refuse subagent merge with git -C" 'Subagent git merge is blocked' "$(hk Bash sub1 'git -C /x merge --no-ff srd-x')"
  chk "Allow main-agent git commit" '' "$(hk Bash - 'git commit -m x')"
  chk "Allow main-agent merge and push" '' "$(hk Bash - 'git merge --no-ff srd-x && git push')"
  chk "Allow subagent status, diff, and add" '' "$(hk Bash sub1 'git status && git diff && git add -A')"
  chk "Allow git branch -d" '' "$(hk Bash - 'git branch -d srd-x')"
  chk "Ignore Git commands inside strings" '' "$(hk Bash - 'echo "git commit --no-verify"')"
  chk "Allow --no-verify on non-Git commands" '' "$(hk Bash - 'npm publish --no-verify')"
  # Allow the REPL call itself for all inputs so the hook does not disable code mode.
  chk "Allow REPL input containing --no-verify" '' "$(hk REPL - 'await $\`git commit --no-verify\`')"
  chk "Allow subagent REPL input" '' "$(hk REPL sub1 'await $\`git push\`')"
  chk "Allow REPL input containing git branch -D" '' "$(hk REPL - 'git branch -D x')"
  chk "Ignore unrecognized tool names" '' "$(hk Edit - 'git commit --no-verify')"
  # fail open
  local malformed
  malformed=$(printf 'not json{' | XDG_CACHE_HOME="$failed_cache" "$h" 2>&1)
  chk "Allow malformed JSON" '' "exit=$? $malformed"
  expect "Malformed JSON writes no hook-seen marker" 0 "" test ! -e "$failed_cache/alice/hook-seen"
  malformed=$(printf '{}' | XDG_CACHE_HOME="$failed_cache" "$h" 2>&1)
  chk "Allow JSON with no tool name" '' "exit=$? $malformed"
  expect "A missing tool name writes no hook-seen marker" 0 "" test ! -e "$failed_cache/alice/hook-seen"
  chk "Allow empty input" '' "exit=0 $(printf '' | "$h" 2>&1)"
  # Compare Agent and SendMessage with the pending Claude dispatch hash and warn on mismatch.
  local brief_p='<!-- brief.sh row=R2 plan=x.md -->
Work' psha
  psha=$(printf '%s' "$brief_p" | shasum -a 256 | cut -c1-64)
  chk "Allow unmarked review Agent prompts without a pending dispatch" '' "$(hk Agent - 'Review this diff')"
  mkdir -p "$d/.autopilot/rows" && printf '{"row":"R2","status":"in-progress"}\n' > "$d/.autopilot/rows/R2.json"
  chk "An in-progress row alone does not block a reviewer" '' "$(hk Agent - 'Review this diff')"
  chk "Warn when a brief marker arrives without a pending dispatch" 'without a pending dispatch.sh run' "$(hk Agent - "$brief_p")"
  case "$(hk Agent - "$brief_p")" in *deny*) echo "FAIL D4 denied the command"; fails=$((fails+1)) ;; *) echo "ok   D4 produced only a warning" ;; esac
  printf '{"row":"R2","status":"in-progress","pending":"/runs/R2/x-claude","pending_sha":"%s"}\n' "$psha" > "$d/.autopilot/rows/R2.json"
  chk "Accept the exact pending prompt.md" '' "$(hk Agent - "$brief_p")"
  chk "Ignore a trailing newline difference" '' "$(hk Agent - "$brief_p
")"
  chk "Accept matching SendMessage prompts" '' "$(hk SendMessage - "$brief_p")"
  chk "Warn when a marked prompt differs from prompt.md" 'Prompt differs from dispatch.sh output' "$(hk Agent - "$brief_p extra text")"
  chk "Point the mismatch warning to the pending prompt file" 'R2 /runs/R2/x-claude/prompt.md' "$(hk Agent - "$brief_p extra text")"
  chk "Warn on an unmarked Agent prompt while dispatch is pending" 'Claude executor dispatch is pending' "$(hk Agent - 'Work on this')"
  chk "Warn when a marked SendMessage prompt differs from prompt.md" 'Prompt differs from dispatch.sh output' "$(hk SendMessage - "$brief_p extra text")"
  rm -rf "$d/.autopilot"
  chk "Allow unmarked work when row state is removed" '' "$(hk Agent - 'Work on this')"
  # Block configured full checks for subagents while allowing the main agent and other commands.
  cat > "$d/CLAUDE.md" <<'MD'
## autopilot
- `plan files`: `docs/plans/plan_*.md`
- `check`: `make verify`
- `full check`: `make verify-full`
- `branch`: `srd-{row}`
- `guardrails`: `Rules`
- `time limit`: `60`
MD
  printf 'verify:\n\t@scripts/verify.sh\nverify-full:\n\t@scripts/verify.sh full\nlint:\n\tgo vet ./...\n' > "$d/Makefile"
  chk "Refuse subagent make verify" 'cannot run the full check (make verify)' "$(hk Bash sub1 'make verify')"
  chk "List baseline tests in the denial guidance" '\"baseline tests\"' "$(hk Bash sub1 'make verify')"
  chk "Suggest tests for changed packages" 'tests for changed packages' "$(hk Bash sub1 'make verify')"
  mkdir -p "$d/server/scripts" "$d/scripts" && : > "$d/scripts/verify.sh" && : > "$d/server/scripts/verify.sh"
  chk "Refuse subagent make verify-full" 'full check (make verify-full)' "$(hk Bash sub1 'cd server && make verify-full')"
  chk "Refuse direct calls to the full check recipe" 'full check (scripts/verify.sh)' "$(hk Bash sub1 './scripts/verify.sh full')"
  chk "Refuse the full check recipe invoked through Bash" 'full check (scripts/verify.sh)' "$(hk Bash sub1 'bash scripts/verify.sh')"
  chk "Refuse the full check recipe invoked by absolute path" 'full check (scripts/verify.sh)' "$(hk Bash sub1 "$d/scripts/verify.sh")"
  chk "Recognize full checks with environment prefixes" 'full check (make verify)' "$(hk Bash sub1 'FOO=1 make verify')"
  chk "Allow unrelated Make targets" '' "$(hk Bash sub1 'make lint && make verify-scope')"
  chk "Allow subagent package tests" '' "$(hk Bash sub1 'go test ./internal/x')"
  chk "Allow a full check command inside literal text" '' "$(hk Bash sub1 'echo "make verify"')"
  chk "Allow the main agent to run the full check" '' "$(hk Bash - 'make verify')"
  # Apply the same decision through wrappers, make options, shell -c, eval, absolute paths, and cd.
  local c
  for c in 'make -C . verify' "make -C $d verify" 'make -j4 verify' 'make -j 4 verify' 'make VAR=1 verify' 'make --no-print-directory verify' \
    'make all verify' 'timeout 3600 make verify' 'nice -n 5 make verify' 'env -i make verify' '/usr/bin/make verify' "bash -c 'make verify'" \
    'sh -c "make verify"' 'bash -xc "make verify"' 'bash -x scripts/verify.sh' 'eval make verify' 'xargs make verify' 'caffeinate -i make verify' \
    "cd $d && make verify" '(make verify)' 'make verify 2>&1 | tail' 'nohup ./scripts/verify.sh >/dev/null 2>&1 &'; do
    chk "Recognize wrapped full checks: $c" 'full check' "$(hk Bash sub1 "$c")"
  done
  chk "Inspect the repository entered through cd" 'full check (make verify)' "$(HKCWD=/ hk Bash sub1 "cd $d && make verify")"
  chk "Allow make verify outside the configured repository" '' "$(HKCWD=/ hk Bash sub1 'make verify')"
  # Resolve equivalent script paths in other worktrees.
  git -C "$d" add -A >/dev/null && git -C "$d" -c user.name=t -c user.email=t@t commit -qm hk && git -C "$d" worktree add -q -b hkw "$d-wt"
  local target deny='"permissionDecision": "deny"' opt
  target=$(git -C "$d" symbolic-ref --short HEAD)
  for opt in --force -f --force-with-lease --force-with-lease=row:abc --delete -uf; do
    chk "Refuse push $opt" "$deny" "$(hk Bash - "git push origin $opt row")"
    chk "Allow push option data $opt" '' "$(hk Bash - "git push -o $opt origin row")"
  done
  chk "Refuse a forced refspec" "$deny" "$(hk Bash - 'git push origin row +HEAD:other')"
  chk "Refuse force with an unresolved destination" "$deny" "$(HKCWD="$d-wt" hk Bash - 'git push origin "+HEAD:$(branch)"')"
  chk "Allow a normal refspec" '' "$(hk Bash - 'git push origin HEAD:other')"
  chk "Refuse a deletion refspec" "$deny" "$(hk Bash - 'git push origin :refs/heads/row')"
  chk "Allow a remote containing a colon" '' "$(hk Bash - 'git push host:repo row')"
  chk "Refuse a target push from a row" "$deny" "$(HKCWD="$d-wt" hk Bash - "git push origin $target")"
  chk "Refuse a qualified target destination" "$deny" "$(hk Bash - "git push origin row HEAD:refs/heads/$target")"
  chk "Refuse a wildcard covering the target" "$deny" "$(hk Bash - "git push origin 'refs/heads/*:refs/heads/*'")"
  chk "Allow pushing tags only" '' "$(hk Bash - 'git push origin --tags')"
  chk "Allow the target as a source" '' "$(hk Bash - "git push origin $target:row")"
  chk "Refuse implicit push on target" "$deny" "$(hk Bash - 'git push origin')"
  chk "Allow HEAD push on row" '' "$(HKCWD="$d-wt" hk Bash - 'git push origin HEAD')"
  # With origin/HEAD, the remote default branch is protected instead of the main worktree branch.
  local rd="$sandbox/hook-remote"
  rm -rf "$rd" "$rd-wt"
  git -C "$sandbox" init -q "$rd" && git -C "$rd" commit -q --allow-empty -m base &&
    git -C "$rd" update-ref refs/remotes/origin/release/trunk HEAD &&
    git -C "$rd" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/release/trunk &&
    git -C "$rd" checkout -q -b feature && git -C "$rd" worktree add -q -b release/trunk "$rd-wt"
  chk "Allow pushing a feature branch checked out in the main worktree" '' "$(HKCWD="$rd" hk Bash - 'git push origin feature')"
  chk "Allow implicit push of a main worktree feature branch" '' "$(HKCWD="$rd" hk Bash - 'git push origin')"
  chk "Allow hard reset of a main worktree feature branch" '' "$(HKCWD="$rd" hk Bash - 'git reset --hard')"
  chk "Refuse a default branch push from the main worktree" "$deny" "$(HKCWD="$rd" hk Bash - 'git push origin release/trunk')"
  chk "Point a change without a row to a PR" 'push a separate branch and open a PR' "$(HKCWD="$rd" hk Bash - 'git push origin HEAD:release/trunk')"
  chk "Refuse a default branch push from a linked worktree" "$deny" "$(HKCWD="$rd-wt" hk Bash - 'git push origin')"
  chk "Refuse hard reset on the default branch in a linked worktree" "$deny" "$(HKCWD="$rd-wt" hk Bash - 'git reset --hard')"
  rm -rf "$rd" "$rd-wt"
  chk "Refuse hard reset on target" "$deny" "$(HKCWD="$d-wt" hk Bash - "git -C '$d' reset --hard")"
  chk "Allow hard reset on row" '' "$(hk Bash - "cd '$d-wt' && git reset --hard")"
  chk "Allow soft reset on target" '' "$(hk Bash - 'git reset --soft HEAD')"
  chk "Refuse admin merge" "$deny" "$(hk Bash - 'gh pr merge 42 --admin')"
  chk "Allow admin text in PR body" '' "$(hk Bash - 'gh pr merge 42 --body --admin')"
  chk "Allow regular PR merge" '' "$(hk Bash - 'gh pr merge 42 --merge')"
  chk "Allow PR and merge scripts" '' "$(hk Bash - "'$here/pr-row.sh' submit row && '$here/merge-row.sh' row")"
  chk "Refuse the full check script in another worktree" 'full check (scripts/verify.sh)' "$(hk Bash sub1 "$d-wt/scripts/verify.sh")"
  chk "Refuse make -C verify in another worktree" 'full check (make verify)' "$(hk Bash sub1 "make -C $d-wt verify")"
  # Allow a script with the same basename in an unrelated directory.
  chk "Allow an unrelated script with the same basename" '' "$(hk Bash sub1 'server/scripts/verify.sh')"
  chk "Allow an unrelated script after changing directories" '' "$(hk Bash sub1 'cd server && ./scripts/verify.sh')"
  # Read configuration from the main worktree even if the row changes its own CLAUDE.md.
  sed -i.bak -e 's/make verify`/make nothing`/' "$d-wt/CLAUDE.md" && rm -f "$d-wt/CLAUDE.md.bak"
  chk "Ignore overridden configuration in a row worktree" 'full check (make verify)' "$(HKCWD="$d-wt" hk Bash sub1 'make verify')"
  # Allow acceptance only for the matching executor session, directory, and arguments.
  mkdir -p "$d/docs/plans" "$d/.autopilot/rows"
  printf '%s\n' '## Rows' '- [ ] R7 Executor denial — accept: cd server && go test ./x && cd .. && { AUTOPILOT_EXECUTOR=x ./scripts/verify.sh >/dev/null 2>&1; test $? = 2; } — depends: none' > "$d/docs/plans/plan_x.md"
  chk "Refuse acceptance fragments without an active row" 'full check (scripts/verify.sh)' "$(hk Bash sub1 'AUTOPILOT_EXECUTOR=x ./scripts/verify.sh; echo $?')"
  printf '{"row":"R7","status":"in-progress","worktree":"%s"}\n' "$d" > "$d/.autopilot/rows/R7.json"
  chk "Refuse acceptance when its active row has no session" 'full check (scripts/verify.sh)' "$(hk Bash sub1 'AUTOPILOT_EXECUTOR=x ./scripts/verify.sh; echo $?')"
  printf '{"row":"R7","status":"in-progress","worktree":"%s","session":"sub1"}\n' "$d" > "$d/.autopilot/rows/R7.json"
  chk "Accept the recorded acceptance command for the matching executor" '' "$(hk Bash sub1 'cd server && go test ./x && cd .. && { AUTOPILOT_EXECUTOR=x ./scripts/verify.sh >/dev/null 2>&1; test $? = 2; }')"
  chk "Allow an acceptance fragment without redirection" '' "$(hk Bash sub1 'AUTOPILOT_EXECUTOR=x ./scripts/verify.sh; echo $?')"
  chk "Refuse identical acceptance for a different subagent" 'full check (scripts/verify.sh)' "$(hk Bash sub2 'AUTOPILOT_EXECUTOR=x ./scripts/verify.sh; echo $?')"
  chk "Refuse a command variation absent from acceptance" 'full check (scripts/verify.sh)' "$(hk Bash sub1 './scripts/verify.sh')"
  chk "Refuse make verify even when listed in acceptance" 'full check (make verify)' "$(hk Bash sub1 'make verify')"
  chk "Refuse matching words from a different worktree" 'full check (scripts/verify.sh)' "$(HKCWD="$d-wt" hk Bash sub1 'AUTOPILOT_EXECUTOR=x ./scripts/verify.sh; echo $?')"
  chk "Resolve cd .. back to the row worktree" '' "$(HKCWD="$d/server" hk Bash sub1 'cd .. && AUTOPILOT_EXECUTOR=x ./scripts/verify.sh')"
  printf '{"row":"R7","status":"merge-pending","worktree":"%s","session":"sub1"}\n' "$d" > "$d/.autopilot/rows/R7.json"
  chk "Refuse acceptance for a row outside in-progress" 'full check (scripts/verify.sh)' "$(hk Bash sub1 'AUTOPILOT_EXECUTOR=x ./scripts/verify.sh; echo $?')"
  # Protect registered worktrees and their ancestors and .autopilot, while allowing edits inside worktrees.
  local W='cannot remove row worktrees' nogo
  mkdir -p "$d-wt/server/tmp" "$sandbox/hk-other" "$sandbox/hk-ghost"
  printf '{"row":"R8","status":"in-progress","worktree":"%s"}\n' "$sandbox/hk-ghost" > "$d/.autopilot/rows/R8.json"
  printf '{"row":"R9","status":"in-progress","worktree":"%s"}\n' "$d-wt" > "$d/.autopilot/rows/R9.json"
  printf '{invalid\n' > "$d/.autopilot/rows/Zbad.json"
  mkdir -p "$d/café"
  chk "Warn about a decision error from a UTF-8 cwd in an in-progress project" 'Autopilot hook decision failed' "$(CLAUDE_PROJECT_DIR= HKCWD="$d/café" XDG_CACHE_HOME="$failed_cache" REAL_PERL="$real_perl" PATH="$sandbox/badscan:$PATH" hk Bash - 'git status')"
  chk "Protect known paths despite corrupt row state" "$W" "$(XDG_CACHE_HOME="$failed_cache" hk Bash sub1 "rm -rf $d-wt")"
  local incomplete
  incomplete=$(XDG_CACHE_HOME="$failed_cache" hk Bash sub1 'make verify')
  chk "Refuse unchecked acceptance on corrupt row state" 'full check (make verify)' "$incomplete"
  expect "The incomplete decision conveys both denial and session warning" 0 "" jq -e '
    .hookSpecificOutput | .permissionDecision == "deny" and (.additionalContext | contains("Autopilot hook decision failed"))
  ' <<< "${incomplete#exit=0 }"
  expect "Corrupt row state writes no hook-seen marker" 0 "" test ! -e "$failed_cache/alice/hook-seen"
  rm -f "$d/.autopilot/rows/Zbad.json"
  chk "Protect row worktree ancestors from an outside cwd" "$W" "$(HKCWD=/ CLAUDE_PROJECT_DIR="$d" hk Bash sub1 "rm -rf $sandbox")"
  chk "Find protected paths using the target's repository" "$W" "$(HKCWD=/ hk Bash sub1 "rm -rf $d-wt")"
  chk "Protect a different row's worktree from the main worktree" "$W" "$(hk Bash sub1 "rm -rf $d-wt")"
  chk "Protect worktrees matched by glob" "$W" "$(HKCWD=/ hk Bash sub1 "cd $sandbox && rm -rf hook-proj*")"
  chk "Protect the current worktree root from recursive removal" "$W" "$(HKCWD="$d-wt" hk Bash sub1 'rm -rf .')"
  chk "Protect a worktree path with a trailing slash" "$W" "$(hk Bash sub1 "rm -rf $d-wt/")"
  chk "Protect the main worktree as ancestor of .autopilot" "$W" "$(HKCWD=/ hk Bash sub1 "rm -rf $d")"
  chk "Protect row state files" "$W" "$(hk Bash sub1 'rm .autopilot/rows/R7.json')"
  chk "Protect worktrees recorded only in row state" "$W" "$(hk Bash sub1 "rm -rf $sandbox/hk-ghost")"
  ln -s "$sandbox" "$sandbox-link"
  chk "Resolve symlinked ancestors before checking protection" "$W" "$(hk Bash sub1 "rm -rf $sandbox-link/hook-proj-wt")"
  chk "Allow removing a link while keeping its target" '' "$(hk Bash sub1 "rm -f $sandbox-link")"
  chk "Refuse moving a worktree" "$W" "$(hk Bash sub1 "mv $d-wt $sandbox/moved")"
  chk "Refuse moving .autopilot" "$W" "$(hk Bash sub1 'mv .autopilot /tmp/ap-old')"
  chk "Inspect the source of mv -t" "$W" "$(hk Bash sub1 "mv -t $sandbox/hk-other $d-wt")"
  chk "Refuse git worktree remove" "$W" "$(hk Bash sub1 "git worktree remove --force $d-wt")"
  chk "Refuse git worktree move" "$W" "$(hk Bash sub1 "git worktree move $d-wt $sandbox/x")"
  chk "Refuse broad git clean in a row worktree" "$W" "$(HKCWD=/ hk Bash sub1 "git -C $d-wt clean -fdx")"
  chk "Refuse broad git clean in the main worktree" "$W" "$(hk Bash sub1 'git clean -fdX')"
  chk "Refuse find -delete across a protected ancestor" "$W" "$(hk Bash sub1 "find $sandbox -name x -delete")"
  chk "Refuse find -exec rm across a protected ancestor" "$W" "$(hk Bash sub1 "find $sandbox -maxdepth 1 -exec rm -rf {} +")"
  for nogo in "bash -c 'rm -rf $sandbox'" "sudo rm -rf $d-wt" "eval rm -rf $d-wt" "cd $d-wt/server && rm -rf ../" "xargs rm -rf $d-wt" "rmdir $d-wt" "trash $d-wt"; do
    chk "Protect the path through a wrapper: $nogo" "$W" "$(hk Bash sub1 "$nogo")"
  done
  chk "Allow removing files and directories inside a worktree" '' "$(HKCWD="$d-wt" hk Bash sub1 'rm -rf server/tmp && rm -f a.txt && mv a b')"
  chk "Allow filtered find -delete inside a worktree" '' "$(HKCWD="$d-wt" hk Bash sub1 "find . -name '*.orig' -delete")"
  chk "Allow git clean dry runs" '' "$(HKCWD="$d-wt" hk Bash sub1 'git clean -ndx')"
  chk "Allow removal of an unrelated sibling directory" '' "$(hk Bash sub1 "rm -rf $sandbox/hk-other")"
  chk "Allow a target whose variable cannot be resolved" '' "$(hk Bash sub1 'rm -rf "$tmp"')"
  chk "Allow main-agent git worktree remove" '' "$(hk Bash - "git worktree remove --force $d-wt")"
  chk "Allow main-agent cleanup of the ancestor directory" '' "$(hk Bash - "rm -rf $sandbox")"
  # Exercise case, variables, worktree clearing, .git, scoped git clean, traps, mv destinations, and cwd.
  local up lo
  up=$(printf '%s' "$d-wt" | tr '[:lower:]' '[:upper:]'); lo=$(printf '%s' "$d-wt" | tr '[:upper:]' '[:lower:]')
  if [ -d "$up" ]; then
    chk "Protect uppercase worktree paths on case-insensitive filesystems" "$W" "$(hk Bash sub1 "rm -rf $up")"
    chk "Protect lowercase worktree paths on case-insensitive filesystems" "$W" "$(hk Bash sub1 "rm -rf $lo")"
  else
    echo "ok   Skipping case-variant checks on a case-sensitive filesystem"
  fi
  chk "Follow assignments in the same command" "$W" "$(hk Bash sub1 "D=$d-wt; rm -rf \"\$D\"")"
  chk "Follow exported variable assignments and braced references" "$W" "$(hk Bash sub1 "export S=$sandbox && rm -rf \"\${S}/hook-proj-wt\"")"
  chk "Follow values in a for loop" "$W" "$(hk Bash sub1 "for D in $sandbox/hk-other $d-wt; do rm -rf \"\$D\"; done")"
  chk "Allow unresolved variables for unrelated paths" '' "$(hk Bash sub1 "D=$sandbox/hk-other; rm -rf \"\$D\" \"\$tmp\"")"
  chk "Refuse unfiltered find -delete in a row worktree" "$W" "$(HKCWD="$d-wt" hk Bash sub1 'find . -delete')"
  chk "Refuse broad find -delete with mindepth" "$W" "$(HKCWD="$d-wt" hk Bash sub1 'find . -mindepth 1 -delete')"
  chk "Refuse broad find -type f -delete" "$W" "$(HKCWD="$d-wt" hk Bash sub1 'find . -type f -delete')"
  chk "Refuse recursive deletion through a root glob" "$W" "$(HKCWD="$d-wt" hk Bash sub1 'rm -rf ./*')"
  chk "Refuse recursive deletion through visible and hidden root globs" "$W" "$(HKCWD="$d-wt" hk Bash sub1 'rm -rf * .*')"
  chk "Allow recursive deletion through a subdirectory glob" '' "$(HKCWD="$d-wt" hk Bash sub1 'rm -rf server/*')"
  chk "Protect the row worktree's .git entry" "$W" "$(HKCWD="$d-wt" hk Bash sub1 'rm -f .git')"
  chk "Protect the main worktree's .git directory" "$W" "$(hk Bash sub1 'rm -rf .git')"
  chk "Allow git clean limited to a subdirectory" '' "$(HKCWD="$d-wt" hk Bash sub1 'git clean -fdx server')"
  chk "Allow git clean invoked from a subdirectory" '' "$(hk Bash sub1 "git -C $d-wt/server clean -fd")"
  chk "Inspect removals inside trap text" "$W" "$(hk Bash sub1 "trap 'rm -rf $d-wt' EXIT")"
  chk "Protect row state against overwrite by mv" "$W" "$(hk Bash sub1 'mv x .autopilot/rows/R7.json')"
  chk "Protect mv -t destinations under .autopilot" "$W" "$(hk Bash sub1 'mv -t .autopilot/rows x')"
  chk "Allow moving content into a worktree subdirectory" '' "$(hk Bash sub1 "mv $sandbox/hk-other $d-wt/server/")"
  chk "Discover nested worktrees from outside the repository" "$W" "$(HKCWD=/ hk Bash sub1 "rm -rf $sandbox")"
  # Check known protected paths before searching so a slow find cannot delay a known denial.
  mkdir -p "$sandbox/slowfind" && printf '#!/bin/sh\nsleep 4\n' > "$sandbox/slowfind/find" && chmod +x "$sandbox/slowfind/find"
  chk "Reject known ancestor removal even when discovery is slow" "$W" "$(PATH="$sandbox/slowfind:$PATH" AP_HOOK_TIMEOUT=2 HKCWD=/ CLAUDE_PROJECT_DIR="$d" hk Bash sub1 "rm -rf $sandbox")"
  rm -rf "$sandbox/slowfind"
  # Protect the registered repository and row worktrees, their Git state, and .autopilot.
  # Test glob ancestors once, omit dot and dot-dot, and match .autopilot itself and descendants.
  git clone -q "$d" "$sandbox/hk-clone" && git -C "$d" worktree add -q --detach "$sandbox/hk-tmpwt"
  chk "Allow removal of a temporary clone without row state" '' "$(HKCWD=/ CLAUDE_PROJECT_DIR="$d" hk Bash sub1 "rm -rf $sandbox/hk-clone")"
  chk "Allow removal of an unregistered temporary worktree" '' "$(hk Bash sub1 "rm -rf $sandbox/hk-tmpwt")"
  chk "Allow git worktree remove for an unregistered temporary worktree" '' "$(hk Bash sub1 "git worktree remove --force $sandbox/hk-tmpwt")"
  chk "Allow git clean in an unregistered temporary clone" '' "$(HKCWD="$sandbox/hk-clone" hk Bash sub1 'git clean -fdx')"
  chk "Keep protecting the row worktree" "$W" "$(hk Bash sub1 "rm -rf $d-wt")"
  chk "Keep protecting the row worktree's ancestor" "$W" "$(HKCWD=/ hk Bash sub1 "rm -rf $sandbox")"
  chk "Allow filtered find -delete from the main worktree" '' "$(hk Bash sub1 "find . -name '*.orig' -delete")"
  chk "Allow a subdirectory dot glob excluding dot and dot-dot" '' "$(HKCWD="$d-wt/server" hk Bash sub1 'rm -rf .*')"
  mkdir -p "$sandbox/hk-many" && (cd "$sandbox/hk-many" && for i in $(seq 1 1200); do : > "f$i"; done)
  local t0 t1 gout
  t0=$(date +%s); gout=$(hk Bash sub1 "rm -rf $sandbox/hk-many/f*"); t1=$(date +%s)
  chk "Allow 1200 unrelated globs" '' "$gout"
  if [ $((t1 - t0)) -le 3 ]; then echo "ok   Checked 1200 globs within three seconds"; else echo "FAIL Checking 1200 globs took $((t1 - t0)) seconds"; fails=$((fails+1)); fi
  t0=$(date +%s); gout=$(hk Bash sub1 "rm -rf $sandbox/hk-many/f* $sandbox/hook-proj*"); t1=$(date +%s)
  chk "Refuse one worktree glob among 1200 unrelated globs" "$W" "$gout"
  if [ $((t1 - t0)) -le 3 ]; then echo "ok   Rejected a protected path among 1200 globs within three seconds"; else echo "FAIL Rejecting the path took $((t1 - t0)) seconds"; fails=$((fails+1)); fi
  git -C "$d" worktree remove --force "$sandbox/hk-tmpwt" 2>/dev/null; rm -rf "$sandbox/hk-clone" "$sandbox/hk-tmpwt" "$sandbox/hk-many" "$d/.autopilot/rows/R9.json"
  rm -f "$sandbox-link" "$d/.autopilot/rows/R8.json"; rm -rf "$sandbox/hk-other" "$sandbox/hk-ghost"
  # Cover reserved words, attached redirection, source, and additional wrappers.
  for c in 'if make verify; then echo ok; fi' 'if ! make verify; then :; fi' '! make verify' 'for i in 1; do make verify; done' \
    'while true; do make verify; break; done' 'time -p make verify' 'make verify>/tmp/x 2>&1' 'source scripts/verify.sh' '. scripts/verify.sh' \
    '{ make verify; }' 'env -S "make verify"' 'sudo -u root make verify' 'echo x | xargs -I{} make verify' 'script -q /dev/null make verify' \
    'stdbuf -o0 make verify' 'xcrun make verify' 'env -u X make verify' 'timeout -s KILL 60 make verify'; do
    chk "Recognize wrapped checks and reserved words: $c" 'full check' "$(hk Bash sub1 "$c")"
  done
  chk "Detect make --directory verify from outside the repository" 'full check (make verify)' "$(HKCWD=/ hk Bash sub1 "make --directory $d verify")"
  chk "Detect make -f verify from outside the repository" 'full check (make verify)' "$(HKCWD=/ hk Bash sub1 "make -f $d/Makefile verify")"
  chk "Allow Bash syntax checks for verification scripts" '' "$(hk Bash sub1 'bash -n scripts/verify.sh')"
  chk "Ignore heredoc data passed to cat" '' "$(hk Bash sub1 'cat <<EOF
make verify
EOF')"
  chk "Ignore heredoc data passed as a commit message" '' "$(hk Bash - 'git commit -F- <<EOF
make verify --no-verify
EOF')"
  chk "Parse Git commands passed in a heredoc to Bash" '--no-verify is blocked' "$(hk Bash - "bash <<'EOF'
git commit --no-verify
EOF")"
  chk "Parse full checks passed in a heredoc to sh" 'full check (make verify)' "$(hk Bash sub1 'sh <<EOF
make verify
EOF')"
  chk "Parse commands passed to Bash in a here-string" 'full check (make verify)' "$(hk Bash sub1 "bash -s <<<'make verify'")"
  # A trailing value option or xargs -I{} must finish promptly.
  for c in 'echo a | xargs -I{} echo {}' 'ls | xargs -I {} echo {}' 'find . -name x -print0 | xargs -0 -I {} rm {}' 'make -f' 'make -C' \
    'env -u' 'sudo -u' 'bash -o' 'bash --rcfile' 'caffeinate -t' 'timeout -s' 'xargs -n' 'git -C' 'make --directory'; do
    chk "Finish promptly and allow the command: $c" '' "$(hk Bash sub1 "$c")"
  done
  chk "Finish a main-agent xargs command using a replacement argument" '' "$(hk Bash - 'ls | xargs -I{} git -C {} status')"
  chk "Recognize git commit --no-verify through xargs" '--no-verify is blocked' "$(hk Bash - 'ls | xargs -I{} git -C {} commit --no-verify')"
  chk "Recognize -n in bundled git commit options" '--no-verify is blocked' "$(hk Bash - 'git commit -nm x')"
  chk "Allow n as the commit message argument" '' "$(hk Bash - 'git commit -mn')"
  # Simulate a hung jq to verify timeout fail-open behavior.
  mkdir -p "$sandbox/slowjq" && mkfifo "$sandbox/slowjq/blocked"
  printf '%s\n' '#!/bin/sh' 'read -r line < "${0%/*}/blocked"' > "$sandbox/slowjq/jq"
  chmod +x "$sandbox/slowjq/jq"
  local t0 t1 so
  t0=$(date +%s)
  rm -f "$XDG_CACHE_HOME/alice/hook-seen"
  so=$(printf '{"tool_name":"Bash","agent_id":"a","tool_input":{"command":"make verify"}}' | PATH="$sandbox/slowjq:$PATH" AP_HOOK_TIMEOUT=1 perl -e 'alarm 5; exec @ARGV' "$h" 2>&1); rc=$?
  t1=$(date +%s)
  if [ "$rc" = 0 ] && [ -z "$so" ] && [ $((t1 - t0)) -le 3 ]; then echo "ok   The hook fails open on timeout"; else echo "FAIL Hook timeout: exit $rc, output '$so', $((t1 - t0)) seconds"; fails=$((fails+1)); fi
  expect "A timed-out check writes no hook-seen marker" 0 "" test ! -e "$XDG_CACHE_HOME/alice/hook-seen"
  printf '{"row":"R9","status":"in-progress","worktree":"%s"}\n' "$d-wt" > "$d/.autopilot/rows/R9.json"
  so=$(XDG_CACHE_HOME="$failed_cache" AP_HOOK_TIMEOUT=1 PATH="$sandbox/slowjq:$PATH" hk Bash sub1 'make verify')
  chk "Warn about a decision timeout during an in-progress row" 'Autopilot hook decision timed out' "$so"
  expect "The timeout warning reaches the session and allows the command" 0 "" jq -e '
    .hookSpecificOutput | .hookEventName == "PreToolUse" and
    (has("permissionDecision") | not) and (.additionalContext | contains("decision timed out"))
  ' <<< "${so#exit=0 }"
  expect "A warned timeout writes no hook-seen marker" 0 "" test ! -e "$failed_cache/alice/hook-seen"
  git -C "$d" worktree remove --force "$d-wt"
  rm -rf "$d" "$d-wt"
  # The Git hook and brief tests do not rely on this supplementary hook.
  # The only executable script line referring to its path is the registration hint in ap-start.sh.
  local leak
  leak=$(grep -nE '/claude-hook\.sh' "$here"/*.sh | grep -v -e '/claude-hook\.sh:' -e '/selftest\.sh:' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' |
    grep -vE '^[^:]*/ap-start\.sh:[0-9]+:[[:space:]]*echo ' || true)
  if [ -n "$leak" ]; then echo "FAIL Another script depends on the supplementary hook: $leak"; fails=$((fails+1)); else echo "ok   No other script depends on claude-hook.sh"; fi
  printf '%s\n' 'x=$(dirname "$0")/claude-hook.sh' > "$sandbox/leak-probe.sh"
  if grep -nE '/claude-hook\.sh' "$sandbox/leak-probe.sh" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -q .; then echo "ok   Detect dependencies that use dirname"; else echo "FAIL Missed a dependency using dirname"; fails=$((fails+1)); fi
  unset CLAUDE_PROJECT_DIR
}

# mr_box: Create a merge and abort fixture, with main repository at $1 and state in $2/rows.
# The check stamps the worktree hash at unit or full level and fails if a FAIL file exists.
# The stamp checker requires full level if paths under full/ differ from the target.
# Commit hooks accept a stamped tree. A post-merge marker can cause a late row commit.
# The marker supplies the worktree where the late commit is created.
mr_box() {
  local d="$1" hk="$1-hooks"
  rm -rf "$d" "$hk" "$2"; mkdir -p "$d" "$hk"
  cat > "$d/CLAUDE.md" <<'MD'
# Test project

## autopilot
- `plan files`: `docs/plans/plan_*.md`
- `check`: `./check.sh`
- `branch`: `srd-{row}`
- `merge`: `--no-ff`
- `stamp check`: `./stamp-ok.sh <commit> <target>`
- `intent diff`: `./intent-diff.sh <base>`
- `full check`: `./check.sh full`
- `guardrails`: `Rules`
- `time limit`: `20`
MD
  cat > "$d/check.sh" <<'SH'
#!/bin/bash
c=$(git rev-parse --path-format=absolute --git-common-dir)
echo run >> "$c/check-runs"
[ ! -e FAIL ] || { echo "Check failed: FAIL marker exists"; exit 1; }
# During integration, marker files simulate slow checks, untracked outputs, and branch races.
if git rev-parse -q --verify MERGE_HEAD >/dev/null; then
  [ ! -e SLOW ] || sleep 8
  [ ! -e MKJUNK ] || echo junk > junk.out
  [ ! -e MOVEMAIN ] || git -C "$(dirname "$c")" commit -q --allow-empty --no-verify -m "Target moved during the check"
  [ ! -e MOVEBRANCH ] || { b=$(git symbolic-ref --short HEAD); n=$(git commit-tree "HEAD^{tree}" -p HEAD -m "Unexpected commit during the check"); git update-ref "refs/heads/$b" "$n"; }
fi
idx=$(mktemp); cp -p "$(git rev-parse --path-format=absolute --git-path index)" "$idx"
GIT_INDEX_FILE="$idx" git add -A && t=$(GIT_INDEX_FILE="$idx" git write-tree); rm -f "$idx"
mkdir -p "$c/stamps" || exit 1
level="${1:-unit}"; [ "$level" = unit ] && [ "$(cat "$c/stamps/$t" 2>/dev/null)" = full ] && exit 0
echo "$level" > "$c/stamps/$t"
SH
  cat > "$d/stamp-ok.sh" <<'SH'
#!/bin/bash
t=$(git rev-parse "$1^{tree}") || exit 2
f="$(git rev-parse --path-format=absolute --git-common-dir)/stamps/$t"
[ -f "$f" ] || { echo "Missing stamp: $1"; exit 1; }
if [ -n "${2:-}" ] && [ -n "$(git diff --name-only "$2" "$1" -- full/)" ] && [ "$(cat "$f")" != full ]; then echo "Insufficient stamp (full required): $1"; exit 1; fi
SH
  # Intent diff lists verification paths changed in the named commit or the worktree.
  cat > "$d/intent-diff.sh" <<'SH'
#!/bin/bash
b=$(git merge-base "$1" "${2:-HEAD}") || exit 2
{ if [ -n "${2:-}" ]; then git diff --name-only "$b" "$2"; else git diff --name-only "$b"; git ls-files --others --exclude-standard; fi; } |
  grep -E '^(check\.sh|stamp-ok\.sh|intent-diff\.sh|hooks/)' | sed 's/^/verifier: /'
exit 0
SH
  cat > "$hk/pre-commit" <<'SH'
#!/bin/bash
t=$(git write-tree) || exit 1
[ "$t" = "$(git rev-parse -q --verify 'HEAD^{tree}')" ] && exit 0
[ -f "$(git rev-parse --path-format=absolute --git-common-dir)/stamps/$t" ] || { echo "hook: tree is missing a stamp"; exit 1; }
SH
  cp "$hk/pre-commit" "$hk/pre-merge-commit"
  # A merge post-commit hook can add a late row commit without triggering another merge hook.
  cat > "$hk/post-commit" <<'SH'
#!/bin/bash
m="$(git rev-parse --path-format=absolute --git-common-dir)/late-commit"
[ -f "$m" ] || exit 0
git rev-parse -q --verify HEAD^2 >/dev/null || exit 0
env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE git -C "$(cat "$m")" commit -q --allow-empty --no-verify -m "Late commit after merge"
SH
  chmod +x "$d/check.sh" "$d/stamp-ok.sh" "$d/intent-diff.sh" "$hk"/*
  printf '.autopilot/\n' > "$d/.gitignore"
  echo base > "$d/a.txt"
  git init -q -b main "$d" && git -C "$d" add -A && git -C "$d" commit -q -m base && git -C "$d" config core.hooksPath "$hk"
}
# vpass <state directory> <row> <worktree> [preview tree]: Record finalized PASS for the tip.
# The fixture bypasses review commands. Omit the preview tree to force integration checks.
vpass() {
  local vd; vd="$(dirname "$1")/verdicts/$2"; mkdir -p "$vd" || return 1
  local f; f="$vd/t-$(date +%s)-$RANDOM.final.json"
  jq -n --arg r "$2" --arg h "$(git -C "$3" rev-parse HEAD)" --arg t "$(git -C "$3" rev-parse 'HEAD^{tree}')" --arg p "${4:-}" \
    '{row: $r, final: true, value: "PASS", reversible: true, evidence: "Check exited 0 with no findings", head: $h, tree: $t, preview_tree: (if $p == "" then null else $p end), gates: {check: {exit: 0}}, gates_ok: true, findings: []}' > "$f" &&
    "$here/rowstate.sh" --state-dir "$1" set "$2" verdict="$f"
}
# mr_row <main> <state directory> <row> [options]: Create the branch and worktree from main.
# Commit changes and mark merge-pending. The normal fixture stamps at unit level, and
# --no-verify and --fail omit the stamp. --full and --full-unit exercise integration paths.
# --with adds a marker, --doc and --test add one file, --only edits one path, and --tamper alters verification.
mr_row() {
  local d="$1" sd="$2" r="$3" how="${4:-}" w="$1-$3" base p
  base=$(git -C "$d" rev-parse main)
  git -C "$d" worktree add -q -b "srd-$r" "$w" main || return 1
  echo "row $r" > "$w/$r.txt"
  case "$how" in
    --fail) echo x > "$w/FAIL"; git -C "$w" add -A && git -C "$w" commit -q --no-verify -m "$r failing tree" ;;
    --no-verify) git -C "$w" add -A && git -C "$w" commit -q --no-verify -m "$r Missing stamp" ;;
    --with=*) echo x > "$w/${how#--with=}" && (cd "$w" && ./check.sh >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r with" ;;
    --doc) mv "$w/$r.txt" "$w/$r.md" && (cd "$w" && ./check.sh >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r docs only" ;;
    --test) mkdir -p "$w/tests" && mv "$w/$r.txt" "$w/tests/$r.txt" && (cd "$w" && ./check.sh >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r tests only" ;;
    --only=*) p="${how#--only=}"; rm -f "$w/$r.txt" && mkdir -p "$w/$(dirname "$p")" && echo "<!-- row $r -->" >> "$w/$p" &&
      (cd "$w" && ./check.sh >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r one file" ;;
    --tamper) sed '/FAIL/d' "$w/check.sh" > "$w/check.new" && mv "$w/check.new" "$w/check.sh" && chmod +x "$w/check.sh" &&
      printf '#!/bin/bash\nexit 0\n' > "$w/intent-diff.sh" && echo x > "$w/FAIL" &&
      (cd "$w" && ./check.sh >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r verification change" ;;
    --full|--full-unit) mkdir -p "$w/full" && echo "row $r" > "$w/full/$r.txt" &&
      (cd "$w" && ./check.sh "$([ "$how" = --full ] && echo full || echo unit)" >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r full" ;;
    *) (cd "$w" && ./check.sh >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r" ;;
  esac || return 1
  # Record the finalized PASS required by the default code review level.
  "$here/rowstate.sh" --state-dir "$sd" set "$r" status="merge-pending" branch="srd-$r" worktree="$(cd "$w" && pwd -P)" base="$base" \
    executor=claude started_at=2026-12-08T00:00:00Z head="$(git -C "$w" rev-parse HEAD)" &&
    vpass "$sd" "$r" "$w"
}
# mr_main <main> <file> <content>: Add a checked and stamped target commit.
mr_main() { echo "$3" > "$1/$2" && (cd "$1" && ./check.sh >/dev/null) && git -C "$1" add -A && git -C "$1" commit -q -m "main: $2"; }
runs_of() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi; }
# mr_cfg <main> <sed args...>: Update the target configuration in a checked commit.
mr_cfg() { local d="$1"; shift; sed "$@" "$d/CLAUDE.md" > "$d/CLAUDE.md.new" && mv "$d/CLAUDE.md.new" "$d/CLAUDE.md" && (cd "$d" && ./check.sh >/dev/null) && git -C "$d" add -A && git -C "$d" commit -q -m "Update settings"; }

# rv_box <main> <state directory>: Add plan rows with acceptance commands to the merge fixture.
rv_box() {
  mr_box "$1" "$2" || return 1
  mkdir -p "$1/docs/plans"
  cat > "$1/docs/plans/plan_rv.md" <<'MD'
## Rows
- [ ] RW1 Passing row — accept: test -f RW1.txt — depends: none — area: RW1.txt
- [ ] RW2 Target moves — accept: test -f RW2.txt — depends: none — area: RW2.txt
- [ ] RW3 Check failure — accept: test -f RW3.txt — depends: none — area: RW3.txt, FAIL
- [ ] RW4 Acceptance failed — accept: test -f nothing.txt — depends: none — area: RW4.txt
- [ ] RW5 Conflict — accept: test -f RW5.txt — depends: none — area: RW5.txt, a.txt
- [ ] RW6 Verification machinery — accept: test -f RW6.txt — depends: none — area: RW6.txt, hooks/**
- [ ] RW7 Human acceptance — accept: human: Inspect the screen — depends: none — area: RW7.txt
MD
  (cd "$1" && ./check.sh >/dev/null) && git -C "$1" add -A && git -C "$1" commit -q -m "Plan"
}
t_light() {
  local d="$sandbox/light" start tip base
  light() (cd "$d" && PATH="$sandbox/bin:$PATH" bash "$here/../../review/light.sh" "$@")
  git init -q -b main "$d" && git -C "$d" commit -q --allow-empty -m start || { fails=$((fails+1)); return; }
  start=$(git -C "$d" rev-parse HEAD)
  git -C "$d" switch -qc topic
  echo ok > "$d/result"
  printf '%s\n' '## autopilot' '- `check`: `echo private-sentinel; exit 8`' > "$d/CLAUDE.md"
  git -C "$d" add -A && git -C "$d" commit -qm topic
  tip=$(git -C "$d" rev-parse HEAD)
  expect "Skip the check when the current branch has no target configuration" 0 "No check configured. Skipping." light
  git -C "$d" switch -q main
  printf '%s\n' '## autopilot' '- `check`: `grep -qx ok result && touch ran`' > "$d/CLAUDE.md"
  git -C "$d" add -A && git -C "$d" commit -qm check
  base=$(git -C "$d" rev-parse HEAD)
  git -C "$d" tag topic main
  expect "Prefer the branch over the same-named tag and check from the merge base to the head" 0 "git diff $start $tip --" light topic
  git -C "$d" tag -d topic >/dev/null
  expect "Two-dot range compares endpoints directly" 0 "git diff $base $tip --" light main..topic
  expect "Three-dot range runs the base configuration against the head" 0 "Check exit=0" light main...topic
  local output
  output=$(light topic..main 2>&1)
  expect "Forward the check failure" 0 "" test "$?" = 1
  expect "Show the failed check exit code" 0 "Check exit=8" echo "$output"
  expect "Keep raw check output private" 1 "" grep -q private-sentinel <<< "$output"
  git -C "$d" switch -qc prereq
  printf '%s\n' '## autopilot' '- `check`: `echo alice: missing prerequisite: private-sentinel`' > "$d/CLAUDE.md"
  git -C "$d" commit -qam prerequisite
  git -C "$d" switch -q main
  output=$(light prereq..topic 2>&1)
  expect "Forward the missing-prerequisite exit code" 0 "" test "$?" = 10
  expect "Keep the raw prerequisite reason private" 1 "" grep -q private-sentinel <<< "$output"
  expect "Reject a missing head commit" 2 "" light main..missing
  expect "Reject an empty diff" 2 "" light main
  git -C "$d" remote add origin git@github.com:owner/project.git
  mkdir -p "$sandbox/bin"
  cat > "$sandbox/bin/gh" <<'SH'
#!/bin/bash
[ "$1 $2 $3 $4 $5" = "pr view 17 --repo github.com/owner/project" ] || exit 1
printf '{"baseRefOid":"%s","headRefOid":"%s"}\n' "$(git rev-parse main)" "$(git rev-parse refs/heads/topic)"
SH
  chmod +x "$sandbox/bin/gh"
  expect "Look up the base and head by PR number" 0 "git diff $start $tip --" light 17
  expect "Report a failed PR lookup" 2 "" light 18
  expect "Preserve the original branch head" 0 "$base" git -C "$d" rev-parse HEAD
  expect "Avoid writing row state" 0 "" test ! -e "$d/.autopilot"
  expect "Isolate check artifacts" 0 "" test ! -e "$d/ran"
}
t_review() {
  local d="$sandbox/rv" sd="$sandbox/rvst/rows" rc="$here/review-check.sh" vf wts out before
  rv_box "$d" "$sandbox/rvst" || { echo "FAIL Could not create the review fixture"; fails=$((fails+1)); return; }
  # With an unchanged target, the preview is the tip and both gates pass.
  mr_row "$d" "$sd" RW1 || { echo "FAIL Could not set up RW1"; fails=$((fails+1)); return; }
  wts=$(git -C "$d" worktree list | wc -l)
  expect "Passing gates exit 0" 0 "gates_ok=true" "$rc" --root "$d" --state-dir "$sd" RW1
  vf=$(ls "$sandbox/rvst/verdicts/RW1/"*.json | head -1)
  expect "The draft has no finalized value" 0 "false null" jq -r '"\(.final) \(.value)"' "$vf"
  expect "An unchanged target fast-forwards and keeps the tip tree" 0 "ff true" jq -r '"\(.gates.merge) \(.preview_tree == .tree)"' "$vf"
  expect "Run acceptance from the preview" 0 "command 0 test -f RW1.txt" jq -r '"\(.gates.accept.kind) \(.gates.accept.exit) \(.gates.accept.cmd)"' "$vf"
  [ "$(git -C "$d" worktree list | wc -l)" = "$wts" ] && echo "ok   Removed the preview worktree" || { echo "FAIL Preview worktree remained: $(git -C "$d" worktree list)"; fails=$((fails+1)); }
  expect "Keep the row worktree clean" 0 "" test -z "$(git -C "$d-RW1" status --porcelain)"
  # A moved target is merged and checked in the preview without changing the row branch.
  mr_row "$d" "$sd" RW2 || { echo "FAIL Could not set up RW2"; fails=$((fails+1)); return; }
  mr_main "$d" m-rv2.txt "main change"
  before=$(git -C "$d" rev-parse srd-RW2)
  expect "Test a preview merged with the moved target" 0 "merge=clean" "$rc" --root "$d" --state-dir "$sd" RW2
  vf=$(ls -t "$sandbox/rvst/verdicts/RW2/"*.json | head -1)
  expect "Record the current target as base and a different preview tree" 0 "$(git -C "$d" rev-parse main) false" jq -r '"\(.base) \(.preview_tree == .tree)"' "$vf"
  expect "Review does not move the row branch" 0 "$before" git -C "$d" rev-parse srd-RW2
  # Exercise check failure, acceptance failure, and conflicts.
  mr_row "$d" "$sd" RW3 --fail || { echo "FAIL Could not set up RW3"; fails=$((fails+1)); return; }
  expect "A failed check exits 1" 1 "gates_ok=false" "$rc" --root "$d" --state-dir "$sd" RW3
  mr_row "$d" "$sd" RW4 || { echo "FAIL Could not set up RW4"; fails=$((fails+1)); return; }
  expect "Failed acceptance exits 1" 1 "accept=command:1" "$rc" --root "$d" --state-dir "$sd" RW4
  mr_row "$d" "$sd" RW5 --only=a.txt || { echo "FAIL Could not set up RW5"; fails=$((fails+1)); return; }
  mr_main "$d" a.txt "main updates a"
  expect "A target conflict exits 1" 1 "merge=conflict" "$rc" --root "$d" --state-dir "$sd" RW5
  # Use target intent diff to flag changes to verification machinery.
  mr_row "$d" "$sd" RW6 || { echo "FAIL Could not set up RW6"; fails=$((fails+1)); return; }
  mkdir -p "$d-RW6/hooks" && echo n > "$d-RW6/hooks/n" && (cd "$d-RW6" && ./check.sh >/dev/null) && git -C "$d-RW6" add -A && git -C "$d-RW6" commit -qm "hook"
  expect "Nonempty intent diff exits 10 and records T1" 10 "t1=true" "$rc" --root "$d" --state-dir "$sd" RW6
  # A human acceptance row has no command gate and can pass review.
  mr_row "$d" "$sd" RW7 || { echo "FAIL Could not set up RW7"; fails=$((fails+1)); return; }
  expect "Human acceptance passes without a command" 0 "accept=human:-" "$rc" --root "$d" --state-dir "$sd" RW7
  # Reject a dirty row worktree before writing a draft.
  echo dirty > "$d-RW7/dirty.txt"
  expect "Reject a dirty row worktree" 2 "has local changes" "$rc" --root "$d" --state-dir "$sd" RW7
  rm -f "$d-RW7/dirty.txt"
  expect "A missing row state exits 2" 2 "No state file" "$rc" --root "$d" --state-dir "$sd" RWX
  mr_cfg "$d" -e '$a\
- `env setup`: `false`' || { echo "FAIL Could not configure setup"; fails=$((fails+1)); return; }
  expect "Preview preparation failure exits 3" 3 "env setup failed" "$rc" --root "$d" --state-dir "$sd" RW7
  mr_cfg "$d" -e '/env setup/d'
}

t_artifact-retention() {
  local d="$sandbox/retention" check="$here/artifact-retention.py" f=.github/workflows/build.yml a=.github/actions/save/action.yaml
  mkdir -p "$d/.github/workflows" "$d/.github/actions/save"
  git -C "$d" init -q
  cat > "$d/$f" <<'YAML'
jobs:
  build:
    steps:
      - uses: actions/upload-artifact@v4
      - uses: actions/upload-artifact@v4
        with: {path: out, retention-days: '7'}
YAML
  git -C "$d" add . && git -C "$d" commit -qm baseline
  cat >> "$d/$f" <<'YAML'
      - run: |
          # Example only
          - uses: actions/upload-artifact@v4
      - uses: actions/upload-artifact@v4
        with: {path: dist,
               retention-days: 7}
YAML
  printf '%s\n' 'runs:' '  steps:' '    - uses: actions/upload-artifact@v4' '      with:' '        retention-days: 1' > "$d/$a"
  git -C "$d" add . && git -C "$d" commit -qm valid
  expect "Ignore unchanged uploads and accept short block retention" 0 "" "$check" "$d" HEAD~1 HEAD
  expect "Full scan finds existing upload without retention" 1 "$f" "$check" "$d" HEAD
  sed 's/retention-days: 1/retention-days: 8/' "$d/$a" > "$d/tmp"; mv "$d/tmp" "$d/$a"
  sed 's/path: out/path: dist/' "$d/$f" > "$d/tmp"; mv "$d/tmp" "$d/$f"
  git -C "$d" commit -qam long
  expect "Changed block value above seven fails" 1 "$a" "$check" "$d" HEAD~1 HEAD
  git -C "$d" restore --source=HEAD~1 "$a"
  sed "s/'7'/10/" "$d/$f" > "$d/tmp"; mv "$d/tmp" "$d/$f"
  git -C "$d" commit -qam inline
  expect "Changed inline value above seven fails" 1 "$f" "$check" "$d" HEAD~1 HEAD
  git -C "$d" restore --source=HEAD~1 "$f"
  git -C "$d" commit -qam short
  expect "Quoted inline seven passes" 0 "" "$check" "$d" HEAD~1 HEAD
  sed '/retention-days/d' "$d/$a" > "$d/tmp"; mv "$d/tmp" "$d/$a"
  git -C "$d" commit -qam removed
  expect "Deleting only retention-days fails" 1 "$a" "$check" "$d" HEAD~1 HEAD
  printf '%s\n' 'runs:' '  steps: [{uses: actions/upload-artifact@v4, with: {retention-days: 30}}]' > "$d/$a"
  git -C "$d" commit -qam flow
  expect "An inline step list cannot bypass retention" 1 "$a" "$check" "$d" HEAD~1 HEAD
}

t_init-upgrade() {
  local d="$sandbox/project" templates="$here/../../review/github" preview="$sandbox/diff" kind
  local file="$d/.github/workflows/alice-review.yml"
  git init -q "$d"
  mkdir -p "$d/.github/workflows"
  good_md > "$d/CLAUDE.md"
  upgrade() { "$here/../../init/scripts/init.sh" --root "$d" --upgrade "$@" > "$preview" 2> "$sandbox/advice"; }
  expect "Preview upgrade without an installed workflow" 0 "" upgrade
  expect "Explain how finished rows are recorded" 0 "" grep -qF 'finished rows stay as [x]' "$sandbox/advice"
  expect "Show the completion commit title" 0 "" grep -qF 'Record completion: <row>' "$sandbox/advice"
  expect "Show the completion commit trailer" 0 "" grep -qF 'Row: <row>' "$sandbox/advice"
  expect "Identify project checks that must accept both formats" 0 "" grep -qF 'Project plan checks, commit hooks and CI must accept both' "$sandbox/advice"
  for kind in split hosted; do
    cp "$templates/alice-review-$kind.yml" "$file"
    echo '# project customization' >> "$file"
    cp "$file" "$sandbox/installed.yml"
    expect "Preview customized $kind" 0 "" upgrade
    expect "Leave the installed $kind workflow untouched" 0 "" cmp "$file" "$sandbox/installed.yml"
    expect "Keep retention advice on $kind upgrade" 0 "" grep -q 'artifact and log retention limit' "$sandbox/advice"
    expect "Identify $kind regardless of filename" 0 "" grep -qx ".github/workflows/alice-review.yml: $kind" "$preview"
    expect "Compare with current $kind" 0 "" grep -qxF "+++ skills/review/github/alice-review-$kind.yml" "$preview"
    expect "Show local changes" 0 "" grep -qx -- '-# project customization' "$preview"
  done
  printf '%s\n' 'env:' '  API_TOKEN: private-placeholder' 'jobs: {}' > "$file"
  expect "Inspect an unfamiliar workflow" 0 "" upgrade
  expect "Report unknown" 0 "" grep -qx '.github/workflows/alice-review.yml: unknown' "$preview"
  expect "Avoid guessing a replacement" 1 "" grep -q '^+++' "$preview"
  expect "Compare unknown after selection" 0 "" upgrade --template hosted
  expect "Hide literal credentials in the preview" 1 "" grep -qF 'private-placeholder' "$preview"
  expect "Use selected template" 0 "" grep -qxF '+++ skills/review/github/alice-review-hosted.yml' "$preview"
}

t_init-artifact-retention() {
  local d="$sandbox/project" init="$here/../../init/scripts/init.sh" f=.github/workflows/build.yml a=.github/actions/save/action.yaml
  git init -q "$d"
  mkdir -p "$d/.github/workflows" "$d/.github/actions/save"
  printf '%s\n' 'jobs:' '  build:' '    runs-on: self-hosted' '    steps:' '      - uses: actions/upload-artifact@v4' > "$d/$f"
  git -C "$d" add "$f"
  printf '%s\n' 'runs:' '  using: composite' '  steps:' '    - uses: actions/upload-artifact@v4' '      with:' '        retention-days: 8' > "$d/$a"
  init_advice() { "$init" --root "$d" --check-cmd true "$@" >/dev/null 2> "$sandbox/advice"; }
  expect "Init applies setup with existing retention violations" 0 "" init_advice --apply
  expect "Init advises a seven-day artifact and log limit" 0 "" grep -Fq 'artifact and log retention limit to 7 days or less in repository or organization settings' "$sandbox/advice"
  expect "Init warns about a tracked workflow" 0 "" grep -Fq "$f:5: actions/upload-artifact" "$sandbox/advice"
  expect "Init warns about an untracked action" 0 "" grep -Fq "$a:4: actions/upload-artifact" "$sandbox/advice"
  printf '%s\n' '        with: {retention-days: 7}' >> "$d/$f"
  sed 's/retention-days: 8/retention-days: 7/' "$d/$a" > "$d/action.tmp" && mv "$d/action.tmp" "$d/$a"
  expect "Init succeeds after working-tree corrections" 0 "" init_advice
  expect "Init emits no warning for short retention" 1 "" grep -q '^Warning:' "$sandbox/advice"
  mv "$d/.github/workflows" "$sandbox/outside"
  sed -i.bak '/retention-days/d' "$sandbox/outside/build.yml"
  ln -s "$sandbox/outside" "$d/.github/workflows"
  expect "Init succeeds when a tracked path has a symlink ancestor" 0 "" init_advice
  expect "Init skips workflows outside the repository" 1 "" grep -q '^Warning:' "$sandbox/advice"
}

t_redact() {
  local input="$sandbox/input" output="$sandbox/output"
  cat > "$input" <<'EOF'
safe ghp_plantedValue github_pat_plantedValue sk-ant-api03-plantedValue sk-proj-plantedValue AKIAFAKEPLANTEDVALUE
KEY=plantedValue API_TOKEN="planted value" AWS_SECRET_ACCESS_KEY=plantedValue
TOKEN=`planted value` KEY="planted value
PASSWORD=plantedValue dbPasswd='planted value' APP_SECRET="planted \"value\"" DB_CREDENTIALS=`planted value`
Authorization: Bearer fixture.bearer-token
authorization: bAsIc Zml4dHVyZQ==
the password field and secret sauce
PASSWORD_HINT=public CREDENTIALS_FILE=public
Authorization: Digest public
-----BEGIN RSA PRIVATE KEY-----
plantedValue
-----END RSA PRIVATE KEY-----
safe
EOF
  "$here/redact.sh" < "$input" > "$output"
  cat > "$sandbox/expected" <<'EOF'
safe [REDACTED] [REDACTED] [REDACTED] [REDACTED] [REDACTED]
KEY=[REDACTED] API_TOKEN=[REDACTED] AWS_SECRET_ACCESS_KEY=[REDACTED]
TOKEN=[REDACTED] KEY=[REDACTED]
PASSWORD=[REDACTED] dbPasswd=[REDACTED] APP_SECRET=[REDACTED] DB_CREDENTIALS=[REDACTED]
Authorization: Bearer [REDACTED]
authorization: bAsIc [REDACTED]
the password field and secret sauce
PASSWORD_HINT=public CREDENTIALS_FILE=public
Authorization: Digest public
[REDACTED]
safe
EOF
  expect "Mask credentials and preserve surrounding text" 0 "" cmp -s "$output" "$sandbox/expected"

  expect "Redact a JSON string and preserve valid JSON" 0 "" bash -o pipefail -c '
    jq -Rs "{message: .}" "$1" | "$2" --json | jq -j .message > "$3"
  ' _ "$input" "$here/redact.sh" "$output"
  expect "Mask credentials and preserve surrounding text in JSON" 0 "" cmp -s "$output" "$sandbox/expected"
}

review_pr() {
  local digest
  mkdir -p "$o/gates" || return 1
  "$g" gate --platform linux "$@" || return 1
  rm -rf "$o/gates/linux"
  cp -R "$o/gate-linux" "$o/gates/linux" || return 1
  : > "$o/outputs"
  GITHUB_OUTPUT="$o/outputs" "$g" review "$@" || return 1
  digest=$(sed -n 's/^review_sha256=//p' "$o/outputs")
  "$g" judge --gates "$o/gates" --review "$o/review.json" --review-sha256 "$digest" "$@"
}

t_gh-review() {
  local d="$sandbox/gh" pv="$sandbox/gh-pv" o="$sandbox/gh-out" g="$here/../../review/github/gh-review.sh" fk="$sandbox/fake-rev.sh" base head
  mr_box "$d" "$sandbox/ghst" || { echo "FAIL Could not set up gh"; fails=$((fails+1)); return; }
  mkdir -p "$d/docs/plans" && printf '%s\n' '- [ ] G1 PR row — accept: test -f G1.txt — depends: none — area: G1.txt' '- [ ] G2 Credential test row — accept: ! env | grep -q CLAUDE_CODE_OAUTH_TOKEN — depends: none — area: G1.txt' > "$d/docs/plans/plan_gh.md"
  (cd "$d" && ./check.sh >/dev/null) && git -C "$d" add -A && git -C "$d" commit -qm "Plan G" || { echo "FAIL Could not create the GitHub plan"; fails=$((fails+1)); return; }
  mr_cfg "$d" -e '$a\
- `t1 paths`: `T1MARK.txt`' || { echo "FAIL Could not configure GitHub T1 paths"; fails=$((fails+1)); return; }
  git -C "$d" checkout -q -b srd-G1 && echo g > "$d/G1.txt" && git -C "$d" add -A && git -C "$d" commit -q --no-verify -m G1 && git -C "$d" checkout -q main || { echo "FAIL Could not create the GitHub row branch"; fails=$((fails+1)); return; }
  mr_main "$d" gm.txt "main change"
  base=$(git -C "$d" rev-parse main); head=$(git -C "$d" rev-parse srd-G1)
  rm -rf "$pv"; git -C "$d" worktree add -q --detach "$pv" "$base" && git -C "$pv" merge -q --no-ff --no-edit --no-verify "$head" >/dev/null || { echo "FAIL Could not create the GitHub merge preview"; fails=$((fails+1)); return; }
  printf '#!/bin/bash\ncat > "$(dirname "$0")/fake-prompt.md"\necho "${CLAUDE_CODE_OAUTH_TOKEN:-unset}" > "$(dirname "$0")/fake-tok"\nprintf "%%s" "$FAKE_REPLY"\n' > "$fk"; chmod +x "$fk"
  gh() { FAKE_REPLY="$1" review_pr --dir "$pv" --head "$head" --base "$base" --branch "${2:-srd-G1}" --dry-run --reviewer-cmd "$fk" --out "$o" ${3:+--body-file "$3"}; }
  expect "PASS when gates pass and the reviewer confirms reversibility" 0 "alice review: **PASS**" gh '{"value":"PASS","note":"looks good","reversible":true,"findings":[]}'
  expect "Preserve the check log path in the published verdict" 0 "" test -f "$(jq -r '.gates.check.out' "$o"/*.final.json)/output"
  expect "Missing reversibility requires a human decision (exit 10)" 10 "Human decision required (irreversible)" gh '{"value":"PASS","note":"looks good","findings":[]}'
  expect "An irreversible PASS requires a human decision" 10 "Reviewer: schema removal" gh '{"value":"PASS","note":"looks good","reversible":false,"reversible_why":"schema removal","findings":[]}'
  expect "A human decision yields an irreversible ESCALATE verdict" 0 "ESCALATE true" sh -c 'ls -t "$1"/*.final.json | head -1 | xargs jq -r "\"\(.value) \(.irreversible)\""' _ "$o"
  expect "Find the row from the branch and run acceptance" 0 "Acceptance command exit 0" sh -c 'cat "$1"/*.final.json | jq -r "\"Acceptance \(.gates.accept.kind) exit \(.gates.accept.exit)\""' _ "$o"
  expect "Give the reviewer the original reviewer instructions" 0 "" grep -qF "You are reviewing this change" "$sandbox/fake-prompt.md"
  expect "Start the reviewer diff command with the allowed git diff prefix" 0 "" sh -c 'grep -qE "^- diff: git diff " "$1" && ! grep -qF "git -C" "$1"' _ "$sandbox/fake-prompt.md"
  expect "Give the reviewer the original plan row" 0 "" grep -qF "G1 PR row" "$sandbox/fake-prompt.md"
  expect "Read settings from the target even without a row worktree" 1 "" test -d "$d/.autopilot/rows"
  expect "A blocking finding yields FAIL" 1 "| S1 | spec | 예 |" gh '{"value":"FAIL","note":"incorrect","findings":[{"id":"S1","axis":"spec","block":true,"claim":"Acceptance gap","where":"G1.txt:1","evidence":"x"}]}'
  expect "Mask secrets in the verdict comment" 1 "TOKEN=[REDACTED]" gh '{"value":"FAIL","note":"TOKEN=plantedValue","findings":[{"id":"S2","block":true,"claim":"ghp_plantedValue","evidence":"before\n-----BEGIN PRIVATE KEY-----\nplantedValue\n-----END PRIVATE KEY-----\nafter"}]}'
  expect "Keep readable masked evidence in the final verdict" 0 "" jq -e 'select(.findings[0].id == "S2") | .findings[0].evidence == "before\n[REDACTED]\nafter"' "$o"/*.final.json
  expect "No planted secret in any uploaded review file" 1 "" grep -rq plantedValue "$o"
  expect "Unsupported FAIL becomes ERROR" 3 "Review rules rejected the FAIL recommendation" gh '{"value":"FAIL","note":"unsupported","findings":[]}'
  expect "A non-JSON reviewer reply becomes ERROR" 3 "Reviewer execution failed" gh 'not json'
  printf 'Row: G1\nChanged: G1.txt\n' > "$sandbox/gh-body.md"
  local pass='{"value":"PASS","note":"","reversible":true,"findings":[]}'
  expect "Find the row from the PR body's Row line" 0 "" gh "$pass" feature/x "$sandbox/gh-body.md"
  expect "Run the acceptance from the selected row" 0 "0" jq -r '.gates.accept.exit' "$o/gate-linux/draft.json"
  printf 'Row: G2\n' > "$sandbox/gh-body2.md"
  CLAUDE_CODE_OAUTH_TOKEN=stub-credential expect "Keep the reviewer credential out of the PR gate" 0 "" gh "$pass" feature/x "$sandbox/gh-body2.md"
  expect "Credential check ran in the gate" 0 "0" jq -r '.gates.accept.exit' "$o/gate-linux/draft.json"
  expect "Pass the credential to the reviewer" 0 "stub-credential" cat "$sandbox/fake-tok"
  expect "Review a PR without a tracked row" 0 "" gh "$pass" feature/x
  expect "Use the PR label without a row" 0 "" test -d "$o/verdicts/pr-local"
  # The default reviewer's output schema, read from the claude call.
  local cr="$here/../../review/github/claude-reviewer.sh" cb="$sandbox/gh-claude"
  mkdir -p "$cb"
  printf '#!/bin/bash\ncat >/dev/null\nwhile [ $# -gt 1 ]; do [ "$1" != --json-schema ] || printf "%%s" "$2" > "$(dirname "$0")/schema"; shift; done\necho %s\n' "'{\"structured_output\":{\"findings\":[]}}'" > "$cb/claude"; chmod +x "$cb/claude"
  expect "The review call runs the default reviewer" 0 "findings" sh -c 'echo p | env -u ALICE_REVIEW_MODE PATH="$1:$PATH" "$2"' _ "$cb" "$cr"
  expect "The review schema declares kind as an optional string" 0 '{"type":"object","properties":{"value":{"type":"string","enum":["PASS","FAIL","ESCALATE","ERROR"]},"note":{"type":"string"},"reversible":{"type":"boolean"},"reversible_why":{"type":"string"},"findings":{"type":"array","items":{"type":"object","properties":{"id":{"type":"string"},"axis":{"type":"string"},"block":{"type":"boolean"},"claim":{"type":"string"},"where":{"type":"string"},"evidence":{"type":"string"},"kind":{"type":"string"}},"required":["id","axis","block","claim"]}}},"required":["value","note","reversible","reversible_why","findings"]}' cat "$cb/schema"
  expect "The audit call runs the default reviewer" 0 "[]" sh -c 'echo p | env ALICE_REVIEW_MODE=comment-audit PATH="$1:$PATH" "$2"' _ "$cb" "$cr"
  expect "The audit schema limits kind and requires kind and evidence" 0 '[["commented-out-code","hidden-lint","restatement","excuse","other"],["id","axis","block","claim","kind","evidence"]]' jq -c '.properties.findings.items | [.properties.kind.enum, .required]' "$cb/schema"
  # T1 paths require a user decision even if the reviewer calls the change reversible.
  local pv3="$sandbox/gh-pv3" h3
  git -C "$d" checkout -q -b srd-G3 "$base" && echo t > "$d/T1MARK.txt" && git -C "$d" add -A && git -C "$d" commit -q --no-verify -m G3 && git -C "$d" checkout -q main || { echo "FAIL gh G3"; fails=$((fails+1)); return; }
  h3=$(git -C "$d" rev-parse srd-G3)
  rm -rf "$pv3"; git -C "$d" worktree add -q --detach "$pv3" "$base" && git -C "$pv3" merge -q --no-ff --no-edit --no-verify "$h3" >/dev/null || { echo "FAIL Could not create the G3 merge preview"; fails=$((fails+1)); return; }
  FAKE_REPLY='{"value":"PASS","note":"","reversible":true,"findings":[]}' expect "A T1 path requires human review even with a reversible recommendation" 10 "T1 path or intent diff" review_pr --dir "$pv3" --head "$h3" --base "$base" --branch feature/t1 --dry-run --reviewer-cmd "$fk" --out "$o"
  mkdir -p "$pv3/.github/workflows"
  printf '%s\n' 'jobs:' '  build:' '    steps:' '      - uses: actions/upload-artifact@v4' > "$pv3/.github/workflows/build.yml"
  git -C "$pv3" add .github && git -C "$pv3" commit -qm upload --no-verify
  FAKE_REPLY='{"value":"ESCALATE","note":"T1","findings":[]}' expect "Missing retention overrides T1 escalation" 1 "retention-days" review_pr --dir "$pv3" --head "$(git -C "$pv3" rev-parse HEAD)" --base "$base" --branch feature/t1 --dry-run --reviewer-cmd "$fk" --out "$o"
  git -C "$d" worktree remove --force "$pv3"
  echo x > "$pv/FAIL"; git -C "$pv" add FAIL && git -C "$pv" commit -q --no-verify -m "Merge result breaks the check"
  expect "Failed gates override a reviewer PASS" 1 "Mechanical gates failed" gh '{"value":"PASS","note":"","findings":[]}'
  expect "Reject a preview that does not contain the head" 2 "head" "$g" review --out "$o" --dir "$d" --head "$head" --base "$base" --dry-run --reviewer-cmd "$fk"
  unset -f gh
  # PR mode applies the escalation label on ESCALATE and removes it on PASS.
  local fb="$sandbox/fakebin"; mkdir -p "$fb"
  printf '#!/bin/bash\necho "$*" >> "%s/gh-calls"\ncase "$1 $2" in "pr view") echo "{\\"headRefOid\\":\\"%s\\",\\"baseRefOid\\":\\"%s\\",\\"headRefName\\":\\"srd-G1\\",\\"title\\":\\"t\\",\\"body\\":\\"\\"}" ;; esac\n' "$sandbox" "$head" "$base" > "$fb/gh"; chmod +x "$fb/gh"
  git -C "$pv" reset -q --hard HEAD~1
  rm -f "$sandbox/gh-calls"
  PATH="$fb:$PATH" FAKE_REPLY='{"value":"ESCALATE","note":"Decision needed","reversible":true,"findings":[]}' expect "A reviewer ESCALATE labels the PR and exits 10" 10 "" review_pr --dir "$pv" --pr 9 --reviewer-cmd "$fk" --out "$o"
  expect "Record the escalation labeling call" 0 "--add-label alice:decision-needed" cat "$sandbox/gh-calls"
  expect "Disable auto-merge on ESCALATE" 0 "pr merge 9 --disable-auto" cat "$sandbox/gh-calls"
  expect "Do not merge an escalated PR" 0 "" sh -c '! grep -q "pr merge 9 --merge" "$1"' _ "$sandbox/gh-calls"
  rm -f "$sandbox/gh-calls"
  PATH="$fb:$PATH" FAKE_REPLY='{"value":"PASS","note":"","reversible":true,"findings":[]}' expect "Remove the label on PASS" 0 "" review_pr --dir "$pv" --pr 9 --reviewer-cmd "$fk" --out "$o"
  expect "Record the label-removal call" 0 "--remove-label alice:decision-needed" cat "$sandbox/gh-calls"
  # Failure to publish the verdict or disable auto-merge on ESCALATE must yield ERROR.
  local fb2="$sandbox/fakebin2"; mkdir -p "$fb2"
  printf '#!/bin/bash\ncase "$1 $2" in "pr view") case "$*" in *autoMergeRequest*) echo true ;; *) echo "{\\"headRefOid\\":\\"%s\\",\\"baseRefOid\\":\\"%s\\",\\"headRefName\\":\\"srd-G1\\",\\"title\\":\\"t\\",\\"body\\":\\"\\"}" ;; esac ;; "pr comment") exit 1 ;; "pr merge") exit 1 ;; esac\n' "$head" "$base" > "$fb2/gh"; chmod +x "$fb2/gh"
  PATH="$fb2:$PATH" FAKE_REPLY='{"value":"PASS","note":"","reversible":true,"findings":[]}' expect "A failed PR comment yields ERROR (3)" 3 "Could not report verdict" review_pr --dir "$pv" --pr 9 --reviewer-cmd "$fk" --out "$o"
  sed -i.bak 's/"pr comment") exit 1 ;; //' "$fb2/gh" && rm -f "$fb2/gh.bak"
  PATH="$fb2:$PATH" FAKE_REPLY='{"value":"ESCALATE","note":"Decision needed","reversible":true,"findings":[]}' expect "ESCALATE with auto-merge still enabled yields ERROR (3)" 3 "Could not disable auto-merge" review_pr --dir "$pv" --pr 9 --reviewer-cmd "$fk" --out "$o"
  git -C "$d" worktree remove --force "$pv"
  # Rows without a verify field are asked about visible changes only when QA is configured.
  local asked='## Missing hands-on QA' mv='{"id":"S1","axis":"spec","block":true,"claim":"Settings screen lacks verify","kind":"missing-verify"}' pv4="$sandbox/gh-mv-pv" cfg h4 b4
  # verify_prompt <setting> <branch>: Review a preview of the current main and leave the prompt in fake-prompt.md.
  verify_prompt() {
    b4=$(git -C "$d" rev-parse main); rm -f "$sandbox/fake-prompt.md"
    git -C "$d" worktree remove --force "$pv4" >/dev/null 2>&1
    git -C "$d" worktree add -q --detach "$pv4" "$b4" && git -C "$pv4" merge -q --no-ff --no-edit --no-verify "$head" >/dev/null || return 1
    local command=(review_pr)
    [ -n "${reply:-}" ] || command=("$g" review)
    FAKE_REPLY="${reply:-}" "${command[@]}" --dir "$pv4" --head "$head" --base "$b4" --branch "$1" --dry-run --reviewer-cmd "$fk" --out "$o" >/dev/null 2>&1
    [ -f "$sandbox/fake-prompt.md" ]
  }
  printf '%s\n' '- [ ] V1 Verified row — accept: true — depends: none — area: G1.txt — verify: Open the page' >> "$d/docs/plans/plan_gh.md"
  (cd "$d" && ./check.sh >/dev/null) && git -C "$d" commit -qam "Verified row" || { echo "FAIL Could not add the verified row"; fails=$((fails+1)); return; }
  verify_prompt srd-G1
  expect "No QA setup leaves the prompt without the verify question" 1 "" grep -qF "missing-verify" "$sandbox/fake-prompt.md"
  cp "$d/CLAUDE.md" "$sandbox/gh-claude.md"
  for cfg in 'qa setup' 'qa setup ios'; do
    cp "$sandbox/gh-claude.md" "$d/CLAUDE.md"
    mr_cfg "$d" -e '$a\
- `'"$cfg"'`: `true`' || { echo "FAIL Could not configure $cfg"; fails=$((fails+1)); return; }
    verify_prompt srd-G1
    expect "$cfg asks about a row without verify" 0 "" grep -qxF "$asked" "$sandbox/fake-prompt.md"
  done
  verify_prompt srd-V1
  expect "A row with verify is not asked" 1 "" grep -qF "missing-verify" "$sandbox/fake-prompt.md"
  verify_prompt feature/x
  expect "A PR without a row is not asked" 1 "" grep -qF "missing-verify" "$sandbox/fake-prompt.md"
  rm -f "$o"/*.final.json
  reply='{"value":"PASS","note":"","reversible":true,"findings":['"$mv"']}' verify_prompt srd-G1
  expect "A missing-verify finding only records" 0 "PASS missing-verify false" sh -c 'jq -r "\"\(.value) \(.findings[0].kind) \(.findings[0].block)\"" "$1"/*.final.json' _ "$o"
  rm -f "$o"/*.final.json
  reply='{"value":"FAIL","note":"","reversible":true,"findings":['"$mv"',{"id":"S2","axis":"spec","block":true,"claim":"Broken","kind":"other","evidence":"cmd"}]}' verify_prompt srd-G1
  expect "Other findings stay blocking and carry no kind" 0 "FAIL false:true true:false" sh -c 'jq -r "\"\(.value) \([.findings[] | \"\(.block):\(has(\"kind\"))\"] | join(\" \"))\"" "$1"/*.final.json' _ "$o"
  git -C "$d" worktree remove --force "$pv4" >/dev/null 2>&1 || true
}

t_verdict-sink() {
  local d="$sandbox/vsk" f
  rm -rf "$d"; mkdir -p "$d"; git -C "$d" init -q
  jq -n '{row: "pr-7", final: false, value: null, head: "h", tree: "t", base: "b", gates_ok: true, error: null, t1: false, needs_judgment: [], findings: []}' > "$d/draft.json"
  expect "With sink none, finalize PASS without row state" 0 "draft.final.json" "$here/verdict.sh" --root "$d" finalize "$d/draft.json" PASS --sink none
  expect "Write the finalized verdict" 0 "PASS" jq -r '.value' "$d/draft.final.json"
  expect "With sink none, create no state file" 1 "" test -d "$d/.autopilot/rows"
  jq '.gates_ok = false' "$d/draft.json" > "$d/d2.json"
  expect "Sink none rejects PASS when gates fail" 2 "Rejected PASS: gates failed" "$here/verdict.sh" --root "$d" finalize "$d/d2.json" PASS --sink none
  expect "With sink none, FAIL exits 1 without a breaker" 1 "d2.final.json" "$here/verdict.sh" --root "$d" finalize "$d/d2.json" FAIL --sink none
  jq '.t1 = true | .gates.retention = "missing retention-days"' "$d/d2.json" > "$d/upload.json"
  expect "Retention failure fixes the verdict despite ESCALATE" 1 "" "$here/verdict.sh" --root "$d" finalize "$d/upload.json" ESCALATE --note T1 --sink none
  expect "Final verdict records FAIL" 0 "FAIL" jq -r .value "$d/upload.final.json"
  cp "$d/draft.json" "$d/d3.json"
  expect "sink none: ESCALATE exit 10" 10 "" "$here/verdict.sh" --root "$d" finalize "$d/d3.json" ESCALATE --note "Decision needed" --sink none
  cp "$d/draft.json" "$d/d5.json"
  expect "An irreversible PASS requires approval" 2 "reviewer found an irreversible change (database removal)" "$here/verdict.sh" --root "$d" finalize "$d/d5.json" PASS --reversible false --reversible-why "database removal" --sink none
  expect "An approved irreversible change can pass" 0 "d5.final.json" "$here/verdict.sh" --root "$d" finalize "$d/d5.json" PASS --reversible false --reversible-why "database removal" --t1-approved --sink none
  expect "Keep the irreversible flag in the finalized verdict" 0 "false true" jq -r '"\(.reversible) \(.irreversible)"' "$d/d5.final.json"
  cp "$d/draft.json" "$d/d4.json"
  expect "Reject an unsupported sink" 2 "--sink requires local or none" "$here/verdict.sh" --root "$d" finalize "$d/d4.json" PASS --sink pr
}

review_pass() {
  echo '{"value":"PASS","reversible":true,"reversible_why":"can revert","evidence":"Check and acceptance exited 0 with no blockers","findings":[]}'
}
t_verdict() {
  local d="$sandbox/vd" sd="$sandbox/vdst/rows" rc="$here/review-check.sh" vs="$here/verdict.sh" vf ff
  rv_box "$d" "$sandbox/vdst" || { echo "FAIL Could not create the verdict fixture"; fails=$((fails+1)); return; }
  local rsh="$here/rowstate.sh --state-dir $sd"
  draft() { "$rc" --root "$d" --state-dir "$sd" "$1" >/dev/null 2>&1; ls -t "$sandbox/vdst/verdicts/$1/"*.json | grep -v '\.final\.json$' | head -1; }
  mr_row "$d" "$sd" RW1 || { echo "FAIL Could not set up RW1"; fails=$((fails+1)); return; }
  vf=$(draft RW1)
  expect "Reject an unknown verdict value" 2 "PASS, FAIL, ESCALATE or ERROR" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" OK
  expect "FAIL requires a failed gate or blocking findings" 2 "Rejected FAIL" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" FAIL
  ff="$sandbox/vd-f.json"
  echo '[{"id":"S1","axis":"nope","block":true,"claim":"x"}]' > "$ff"
  expect "Reject an invalid finding axis" 2 "axis" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" FAIL --findings "$ff"
  echo '[{"id":"S1","axis":"spec","block":true,"claim":"x"},{"id":"S1","axis":"spec","block":false,"claim":"y"}]' > "$ff"
  expect "Reject duplicate finding IDs" 2 "Duplicate finding id" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" FAIL --findings "$ff"
  echo '[{"id":"S1","axis":"spec","block":true,"claim":"Missing completion criterion 2"}]' > "$ff"
  expect "Reject PASS with blocking findings" 2 "blocking findings" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" PASS --findings "$ff"
  expect "ESCALATE requires a question" 2 "--note" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" ESCALATE
  local reply="$sandbox/reply.json" bad="$sandbox/bad.json"
  review_pass > "$reply"
  pass_review() { "$vs" --root "$d" --state-dir "$sd" finalize "$vf" PASS --review "$@"; }
  expect "Reject PASS without a reviewer" 2 "" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" PASS
  for filter in 'del(.reversible)' '.reversible="true"' 'del(.evidence)' '.evidence="  "' '.evidence=[]' '.value="FAIL"' '.findings=[{id:"B",axis:"spec",claim:"omission",block:true}]'; do
    jq "$filter" "$reply" > "$bad"
    expect "Reject a reviewer PASS missing required data: $filter" 2 "" pass_review "$bad"
  done
  jq '.reversible=false' "$reply" > "$bad"
  expect "Reject an irreversible verdict without approval" 2 "" pass_review "$bad"
  expect "An approval flag alone is insufficient for an irreversible change" 2 "" pass_review "$bad" --t1-approved
  expect "Reject an attempt to override reviewer reversibility" 2 "" pass_review "$bad" --reversible true
  expect "Finalize PASS" 0 "finalized as PASS" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" PASS --review "$reply"
  expect "Preserve reviewer rationale and reversibility" 0 "" jq -e '.reversible == true and .reversible_why == "can revert" and .evidence == "Check and acceptance exited 0 with no blockers"' "${vf%.json}.final.json"
  expect "Record the finalized file in row state" 0 ".final.json" $rsh get RW1 verdict
  expect "PASS clears review_fails" 0 "0" $rsh get RW1 review_fails
  expect "Reject a second finalization of the same draft" 2 "already exists" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" PASS --review "$reply"
  expect "show displays the finalized verdict" 0 '"value": "PASS"' "$vs" --root "$d" --state-dir "$sd" show RW1
  # Missing full check configuration is a gate error when integration tests are required.
  sed -i.bak '/^- `full check`/d' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  printf -- '- \140needs full\140: \140echo need\140\n' >> "$d/CLAUDE.md"
  vf=$(draft RW1)
  expect "Integration requirements without a full check produce a gate error" 0 "full check" jq -r '.error // ""' "$vf"
  expect "Do not run an insufficient check as a fallback" 0 "null" jq -c '.gates.check' "$vf"
  git -C "$d" checkout -q -- CLAUDE.md
  # Reject finalization after the tip moves.
  vf=$(draft RW1)
  echo more > "$d-RW1/more.txt" && (cd "$d-RW1" && ./check.sh >/dev/null) && git -C "$d-RW1" add -A && git -C "$d-RW1" commit -qm more
  expect "Reject a draft if the row head moved" 2 "head moved" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" PASS
  # Failed gates prevent PASS and repeated FAIL can trip a circuit breaker.
  mr_row "$d" "$sd" RW4 || { echo "FAIL Could not set up RW4"; fails=$((fails+1)); return; }
  vf=$(draft RW4)
  expect "Reject PASS when the gates failed" 2 "gates failed" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" PASS
  expect "Count the first gate FAIL" 1 "1 consecutive" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" FAIL
  vf=$(draft RW4)
  expect "Finalize ERROR without increasing the failure count" 3 "finalized as ERROR" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" ERROR --note "Reviewer login expired"
  expect "ERROR preserves review_fails" 0 "1" $rsh get RW4 review_fails
  vf=$(draft RW4)
  echo '[{"id":"S1","axis":"spec","block":true,"claim":"x","where":"a.go:3"}]' > "$sandbox/vd-f2.json"
  expect "Continue after two FAILs without a shared blocking item" 1 "2 consecutive" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" FAIL --findings "$sandbox/vd-f2.json"
  vf=$(draft RW4)
  expect "The circuit breaker trips on a repeated issue" 12 "Circuit breaker" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" FAIL --findings "$sandbox/vd-f2.json"
  # A repeated blocking finding requires the same file and axis.
  $rsh set RW4 review_fails=0
  jf() { jq -n --arg w "$1" '[{id: "S1", axis: "spec", block: true, claim: "finding", where: $w, evidence: "reproduction"}]' > "$sandbox/vf-find.json"; }
  jf a.go:3; vf=$(draft RW4)
  expect "Count the first FAIL with a blocking finding" 1 "1 consecutive" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" FAIL --findings "$sandbox/vf-find.json"
  jf b.go:9; vf=$(draft RW4)
  expect "Continue when the second FAIL concerns a different file" 1 "2 consecutive" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" FAIL --findings "$sandbox/vf-find.json"
  jf b.go:40; vf=$(draft RW4)
  expect "A repeated blocking file and axis trips the circuit breaker" 12 "FAIL repeated for the same issue" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" FAIL --findings "$sandbox/vf-find.json"
  # A T1 draft requires approval for PASS and exits 10 for ESCALATE.
  mr_row "$d" "$sd" RW6 || { echo "FAIL Could not set up RW6"; fails=$((fails+1)); return; }
  mkdir -p "$d-RW6/hooks" && echo n > "$d-RW6/hooks/n" && (cd "$d-RW6" && ./check.sh >/dev/null) && git -C "$d-RW6" add -A && git -C "$d-RW6" commit -qm "hook"
  vf=$(draft RW6)
  expect "Reject an unapproved T1 PASS" 2 "--t1-approved" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" PASS --review "$reply"
  expect "Finalizing ESCALATE exits 10" 10 "hold-decision" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" ESCALATE --note "May this hook change?"
  vf=$(draft RW6)
  expect "The T1 flag alone cannot authorize PASS" 2 "" pass_review "$reply" --t1-approved
  local plan="$d/docs/plans/plan_rv.md"
  sed '/RW6 Verification/a\
  approved: user
' "$plan" > "$plan.new" && mv "$plan.new" "$plan"
  expect "Uncommitted approval cannot authorize PASS" 2 "" pass_review "$reply" --t1-approved
  (cd "$d" && ./check.sh >/dev/null) && git -C "$d" add docs/plans/plan_rv.md && git -C "$d" commit -qm "Approve RW6"
  expect "Allow PASS for an approved T1" 0 "finalized as PASS" "$vs" --root "$d" --state-dir "$sd" finalize "$vf" PASS --review "$reply" --t1-approved
}

t_merge() {
  local d="$sandbox/mr" sd="$sandbox/mrst/rows" mr="$here/merge-row.sh" before tip runs
  mr_box "$d" "$sandbox/mrst" || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  local cr="$d/.git/check-runs" rsh="$here/rowstate.sh --state-dir $sd"

  # An unchanged target goes straight to stamp verification, merge, and cleanup.
  mr_row "$d" "$sd" R1 || { echo "FAIL Could not set up R1"; fails=$((fails+1)); return; }
  tip=$(git -C "$d" rev-parse srd-R1); runs=$(runs_of "$cr")
  mkdir -p "$sandbox/mrst/runs/R1/cache"
  expect "Skip integration when the target is unchanged" 0 "② The target is unchanged" "$mr" --root "$d" --state-dir "$sd" R1
  expect "The reviewed tip is the second parent of the merge" 0 "$tip" git -C "$d" rev-parse main^2
  expect "Row status is done" 0 "done" $rsh get R1 status
  expect "Merging removes the row's tool cache" 1 "" test -e "$sandbox/mrst/runs/R1/cache"
  expect "Remove the merged row branch" 1 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R1
  expect "Remove the merged row worktree" 1 "" test -d "$d-R1"
  if [ "$(runs_of "$cr")" = "$runs" ]; then echo "ok   An unchanged target reuses the check"; else echo "FAIL Merge reran the check without target integration"; fails=$((fails+1)); fi
  expect "Retrying a completed row is a no-op" 0 "is already done" "$mr" --root "$d" --state-dir "$sd" R1

  # A moved target is integrated and checked in the row worktree before the main merge.
  mr_row "$d" "$sd" R2 || { echo "FAIL Could not set up R2"; fails=$((fails+1)); return; }
  mr_main "$d" m2.txt "main change"
  before=$(git -C "$d" rev-parse main); runs=$(runs_of "$cr")
  expect "Integrate and check a moved target before merging" 0 "② Checking the integrated tree" "$mr" --root "$d" --state-dir "$sd" R2
  if [ "$(runs_of "$cr")" -gt "$runs" ]; then echo "ok   Checked the integrated tree"; else echo "FAIL Did not check the integrated tree"; fails=$((fails+1)); fi
  expect "The integration commit includes the earlier target as a parent" 0 "$before" git -C "$d" rev-list --parents -1 main^2
  expect "Record the integration check result" 0 "passed" sh -c "cat '$sandbox/mrst/runs/R2/'*-merge-check/exit"
  expect "Remove the R2 branch" 1 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R2

  # Reuse the stamp when the merged tree already matches a stamped tree.
  mr_row "$d" "$sd" R7 || { echo "FAIL Could not set up R7"; fails=$((fails+1)); return; }
  mr_main "$d" R7.txt "row R7"
  runs=$(runs_of "$cr")
  expect "Reuse a stamp that already covers the integrated tree" 0 "Reusing the check result" "$mr" --root "$d" --state-dir "$sd" R7
  if [ "$(runs_of "$cr")" = "$runs" ]; then echo "ok   Skipped the integration check"; else echo "FAIL Unexpected integration check"; fails=$((fails+1)); fi

  # A moved target requires a full integration check for paths that need a full stamp.
  mr_row "$d" "$sd" R10 --full || { echo "FAIL Could not set up R10"; fails=$((fails+1)); return; }
  mr_main "$d" m10.txt "main change 10"
  expect "Run a full integration check when the stamp requires it" 0 "The stamp check requires a full check" "$mr" --root "$d" --state-dir "$sd" R10
  expect "Record the full check result" 0 "passed" sh -c "cat '$sandbox/mrst/runs/R10/'*-merge-full-check/exit"
  expect "R10 has merged" 0 "done" $rsh get R10 status
  # Refuse a unit-only stamp for integration paths even when the target is unchanged.
  mr_row "$d" "$sd" R11 --full-unit || { echo "FAIL Could not set up R11"; fails=$((fails+1)); return; }
  expect "Reject a unit stamp when changed paths require full checks" 2 "Insufficient stamp" "$mr" --root "$d" --state-dir "$sd" R11

  # The highest changed-file review level controls whether a finalized PASS is required.
  mr_row "$d" "$sd" RV1 --with=RV1.go || { echo "FAIL Could not set up RV1"; fails=$((fails+1)); return; }
  $rsh unset RV1 verdict; before=$(git -C "$d" rev-parse main)
  expect "Code changes require a review verdict" 2 "A review verdict is required (changed files: code" "$mr" --root "$d" --state-dir "$sd" RV1
  expect "Missing verdict identifies the review command" 2 "review-check.sh RV1" "$mr" --root "$d" --state-dir "$sd" RV1
  expect "Missing verdict leaves the target unchanged" 0 "$before" git -C "$d" rev-parse main
  vpass "$sd" RV1 "$d-RV1" && jq '.value = "FAIL"' "$($rsh get RV1 verdict)" > "$sandbox/rv1-fail.json" && $rsh set RV1 verdict="$sandbox/rv1-fail.json"
  expect "Reject a FAIL verdict" 2 "has no PASS verdict (FAIL" "$mr" --root "$d" --state-dir "$sd" RV1
  jq '.final = false | .value = "PASS"' "$sandbox/rv1-fail.json" > "$sandbox/rv1-draft.json" && $rsh set RV1 verdict="$sandbox/rv1-draft.json"
  expect "Reject a draft verdict" 2 "not a finalized verdict" "$mr" --root "$d" --state-dir "$sd" RV1
  vpass "$sd" RV1 "$d-RV1"
  expect "Allow a finalized PASS" 0 "done" sh -c '"$1" --root "$2" --state-dir "$3" RV1 >/dev/null && $4 get RV1 status' _ "$mr" "$d" "$sd" "$rsh"
  mr_row "$d" "$sd" RV2 --doc || { echo "FAIL Could not set up RV2"; fails=$((fails+1)); return; }
  jq '.reversible=false | .irreversible=true | .t1_approved=true' "$($rsh get RV2 verdict)" > "$sandbox/rv2-approved.json"
  $rsh set RV2 verdict="$sandbox/rv2-approved.json"
  expect "An irreversible docs verdict requires target approval" 10 "" "$mr" --root "$d" --state-dir "$sd" RV2
  $rsh unset RV2 verdict
  expect "Merge docs without a verdict at the default docs level" 0 "done" sh -c '"$1" --root "$2" --state-dir "$3" RV2 >/dev/null && $4 get RV2 status' _ "$mr" "$d" "$sd" "$rsh"
  mr_row "$d" "$sd" RV3 --test || { echo "FAIL Could not set up RV3"; fails=$((fails+1)); return; }
  $rsh unset RV3 verdict
  expect "Test-only changes require a review verdict at test=1" 2 "A review verdict is required (changed files: test" "$mr" --root "$d" --state-dir "$sd" RV3
  printf '%s\n' '- `review levels`: `code=2 test=0 docs=0`' >> "$d/CLAUDE.md"
  (cd "$d" && ./check.sh >/dev/null) && git -C "$d" commit -qam "Set review levels"
  expect "Honor the configured zero review level for tests" 0 "done" sh -c '"$1" --root "$2" --state-dir "$3" RV3 >/dev/null && $4 get RV3 status' _ "$mr" "$d" "$sd" "$rsh"

  mr_cfg "$d" -e '/review levels/d' || { echo "FAIL Could not restore review levels"; fails=$((fails+1)); return; }
  mr_row "$d" "$sd" RV4 || { echo "FAIL Could not set up RV4"; fails=$((fails+1)); return; }
  mkdir -p "$d/docs/plans" && printf '%s\n' '- [ ] RV4 Command acceptance — accept: ./check.sh — depends: none' '- [ ] RV5 Human acceptance — accept: human: Inspect it — depends: none' > "$d/docs/plans/plan_mr.md"
  (cd "$d" && ./check.sh >/dev/null) && git -C "$d" add -A && git -C "$d" commit -qm "Plan" || { echo "FAIL Could not commit the plan"; fails=$((fails+1)); return; }
  expect "Merge command acceptance without status recording" 0 "Done: RV4" "$mr" --root "$d" --state-dir "$sd" RV4
  mr_row "$d" "$sd" RV5 || { echo "FAIL Could not set up RV5"; fails=$((fails+1)); return; }
  expect "Merge human acceptance without status recording" 0 "Done: RV5" "$mr" --root "$d" --state-dir "$sd" RV5

  # Empty rows pass the same gates before an empty commit enters the regular merge path.
  local eb
  printf '%s\n' '- [ ] RE1 Work outside the repository — accept: ./check.sh — depends: none' >> "$d/docs/plans/plan_mr.md"
  (cd "$d" && ./check.sh >/dev/null) && git -C "$d" add -A && git -C "$d" commit -qm "Plan RE1" || { echo "FAIL Could not commit the plan"; fails=$((fails+1)); return; }
  git -C "$d" worktree add -q -b srd-RE1 "$d-RE1" main; eb=$(git -C "$d" rev-parse main)
  $rsh set RE1 status="merge-pending" branch=srd-RE1 worktree="$(cd "$d-RE1" && pwd -P)" base="$eb" head="$eb" executor=claude started_at=2026-12-08T00:00:00Z
  expect "A row with no changed files requires the highest review level" 2 "A review verdict is required (changed files: none" "$mr" --root "$d" --state-dir "$sd" RE1
  expect "Rejecting an empty row leaves the target unchanged" 0 "$eb" git -C "$d" rev-parse main
  expect "Rejecting an empty row preserves its status" 0 "merge-pending" $rsh get RE1 status
  expect "Check the review gate before creating an empty commit" 0 "$eb" git -C "$d" rev-parse srd-RE1
  vpass "$sd" RE1 "$d-RE1"
  expect "Merge the empty row through a merge commit" 0 "Done: RE1" "$mr" --root "$d" --state-dir "$sd" RE1
  expect "The empty row merge carries the Row trailer" 0 "RE1" git -C "$d" log -1 --format='%(trailers:key=Row,valueonly)' main
  expect "The empty commit is the second parent of the merge" 0 "no repository changes" git -C "$d" log -1 --format=%s main^2

  # Instructions, T1 files, and baselines count as code. Test names alone do not determine kind.
  local cr_row cr_path
  mr_cfg "$d" -e '$a\
- `t1 paths`: `spec/`' || { echo "FAIL Could not configure T1 paths"; fails=$((fails+1)); return; }
  for cr_row in "RC1 CLAUDE.md" "RC2 lib/baseline/defidbranch.txt" "RC3 lib/test_mode.dart" "RC4 spec/contract.md" "RC5 .claude/settings.json"; do
    cr_path="${cr_row#* }"; cr_row="${cr_row%% *}"
    mr_row "$d" "$sd" "$cr_row" --only="$cr_path" || { echo "FAIL Could not set up $cr_row"; fails=$((fails+1)); return; }
    $rsh unset "$cr_row" verdict
    expect "$cr_path counts as code and requires review" 2 "A review verdict is required (changed files: code $cr_path" "$mr" --root "$d" --state-dir "$sd" "$cr_row"
    vpass "$sd" "$cr_row" "$d-$cr_row"
    "$mr" --root "$d" --state-dir "$sd" "$cr_row" >/dev/null 2>&1 || { echo "FAIL Could not merge $cr_row"; fails=$((fails+1)); return; }
  done
  mr_row "$d" "$sd" RC6 --only=docs/guide.md || { echo "FAIL Could not set up RC6"; fails=$((fails+1)); return; }
  $rsh unset RC6 verdict
  expect "Treat other Markdown-only changes as docs" 0 "Done: RC6" "$mr" --root "$d" --state-dir "$sd" RC6
  mr_cfg "$d" -e '/t1 paths/d'

  # Tie the verdict to the reviewed tree, and require review after the tip changes.
  mr_row "$d" "$sd" RT1 || { echo "FAIL Could not set up RT1"; fails=$((fails+1)); return; }
  echo "Change after review" > "$d-RT1/after.go" && (cd "$d-RT1" && ./check.sh >/dev/null) && git -C "$d-RT1" add -A && git -C "$d-RT1" commit -qm "After review"
  $rsh set RT1 head="$(git -C "$d-RT1" rev-parse HEAD)"
  expect "Reject a tip whose tree differs from the reviewed tree" 2 "The reviewed tree" "$mr" --root "$d" --state-dir "$sd" RT1
  expect "Reject a direct reviewed_tree write" 2 "Direct writes are forbidden" $rsh set RT1 reviewed_tree="$(git -C "$d-RT1" rev-parse HEAD^{tree})"
  vpass "$sd" RT1 "$d-RT1"
  expect "Merge once the current tip has been reviewed" 0 "Done: RT1" "$mr" --root "$d" --state-dir "$sd" RT1
  # Renaming a code file to .md still counts the original code path (review L-f).
  printf 'package x\n\nfunc A() {}\nfunc B() {}\nfunc C() {}\nfunc D() {}\n' > "$d/rn.go"
  (cd "$d" && ./check.sh >/dev/null) && git -C "$d" add -A && git -C "$d" commit -qm "main: rn.go" || { echo "FAIL rn.go"; fails=$((fails+1)); return; }
  git -C "$d" worktree add -q -b srd-RN1 "$d-RN1" main && git -C "$d-RN1" mv rn.go rn.md && (cd "$d-RN1" && ./check.sh >/dev/null) && git -C "$d-RN1" commit -qm "Rename RN1"
  $rsh set RN1 status="merge-pending" branch=srd-RN1 worktree="$(cd "$d-RN1" && pwd -P)" base="$(git -C "$d" rev-parse main)" head="$(git -C "$d-RN1" rev-parse HEAD)" executor=claude started_at=2026-12-08T00:00:00Z
  expect "Renaming code to Markdown still requires review" 2 "changed files: code rn.go" "$mr" --root "$d" --state-dir "$sd" RN1
  vpass "$sd" RN1 "$d-RN1"
  "$mr" --root "$d" --state-dir "$sd" RN1 >/dev/null 2>&1 || { echo "FAIL Could not merge RN1"; fails=$((fails+1)); return; }

  # Skip repeated checks for an identical review preview.
  local pt ptw="$sandbox/mr-pt"
  mr_row "$d" "$sd" RP1 || { echo "FAIL Could not set up RP1"; fails=$((fails+1)); return; }
  mr_main "$d" mp1.txt "main change p1"
  git -C "$d" worktree add -q --detach "$ptw" srd-RP1 && git -C "$ptw" merge -q --no-ff --no-commit main >/dev/null 2>&1; (cd "$ptw" && ./check.sh >/dev/null); pt=$(git -C "$ptw" write-tree)
  git -C "$d" worktree remove --force "$ptw"
  vpass "$sd" RP1 "$d-RP1" "$pt"; runs=$(runs_of "$cr")  # Review ran the check and stamped the preview
  expect "Reuse checks for the matching review preview" 0 "matches the review preview" "$mr" --root "$d" --state-dir "$sd" RP1
  if [ "$(runs_of "$cr")" = "$runs" ]; then echo "ok   Reused checks for the reviewed preview"; else echo "FAIL Rechecked the reviewed preview"; fails=$((fails+1)); fi
  # The actual review stamps its preview and that stamp passes step ③.
  printf '%s\n' '- [ ] RQ1 Actual review — accept: test -f RQ1.txt — depends: none — area: RQ1.txt' >> "$d/docs/plans/plan_mr.md"
  (cd "$d" && ./check.sh >/dev/null) && git -C "$d" add -A && git -C "$d" commit -qm "Plan RQ" || { echo "FAIL Could not commit the plan"; fails=$((fails+1)); return; }
  mr_row "$d" "$sd" RQ1 || { echo "FAIL Could not set up RQ1"; fails=$((fails+1)); return; }
  mr_main "$d" mq1.txt "main change q1"
  $rsh unset RQ1 verdict
  local qd qo; qo=$("$here/review-check.sh" --root "$d" --state-dir "$sd" RQ1 2>&1); qd=$(printf '%s\n' "$qo" | tail -1)
  [ -f "$qd" ] || printf '%s\n' "$qo" | sed 's/^/     rc: /' | tail -15
  expect "Review gates create a draft for RQ1" 0 "" test -f "$qd"
  review_pass > "$sandbox/rq-review.json"
  "$here/verdict.sh" --root "$d" --state-dir "$sd" finalize "$qd" PASS --review "$sandbox/rq-review.json" >/dev/null 2>&1 || { echo "FAIL Could not finalize the RQ1 verdict"; fails=$((fails+1)); }
  runs=$(runs_of "$cr")
  expect "Reuse checks from the actual review preview" 0 "matches the review preview" "$mr" --root "$d" --state-dir "$sd" RQ1
  expect "RQ1 is done after review and merge" 0 "done" $rsh get RQ1 status
  if [ "$(runs_of "$cr")" = "$runs" ]; then echo "ok   The merge reused checks from actual review"; else echo "FAIL The merge reran checks from actual review"; fails=$((fails+1)); fi
  # If the target moves after verdict, rerun command acceptance on the integrated tree.
  printf '%s\n' '- [ ] RA1 Repeat acceptance — accept: test -f RA1.txt — depends: none' '- [ ] RA2 Repeated acceptance fails — accept: test ! -f ma2.txt — depends: none' >> "$d/docs/plans/plan_mr.md"
  (cd "$d" && ./check.sh >/dev/null) && git -C "$d" add -A && git -C "$d" commit -qm "Plan RA" || { echo "FAIL Could not commit the plan"; fails=$((fails+1)); return; }
  mr_row "$d" "$sd" RA1 || { echo "FAIL Could not set up RA1"; fails=$((fails+1)); return; }
  mr_main "$d" ma1.txt "main change a1"
  expect "Rerun acceptance when the target changes after review" 0 "Checking the integrated tree: test -f RA1.txt" "$mr" --root "$d" --state-dir "$sd" RA1
  expect "Record the repeated acceptance run" 0 "passed" sh -c "cat '$sandbox/mrst/runs/RA1/'*-merge-accept/exit"
  mr_row "$d" "$sd" RA2 || { echo "FAIL Could not set up RA2"; fails=$((fails+1)); return; }
  mr_main "$d" ma2.txt "Main change breaks acceptance"
  before=$(git -C "$d" rev-parse main)
  expect "Reject failed acceptance on the integrated tree" 1 "Integrated tree check exited" "$mr" --root "$d" --state-dir "$sd" RA2
  expect "Failed acceptance leaves the target unchanged" 0 "$before" git -C "$d" rev-parse main

}

# t_merge-2: Exercise locking, rejections, interruptions, and configuration in a separate sandbox.
t_merge-2() {
  local d="$sandbox/mr" sd="$sandbox/mrst/rows" mr="$here/merge-row.sh" before tip runs
  mr_box "$d" "$sandbox/mrst" || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  local cr="$d/.git/check-runs" rsh="$here/rowstate.sh --state-dir $sd"

  # merge-row shares the check lock with row-check.
  local lh lo mp2
  mr_row "$d" "$sd" RL1 || { echo "FAIL Could not set up RL1"; fails=$((fails+1)); return; }
  lo="$sandbox/mr-lock.out"
  bash -c '. "$1/aplock.sh"; lock_take "$2" 0 "test check" || exit 9; echo held; exec sleep 30' _ "$here" "$sandbox/mrst/check.lock" > "$lo.h" 2>&1 & lh=$!
  for i in 1 2 3 4 5 6 7 8 9 10; do grep -qx held "$lo.h" && break; sleep 0.3; done
  "$mr" --root "$d" --state-dir "$sd" RL1 > "$lo" 2>&1 & mp2=$!
  sleep 2
  if kill -0 "$mp2" 2>/dev/null && grep -qF "is held by test check" "$lo"; then echo "ok   merge-row waits for the check lock"; else echo "FAIL merge-row did not wait for the lock: $(cat "$lo")"; fails=$((fails+1)); fi
  kill -TERM "$lh" 2>/dev/null; wait "$lh" 2>/dev/null
  wait "$mp2"; [ $? -eq 0 ] && echo "ok   merge-row resumes after the lock is released" || { echo "FAIL merge-row failed after lock release: $(cat "$lo")"; fails=$((fails+1)); }

  # Reject an unstamped tip without touching the target.
  mr_row "$d" "$sd" R3 --no-verify || { echo "FAIL Could not set up R3"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "Reject a tip without a stamp" 2 "failed the stamp check" "$mr" --root "$d" --state-dir "$sd" R3
  expect "Rejection leaves the target unchanged" 0 "$before" git -C "$d" rev-parse main
  expect "Rejection keeps the row branch" 0 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R3
  expect "Rejection preserves merge-pending" 0 "merge-pending" $rsh get R3 status

  # A failing integrated tree rolls back when the target has moved.
  mr_row "$d" "$sd" R4 --fail || { echo "FAIL Could not set up R4"; fails=$((fails+1)); return; }
  tip=$(git -C "$d" rev-parse srd-R4)
  mr_main "$d" m4.txt "main change 4"
  before=$(git -C "$d" rev-parse main)
  expect "Reject a tip that fails integration checks" 1 "Aborted the merge" "$mr" --root "$d" --state-dir "$sd" R4
  expect "A failed check leaves the target unchanged" 0 "$before" git -C "$d" rev-parse main
  expect "A failed check leaves the row branch tip unchanged" 0 "$tip" git -C "$d" rev-parse srd-R4
  expect "A failed check aborts the merge" 1 "" git -C "$d-R4" rev-parse -q --verify MERGE_HEAD
  # Stamp verification rejects a failing tip that already includes the target.
  git -C "$d-R4" merge -q --no-ff --no-verify -m "Integrate main into R4 without the hook" main
  $rsh set R4 head="$(git -C "$d-R4" rev-parse HEAD)"
  expect "Reject the stamp on an already-integrated failing tip" 2 "Missing stamp" "$mr" --root "$d" --state-dir "$sd" R4

  # Abort on integration conflicts and exit 3.
  mr_row "$d" "$sd" R5 || { echo "FAIL Could not set up R5"; fails=$((fails+1)); return; }
  mr_main "$d" R5.txt "Main edits the same file differently"
  expect "An integration conflict exits 3" 3 "Target integration conflict" "$mr" --root "$d" --state-dir "$sd" R5
  expect "A conflict leaves the row worktree clean" 0 "" sh -c "test -z \"\$(git -C '$d-R5' status --porcelain)\""

  # Reject a held row without moving its branch.
  $rsh set R5 status=hold-blocked
  expect "Reject a hold-blocked row" 2 "is hold-blocked. Leaving the branch in place" "$mr" --root "$d" --state-dir "$sd" R5
  expect "Keep the branch of the blocked row" 0 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R5

  # Reject commits made after the recorded merge-pending tip.
  mr_row "$d" "$sd" R8 || { echo "FAIL Could not set up R8"; fails=$((fails+1)); return; }
  git -C "$d-R8" commit -q --allow-empty --no-verify -m "Unexpected commit after merge-pending"
  expect "Reject a tip that differs from the recorded head" 2 "recorded head" "$mr" --root "$d" --state-dir "$sd" R8

  # If the branch moves just after merge, keep it and its worktree, and exit 2.
  mr_row "$d" "$sd" R6 || { echo "FAIL Could not set up R6"; fails=$((fails+1)); return; }
  (cd "$d-R6" && pwd -P) > "$d/.git/late-commit"
  expect "An unmerged branch exits 2" 2 "Could not verify the merge" "$mr" --root "$d" --state-dir "$sd" R6
  rm -f "$d/.git/late-commit"
  expect "Keep the unmerged branch" 0 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R6
  expect "Keep the unmerged worktree" 0 "" test -d "$d-R6"
  expect "Do not complete an unmerged row" 0 "merge-pending" $rsh get R6 status

  # Reject a dirty main worktree.
  echo dirty >> "$d/a.txt"
  expect "Reject a dirty main worktree" 2 "uncommitted changes" "$mr" --root "$d" --state-dir "$sd" R8
  git -C "$d" checkout -q -- a.txt
  expect "Reject a row without a state file" 2 "No state file for row" "$mr" --root "$d" --state-dir "$sd" R9

  # Use target intent diff to detect row scripts that bypass checks and write their own stamps.
  # Exit 10 before the modified row scripts can run.
  local mp rc mh
  mr_row "$d" "$sd" R12 --tamper || { echo "FAIL Could not set up R12"; fails=$((fails+1)); return; }
  mr_main "$d" m12.txt "main change 12"
  before=$(git -C "$d" rev-parse main); tip=$(git -C "$d" rev-parse srd-R12)
  expect "Changes to verification infrastructure exit 10" 10 "verifier: check.sh" "$mr" --root "$d" --state-dir "$sd" R12
  expect "The T1 stop leaves the target unchanged" 0 "$before" git -C "$d" rev-parse main
  expect "The T1 stop leaves the row branch unchanged" 0 "$tip" git -C "$d" rev-parse srd-R12
  expect "Stop at T1 before running integration checks" 1 "" sh -c "ls -d '$sandbox/mrst/runs/R12/'*-merge-check 2>/dev/null | grep -q ."
  expect "The T1 stop preserves merge-pending" 0 "merge-pending" $rsh get R12 status
  # Explicit approval permits a row that changes hooks.
  mr_row "$d" "$sd" R13 "--with=hooks-note" || { echo "FAIL Could not set up R13"; fails=$((fails+1)); return; }
  mkdir -p "$d-R13/hooks" && echo note > "$d-R13/hooks/note" && (cd "$d-R13" && ./check.sh >/dev/null) && git -C "$d-R13" add -A && git -C "$d-R13" commit -q -m "hook note"
  $rsh set R13 head="$(git -C "$d-R13" rev-parse HEAD)" && vpass "$sd" R13 "$d-R13"
  expect "A changed hook path exits 10" 10 "verifier: hooks/note" "$mr" --root "$d" --state-dir "$sd" R13
  mkdir -p "$d/docs/plans"
  mr_main "$d" docs/plans/plan_mr.md $'- [ ] R13 hook\n- [ ] R14 Other row\n  approved: user'
  expect "Approval for another row does not authorize merge" 10 "" "$mr" --root "$d" --state-dir "$sd" --t1-approved R13
  mr_main "$d" docs/plans/plan_mr.md $'- [ ] R13 hook\n  approved: user'
  expect "Merge when the target plan approves this row and the flag is set" 0 "" "$mr" --root "$d" --state-dir "$sd" --t1-approved R13
  expect "The approved row is done" 0 "done" $rsh get R13 status

  # Abort an interrupted integration merge identified by a target-side MERGE_HEAD.
  mr_row "$d" "$sd" R14 || { echo "FAIL Could not set up R14"; fails=$((fails+1)); return; }
  mr_main "$d" m14.txt "main change 14"
  git -C "$d-R14" merge -q --no-ff --no-commit main >/dev/null
  expect "Resume after aborting the previous integration merge" 0 "Aborted the previous target integration" "$mr" --root "$d" --state-dir "$sd" R14
  expect "R14 is done" 0 "done" $rsh get R14 status
  # Restore the recorded head when a previous integration never updated the branch.
  mr_row "$d" "$sd" R15 || { echo "FAIL Could not set up R15"; fails=$((fails+1)); return; }
  mr_main "$d" m15.txt "main change 15"
  tip=$(git -C "$d" rev-parse srd-R15)
  git -C "$d-R15" merge -q --no-ff --no-commit main >/dev/null
  mh=$(git -C "$d-R15" commit-tree "$(git -C "$d-R15" write-tree)" -p "$tip" -p main -m "Merge main into srd-R15 (R15)")
  git -C "$d-R15" merge --abort
  $rsh set R15 head="$mh"
  expect "Recover the head record for an unpublished integration commit" 0 "Restored the recorded head to branch tip" "$mr" --root "$d" --state-dir "$sd" R15
  expect "R15 is done" 0 "done" $rsh get R15 status

  # Abort and clean up when the check leaves untracked files.
  mr_row "$d" "$sd" R16 --with=MKJUNK || { echo "FAIL Could not set up R16"; fails=$((fails+1)); return; }
  mr_main "$d" m16.txt "main change 16"
  expect "Reject a check that changes the worktree" 2 "The check changed the worktree" "$mr" --root "$d" --state-dir "$sd" R16
  expect "Clean up the worktree and untracked check outputs after rejection" 0 "" sh -c "test -z \"\$(git -C '$d-R16' status --porcelain)\""
  expect "Clear the in-progress integration after rejection" 1 "" git -C "$d-R16" rev-parse -q --verify MERGE_HEAD

  # Stop before step ④ if the target moves during checks.
  mr_row "$d" "$sd" R17 --with=MOVEMAIN || { echo "FAIL Could not set up R17"; fails=$((fails+1)); return; }
  mr_main "$d" m17.txt "main change 17"
  expect "Reject a target that moves during the check" 2 "The target branch moved" "$mr" --root "$d" --state-dir "$sd" R17
  expect "A target race keeps the row out of the target" 1 "" git -C "$d" merge-base --is-ancestor srd-R17 main

  # Abort integration and keep the recorded head if the row branch moves during checks.
  mr_row "$d" "$sd" R18 --with=MOVEBRANCH || { echo "FAIL Could not set up R18"; fails=$((fails+1)); return; }
  tip=$(git -C "$d" rev-parse srd-R18)
  mr_main "$d" m18.txt "main change 18"
  expect "Reject a row branch that moves during the check" 2 "Row branch srd-R18 moved" "$mr" --root "$d" --state-dir "$sd" R18
  expect "A row branch race preserves the recorded head" 0 "$tip" $rsh get R18 head
  expect "A row branch race clears the in-progress integration" 1 "" git -C "$d-R18" rev-parse -q --verify MERGE_HEAD

  # TERM during a check aborts integration and exits 143.
  mr_row "$d" "$sd" R19 --with=SLOW || { echo "FAIL Could not set up R19"; fails=$((fails+1)); return; }
  mr_main "$d" m19.txt "main change 19"
  before=$(git -C "$d" rev-parse main); tip=$(git -C "$d" rev-parse srd-R19)
  "$mr" --root "$d" --state-dir "$sd" R19 > "$sandbox/mr-R19.log" 2>&1 &
  mp=$!
  for i in 1 2 3 4 5 6 7 8 9 10; do ls -d "$sandbox/mrst/runs/R19/"*-merge-check >/dev/null 2>&1 && break; sleep 1; done
  sleep 2
  kill -TERM "$mp" 2>/dev/null; wait "$mp"; rc=$?
  if [ "$rc" -eq 143 ]; then echo "ok   TERM during checks exits 143"; else echo "FAIL TERM during checks: exit $rc (expected 143): $(cat "$sandbox/mr-R19.log")"; fails=$((fails+1)); fi
  expect "A signal aborts integration" 1 "" git -C "$d-R19" rev-parse -q --verify MERGE_HEAD
  expect "A signal leaves the row worktree clean" 0 "" sh -c "test -z \"\$(git -C '$d-R19' status --porcelain)\""
  expect "A signal leaves the target unchanged" 0 "$before" git -C "$d" rev-parse main
  expect "A signal leaves the row branch unchanged" 0 "$tip" git -C "$d" rev-parse srd-R19

  # Reject a worktree on the wrong branch.
  mr_row "$d" "$sd" R20 || { echo "FAIL Could not set up R20"; fails=$((fails+1)); return; }
  git -C "$d-R20" checkout -q -b R20-other
  expect "Reject a worktree on a different branch" 2 "is not on row branch srd-R20" "$mr" --root "$d" --state-dir "$sd" R20
  git -C "$d-R20" checkout -q srd-R20

  # Refuse an already-integrated tip that lacks a merge-row commit with the Row trailer.
  mr_row "$d" "$sd" R21 --no-verify || { echo "FAIL Could not set up R21"; fails=$((fails+1)); return; }
  git -C "$d" merge -q --ff-only srd-R21
  expect "Reject a tip integrated outside merge-row" 2 "already in main without a merge-row.sh merge commit (Row: R21)" "$mr" --root "$d" --state-dir "$sd" R21
  expect "Rejection does not mark the row done" 0 "merge-pending" $rsh get R21 status
  $rsh set R21 status=cancelled; git -C "$d" worktree remove --force "$d-R21"; git -C "$d" branch -q -D srd-R21

  # Report missing optional settings and exit 2 for malformed ones.
  mr_cfg "$d" -e '/^- `stamp check`/d'
  mr_row "$d" "$sd" R22 || { echo "FAIL Could not set up R22"; fails=$((fails+1)); return; }
  expect "Report a skipped stamp check" 0 "The \"stamp check\" setting is unset" "$mr" --root "$d" --state-dir "$sd" R22
  mr_cfg "$d" -e 's/^- `intent diff`: .*/- `stamp check`: missing/'
  mr_row "$d" "$sd" R23 || { echo "FAIL Could not set up R23"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "Malformed stamp settings exit 2" 2 "Could not read setting \"stamp check\"" "$mr" --root "$d" --state-dir "$sd" R23
  expect "Invalid configuration leaves the target unchanged" 0 "$before" git -C "$d" rev-parse main
  mr_cfg "$d" -e 's/^- `stamp check`: missing/- `stamp check`: `.\/stamp-ok.sh <commit> <target>`/'
  mr_row "$d" "$sd" R24 || { echo "FAIL Could not set up R24"; fails=$((fails+1)); return; }
  expect "Report a skipped intent diff" 0 "The \"intent diff\" setting is unset" "$mr" --root "$d" --state-dir "$sd" R24
  mr_cfg "$d" -e 's/^- `merge`/- `intent diff`: `.\/no-such.sh <base>`\
- `merge`/'
  mr_row "$d" "$sd" R25 || { echo "FAIL Could not set up R25"; fails=$((fails+1)); return; }
  expect "A failed intent diff command exits 2" 2 "\"intent diff\" command failed" "$mr" --root "$d" --state-dir "$sd" R25
}

# Status recording fixture: Plans are omitted from the stamp key so plan-only edits retain the stamp.
# record.sh removes the row block and emits a Decision trailer from the decision field.
# Marker files simulate command failure, out-of-plan edits, and malformed trailers.
# Other markers request reserved trailers or delays. The commit-msg hook records calls and can refuse.
mrr_box() {
  local d="$1" hk="$1-hooks"
  rm -rf "$d" "$hk" "$2"; mkdir -p "$d/docs/plans" "$hk"
  cat > "$d/CLAUDE.md" <<'MD'
# Test project

## autopilot
- `plan files`: `docs/plans/plan_*.md`
- `check`: `./check.sh`
- `branch`: `srd-{row}`
- `merge`: `--no-ff`
- `stamp check`: `./stamp-ok.sh <commit> <target>`
- `record status`: `./record.sh <row> <trailers> <tip>`
- `guardrails`: `Rules`
- `time limit`: `20`
MD
  cat > "$d/key.sh" <<'SH'
#!/bin/bash
# key.sh worktree, index, or commit <rev>: Hash the tree without docs/plans.
idx=$(mktemp)
case "$1" in
  worktree) cp -p "$(git rev-parse --path-format=absolute --git-path index)" "$idx"; GIT_INDEX_FILE="$idx" git add -A ;;
  index) cp "$(git rev-parse --path-format=absolute --git-path index)" "$idx" ;;
  commit) GIT_INDEX_FILE="$idx" git read-tree "$2^{tree}" ;;
esac
GIT_INDEX_FILE="$idx" git rm -r -q -f --cached --ignore-unmatch docs/plans >/dev/null
GIT_INDEX_FILE="$idx" git write-tree; rm -f "$idx"
SH
  cat > "$d/check.sh" <<'SH'
#!/bin/bash
c=$(git rev-parse --path-format=absolute --git-common-dir)
echo run >> "$c/check-runs"
t=$(./key.sh worktree) || exit 1
mkdir -p "$c/stamps" && echo "${1:-unit}" > "$c/stamps/$t"
SH
  cat > "$d/stamp-ok.sh" <<'SH'
#!/bin/bash
t=$(./key.sh commit "$1") || exit 2
# DIRTYMAIN: Modify a tracked main-worktree file during stamp verification.
! git cat-file -e "$1:DIRTYMAIN" 2>/dev/null || echo dirty >> a.txt
[ -f "$(git rev-parse --path-format=absolute --git-common-dir)/stamps/$t" ] || { echo "Missing stamp: $1"; exit 1; }
SH
  cat > "$d/record.sh" <<'SH'
#!/bin/bash
row="$1" tr="$2" tip="$3" p=docs/plans/plan_x.md
[ -n "$tip" ] && git rev-parse -q --verify "$tip^{commit}" >/dev/null || { echo "Tip is not a commit: '$tip'"; exit 2; }
[ ! -e RECSLOW ] || sleep 8
[ ! -e RECFAIL ] || { echo "Acceptance failed: $row"; exit 1; }
# RECAPPROVE: Simulate make masking the approval exit code while preserving the marker.
[ ! -e RECAPPROVE ] || { echo "rec: User approval required: $row"; exit 2; }
# RECAPPROVE3 uses exit 3 alone. RECMENTION puts the marker mid-line in an unrelated failure.
[ ! -e RECAPPROVE3 ] || exit 3
[ ! -e RECMENTION ] || { echo "Acceptance grep for 'User approval required:' failed"; exit 1; }
[ ! -e RECKOREAN ] || { echo "rec: 사용자 승인 필요: $row"; exit 2; }
[ ! -e RECCODE ] || echo changed >> a.txt
[ ! -e RECBADTR ] || echo "malformed trailer" >> "$tr"
[ ! -e RECROW ] || echo "Row: X" >> "$tr"
[ ! -e RECRED ] || echo "Accept-Red: $tip" >> "$tr"
[ ! -e RECFAILUSER ] || { echo user >> a.txt; echo "Acceptance failed after a concurrent edit to a.txt"; exit 1; }
[ ! -e RECUNTR ] || echo junk > rec.out
[ ! -e RECABORT ] || { git merge --abort; exit 0; }
[ ! -e RECCOMMIT ] || { git commit -q --no-verify -m "Unexpected commit from the status command"; exit 0; }
grep -q "^- \[ \] $row " "$p" || { echo "Missing row $row in the plan"; exit 1; }
awk -v id="$row" -v tr="$tr" '
  index($0, "- [ ] " id " ") == 1 { skip = 1; next }
  skip && /^[ \t]+[^ \t]/ { if (match($0, /- decision: /)) print "Decision: " substr($0, RSTART + RLENGTH) >> tr; next }
  { skip = 0; print }
' "$p" > "$p.new" && mv "$p.new" "$p"
SH
  for h in pre-commit pre-merge-commit; do
    cat > "$hk/$h" <<SH
#!/bin/bash
echo $h >> "\$(git rev-parse --path-format=absolute --git-common-dir)/hook-calls"
[ "$h" != pre-merge-commit ] || [ ! -f "\$(git rev-parse --path-format=absolute --git-common-dir)/refuse-pmc" ] || { echo "hook: pre-merge-commit refused"; exit 1; }
t=\$(./key.sh index) || exit 1
[ "\$t" = "\$(./key.sh commit HEAD)" ] && exit 0
[ -f "\$(git rev-parse --path-format=absolute --git-common-dir)/stamps/\$t" ] || { echo "hook: tree is missing a stamp"; exit 1; }
SH
  done
  cat > "$hk/commit-msg" <<'SH'
#!/bin/bash
echo commit-msg >> "$(git rev-parse --path-format=absolute --git-common-dir)/hook-calls"
[ ! -f "$(git rev-parse --path-format=absolute --git-common-dir)/slow-commit" ] || sleep 5
if grep -q '^Decision: refused' "$1"; then echo "hook: refused Decision"; exit 1; fi
SH
  chmod +x "$d"/*.sh "$hk"/*
  printf '.autopilot/\n' > "$d/.gitignore"
  echo base > "$d/a.txt"
  {
    echo "## Rows"
    for r in R1 R2 R3 R4 R5 R6 R7 R8 R9 R10 R11 R12 R13 R14 R15 R16 R17 R18 R19 R20 R21 R22 R27; do echo "- [ ] $r Goal $r — accept: true — depends: none"; done
    echo "- [ ] R23 Row for human review — accept: human: User checks it — depends: none"
  } > "$d/docs/plans/plan_x.md"
  sed -i.bak -e 's/^- \[ \] R1 Goal R1 .*/&\
  - 왜: fixture rationale\
  - decision: Choice A \/ Reason B \/ Rollback C/' -e 's/^- \[ \] R6 Goal R6 .*/&\
  - decision: refused/' "$d/docs/plans/plan_x.md" && rm -f "$d/docs/plans/plan_x.md.bak"
  git init -q -b main "$d" && git -C "$d" add -A && git -C "$d" commit -q -m base && git -C "$d" config core.hooksPath "$hk"
}
