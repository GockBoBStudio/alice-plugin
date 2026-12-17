#!/bin/bash
# selftest.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
ap="$here/../../autopilot/scripts"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch"
row='- [ ] INIT-1 경계 검사 — accept: go test ./internal/arch — depends: none — area: internal/arch/ — grade: mid'
rule='| 저장소 교체를 위해 코어 의존을 제한한다. | 예정 INIT-1 · 경계 시험 |'
opts=(--row "$row" '어댑터를 교체할 수 있어야 한다.' --rule "$rule")

plugin="$(cd "$scratch" && pwd -P)/market install/alice"
mkdir -p "$plugin/skills"
cp -R "$here/../../init" "$here/../../autopilot" "$plugin/skills/"
git init -q "$scratch/install-test"
"$plugin/skills/init/scripts/init.sh" --root "$scratch/install-test" --check-cmd true \
  > "$scratch/install-preview" 2> "$scratch/install-advice" || { cat "$scratch/install-advice" >&2; exit 1; }
grep -Fxq "플러그인 루트: $plugin" "$scratch/install-advice"
sed -n '/^{/p' "$scratch/install-advice" |
  jq -e --arg start "Bash('$plugin/skills/autopilot/scripts/ap-start.sh' *)" \
    --arg directory "Bash('$plugin/skills/autopilot/scripts'/*)" \
    --arg statusline "'$plugin/skills/autopilot/scripts/statusline-tee.sh'" \
    '(.permissions.allow | index($start) != null and index($directory) == null) and
     .statusLine == {type: "command", command: $statusline}' > /dev/null
grep -q '^+++ CLAUDE.md$' "$scratch/install-preview"
test ! -e "$scratch/install-test/.claude"
echo "ok 임의 설치 경로의 허용 목록 제안"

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
  grep -Fq '  why: 어댑터' "$scratch/brief"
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

# 검수 환경 2(GitHub PR): --review-env가 설정 줄을 더한다(없으면 줄이 없고 로컬)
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
echo "ok 환경 준비·진단 diff 적용"

git -C "$scratch/go" -c user.name=5GockBoB -c user.email=noreply@local -c commit.gpgSign=false commit -qm setup
mkdir -p "$scratch/cache/alice"
date +%s > "$scratch/cache/alice/hook-seen"
printf '{}\n' > "$scratch/quota.json"
HOME="$scratch/session" XDG_CACHE_HOME="$scratch/cache" "$ap/ap-start.sh" --root "$scratch/go" \
  --no-sleep-guard --quota-json "$scratch/quota.json" > "$scratch/start"
test "$("$ap/ap-status.sh" --root "$scratch/go" --next)" = INIT-1
echo 'ok ap-start (오프라인)'

cd "$scratch"
git init -q existing
cd existing
cat > CLAUDE.md <<'MD'
# 팀 문서

## autopilot
- `check`: `make verify` 팀 명령
- `guardrails`: `팀 경계`
- `cautions`: `plans/cautions.md`
- `plan files`: `plans/plan_*.md`

## 팀 경계
기존 규칙 본문

## 다른 절
- `time limit`: `42`
MD
mkdir plans
printf '# 기존 계획\n\n## Rows\n기존 작업\n' > plans/plan_test.md
printf '# 기존 주의\n\n## 공통\n- [유효] 팀 규칙을 읽는다.\n' > plans/cautions.md
printf 'build/' > .gitignore
git add .
existing=(--plan-file plans/plan_test.md --executor-tests 'go test' --check-cmd ignored "${opts[@]}")
"$here/init.sh" "${existing[@]}" > "$scratch/preview"
git diff --exit-code
"$here/init.sh" --apply "${existing[@]}" >/dev/null
test "$("$ap/ap-config.sh" check)" = 'make verify'
test "$("$ap/ap-config.sh" 'executor tests')" = 'go test'
grep -Fxq '기존 규칙 본문' CLAUDE.md
grep -Fxq '기존 작업' plans/plan_test.md
grep -Fxq 'build/' .gitignore
git diff --exit-code -- plans/cautions.md
"$ap/ap-config.sh" --check
git add .
"$here/init.sh" --apply "${existing[@]}" > "$scratch/repeat"
test ! -s "$scratch/repeat"
git diff --exit-code
echo 'ok 기존 절·경로·값 보존'

reject() {
  if "$@" > "$scratch/rejection" 2>&1; then
    echo "예상과 달리 성공: $*" >&2
    return 1
  fi
}

python3 -c 'from pathlib import Path; p=Path("CLAUDE.md"); p.write_bytes(p.read_bytes().replace(b"\n", b"\r\n"))'
cp CLAUDE.md "$scratch/crlf"
"$here/init.sh" --apply "${existing[@]}" >/dev/null
cmp "$scratch/crlf" CLAUDE.md
"$here/init.sh" --apply "${existing[@]}" --rule '| 추가 규칙 | TestBoundary |' >/dev/null
python3 -c 'from pathlib import Path; b=Path("CLAUDE.md").read_bytes(); assert b.count(b"## autopilot\r\n")==1 and b"\n" not in b.replace(b"\r\n", b"")'
test "$("$ap/ap-config.sh" check)" = 'make verify'
"$ap/brief.sh" INIT-1 | grep -Fq 'TestBoundary'
echo 'ok H1 CRLF 절·줄끝·브리프'

plan='plans/plan_queue one.md'
printf '# 기존 계획\n\n%s\n' "${row/INIT-1/OLD}" > "$plan"
"$here/init.sh" --apply --plan-file "$plan" --row "${row/INIT-1/NEW}" '새 이유' >/dev/null
test "$(grep -c '^## Rows' "$plan")" = 0
for id in OLD NEW; do
  test "$("$ap/ap-status.sh" --accept-cmd "$id")" = 'go test ./internal/arch'
done
"$ap/brief.sh" NEW | grep -Fq '새 이유'
"$here/init.sh" --root "$scratch/go" --name 'team plan' --apply >/dev/null
test -f "$scratch/go/docs/plans/plan_team plan.md"
echo 'ok H2·L10 절 없는 계획과 공백 든 경로'

for prefix in '' 'hold-decision(팀 논의) '; do
  printf '%s\n' "- [ ] ${prefix}**TAKEN**: 기존 행" > plans/plan_other.md
  reject "$here/init.sh" --apply --plan-file "$plan" --row "${row/INIT-1/TAKEN}" 이유
  grep -Fq '계획 행 ID가 겹칩니다: TAKEN' "$scratch/rejection"
done
echo 'ok M4 다른 계획 파일·보류 접두의 중복'

for id in .hidden -option a/b; do
  reject "$here/init.sh" --apply --plan-file "$plan" --row "${row/INIT-1/$id}" 이유
  grep -Fq '계획 행 형식' "$scratch/rejection"
done
echo 'ok M7 dispatch에서 거부하는 ID'
bad_row=${row/INIT-1/NOOP}
reject "$here/init.sh" --apply --plan-file "$plan" --row "${bad_row/go test .\/internal\/arch/true}" 이유
! grep -q NOOP "$plan" || exit 1
echo 'ok 코드 행의 무의미한 인수를 쓰기 전에 거부'

printf '.autopilot/\n!.autopilot/\n' > .gitignore
reject git check-ignore -q .autopilot/rows/x.json
"$here/init.sh" --apply "${existing[@]}" >/dev/null
git check-ignore -q .autopilot/rows/x.json
"$here/init.sh" --apply "${existing[@]}" > "$scratch/repeat"
test ! -s "$scratch/repeat"
echo 'ok M8 부정 패턴 뒤 무시·재실행'

printf 'verify:\n\tpython -m unittest tests.TestBoundaryLong\n' > Makefile
reject "$here/check-listed.sh" tests.TestBoundary make -n verify
printf '\tpython -m unittest tests.TestBoundary\n' >> Makefile
"$here/check-listed.sh" tests.TestBoundary make -n verify
echo 'ok H3 통합 검사 dry-run의 실제 시험 이름 대조'

skill="$here/../SKILL.md"
grep -Fq 'area: internal/arch/, Makefile — grade:' "$skill"
echo 'ok M6 예제의 두 영역 구분'

git init -q "$scratch/blocked"
cd "$scratch/blocked"
touch docs
reject "$here/init.sh" --check-cmd true --apply
test ! -e CLAUDE.md && test ! -e .gitignore && test ! -s docs || exit 1
mv docs blocker
reject "$here/init.sh" --check-cmd true --apply --cautions CLAUDE.md/notes
test ! -e CLAUDE.md && test ! -e docs && test ! -e .gitignore || exit 1
echo 'ok M9 쓸 수 없는 부모 경로에서 부분 적용 방지'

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
echo 'ok M5 전체 검사 wrapper의 모듈 호출 차단과 실행자 기본값'
