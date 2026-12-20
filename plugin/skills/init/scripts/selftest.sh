#!/bin/bash
# selftest.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
ap="$here/../../autopilot/scripts"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch"
row='- [ ] INIT-1 Check boundaries — accept: go test ./internal/arch — depends: none — area: internal/arch/ — grade: mid'
rule='| Limit core dependencies so the store can be replaced. | Planned INIT-1 boundary test |'
opts=(--row "$row" 'Adapters must be replaceable.' --rule "$rule")

plugin="$(cd "$scratch" && pwd -P)/market install/alice"
mkdir -p "$plugin/skills"
cp -R "$here/../../init" "$here/../../autopilot" "$plugin/skills/"
git init -q "$scratch/install-test"
"$plugin/skills/init/scripts/init.sh" --root "$scratch/install-test" --check-cmd true \
  > "$scratch/install-preview" 2> "$scratch/install-advice" || { cat "$scratch/install-advice" >&2; exit 1; }
grep -Fxq "Plugin root: $plugin" "$scratch/install-advice"
sed -n '/^{/p' "$scratch/install-advice" |
  jq -e --arg start "Bash('$plugin/skills/autopilot/scripts/ap-start.sh' *)" \
    --arg directory "Bash('$plugin/skills/autopilot/scripts'/*)" \
    --arg statusline "'$plugin/skills/autopilot/scripts/statusline-tee.sh'" \
    '(.permissions.allow | index($start) != null and index($directory) == null) and
     .statusLine == {type: "command", command: $statusline}' > /dev/null
grep -q '^+++ CLAUDE.md$' "$scratch/install-preview"
test ! -e "$scratch/install-test/.claude"
echo "ok Allowlist suggestion for a custom installation path"

fixture() {
  local id=$1 manifest=$2 data=$3 language=$4 command=$5
  local root="$scratch/$id"
  git init -q "$root"
  cd "$root"
  printf '%s\n' "$data" > "$manifest"
  mkdir subdir
  cd subdir
  "$here/detect.sh" > "$scratch/detection"
  grep -Fxq "git_root=$(cd .. && pwd -P)" "$scratch/detection"
  grep -Fxq "languages=$language" "$scratch/detection"
  grep '^check_cmd=' "$scratch/detection" | grep -Fq -- "$command"
  "$here/init.sh" "${opts[@]}" > "$scratch/preview"
  grep -Fq -- "$rule" "$scratch/preview"
  cd ..
  test ! -e CLAUDE.md && test ! -e docs && test ! -e .gitignore || return 1
  "$here/init.sh" --apply "${opts[@]}" > "$scratch/applied"
  cmp "$scratch/preview" "$scratch/applied"
  "$ap/ap-config.sh" --check
  git check-ignore -q .autopilot/probe
  "$ap/brief.sh" INIT-1 > "$scratch/brief"
  "$ap/brief.sh" --check "$scratch/brief"
  grep -Fq -- "$rule" "$scratch/brief"
  grep -Fq '  why: Adapters' "$scratch/brief"
  git add .
  "$here/init.sh" --apply "${opts[@]}" > "$scratch/repeat"
  test ! -s "$scratch/repeat"
  git diff --exit-code
  echo "ok $id"
}

fixture go go.mod 'module example.test/p' Go 'go vet ./...'
fixture flutter pubspec.yaml $'dependencies:\n  flutter:\n    sdk: flutter' Flutter/Dart 'flutter analyze && dart format --output=none --set-exit-if-changed . && flutter test'
fixture dart pubspec.yaml 'name: app' Dart 'dart test'
fixture android settings.gradle.kts '' Kotlin/Android 'gradle check'
fixture kotlin build.gradle '' Kotlin/Android 'gradle check'
fixture node package.json '{"packageManager":"pnpm@9","scripts":{"lint":"eslint .","test":"vitest run"}}' Node/TS 'pnpm run lint && pnpm run test'
fixture python pyproject.toml '[tool.ruff]' Python 'ruff format --check .'
fixture requirements requirements.txt 'pytest==8' Python 'python -m pytest'
fixture rust Cargo.toml '[package]' Rust 'cargo test'

(
  cd "$scratch/rust"
  grep -Fxq '## Rules for every subagent brief' CLAUDE.md
  grep -Fxq '| Rule and intent | Enforcing check |' CLAUDE.md
  grep -Fq 'Executors run tests for the changed scope' docs/plans/cautions.md
  sed -i.bak 's/^  why: /  왜: /' docs/plans/plan_setup.md
  sed -i.bak 's/Rule and intent | Enforcing check/규칙과 의도 | 지키는 검사/' CLAUDE.md
  "$here/init.sh" "${opts[@]}" --rule '| Another rule | TestBoundary |' > "$scratch/legacy"
  grep -Fxq '+| Another rule | TestBoundary |' "$scratch/legacy"
  if grep -Eq '^\+(\| Rule and intent|  why: )' "$scratch/legacy"; then exit 1; fi
)

# Review environment 2 (GitHub PR) sets --review-env. Omitting it leaves local review as the default.
! grep -q 'review env' "$scratch/go/CLAUDE.md"
(cd "$scratch/go" && "$here/init.sh" --review-env github-pr "${opts[@]}") > "$scratch/review-env"
grep -Fq -- '+- `review env`: `github-pr`' "$scratch/review-env"
! (cd "$scratch/go" && "$here/init.sh" --review-env pr "${opts[@]}") >/dev/null 2>&1
echo "ok review-env"
(
  cd "$scratch/go"
  "$here/init.sh" --env-prep 'make setup' --env-doctor 'make doctor' "${opts[@]}" > "$scratch/env-preview"
  test -z "$("$ap/ap-config.sh" --optional env setup)"
  "$here/init.sh" --apply --env-prep 'make setup' --env-doctor 'make doctor' "${opts[@]}" > "$scratch/env-applied"
  cmp "$scratch/env-preview" "$scratch/env-applied"
  test "$("$ap/ap-config.sh" env setup)" = 'make setup'
  test "$("$ap/ap-config.sh" env doctor)" = 'make doctor'
  git add CLAUDE.md
)
echo "ok Apply environment preparation and diagnosis diff"

git -C "$scratch/go" -c user.name=5GockBoB -c user.email=noreply@local -c commit.gpgSign=false commit -qm setup
mkdir -p "$scratch/cache/alice"
date +%s > "$scratch/cache/alice/hook-seen"
printf '{}\n' > "$scratch/quota.json"
HOME="$scratch/session" XDG_CACHE_HOME="$scratch/cache" "$ap/ap-start.sh" --root "$scratch/go" \
  --no-sleep-guard --quota-json "$scratch/quota.json" > "$scratch/start"
test "$("$ap/ap-status.sh" --root "$scratch/go" --next)" = INIT-1
echo 'ok ap-start (offline)'

cd "$scratch"
git init -q existing
cd existing
cat > CLAUDE.md <<'MD'
# Team documentation

## autopilot
- `check`: `make verify` Team command
- `guardrails`: `Team boundaries`
- `cautions`: `plans/cautions.md`
- `plan files`: `plans/plan_*.md`

## Team boundaries
Existing rule text

## Other section
- `time limit`: `42`
MD
mkdir plans
printf '# Existing plan\n\n## Rows\nExisting work\n' > plans/plan_test.md
printf '# Existing cautions\n\n## General\n- [유효] Read the team rules.\n' > plans/cautions.md
printf 'build/' > .gitignore
git add .
existing=(--plan-file plans/plan_test.md --executor-tests 'go test' --check-cmd ignored "${opts[@]}")
"$here/init.sh" "${existing[@]}" > "$scratch/preview"
git diff --exit-code
"$here/init.sh" --apply "${existing[@]}" >/dev/null
test "$("$ap/ap-config.sh" check)" = 'make verify'
test "$("$ap/ap-config.sh" 'executor tests')" = 'go test'
grep -Fxq 'Existing rule text' CLAUDE.md
grep -Fxq 'Existing work' plans/plan_test.md
grep -Fxq 'build/' .gitignore
git diff --exit-code -- plans/cautions.md
"$ap/ap-config.sh" --check
git add .
"$here/init.sh" --apply "${existing[@]}" > "$scratch/repeat"
test ! -s "$scratch/repeat"
git diff --exit-code
echo 'ok Preserve existing sections, paths, and settings'

reject() {
  if "$@" > "$scratch/rejection" 2>&1; then
    echo "Unexpected success: $*" >&2
    return 1
  fi
}

python3 -c 'from pathlib import Path; p=Path("CLAUDE.md"); p.write_bytes(p.read_bytes().replace(b"\n", b"\r\n"))'
cp CLAUDE.md "$scratch/crlf"
"$here/init.sh" --apply "${existing[@]}" >/dev/null
cmp "$scratch/crlf" CLAUDE.md
"$here/init.sh" --apply "${existing[@]}" --rule '| Additional rule | TestBoundary |' >/dev/null
python3 -c 'from pathlib import Path; b=Path("CLAUDE.md").read_bytes(); assert b.count(b"## autopilot\r\n")==1 and b"\n" not in b.replace(b"\r\n", b"")'
test "$("$ap/ap-config.sh" check)" = 'make verify'
"$ap/brief.sh" INIT-1 | grep -Fq 'TestBoundary'
echo 'ok H1 CRLF heading, line endings, and brief'

plan='plans/plan_queue one.md'
printf '# Existing plan\n\n%s\n' "${row/INIT-1/OLD}" > "$plan"
"$here/init.sh" --apply --plan-file "$plan" --row "${row/INIT-1/NEW}" 'New reason' >/dev/null
test "$(grep -c '^## Rows' "$plan")" = 0
for id in OLD NEW; do
  test "$("$ap/ap-status.sh" --accept-cmd "$id")" = 'go test ./internal/arch'
done
"$ap/brief.sh" NEW | grep -Fq 'New reason'
"$here/init.sh" --root "$scratch/go" --name 'team plan' --apply >/dev/null
test -f "$scratch/go/docs/plans/plan_team plan.md"
echo 'ok H2 and L10 Plan without section and path containing spaces'

for prefix in '' 'hold-decision(team discussion) '; do
  printf '%s\n' "- [ ] ${prefix}**TAKEN**: Existing row" > plans/plan_other.md
  reject "$here/init.sh" --apply --plan-file "$plan" --row "${row/INIT-1/TAKEN}" 'Reason'
  grep -Fq 'Duplicate plan row ID: TAKEN' "$scratch/rejection"
done
echo 'ok M4 Duplicate row in another plan, including rows on hold'

for id in .hidden -option a/b; do
  reject "$here/init.sh" --apply --plan-file "$plan" --row "${row/INIT-1/$id}" 'Reason'
  grep -Fq 'Invalid plan row format' "$scratch/rejection"
done
echo 'ok M7 Row IDs rejected by dispatch'
bad_row=${row/INIT-1/NOOP}
reject "$here/init.sh" --apply --plan-file "$plan" --row "${bad_row/go test .\/internal\/arch/true}" 'Reason'
! grep -q NOOP "$plan" || exit 1
echo 'ok Reject a trivial acceptance command for a code row before writing'

printf '.autopilot/\n!.autopilot/\n' > .gitignore
reject git check-ignore -q .autopilot/rows/x.json
"$here/init.sh" --apply "${existing[@]}" >/dev/null
git check-ignore -q .autopilot/rows/x.json
"$here/init.sh" --apply "${existing[@]}" > "$scratch/repeat"
test ! -s "$scratch/repeat"
echo 'ok M8 Ignore and rerun after a negated pattern'

printf 'verify:\n\tpython -m unittest tests.TestBoundaryLong\n' > Makefile
reject "$here/check-listed.sh" tests.TestBoundary make -n verify
printf '\tpython -m unittest tests.TestBoundary\n' >> Makefile
"$here/check-listed.sh" tests.TestBoundary make -n verify
echo 'ok H3 Integrated check dry run matches the actual test name'

skill="$here/../SKILL.md"
grep -Fq 'area: internal/arch/, Makefile — grade:' "$skill"
echo 'ok M6 Keep the two example areas distinct'

git init -q "$scratch/blocked"
cd "$scratch/blocked"
touch docs
reject "$here/init.sh" --check-cmd true --apply
test ! -e CLAUDE.md && test ! -e .gitignore && test ! -s docs || exit 1
mv docs blocker
reject "$here/init.sh" --check-cmd true --apply --cautions CLAUDE.md/notes
test ! -e CLAUDE.md && test ! -e docs && test ! -e .gitignore || exit 1
echo 'ok M9 Avoid partial application when a parent path is unwritable'

cd "$scratch/android"
touch gradlew
"$here/detect.sh" > "$scratch/detection"
grep -Fxq 'executor_tests=' "$scratch/detection"
grep -Fxq 'check_cmd=./gradlew check' "$scratch/detection"
printf 'verify:\n\t./gradlew check\n' > Makefile
printf '## autopilot\n- `check`: `make verify`\n' > CLAUDE.md
jq -n --arg cwd "$PWD" '{cwd:$cwd,tool_name:"Bash",agent_id:"executor",tool_input:{command:"./gradlew :app:test"}}' |
  XDG_CACHE_HOME="$scratch/cache" "$ap/claude-hook.sh" |
  jq -e '.hookSpecificOutput.permissionDecision == "deny"' > "$scratch/verdict"
grep -Fxq true "$scratch/verdict"
echo 'ok M5 Full-check wrapper blocks module calls and sets executor defaults'
