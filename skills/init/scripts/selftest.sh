#!/bin/bash
# selftest.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
ap="$here/../../autopilot/scripts"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch"
row='- [ ] INIT-1 경계 검사 — 인수: go test ./internal/arch — 의존: 없음 — 영역: internal/arch/ — 등급: 중'
rule='| 저장소 교체를 위해 코어 의존을 제한한다. | 예정 INIT-1 · 경계 시험 |'
opts=(--row "$row" '어댑터를 교체할 수 있어야 한다.' --rule "$rule")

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
  grep -Fq '왜: 어댑터' "$scratch/brief"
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

git -C "$scratch/go" -c user.name=test -c user.email=noreply@local -c commit.gpgSign=false commit -qm setup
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
- `검사`: `make verify` 팀 명령
- `보호 원칙`: `팀 경계`
- `주의사항`: `plans/cautions.md`
- `계획 파일`: `plans/plan_*.md`

## 팀 경계
기존 규칙 본문

## 다른 절
- `시간 한도`: `42`
MD
mkdir plans
printf '# 기존 계획\n\n## 행\n기존 작업\n' > plans/plan_test.md
printf '# 기존 주의\n' > plans/cautions.md
printf 'build/' > .gitignore
git add .
existing=(--plan-file plans/plan_test.md --executor-tests 'go test' --check-cmd ignored "${opts[@]}")
"$here/init.sh" "${existing[@]}" > "$scratch/preview"
git diff --exit-code
"$here/init.sh" --apply "${existing[@]}" >/dev/null
test "$("$ap/ap-config.sh" 검사)" = 'make verify'
test "$("$ap/ap-config.sh" '실행자 시험')" = 'go test'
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
