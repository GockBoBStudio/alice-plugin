#!/bin/bash
# Read both the model table (tools and models to use) and the executor table (how to invoke them).
#   models.sh list                          List enabled tool names, one per line in table order.
#   models.sh list --role high|mid|low|advisory  List tools enabled for that role (cell other than -).
#   models.sh get <tool> <high|mid|low|advisory>  Print a model, model@effort or -. Exit 1 for unknown tools. An omitted low column falls back to mid.
#   models.sh def <tool>                    Print the tool's seven-column executor row or exit 1.
#   models.sh cli <tool>                    Print the first word of the start template. Agent tools print nothing.
#   models.sh file                          Print the model table path.
#   models.sh check                         Validate both tables and check enabled tool definitions and commands. Exit 2 for issues.
#   models.sh table                         Show the enabled tools, models and commands.
#   models.sh detect                        Suggest a model table for installed CLIs without writing files.
#   models.sh outdated [--refresh] [--json]  Report model availability and updates. Exit 10 for gone or retiring models.
#                     [--cached-only]      Use fresh cached listings without refreshing or writing them.
# Use ${XDG_CONFIG_HOME:-~/.config}/alice/models.tsv or the plugin's models.default.tsv (Claude only).
# Use four tab-separated columns (tool, high, mid, advisory), with optional low last. Skip comments and the "tool" header.
# Korean aliases remain accepted: the "도구" and "실행자" headers and the 자문 role.
# Only listed tools are enabled. Prefer more remaining weekly quota and use row order to break ties. Use - to disable a role.
# high, mid and low are executor grades. Configure all or disable all with -. The advisory model serves consult and adversarial review.
# The main agent invokes Claude via Agent, so use its model alias (such as opus, sonnet or haiku) and effort.
# Executor overrides in ${XDG_CONFIG_HOME:-~/.config}/alice/executors.tsv replace matching bundled rows and append new tool names.
# Seven columns define tool, start, resume, session, result, advisory command and advisory result. Definitions alone do not enable a tool.
# Exit 0 on success, 1 for a missing get or def result, or 2 on format or configuration errors.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
skill=$(cd "$here/.." && pwd)
cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}/alice"
die() { echo "models: $*" >&2; exit 2; }

models_file() { if [ -f "$cfg_dir/models.tsv" ]; then echo "$cfg_dir/models.tsv"; else echo "$skill/models.default.tsv"; fi; }
mf=$(models_file)
tsv="$skill/executors.tsv"
user_tsv="$cfg_dir/executors.tsv"; [ -f "$user_tsv" ] || user_tsv=""

body() { grep -v '^#' "$1" | awk -F'\t' -v h="$2" -v a="${3:-}" 'NF == 0 || $1 == h || (a != "" && $1 == a) { next } { print }'; }
def_rows() { # Merge defaults and overrides in bundled row order, appending newly defined tools.
  { body "$tsv" executor 실행자; [ -z "$user_tsv" ] || body "$user_tsv" executor 실행자; } |
    awk -F'\t' '!($1 in o) { ord[++n] = $1 } { o[$1] = $0 } END { for (i = 1; i <= n; i++) print o[ord[i]] }'
}
model_rows() { body "$mf" tool 도구; }
def_of() { def_rows | awk -F'\t' -v n="$1" '$1 == n { print; f = 1; exit } END { exit !f }'; }
cli_of() { local d t; d=$(def_of "$1") || return 1; t=$(printf '%s\n' "$d" | cut -f2); [ "$t" = "-" ] || printf '%s\n' "${t%% *}"; }

model_format_errors() {
  awk -F'\t' '{ if (NF != 4 && NF != 5) { print NR ": expected 4 or 5 columns, got " NF; next } for (i = 1; i <= NF; i++) if ($i == "") { print NR ": column " i " is empty"; next }
    if (($2 == "-") != ($3 == "-") || (NF == 5 && ($2 == "-") != ($5 == "-"))) print NR ": configure all executor grades or use - for all of them" ; if (seen[$1]++) print NR ": duplicate tool " $1 }'
}

check() {
  local bad="" f n line i
  for f in "$tsv" ${user_tsv:+"$user_tsv"}; do
    n=$(body "$f" executor 실행자 | awk -F'\t' '{ if (NF != 7) { print NR ": expected 7 columns, got " NF; next } for (i = 1; i <= 7; i++) if ($i == "") { print NR ": column " i " is empty"; next }
      if ($2 != "-" && index($2, "{prompt}") == 0) { print NR ": start column lacks {prompt}. For an old table, move the high and mid columns to models.tsv."; next } }')
    [ -z "$n" ] || bad="$bad$f format error (line numbers exclude comments and header. Use seven nonempty tab-separated columns and - for absent values): $n"$'\n'
  done
  n=$(model_rows | model_format_errors)
  [ -z "$n" ] || bad="$bad$mf format error (line numbers exclude comments and header. Use tool, high, mid, advisory and optional low, separated by tabs): $n"$'\n'
  if [ -z "$bad" ]; then
    [ -n "$(model_rows)" ] || bad="$bad$mf has no enabled tools"$'\n'
    [ -n "$(model_rows | awk -F'\t' '$2 != "-"')" ] || bad="$bad$mf has no enabled executor tools (high and mid)"$'\n'
    while IFS=$'\t' read -r n hi mid adv low; do
      [ -n "$n" ] || continue
      [ -n "$low" ] || low="$mid"
      if ! line=$(def_of "$n"); then bad="$bad$n: no executor definition. Add a row to the bundled executors.tsv or $cfg_dir/executors.tsv."$'\n'; continue; fi
      f=$(cli_of "$n")
      if [ -n "$f" ] && ! command -v "$f" >/dev/null 2>&1; then bad="$bad$n: command $f is missing from PATH. Install it or remove its row from $mf."$'\n'; fi
      if [ "$adv" != "-" ] && [ "$(printf '%s\n' "$line" | cut -f6)" = "-" ] && [ "$(printf '%s\n' "$line" | cut -f2)" != "-" ]; then
        bad="$bad$n: advisory model has no advisory template in the executor table. Use - to disable its advisory role."$'\n'
      fi
      for i in "high:$hi:2" "mid:$mid:3" "low:$low:4" "advisory:$adv:6"; do
        local role="${i%%:*}" rest="${i#*:}"; local cell="${rest%:*}" c="${rest##*:}" tpl
        [ "$cell" != "-" ] || continue
        if [ "$c" = 6 ]; then tpl=$(printf '%s\n' "$line" | cut -f6); else tpl=$(printf '%s\n' "$line" | cut -f4); fi
        case "$tpl" in *"{effort}"*) case "$cell" in *@?*) ;; *) bad="$bad$n: $role cell '$cell' lacks @effort required by the template's {effort}"$'\n' ;; esac ;; esac
      done
    done < <(model_rows)
  fi
  [ -z "$bad" ] || { printf '%s' "$bad" >&2; return 2; }
}

[ $# -ge 1 ] || die "Usage: models.sh list [--role high|mid|low|advisory] | get <tool> <role> | def <tool> | cli <tool> | file | check | table | detect | outdated [--refresh] [--json]"
case "$1" in
  list)
    if [ "${2:-}" = --role ]; then
      case "${3:-}" in high) c=2 ;; mid) c=3 ;; low) c=5 ;; advisory|자문) c=4 ;; *) die "--role requires high, mid, low or advisory" ;; esac
      model_rows | awk -F'\t' -v c="$c" '{ v = (c == 5 && NF < 5) ? $3 : $c } v != "-" { print $1 }'
    else model_rows | cut -f1; fi ;;
  get)
    [ $# -eq 3 ] || die "Usage: models.sh get <tool> <high|mid|low|advisory>"
    case "$3" in high) c=2 ;; mid) c=3 ;; low) c=5 ;; advisory|자문) c=4 ;; *) die "Role must be high, mid, low or advisory" ;; esac
    model_rows | awk -F'\t' -v n="$2" -v c="$c" '$1 == n { print ((c == 5 && NF < 5) ? $3 : $c); f = 1; exit } END { exit !f }' ;;
  def) [ $# -eq 2 ] || die "Usage: models.sh def <tool>"; def_of "$2" ;;
  cli) [ $# -eq 2 ] || die "Usage: models.sh cli <tool>"; cli_of "$2" ;;
  file) echo "$mf" ;;
  check) check ;;
  outdated)
    shift
    raw=$(cat "$mf" && printf .) || die "Cannot read $mf"
    raw=${raw%.}
    rows=$(body /dev/stdin tool 도구 <<< "$raw")
    errors=$(model_format_errors <<< "$rows")
    [ -n "$rows" ] || die "$mf has no enabled tools"
    [ -z "$errors" ] || die "$mf format error: $errors"
    [ -n "$(awk -F'\t' '$2 != "-"' <<< "$rows")" ] || die "$mf has no enabled executor tools (high and mid)"
    command -v python3 >/dev/null 2>&1 || die "outdated requires python3"
    # Include comments and headers in the cache key, using the same snapshot as the checks.
    key=$(printf '%s' "$raw" | cksum) || die "Cannot fingerprint $mf"
    exec python3 -I "$here/model-watch.py" "$mf" "$key" "$@" <<< "$rows" ;;
  table)
    echo "Model table: $mf"
    { printf 'Tool\thigh\tmid\tlow\tAdvisory\tCommand\n'
      while IFS=$'\t' read -r n hi mid adv low; do
        [ -n "$n" ] || continue
        [ -n "$low" ] || low="$mid(mid)"
        f=$(cli_of "$n" 2>/dev/null) || f="(no definition)"
        if [ -z "$f" ]; then f="(Agent tool)"; elif ! command -v "$f" >/dev/null 2>&1; then f="$f(missing)"; fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$n" "$hi" "$mid" "$low" "$adv" "$f"
      done < <(model_rows); } | sed $'s/\t/  /g' ;;
  detect)
    # Suggest entries for defined tools with an available command, using placeholders for user-selected models. Always include Claude.
    printf 'tool\thigh\tmid\tadvisory\n'
    def_rows | cut -f1 | while IFS= read -r n; do
      f=$(cli_of "$n")
      if [ -z "$f" ]; then printf '%s\topus@high\tsonnet@medium\topus@high\n' "$n"
      elif command -v "$f" >/dev/null 2>&1; then printf '%s\t<model@effort>\t<model@effort>\t<model@effort or ->\n' "$n"; fi
    done ;;
  *) die "Unknown command $1" ;;
esac
}

main "$@"; exit
