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
