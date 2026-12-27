# Gate helpers sourced by row-check.sh, review-gates.sh and merge-row.sh. here is the script directory.
. "$here/jq.bash"
# gate_environment <config root> <working directory> <log path prefix>
# Write run records to prep and doctor, and the first failure to error. Return 2 for configuration errors.
gate_environment() {
  local cfg_root="$1" p="$2" prefix="$3" key name cmd result dir
  for key in "env setup" "env doctor"; do
    cmd=$("$here/ap-config.sh" --root "$cfg_root" --optional "$key") || return 2
    [ -n "$cmd" ] || continue
    name=prep; [ "$key" = "env setup" ] || name=doctor
    dir="$prefix-$name"
    result=$(run_gate "$cfg_root" "$p" "$dir" "$cmd") || return 2
    if [ "$name" = prep ]; then prep="$result"; else doctor="$result"; fi
    if ! jq -e '.exit == 0' >/dev/null <<< "$result"; then
      error=$(gate_environment_error "$key" "$dir")
      return 0
    fi
  done
}

gate_environment_error() {
  printf 'ERROR %s failed (%s)\n' "$1" "$2"
  tail -n 5 "$2/output" 2>/dev/null | tail -c 4000
}

# Read the first prerequisite marker with a nonempty reason anywhere in the command output.
gate_marker() {
  LC_ALL=C awk '/^alice: missing prerequisite: [[:space:]]*[^[:space:]]/ { sub(/\r$/, ""); print; exit }' "$1"
}

gate_port_error() {
  [ "$1" = 125 ] && grep -qs '^ERROR environment: with-ports:' "$2/output"
}

# run_gate <config root> <working directory> <log path> <command> calls ap-run and returns {cmd, exit, out}. If the run does not start, exit is null.
run_gate() {
  local cfg_root="$1" p="$2" out_dir="$3" cmd="$4" rc argv
  echo "gate: ${out_dir##*/}: $cmd" >&2
  argv=(bash -c "$cmd")
  # Git Bash rewrites arguments of native programs that look like paths, and python3 is one. Pass the command encoded.
  case "${OSTYPE:-}" in msys*|cygwin*) argv=(bash -c 'eval "$(printf %s "$1" | base64 -d)"' bash "$(printf %s "$cmd" | base64 -w0)") ;; esac
  (cd "$p" && exec "$here/ap-run.sh" --root "$cfg_root" --out "$out_dir" "time limit" -- python3 "$here/with-ports.py" "${argv[@]}") >&2
  rc=$?
  gate_port_error "$rc" "$out_dir" && rc=null
  [ -f "$out_dir/exit" ] || rc=null
  printf '%s' "$cmd" | jq -Rs --argjson rc "$rc" --arg out "$out_dir" '{cmd: ., exit: $rc, out: $out}'
}

# gate_pick <config root> <newline-separated changed paths> selects a check for docs-only changes. Sets pick and pick_cmd.
#   pick=check if "docs check" is absent, "stamp check" requires a stamp, no file changed,
#       or any code or test file changed. Leave pick_cmd empty so the caller can select its usual check.
#   pick=docs when all changes are docs or plans. Build pick_cmd from plan-lint.sh if plans changed and the "docs check"
#       command if it is not skip, joining them with &&. If there is no command, use pick=skip. Both skip setup and diagnosis.
#   The caller defines the scope: row base and untracked files, merge base to head, or target...head, respectively.
#   Read settings from the target (config root). Return 2 if settings are invalid.
gate_pick() {
  local cfg_root="$1" files="$2" doc stamp kinds
  pick=check; pick_cmd=""
  doc=$("$here/ap-config.sh" --root "$cfg_root" --optional "docs check") || return 2
  [ -n "$doc" ] || return 0
  stamp=$("$here/ap-config.sh" --root "$cfg_root" --optional "stamp check") || return 2
  [ -z "$stamp" ] || return 0
  [ -n "$(printf '%s' "$files" | tr -d '[:space:]')" ] || return 0
  kinds=$(printf '%s\n' "$files" | "$here/change-kind.sh" --root "$cfg_root") || return 2
  printf '%s\n' "$kinds" | cut -f1 | grep -qvxE 'docs|plan' && return 0
  if printf '%s\n' "$kinds" | cut -f1 | grep -qx 'plan'; then
    pick_cmd="$(printf '%q' "$here/plan-lint.sh") --root $(printf '%q' "$cfg_root") --dir ."
  fi
  [ "$doc" = skip ] || pick_cmd="${pick_cmd:+$pick_cmd && }$doc"
  if [ -n "$pick_cmd" ]; then pick=docs; else pick=skip; fi
}

# gate_skipped returns a draft gate result in the run_gate shape, with exit 0.
gate_skipped() { jq -n '{kind: "skip", cmd: null, exit: 0, out: null}'; }
