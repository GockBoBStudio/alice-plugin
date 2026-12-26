t_ask-model() {
  local d="$sandbox/ask-model" table
  rm -rf "$d"; mkdir -p "$d/bin" "$d/config/alice" "$d/root"
  table="$d/config/alice/models.tsv"
  printf '%s\n' $'tool\thigh\tmid\tadvisory' \
    $'codex\ttable-model@high\ttable-model@medium\ttable-model@low' \
    $'grok\ttable-grok\ttable-grok\t-' \
    $'claude\topus@high\tsonnet\topus@high' > "$table"
  cp "$table" "$d/original"
  printf 'Question\n' > "$d/q.md"
  cat > "$d/bin/codex" <<'CLI'
#!/bin/bash
printf '%s\n' "$@" > "$ASK_LOG"
while [ $# -gt 0 ]; do [ "$1" != -o ] || { echo "stub codex answer" > "$2"; }; shift; done
CLI
  cat > "$d/bin/cursor-agent" <<'CLI'
#!/bin/bash
printf '%s\n' "$@" > "$ASK_LOG"
printf '{"result":"stub grok answer"}\n'
CLI
  chmod +x "$d/bin/codex" "$d/bin/cursor-agent"
  askm() {
    rm -f "$d/log"
    env PATH="$d/bin:$PATH" XDG_CONFIG_HOME="$d/config" ASK_LOG="$d/log" "$here/ask.sh" --root "$d/root" "$@" "$d/q.md"
  }

  expect "--model returns the candidate's answer" 0 "stub codex answer" askm --model new-model@xhigh codex
  expect "--model passes the candidate model to the CLI" 0 "" grep -qx new-model "$d/log"
  expect "--model passes the candidate effort to the CLI" 0 "" grep -qx model_reasoning_effort=xhigh "$d/log"
  expect "--model leaves the model table unchanged" 0 "" cmp "$table" "$d/original"
  expect "The next call succeeds without --model" 0 "stub codex answer" askm codex
  expect "The next call uses the table model again" 0 "" grep -qx table-model "$d/log"
  expect "Codex advisory requests disable approval" 0 "" grep -Fxq 'approval_policy="never"' "$d/log"
  expect "Codex advisory requests ignore rules" 0 "" grep -Fxq -- '--ignore-rules' "$d/log"
  expect "--model tries a candidate for a tool with no advisory model" 0 "stub grok answer" askm --model new-grok grok
  expect "A template without {effort} takes a bare candidate" 0 "" grep -qx new-grok "$d/log"
  expect "--model is rejected for an Agent tool" 2 "has none" askm --model sonnet@high claude
  expect "--model without @effort is rejected when the template needs it" 2 "lacks @effort" askm --model new-model codex
  expect "A rejected candidate never reaches the CLI" 1 "" test -e "$d/log"
  expect "--model with an empty effort is rejected" 2 "lacks @effort" askm --model new-model@ codex
  expect "An empty effort never reaches the CLI" 1 "" test -e "$d/log"
  expect "--model without a model name is rejected" 2 "requires model[@effort]" askm --model @high codex

  cat > "$d/bin/agy" <<'CLI'
#!/bin/bash
[[ " $* " == *" --output-format stream-json "* && " $* " != *" --conversation "* ]] || exit 2
printf '%s\n' "${!#}" >> "$ASK_LOG"
case "$SCENARIO" in
  read)
    echo '{"event":"step_update","step_update":{"step_index":1,"state":"DONE","step_type":"agent_response"}}'
    for state in ACTIVE DONE; do
      printf '{"event":"step_update","step_update":{"step_index":2,"state":"%s","step_type":"tool","tool_name":"read_file","tool_info":{"name":"read_file","parameters":{"Path":"/outside/outside.md"}}}}\n' "$state"
    done
    echo '{"event":"result","result":{"status":"SUCCESS","response":"","denied_actions":[{"action":"read_file","display_name":"ReadFile"}]}}' ;;
  retry)
    if [[ "${!#}" == *Question*"find . -type f"* ]]; then
      echo '{"event":"result","result":{"response":"Recovered"}}'
      exit 0
    fi
    echo '{"event":"step_update","step_update":{"step_type":"tool","state":"ERROR","tool_info":{"parameters":{"CommandLine":"find . -type f"}}}}'
    echo '{"event":"result","result":{"response":"","denied_actions":[{"action":"command"}]}}' ;;
  *)
    echo '{"event":"step_update","step_update":{"step_type":"agent_response","state":"DONE","text_delta":"Checking"}}'
    echo '{"event":"step_update","step_update":{"step_type":"tool","state":"ERROR","tool_info":{"parameters":{"Path":"/outside/a b"}}}}'
    echo '{"event":"step_update","step_update":{"step_type":"agent_response","state":"DONE"}}'
    if [ "$SCENARIO" = complete ]; then
      echo '{"event":"step_update","step_update":{"step_type":"agent_response","state":"DONE","text_delta":"Answer"}}'
      echo '{"event":"result","result":{"response":"Answer","denied_actions":[{"action":"read_file"}]}}'
    else
      echo '{"event":"result","result":{"response":"Checking","denied_actions":[{"action":"read_file"}]}}'
    fi ;;
esac
CLI
  chmod +x "$d/bin/agy"
  printf 'agy\ta\ta\ta\n' >> "$table"
  vote() { SCENARIO="$1" askm agy > "$d/answer"; }
  attempts() { [ "$(grep -c Question "$d/log")" = "$1" ]; }
  expect "An empty denied vote reports the command and retries with it" 0 "find . -type f" vote retry
  expect "Only the fresh answer reaches stdout" 0 "" test "$(cat "$d/answer")" = Recovered
  expect "Both attempts include the command list once" 0 "" test "$(grep -cF 'Available shell commands:' "$d/log")" = 2
  expect "A DONE tool step reports the refused path" 1 "/outside/outside.md" vote read
  expect "The fresh request names the refused path" 0 "/outside/outside.md" cat "$d/log"
  expect "Both attempts explain outside reads once" 0 "" test "$(grep -cF 'with cat, not with the file reading tool' "$d/log")" = 2
  expect "A second denial after progress reports the path and fails" 1 "/outside/a b" vote progress
  expect "Progress is never a vote" 1 "" test -s "$d/answer"
  expect "Retry only once" 0 "" attempts 2
  expect "A final answer after a denial counts" 0 "" vote complete
  expect "Print the completed vote" 0 "" test "$(cat "$d/answer")" = Answer
  expect "No retry after an answer" 0 "" attempts 1
  expect "The first agy request explains outside reads" 0 "Files outside the working directory can be read with cat, not with the file reading tool." cat "$d/log"
  grep -F 'Available shell commands:' "$d/log" > "$d/commands"
  local cmd
  for cmd in cat rg "git status" "git blame"; do
    expect "The first agy request lists $cmd" 0 "" grep -Fw "$cmd" "$d/commands"
  done
  expect "The first agy request excludes denied commands" 1 "" grep -w sed "$d/log"
}

t_models-start() {
  local table="$sandbox/home/.config/alice/models.tsv" as="$here/ap-start.sh"
  local listing="$sandbox/model-codex/models_cache.json" fix="$sandbox/fix.md"
  dp_box && cs_repo || { echo "FAIL Could not create test repositories"; fails=$((fails+1)); return; }
  local -x XDG_CACHE_HOME="$sandbox/models-start-cache"
  seen_now
  local -x XDG_CONFIG_HOME="$sandbox/home/.config" CODEX_HOME="$sandbox/model-codex"
  local -x MODEL_TEST_PYTHON="$(command -v python3)" MODEL_TEST_NOW=2030-01-01T00:00:00+00:00
  mkdir -p "$CODEX_HOME"
  cat > "$sandbox/toolbin/python3" <<'SH'
#!/bin/bash
if [ "${1:-}" = -I ] && [[ "${2:-}" == */model-watch.py ]]; then
  shift
  exec "$MODEL_TEST_PYTHON" -I - "$@" 3<&0 <<'PY'
import datetime
import os
import runpy
import sys

class Clock(datetime.datetime):
    @classmethod
    def now(cls, tz=None):
        stamp = os.environ["MODEL_TEST_NOW"]
        if "--cached-only" in sys.argv:
            stamp = os.environ.get("MODEL_TEST_SELECTION_NOW", stamp)
        return cls.fromisoformat(stamp).astimezone(tz)

datetime.datetime = Clock
sys.argv.pop(0)
sys.stdin = os.fdopen(3)
runpy.run_path(sys.argv[0], run_name="__main__")
PY
fi
exec "$MODEL_TEST_PYTHON" "$@"
SH
  chmod +x "$sandbox/toolbin/python3"
  local -x PATH="$sandbox/fakebin:$sandbox/toolbin:$PATH"
  startup() { "$as" --root "$sandbox/cs" --no-sleep-guard --quota-json "$(quota codex grok claude)"; }

  expect "A preview can select an executor with a cold cache" 0 "Executor: codex" dp R5 --dry-run --quota-json "$(quota codex)"
  expect "A cold preview creates no model cache" 1 "" test -e "$XDG_CACHE_HOME/alice/model-watch.json"
  mkdir "$XDG_CACHE_HOME/alice/model-watch.json"
  expect "Startup reports a cache error without blocking" 0 "Model update lookup failed." startup
  rmdir "$XDG_CACHE_HOME/alice/model-watch.json"
  cat > "$listing" <<'JSON'
{"models":[{"slug":"gpt-6.3-astra"},{"slug":"gpt-6.2-sol"},{"slug":"gpt-6.4-astra"}]}
JSON
  expect "Startup places nonblocking upgrades after the model table" 0 "== Model updates
codex high: gpt-6.3-astra@medium — newer → gpt-6.4-astra@medium" startup
  expect "Startup shows failed listings and still exits zero" 0 "grok high: grok-4.7-xhigh — not checked (cursor-agent exited 1)" startup
  expect "Dispatch can use an unchecked executor" 0 "stub grok response" dp R5 --quota-json "$(quota grok)"
  dpreset

  cat > "$listing" <<'JSON'
{"models":[{"slug":"gpt-6.3-astra","upgrade":{"model":"gpt-6.4-astra","retirement_at":"2030-01-01T00:01:00Z"}},
           {"slug":"gpt-6.2-sol"},{"slug":"gpt-6.4-astra"},{"slug":"new-family-1"}]}
JSON
  printf '# Refresh the listings\n' >> "$table"
  expect "Startup reports a retiring model and exits ten" 10 "gpt-6.3-astra@medium — retiring" startup
  mv "$listing" "$listing.off"
  expect "A cached retiring model can still run before its deadline" 0 "stub Codex final message" dp R5 --quota-json "$(quota codex)"
  dpreset

  MODEL_TEST_SELECTION_NOW=2030-01-01T00:01:00+00:00 expect "Dispatch checks the deadline again at selection time" 2 "gpt-6.3-astra@medium is gone" dp R5 --quota-json "$(quota codex)"
  MODEL_TEST_NOW=2030-01-01T00:01:00+00:00
  expect "Startup reports the cached model as gone at its deadline" 10 "gpt-6.3-astra@medium — gone" startup
  expect "A preview also skips the cached gone model" 0 "Executor: claude" dp R5 --dry-run --quota-json "$(quota codex claude)"
  expect "Dispatch still selects Codex for a grade whose model is available" 0 "Executor: codex  Model: gpt-6.2-sol" dp R5b --grade mid --dry-run --quota-json "$(quota codex claude)"
  expect "Dispatch names the gone model when no eligible model remains" 2 "codex: model gpt-6.3-astra@medium is gone (suggested replacement: gpt-6.4-astra)" dp R5 --quota-json "$(quota codex)"
  expect "Dispatch moves to the next executor and prints the skip reason" 20 "codex: model gpt-6.3-astra@medium is gone (suggested replacement: gpt-6.4-astra)
Claude dispatch (model opus" dp R5 --quota-json "$(quota codex claude)"
  printf 'Review finding.\n' > "$fix"
  expect "A handover also skips the gone model" 0 "gpt-6.3-astra@medium is gone" dp R5 --fix "$fix" --skip claude --quota-json "$(quota codex grok)"
  expect "The handover records the unchecked executor" 0 "grok" "$here/rowstate.sh" --state-dir "$sandbox/dpst" get R5 executor

  mv "$sandbox/fakebin/cursor-agent" "$sandbox/grok-executor"
  printf '#!/bin/bash\nprintf "grok-4.8-xhigh - Grok 4.8\\n"\n' > "$sandbox/fakebin/cursor-agent"
  chmod +x "$sandbox/fakebin/cursor-agent"
  expect "If all eligible models are gone, name each and suggest available upgrades" 2 "codex: model gpt-6.3-astra@medium is gone (suggested replacement: gpt-6.4-astra)
- grok: model grok-4.7-xhigh is gone (suggested replacement: grok-4.8-xhigh)" dp R5 --quota-json "$(quota codex grok)"
  mv "$sandbox/grok-executor" "$sandbox/fakebin/cursor-agent"

  printf '%s\n' '{"models":[{"slug":"gpt-6.3-astra"},{"slug":"gpt-6.2-sol"},{"slug":"another-family-1"}]}' > "$listing"
  printf '# Refresh again\n' >> "$table"
  expect "A new family alone leaves startup exit zero" 0 "codex: new family another-family" startup
}

t_models-outdated() {
  local d="$sandbox/model-watch" table
  mkdir -p "$d/bin" "$d/codex" "$d/config/alice"
  table="$d/config/alice/models.tsv"
  printf '%s\n' $'tool\thigh\tmid\tadvisory\tlow' \
    $'codex\tgpt-4.9@high\tgpt-3.0@medium\tgpt-2.0@medium\tgpt-1.0@low' \
    $'grok\tgrok-4.9\tgrok-4.9\t-' \
    $'agy\tGemini 4.9 Flash (High)\tgemini-4.9-flash-low\t-' \
    $'claude\topus@high\tsonnet\tfable\thaiku' \
    $'other\t-\t-\tcustom-model' > "$table"
  cp "$table" "$d/original"
  cat > "$d/codex/models_cache.json" <<'JSON'
{"models":[
  {"slug":"gpt-4.9","visibility":"list"},
  {"slug":"gpt-4.10","visibility":"list"},
  {"slug":"gpt-4.20-fast","visibility":"list"},
  {"slug":"gpt-4.30","visibility":"hidden"},
  {"slug":"gpt-3.0","visibility":"list","upgrade":{"model":"gpt-4.10","retirement_at":"2999-01-01T00:00:00Z"}},
  {"slug":"gpt-2.0","visibility":"list","upgrade":{"model":"gpt-4.10","retirement_at":"2000-01-01T00:00:00Z"}}
]}
JSON
  cat > "$d/bin/cursor-agent" <<'CLI'
#!/bin/bash
[ "$#" -eq 1 ] && [ "$1" = --list-models ] || exit 99
case "$WATCH_FIXTURE" in
  changed|partial) printf 'Available models\n\ngrok-4.9 - Grok 4.9\ngrok-mini-4.9 - Grok Mini 4.9\ncomposer-2 - Composer 2\n' ;;
  agy-recovers) : > "$WATCH_FIXTURE_DIR/unexpected-grok-query"; exit 7 ;;
  failed) printf 'grok-4.10 - Grok 4.10\n'; exit 7 ;;
  *) printf 'Available models\n\ngrok-4.9 - Grok 4.9\ncursor-grok-4.10 - Grok 4.10\ncursor-grok-mini-4.9 - Grok Mini 4.9\n' ;;
esac
CLI
  cat > "$d/bin/agy" <<'CLI'
#!/bin/bash
[ "$#" -eq 1 ] && [ "$1" = models ] || exit 99
printf 'Available models:\n'
case "$WATCH_FIXTURE" in failed|partial) exit 0 ;; esac
# U+200B and U+FEFF in a display name and a slug.
printf 'gemini-4.9-flash-high\tGemini 4.9 Fla\342\200\213sh (High)\n'
printf 'gemini-4.9-flash-\357\273\277low\tGemini 4.9 Flash (Low)\n'
printf 'gemini-4.10-flash-high  Gemini 4.10 Flash (High)\n'
printf 'gemini-4.20-flash-medium\tGemini 4.20 Flash (Medium)\n'
CLI
  chmod +x "$d/bin/cursor-agent" "$d/bin/agy"

  watch() {
    local fixture="$1"; shift
    env PATH="$d/bin:$PATH" XDG_CONFIG_HOME="$d/config" XDG_CACHE_HOME="$d/cache" \
      CODEX_HOME="$d/codex" WATCH_FIXTURE="$fixture" WATCH_FIXTURE_DIR="$d" bash "$here/models.sh" outdated "$@"
  }
  watch_json() {
    local fixture="$1" want="$2" query="$3" out got; shift 3
    out=$(watch "$fixture" --json "$@"); got=$?
    if [ "$got" -ne "$want" ]; then printf 'expected exit %s, got %s\n%s\n' "$want" "$got" "$out"; return 1; fi
    jq -e "$query" <<< "$out" || { printf '%s\n' "$out"; return 1; }
  }

  expect "Codex reports numeric upgrades, retirement, and absence by role" 0 true watch_json initial 10 '
    .findings as $f |
    ([$f[] | select(.tool == "codex" and .role == "high" and .status == "newer") | .replacement] == ["gpt-4.10@high"]) and
    any($f[]; .tool == "codex" and .role == "mid" and .status == "retiring" and .retirement_at == "2999-01-01T00:00:00Z" and .replacement == "gpt-4.10") and
    any($f[]; .tool == "codex" and .role == "advisory" and .status == "gone" and .retirement_at == "2000-01-01T00:00:00Z") and
    any($f[]; .tool == "codex" and .role == "low" and .status == "gone" and .reason == "absent from listing")'
  expect "Normalize agy names and slugs, preserve effort, report aliases and unchecked tools" 0 true watch_json initial 10 '
    .findings as $f |
    ([$f[] | select(.tool == "agy" and .role == "high") | [.status, .replacement]] == [["newer", "gemini-4.10-flash-high"]]) and
    ([$f[] | select(.tool == "agy" and .status == "current") | .role] | sort == ["low", "mid"]) and
    ([$f[] | select(.tool == "claude" and .status == "alias") | .model] | sort == ["fable", "haiku", "opus@high", "sonnet"]) and
    any($f[]; .tool == "other" and .status == "not checked" and .reason != null) and
    all($f[]; .status != "new family")'
  expect "Outdated checks leave table contents intact" 0 "" cmp "$table" "$d/original"
  expect "Grok upgrades cross the vendor prefix and preserve the offered slug" 0 true watch_json initial 10 '
    [.findings[] | select(.tool == "grok" and .role == "high") | [.status, .replacement]] ==
    [["newer", "cursor-grok-4.10"]]'
  expect "Reuse the previous listing within the cache window" 10 "grok-4.10" watch changed
  printf '%s\n' '# changed table' >> "$table"
  expect "A table edit refreshes the cache and detects a new family" 0 true watch_json partial 10 '
    .findings as $f |
    any($f[]; .tool == "grok" and .status == "current") and
    any($f[]; .tool == "grok" and .status == "new family" and .family == "composer") and
    all($f[]; .tool != "grok" or (.status != "newer" and (.status != "new family" or .family == "composer")))'
  expect "Retry an empty listing while keeping valid listings and their notices" 0 true watch_json agy-recovers 10 '
    .findings as $f |
    any($f[]; .tool == "agy" and .status == "newer") and
    any($f[]; .tool == "grok" and .status == "current") and
    any($f[]; .tool == "grok" and .status == "new family" and .family == "composer") and
    all($f[]; (.tool != "grok" and .tool != "agy") or .status != "not checked")'
  expect "Retrying agy does not invoke the cached Grok CLI" 0 "" test ! -e "$d/unexpected-grok-query"
  expect "A nonzero or empty listing is unchecked, and refresh bypasses the cache" 0 true watch_json failed 10 '
    .findings as $f |
    ([$f[] | select(.tool == "grok" or .tool == "agy")] | length == 6 and all(.[]; .status == "not checked" and .reason != null)) and
    any($f[]; .tool == "grok" and .reason == "cursor-agent exited 7") and
    any($f[]; .tool == "agy" and .reason == "empty model listing")' --refresh
  expect "Retry a nonzero listing on the next invocation" 0 true watch_json changed 10 '
    .findings | any(.[]; .tool == "grok" and .status == "current") and
    all(.[]; .tool != "grok" or (.status != "not checked" and .status != "new family"))'
  printf '%s\n' $'grok\tgrok-4.9\tgrok-4.9\t-' > "$table"
  expect "A previously seen family stays known after a failed listing" 0 true watch_json changed 0 '
    .findings | length == 3 and all(.[]; .status == "current")'
  expect "An unchecked listing alone exits zero" 0 "not checked" watch failed --refresh
  printf '%s\n' $'codex\tgpt-3.0@high\tgpt-3.0@medium\t-' > "$table"
  expect "Future retirement alone exits ten" 0 true watch_json initial 10 '
    .findings | any(.[]; .status == "retiring") and all(.[]; .status != "gone")'
  printf '%s\n' $'grok\tgrok-4.9' > "$table"
  expect "An invalid model table exits two" 2 "format error" watch initial
}
