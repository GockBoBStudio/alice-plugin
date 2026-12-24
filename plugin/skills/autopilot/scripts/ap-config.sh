#!/bin/bash
# Read configuration values from the "## autopilot" section of the project's CLAUDE.md.
#   ap-config.sh [--root <dir>] <key>   Print the first backticked value. Exit 2 if missing or invalid.
#   ap-config.sh [--root <dir>] --optional <key>
#                                       Print nothing and exit 0 if the key is absent. An invalid value,
#                                       unreadable configuration file or missing section exits 2.
#   ap-config.sh [--root <dir>] --check  Validate all keys. Print one line per issue and exit 2 if any exist.
#   ap-config.sh --table                Print the Markdown key table, even outside a repository.
# Use one "- `key`: `value`" entry per line. Text after the value is free-form. Read only this section.
# The default project root is git rev-parse --show-toplevel. Callers choose defaults for absent optional keys.
# spec_rows defines the keys and formats and supplies the user-facing --table.
main() {
set -u

spec_rows() {
  cat <<'EOF'
plan files	required	Root-relative glob. Under ## Rows use `- [ ] [hold-decision(reason) or hold-blocked(reason) ]ID goal — accept: command|human: …|cost: … — depends: IDs|none`. Reserve none for an empty dependency list. Remove finished rows.	docs/plans/plan_*.md
check	required	Single-line pass/fail command for the main agent only.	make verify
full check	optional	Check including integration tests, used with --full or when required by the stamp.	make verify-full
codex rules	optional	on or off (default off). Generate global Codex allow rules for check, full check and docs check.	on
executor tests	optional	Semicolon-separated test command prefixes for changed packages. Exclude full checks and general shell commands.	go test; flutter test
baseline tests	optional	Semicolon-separated exact commands executors always run before finishing.	go test ./internal/repocheck -count=1 -run '^TestRatchet$'
needs full	optional	Command taking <base>. Print integration paths that changed. Output or failure requires full check.	scripts/verify-stamp.sh needs-full <base>
env setup	optional	Install or update dependencies before checks and preview review. Failure means ERROR.	make setup
env doctor	optional	Check tools and session after setup. Failure means ERROR.	make doctor
preview setup	optional	Alias for env setup. The latter takes precedence.	make setup
preflight	optional	Read-only command before dispatch. Failure prevents launch.	scripts/preflight.sh
branch	required	Branch pattern with {row} for the row ID.	srd-{row}
merge	optional	Merge options (default --no-ff).	--no-ff
stamp check	optional	Command with <commit> and <target> to verify the tip before merge.	scripts/verify-stamp.sh verified <commit> <target>
shrink baselines	optional	Space-separated root-relative globs, then `: ` and a command. Changes outside these paths or new untracked files abort the merge. Shrink only, after recording, requires --no-ff.	baseline/a.txt baseline/b.txt: scripts/shrink-baselines.sh
record status	optional	Command to record completion before merge. Only plan files may change. Requires <row> and --no-ff. Optional <trailers> and <tip>. Exit 3 for pending approval.	make accept ROW=<row> ARGS="--record <trailers>"
guardrails	required	CLAUDE.md heading for rules included in every brief.	Agent rules
cautions	optional	Root-relative cautions file. Only active entries go into briefs.	docs/plans/cautions.md
intent diff	optional	Command taking <base> and optionally a head commit. Output flags changes to intent checks.	scripts/intent-diff.sh <base>
code paths	optional	Space-separated globs for Markdown or reStructuredText treated as code.	skills/**/SKILL.md prompts/
docs check	optional	Light command or skip for docs-only changes. Plans still get linted. Ignored with stamp check.	make lint-docs
t1 paths	optional	Space-separated globs for potentially irreversible changes.	server/internal/store/migrations/ docs/design.md
review levels	optional	Nonnegative levels for code, test and docs (defaults shown). Any positive maximum requires a matching PASS verdict.	code=2 test=1 docs=0
time limit	required	Positive timeout in seconds per executor or check.	7200
parallel	optional	on or off (default on). When off, defer dispatch during active work or pending merges.	off
max parallel	optional	Positive limit on rows active at once (in-progress, merge-pending or pr-pending). Dispatch defers new rows at the limit (exit 31). parallel off means 1.	2
max rows	optional	Positive limit on new rows dispatched per autopilot run (dispatch.sh --new-run starts a run). At the limit dispatch exits 32: stop dispatching and report.	5
quota unknown	optional	allow (default) or hold. With hold, executors without a quota reading are ineligible.	hold
check target	optional	Positive check duration in seconds above which to warn.	600
review accounts	optional	Space-separated trusted GitHub verdict authors (default github-actions).	github-actions
serial prs	optional	on or off (default on). When on, defer submission while another PR is pending.	off
submit audit	optional	on or off (default on). Audit changed comments before PR submission.	off
review env	optional	local (default) or github-pr for review and merge through GitHub.	github-pr
check runs	optional	Semicolon-separated CI check run names used instead of rerunning check in PR review.	verify; verify-linux
qa setup	optional	Start the app for rows with verify. Runs in the background until QA ends.	npm run preview -- --port "$ALICE_PORT_BASE"
qa setup ios	optional	Build, install and launch on ALICE_QA_SIM_UDID for iOS rows. Exit successfully before QA starts.	xcodebuild -scheme App -destination "id=$ALICE_QA_SIM_UDID" -derivedDataPath build build && xcrun simctl install "$ALICE_QA_SIM_UDID" build/Build/Products/Debug-iphonesimulator/App.app && xcrun simctl launch "$ALICE_QA_SIM_UDID" com.example.app
qa url	optional	HTTP or HTTPS URL to wait for and open. Omit for desktop apps.	http://127.0.0.1:${ALICE_PORT_BASE}
qa timeout	optional	Positive QA timeout in seconds (default 900), excluding app readiness.	600
caps	optional	Default comma-separated capabilities for rows or PRs without caps. See caps.sh.	android
sleep guard	optional	Keep-awake command with options only (default caffeinate -ims). Do not supply -t, -d or -w.	caffeinate -ims
EOF
}

spec() { spec_rows | awk -F'\t' -v k="$1" '$1 == k { print $2 "\t" $3 "\t" $4; found = 1 } END { exit found ? 0 : 1 }'; }

valid() {
  local k="$1" v="$2" t seen=" "
  [ -n "$v" ] || return 1
  case "$k" in
    "qa url")
      case "$v" in *[[:space:]]*) return 1 ;; http://?*|https://?*) ;; *) return 1 ;; esac
      case "$v" in
        *'${'*|*':$'*|*'$('* )
          local pattern='^https?://([^/:?#$]+|\[[0-9a-fA-F:]+\]):\$\{ALICE_PORT_BASE\}([/?#][^$]*)?$'
          [[ "$v" =~ $pattern ]] ;;
      esac ;;
    "time limit"|"check target"|"qa timeout"|"max rows"|"max parallel") case "$v" in *[!0-9]*) return 1 ;; esac; [ "$v" -gt 0 ] ;;
    "codex rules"|"parallel"|"serial prs"|"submit audit") [ "$v" = "on" ] || [ "$v" = "off" ] ;;
    "review env") [ "$v" = "local" ] || [ "$v" = "github-pr" ] ;;
    "quota unknown") [ "$v" = "allow" ] || [ "$v" = "hold" ] ;;
    "check runs") printf '%s;' "$v" | awk 'BEGIN { RS = ";" } { gsub(/^[ \t\n]+|[ \t\n]+$/, "") } $0 == "" { bad = 1 } END { exit bad || NR == 0 }' ;;
    "caps") "$(dirname "$0")/caps.sh" norm "$v" >/dev/null 2>&1 ;;
    "branch")    case "$v" in *"{row}"*) return 0 ;; *) return 1 ;; esac ;;
    "record status") case "$v" in *"<row>"*) return 0 ;; *) return 1 ;; esac ;;
    "shrink baselines") # Split <path globs>: <command> at the first ": " because paths do not contain colons.
      case "$v" in *": "*) ;; *) return 1 ;; esac
      t="${v#*: }"; [ -n "${t//[[:space:]]/}" ] || return 1
      local -a gs; read -r -a gs <<< "${v%%: *}"
      [ "${#gs[@]}" -gt 0 ] || return 1
      for t in "${gs[@]}"; do
        case "$t" in /*|*:*|..|../*|*/..|*/../*) return 1 ;; esac
      done ;;
    "executor tests"|"baseline tests") # Semicolon-separated commands must all be nonempty after trimming.
      # Trim trailing spaces and allow one trailing semicolon before checking every command.
      t="${v%"${v##*[![:space:]]}"}"; t="${t%;}"
      printf '%s;' "$t" | awk 'BEGIN { RS = ";" } { gsub(/^[ \t\n]+|[ \t\n]+$/, "") } $0 == "" { bad = 1 } END { exit bad || NR == 0 }' ;;
    "review levels")
      for t in $v; do
        printf '%s\n' "$t" | grep -Eq '^(code|test|docs)=[0-9]+$' || return 1
        case "$seen" in *" ${t%%=*} "*) return 1 ;; esac
        seen="$seen${t%%=*} "
      done
      case "$seen" in *" code "*) ;; *) return 1 ;; esac
      case "$seen" in *" test "*) ;; *) return 1 ;; esac
      case "$seen" in *" docs "*) ;; *) return 1 ;; esac ;;
    *) return 0 ;;
  esac
}

fail_key() {
  local k="$1" s kind desc ex
  s=$(spec "$k") || { echo "Key $k: unknown key (ap-config.sh --table)" >&2; return 0; }
  IFS=$'\t' read -r kind desc ex <<EOF
$s
EOF
  printf 'Key %s: invalid setting (%s, example `%s`, %s key)\n' "$k" "$desc" "$ex" "$kind" >&2
}

table() {
  printf '| Key | Requirement | Format | Example |\n|---|---|---|---|\n'
  spec_rows | awk -F'\t' '{ for (i = 1; i <= 4; i++) gsub(/\|/, "\\|", $i); printf "| `%s` | %s | %s | `%s` |\n", $1, $2, $3, $4 }'
}

root=""
mode=""
optional=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "--root requires a directory" >&2; exit 2; }; root="$2"; shift 2 ;;
    --check|--table)
      [ -z "$mode" ] || { echo "$1 cannot be combined with a key" >&2; exit 2; }
      mode="$1"; shift ;;
    --optional) optional=1; shift ;;
    -*) echo "Unknown option $1" >&2; exit 2 ;;
    *) # Rejoin unquoted multiword keys such as "time limit".
       case "$mode" in --check|--table) echo "$mode cannot be combined with a key" >&2; exit 2 ;; esac
       mode="${mode:+$mode }$1"; shift ;;
  esac
done
[ -n "$mode" ] || { echo "Usage: ap-config.sh [--root <dir>] [--optional] <key>|--check|--table" >&2; exit 2; }
case "$optional$mode" in 1--check|1--table) echo "Use --optional only when reading one key" >&2; exit 2 ;; esac
if [ "$mode" = "--table" ]; then table; exit 0; fi
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Outside a Git repository. Specify the project root with --root <dir>." >&2; exit 2; }
fi
md="$root/CLAUDE.md"
[ -f "$md" ] || { echo "$md is missing" >&2; exit 2; }

# Emit section entries as key<TAB>value. The value is empty when it lacks backticks.
entries() {
  awk '
    BEGIN { bt = sprintf("%c", 96) }
    { sub(/\r$/, "") }
    /^## / { insec = ($0 == "## autopilot"); next }
    insec && index($0, "- " bt) == 1 {
      line = substr($0, 4); n = index(line, bt); if (n == 0) next
      key = substr(line, 1, n - 1); rest = substr(line, n + 1)
      if (substr(rest, 1, 3) != ": " bt) { print key "\t"; next }
      rest = substr(rest, 4); m = index(rest, bt)
      print key "\t" (m == 0 ? "" : substr(rest, 1, m - 1))
    }
  ' "$md"
}
ent=$(entries)

lookup() {
  local k v
  while IFS=$'\t' read -r k v; do
    if [ "$k" = "$1" ]; then printf '%s\n' "$v"; return 0; fi
  done <<EOF
$ent
EOF
  return 1
}

if [ "$mode" = "--check" ]; then
  bad=0
  grep -Eq $'^## autopilot\r?$' "$md" || { echo "$md has no '## autopilot' section" >&2; exit 2; }
  while IFS=$'\t' read -r k kind _; do
    if v=$(lookup "$k"); then
      valid "$k" "$v" || { fail_key "$k"; bad=1; }
    elif [ "$kind" = "required" ]; then
      fail_key "$k"; bad=1
    fi
  done <<EOF
$(spec_rows)
EOF
  seen="|"
  while IFS=$'\t' read -r k v; do
    [ -n "$k" ] || continue
    if ! spec "$k" >/dev/null; then echo "Key $k: unknown key. See ap-config.sh --table." >&2; bad=1; continue; fi
    case "$seen" in *"|$k|"*) echo "Key $k: duplicate entry" >&2; bad=1 ;; esac
    seen="$seen$k|"
  done <<EOF
$ent
EOF
  # Warn when an integration row could require an absent "full check". row-check.sh exits 2 in that case.
  if lookup "needs full" >/dev/null && ! lookup "full check" >/dev/null; then
    echo "Warning: \"needs full\" is set without \"full check\". row-check.sh stops when integration tests are required. If check already includes them, use the same command for \"full check\"." >&2
  fi
  [ "$bad" -eq 0 ] && exit 0
  exit 2
fi

spec "$mode" >/dev/null || { echo "Key $mode: unknown key (ap-config.sh --table)" >&2; exit 2; }
case "$mode" in
  "env setup"|"preview setup")
    if lookup "env setup" >/dev/null; then mode="env setup"
    elif lookup "preview setup" >/dev/null; then mode="preview setup"; fi ;;
esac
if v=$(lookup "$mode"); then
  if valid "$mode" "$v"; then printf '%s\n' "$v"; exit 0; fi
elif [ "$optional" -eq 1 ]; then
  grep -Eq $'^## autopilot\r?$' "$md" || { echo "$md has no '## autopilot' section" >&2; exit 2; }
  exit 0
fi
fail_key "$mode"
exit 2
}

main "$@"; exit
