#!/bin/bash
# ap-config.sh: 프로젝트 CLAUDE.md "## autopilot" 절의 설정 키를 기계 값으로 읽는다.
#   ap-config.sh [--root <dir>] <키>     값(첫 백틱 안)을 stdout에 낸다. 없거나 형식이 틀리면 exit 2
#   ap-config.sh [--root <dir>] --optional <키>
#                                       선택 키 읽기: 키 줄이 없으면 빈 출력으로 exit 0, 줄이 있는데 형식이 틀리거나
#                                       CLAUDE.md·절을 읽지 못하면 exit 2(없는 것과 잘못 적은 것을 가른다)
#   ap-config.sh [--root <dir>] --check  모든 키를 검사한다. 틀린 키마다 한 줄, 하나라도 있으면 exit 2
#   ap-config.sh --table                 키 표(키·필수·값 형식·예)를 markdown으로 낸다(프로젝트 밖에서도 된다)
# 줄 형식: - `키`: `값` (값 뒤의 글은 자유). 한 줄에 키 하나, 절 밖의 줄은 읽지 않는다.
# 프로젝트 루트 기본값은 git rev-parse --show-toplevel. 선택 키가 없을 때의 기본값은 읽는 스크립트가 정한다.
# 키 목록·형식의 정본은 이 파일의 spec_rows 하나다(--table이 사람에게 보인다).
main() {
set -u

# spec_rows: "키<TAB>필수|선택<TAB>값 형식<TAB>예" 줄들. 키 목록과 형식의 유일한 정본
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
record status	optional	Command to remove a completed row before merge. Only plan files may change. Requires <row> and --no-ff. Optional <trailers> and <tip>. Exit 3 for pending approval.	make accept ROW=<row> ARGS="--record <trailers>"
guardrails	required	CLAUDE.md heading for rules included in every brief.	Agent rules
cautions	optional	Root-relative cautions file. Only active entries go into briefs.	docs/plans/cautions.md
intent diff	optional	Command taking <base> and optionally a head commit. Output flags changes to intent checks.	scripts/intent-diff.sh <base>
code paths	optional	Space-separated globs for Markdown or reStructuredText treated as code.	skills/**/SKILL.md prompts/
docs check	optional	Light command or skip for docs-only changes. Plans still get linted. Ignored with stamp check.	make lint-docs
t1 paths	optional	Space-separated globs for potentially irreversible changes.	server/internal/store/migrations/ docs/design.md
review levels	optional	Nonnegative levels for code, test and docs (defaults shown). Any positive maximum requires a matching PASS verdict.	code=2 test=1 docs=0
time limit	required	Positive timeout in seconds per executor or check.	7200
reports	optional	on or off (default off).	on
parallel	optional	on or off (default on). When off, defer dispatch during active work or pending merges.	off
check target	optional	Positive check duration in seconds above which to warn.	600
review accounts	optional	Space-separated trusted GitHub verdict authors (default github-actions).	github-actions
serial prs	optional	on or off (default on). When on, defer submission while another PR is pending.	off
review env	optional	local (default) or github-pr for review and merge through GitHub.	github-pr
check runs	optional	Semicolon-separated CI check run names used instead of rerunning check in PR review.	verify; verify-linux
qa setup	optional	Start the app for rows with verify. Runs in the background until QA ends.	npm run preview -- --port 4173
qa setup ios	optional	Build, install and launch on ALICE_QA_SIM_UDID for iOS rows. Exit successfully before QA starts.	xcodebuild -scheme App -destination "id=$ALICE_QA_SIM_UDID" -derivedDataPath build build && xcrun simctl install "$ALICE_QA_SIM_UDID" build/Build/Products/Debug-iphonesimulator/App.app && xcrun simctl launch "$ALICE_QA_SIM_UDID" com.example.app
qa url	optional	HTTP or HTTPS URL to wait for and open. Omit for desktop apps.	http://127.0.0.1:4173
qa timeout	optional	Positive QA timeout in seconds (default 900), excluding app readiness.	600
caps	optional	Default comma-separated capabilities for rows or PRs without caps. See caps.sh.	android
sleep guard	optional	Keep-awake command with options only (default caffeinate -ims). Do not supply -t, -d or -w.	caffeinate -ims
EOF
}

# spec <키>: "필수|선택<TAB>형식<TAB>예"를 낸다. 모르는 키면 실패
spec() { spec_rows | awk -F'\t' -v k="$1" '$1 == k { print $2 "\t" $3 "\t" $4; found = 1 } END { exit found ? 0 : 1 }'; }

# valid <키> <값>: 형식에 맞으면 0
valid() {
  local k="$1" v="$2" t seen=" "
  [ -n "$v" ] || return 1
  case "$k" in
    "qa url") case "$v" in http://?*|https://?*) case "$v" in *[[:space:]]*) return 1 ;; esac ;; *) return 1 ;; esac ;;
    "time limit"|"check target"|"qa timeout") case "$v" in *[!0-9]*) return 1 ;; esac; [ "$v" -gt 0 ] ;;
    "reports"|"codex rules"|"parallel"|"serial prs") [ "$v" = "on" ] || [ "$v" = "off" ] ;;
    "review env") [ "$v" = "local" ] || [ "$v" = "github-pr" ] ;;
    "check runs") printf '%s;' "$v" | awk 'BEGIN { RS = ";" } { gsub(/^[ \t\n]+|[ \t\n]+$/, "") } $0 == "" { bad = 1 } END { exit bad || NR == 0 }' ;;
    "caps") "$(dirname "$0")/caps.sh" norm "$v" >/dev/null 2>&1 ;;
    "branch")    case "$v" in *"{row}"*) return 0 ;; *) return 1 ;; esac ;;
    "record status") case "$v" in *"<row>"*) return 0 ;; *) return 1 ;; esac ;;
    "shrink baselines") # <경로 glob …>: <명령>. 경로에는 :가 없으므로 첫 ": "가 나눈다
      case "$v" in *": "*) ;; *) return 1 ;; esac
      t="${v#*: }"; [ -n "${t//[[:space:]]/}" ] || return 1
      local -a gs; read -r -a gs <<< "${v%%: *}"
      [ "${#gs[@]}" -gt 0 ] || return 1
      for t in "${gs[@]}"; do
        case "$t" in /*|*:*|..|../*|*/..|*/../*) return 1 ;; esac
      done ;;
    "executor tests"|"baseline tests") # ;로 나눈 명령 목록: 앞뒤 공백을 뺀 명령이 하나도 비지 않는다.
      # 끝 구분자 하나(뒤 공백 포함)는 빈 명령이 아니다: 끝 공백과 ; 하나를 떼고 나서 모든 명령을 ;로 닫아 본다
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

# fail_key <키>: 형식 안내 한 줄을 stderr에
fail_key() {
  local k="$1" s kind desc ex
  s=$(spec "$k") || { echo "키 $k: 모르는 키(ap-config.sh --table)" >&2; return 0; }
  IFS=$'\t' read -r kind desc ex <<EOF
$s
EOF
  printf '키 %s: 설정 형식(%s, 예 `%s`; %s 키)\n' "$k" "$desc" "$ex" "$kind" >&2
}

# table: spec_rows를 markdown 표로(칸 안의 |는 \|)
table() {
  printf '| Key | Requirement | Format | Example |\n|---|---|---|---|\n'
  spec_rows | awk -F'\t' '{ for (i = 1; i <= 4; i++) gsub(/\|/, "\\|", $i); printf "| `%s` | %s | %s | `%s` |\n", $1, $2, $3, $4 }'
}

root=""
mode=""
optional=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "--root에 디렉터리가 필요하다" >&2; exit 2; }; root="$2"; shift 2 ;;
    --check|--table)
      [ -z "$mode" ] || { echo "$1 은 키와 함께 줄 수 없다" >&2; exit 2; }
      mode="$1"; shift ;;
    --optional) optional=1; shift ;;
    -*) echo "알 수 없는 옵션 $1" >&2; exit 2 ;;
    *) # 따옴표 없이 준 "time limit"처럼 낱말이 나뉜 키는 공백으로 다시 잇는다
       case "$mode" in --check|--table) echo "$mode 와 키를 함께 줄 수 없다" >&2; exit 2 ;; esac
       mode="${mode:+$mode }$1"; shift ;;
  esac
done
[ -n "$mode" ] || { echo "사용: ap-config.sh [--root <dir>] [--optional] <키>|--check|--table" >&2; exit 2; }
case "$optional$mode" in 1--check|1--table) echo "--optional은 키 하나를 읽을 때만 준다" >&2; exit 2 ;; esac
if [ "$mode" = "--table" ]; then table; exit 0; fi
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "git 저장소 밖이다: --root <dir>로 프로젝트 루트를 준다" >&2; exit 2; }
fi
md="$root/CLAUDE.md"
[ -f "$md" ] || { echo "$md 가 없다" >&2; exit 2; }

# 절 안의 "- `키`: `값`" 줄을 "키<TAB>값"으로 낸다. 값 자리에 백틱 값이 없으면 "키<TAB>"(빈 값)로 낸다.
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

# lookup <키>: 첫 항목의 값을 낸다. 항목이 없으면 1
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
  grep -Eq $'^## autopilot\r?$' "$md" || { echo "$md 에 '## autopilot' 절이 없다" >&2; exit 2; }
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
    if ! spec "$k" >/dev/null; then echo "키 $k: 모르는 키(오타인가, ap-config.sh --table)" >&2; bad=1; continue; fi
    case "$seen" in *"|$k|"*) echo "키 $k: 두 번 적혀 있다" >&2; bad=1 ;; esac
    seen="$seen$k|"
  done <<EOF
$ent
EOF
  # 통합 필요가 통합 시험을 요구하면 row-check.sh가 "full check"를 돈다: 키가 없으면 그때 exit 2라 미리 알린다(형식 오류는 아니다)
  if lookup "needs full" >/dev/null && ! lookup "full check" >/dev/null; then
    echo "경고: \"needs full\"가 있는데 \"full check\"가 없다: 통합 시험이 필요한 행에서 row-check.sh가 멈춘다(검사가 통합까지 돌면 같은 명령을 적는다)" >&2
  fi
  [ "$bad" -eq 0 ] && exit 0
  exit 2
fi

spec "$mode" >/dev/null || { echo "키 $mode: 모르는 키(ap-config.sh --table)" >&2; exit 2; }
case "$mode" in
  "env setup"|"preview setup")
    if lookup "env setup" >/dev/null; then mode="env setup"
    elif lookup "preview setup" >/dev/null; then mode="preview setup"; fi ;;
esac
if v=$(lookup "$mode"); then
  if valid "$mode" "$v"; then printf '%s\n' "$v"; exit 0; fi
elif [ "$optional" -eq 1 ]; then
  grep -Eq $'^## autopilot\r?$' "$md" || { echo "$md 에 '## autopilot' 절이 없다" >&2; exit 2; }
  exit 0
fi
fail_key "$mode"
exit 2
}

main "$@"; exit
