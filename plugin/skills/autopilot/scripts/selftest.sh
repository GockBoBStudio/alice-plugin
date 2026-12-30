#!/bin/bash
# selftest.sh [-j N] [names...] runs the named script suites. With no names it runs all registered suites.
# Suites run up to N at a time (6 by default, also configurable through SELFTEST_JOBS). Use -j 1 for sequential runs.
# Add a t_<name> function to a part under selftest/ and register its name in NAMES. List slow suites early in par_run.
# SELFTEST_PROFILE=1 prints elapsed seconds for each expectation (PROF) and suite start and end times (PROF-SUITE) to stderr.
main() {
set -u
# Prevent gh-review.sh from reading the current Actions PR event during tests.
unset GITHUB_EVENT_PATH GITHUB_EVENT_NAME
# The sandboxes build their own main and executor environments through xgit, ygit and dispatch.sh.
# Clear settings inherited from dispatch.sh before testing the main agent's behavior.
unset GIT_CONFIG_PARAMETERS AUTOPILOT_GIT_COMMON_DIR AUTOPILOT_EXECUTOR AUTOPILOT_ROW XDG_CONFIG_HOME CLAUDE_PROJECT_DIR CODEX_HOME
here=$(cd "$(dirname "$0")" && pwd)
. "$here/jq.bash"
NAMES=(ports environment row-commit ap-config changeset rowstate status status-json start review-protection brief brief-cautions brief-sources brief-check skill-text manifests ap-run executor-hooks exec-tests dispatch dispatch-run dispatch-start claude-hook claude-quota review light verdict verdict-sink selftest-fork-guard artifact-retention init-artifact-retention init-upgrade redact gh-review gh-review-pr gh-split gh-hosted review-stats review-replay plan-row code-review pr-row merge merge-2 merge-record merge-record-2 merge-shrink doc-check row-check abort ask-model models-start models-outdated script-form script-live)
fails=0
sandbox=""
cleanup() { [ -n "$sandbox" ] && rm -rf "$sandbox"; }
trap cleanup EXIT

# expect <description> <expected exit> <expected output fragment> <command...> checks combined stdout and stderr.
expect() {
  local desc="$1" want="$2" frag="$3" out got t0; shift 3
  [ -z "${SELFTEST_PROFILE:-}" ] || t0=$(perl -MTime::HiRes=time -e 'printf "%.2f", time')
  out=$("$@" 2>&1); got=$?
  [ -z "${SELFTEST_PROFILE:-}" ] || perl -MTime::HiRes=time -e 'printf STDERR "PROF %6.2f %s\n", time - $ARGV[0], $ARGV[1]' "$t0" "$desc"
  if [ "$got" -ne "$want" ]; then echo "FAIL $desc: exit $got (expected $want): $out"; fails=$((fails+1)); return; fi
  case "$out" in *"$frag"*) echo "ok   $desc" ;; *) echo "FAIL $desc: output lacks '$frag': $out"; fails=$((fails+1)) ;; esac
}

good_md() {
  cat <<'MD'
# Test project

## autopilot
- `plan files`: `docs/plans/plan_*.md` (row IDs use the `rowid` format).
- `check`: `make verify`
- `full check`: `make verify-full`
- `executor tests`: `go test; dart format`
- `baseline tests`: `go test ./x -count=1 -run '^TestR$|^TestS$'; go -C server test ./y -count=1`
- `branch`: `srd-{row}` → merge → main.
- `merge`: `--no-ff`
- `guardrails`: `서브에이전트 브리프에 항상 넣을 규칙`
- `time limit`: `3600` seconds (one executor run and one check).
- `parallel`: `off`

## Other section
- `time limit`: `abc`
MD
}
cs_md() { good_md; printf '\n## 서브에이전트 브리프에 항상 넣을 규칙\n- Check disk space before starting.\n'; }
seen_now() { mkdir -p "$XDG_CACHE_HOME/alice" && date +%s > "$XDG_CACHE_HOME/alice/hook-seen"; }
# mk <sed args...>: Apply sed to the valid configuration and write sandbox/CLAUDE.md.
mk() { good_md | sed "$@" > "$sandbox/CLAUDE.md"; }

# The suites live in selftest/part*.sh (each file stays under the directory 256 KiB limit).
for part in "$here"/selftest/part*.sh; do . "$part"; done

# Run suites concurrently in separate sandboxes, with -j N or SELFTEST_JOBS (default 6). Use 1 for sequential runs.
# Start long suites first and emit output in requested suite order. Suites do not share state.
par_run() {
  local max="$1" n s rc c pid busy order=() out="$sandbox/par" bad=0; shift
  mkdir -p "$out"
  for s in merge dispatch-run gh-split dispatch pr-row merge-2 merge-record dispatch-start row-check merge-record-2 claude-hook gh-review merge-shrink abort ap-run verdict environment start status review gh-review-pr doc-check; do
    for n in "$@"; do [ "$n" != "$s" ] || order+=("$n"); done
  done
  for n in "$@"; do case " ${order[*]:-} " in *" $n "*) ;; *) order+=("$n") ;; esac; done
  for n in "${order[@]}"; do
    while :; do
      busy=0
      for pid in "$out"/*.pid; do [ -e "$pid" ] && [ ! -e "${pid%.pid}.rc" ] && busy=$((busy + 1)); done
      [ "$busy" -lt "$max" ] && break
      sleep 0.2
    done
    ( t0=$(date +%s); SELFTEST_JOBS=1 "$here/selftest.sh" "$n" > "$out/$n.log" 2>&1; rc=$?
      [ -z "${SELFTEST_PROFILE:-}" ] || echo "PROF-SUITE $n start=$t0 end=$(date +%s)" >&2
      echo "$rc" > "$out/$n.rc" ) &
    echo $! > "$out/$n.pid"
  done
  for n in "$@"; do
    while [ ! -e "$out/$n.rc" ]; do sleep 0.2; done
    rc=$(cat "$out/$n.rc")
    grep -v -E '^selftest (passed|failed \([0-9]+ failures\))$' "$out/$n.log"
    if [ "$rc" -ne 0 ]; then
      c=$(sed -n 's/^selftest failed (\([0-9]*\) failures)$/\1/p' "$out/$n.log")
      [ -n "$c" ] || { echo "FAIL suite $n: exit $rc"; c=1; }
      bad=$((bad + c))
    fi
  done
  wait
  fails=$bad
}

jobs_n=${SELFTEST_JOBS:-6}
if [ "${1:-}" = -j ]; then jobs_n="${2:-}"; shift 2 || { echo "-j requires a job count" >&2; exit 2; }; fi
case "$jobs_n" in ''|*[!0-9]*|0) echo "Job count must be a positive integer: $jobs_n" >&2; exit 2 ;; esac
sandbox=$(mktemp -d "${TMPDIR:-/tmp}/ap-selftest.XXXXXX") || exit 1
# Keep Git identity and global configuration isolated in the sandbox.
: > "$sandbox/gitconfig" || exit 1
export GIT_CONFIG_GLOBAL="$sandbox/gitconfig"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export XDG_CACHE_HOME="$sandbox/xdg-cache"
# Keep temporary files made by the scripts under test inside the sandbox for cleanup.
mkdir -p "$sandbox/tmp" && export TMPDIR="$sandbox/tmp"
# macOS /usr/bin/git launches Git through xcrun, adding a few milliseconds per call (8 ms vs. 3 ms here).
# These suites invoke Git more than 10,000 times. Put the executable itself first on PATH and link it in tests that replace PATH.
if [ "$(command -v git)" = /usr/bin/git ] && xg=$(xcrun -f git 2>/dev/null) && [ -x "$xg" ]; then
  mkdir -p "$sandbox/gitbin" && ln -s "$xg" "$sandbox/gitbin/git" && export PATH="$sandbox/gitbin:$PATH"
fi
want=("$@"); [ $# -gt 0 ] || want=("${NAMES[@]}")
for n in "${want[@]}"; do
  if ! declare -F "t_$n" >/dev/null; then echo "Unknown suite $n (available: ${NAMES[*]})" >&2; exit 2; fi
done
if [ "${#want[@]}" -gt 1 ] && [ "$jobs_n" -gt 1 ]; then
  par_run "$jobs_n" "${want[@]}"
else
  for n in "${want[@]}"; do
    echo "== $n"
    "t_$n"
  done
fi
[ "$fails" -eq 0 ] && { echo "selftest passed"; exit 0; }
echo "selftest failed (${fails} failures)"; exit 1
}

main "$@"; exit
