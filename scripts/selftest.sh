#!/bin/bash
# selftest.sh [이름...]: 스크립트별 자체 시험. 이름 없이 부르면 등록된 것을 모두 돈다.
# 새 스크립트는 t_<이름> 함수를 더하고 NAMES에 이름을 적는다.
set -u
here=$(cd "$(dirname "$0")" && pwd)
NAMES=(ap-config)
fails=0
sandbox=""
cleanup() { [ -n "$sandbox" ] && rm -rf "$sandbox"; }
trap cleanup EXIT

# expect <설명> <기대 exit> <기대 출력 조각> <명령...>: stdout+stderr를 합쳐 비교
expect() {
  local desc="$1" want="$2" frag="$3" out got; shift 3
  out=$("$@" 2>&1); got=$?
  if [ "$got" -ne "$want" ]; then echo "FAIL $desc: exit $got (기대 $want): $out"; fails=$((fails+1)); return; fi
  case "$out" in *"$frag"*) echo "ok   $desc" ;; *) echo "FAIL $desc: 출력에 '$frag' 없음: $out"; fails=$((fails+1)) ;; esac
}

good_md() {
  cat <<'MD'
# 시험 프로젝트

## autopilot
- `계획 파일`: `docs/plans/plan_*.md`(행 ID 순서), 작업은 `todo_<행>.md`.
- `검사`: `make verify`
- `전체 검사`: `make verify-full`
- `브랜치`: `srd-{행}` → 병합 → main.
- `병합`: `--no-ff`
- `보호 원칙`: `서브에이전트 브리프에 항상 넣을 규칙`
- `시간 한도`: `3600` 초(실행자 1회·검사 1회).
- `병렬`: `끔`

## 다른 절
- `시간 한도`: `abc`
MD
}
# mk <sed 인자...>: 정상 사본에 sed를 적용해 sandbox/CLAUDE.md로 쓴다
mk() { good_md | sed "$@" > "$sandbox/CLAUDE.md"; }

t_ap-config() {
  local cfg="$here/ap-config.sh"
  mk -e ''
  expect "값 읽기: 검사" 0 "make verify" "$cfg" --root "$sandbox" 검사
  expect "값 읽기: 시간 한도(다른 절 무시)" 0 "3600" "$cfg" --root "$sandbox" "시간 한도"
  expect "값 읽기: 계획 파일(값 뒤 백틱 무시)" 0 "docs/plans/plan_*.md" "$cfg" --root "$sandbox" "계획 파일"
  expect "정상 --check" 0 "" "$cfg" --root "$sandbox" --check
  expect "따옴표 없는 두 낱말 키" 0 "3600" "$cfg" --root "$sandbox" 시간 한도
  mk -e '/^- `전체 검사`/d'
  expect "선택 키 누락은 --check 통과" 0 "" "$cfg" --root "$sandbox" --check
  expect "선택 키 누락을 직접 읽으면 exit 2" 2 "키 전체 검사: SETUP.md 형식" "$cfg" --root "$sandbox" "전체 검사"
  mk -e '/^- `검사`/d'
  expect "필수 키 누락" 2 "키 검사: SETUP.md 형식" "$cfg" --root "$sandbox" --check
  mk -e 's/`3600` 초/60분/'
  expect "시간 한도 백틱 값 없음" 2 "키 시간 한도: SETUP.md 형식" "$cfg" --root "$sandbox" --check
  mk -e 's/`3600`/`60분`/'
  expect "형식 안내에 예 값이 보임" 2 '예 `3600`' "$cfg" --root "$sandbox" "시간 한도"
  expect "시간 한도 숫자 아님" 2 "키 시간 한도" "$cfg" --root "$sandbox" "시간 한도"
  mk -e 's/`3600`/`0`/'
  expect "시간 한도 0" 2 "키 시간 한도" "$cfg" --root "$sandbox" --check
  mk -e 's/`srd-{행}`/`srd-row`/'
  expect "브랜치에 {행} 없음" 2 "키 브랜치" "$cfg" --root "$sandbox" --check
  mk -e 's/`끔`/`어쩌면`/'
  expect "병렬 값 오류" 2 "키 병렬" "$cfg" --root "$sandbox" --check
  mk -e 's/^- `병합`/- `병함`/'
  expect "모르는 키(오타)" 2 "키 병함: SETUP.md에 없는 키" "$cfg" --root "$sandbox" --check
  mk -e 's/^- `병합`: `--no-ff`/- `검사`: `make`/'
  expect "중복 키" 2 "키 검사: 두 번" "$cfg" --root "$sandbox" --check
  mk -e 's/^## autopilot/## 설정/'
  expect "절 없음" 2 "## autopilot" "$cfg" --root "$sandbox" --check
  rm -f "$sandbox/CLAUDE.md"
  expect "CLAUDE.md 없음" 2 "CLAUDE.md" "$cfg" --root "$sandbox" 검사
  mk -e ''
  expect "모르는 키 직접 읽기" 2 "SETUP.md에 없는 키" "$cfg" --root "$sandbox" 없는키
  expect "저장소 밖 기본 루트" 2 "--root" env -C "$sandbox" "$cfg" 검사
}

sandbox=$(mktemp -d "${TMPDIR:-/tmp}/ap-selftest.XXXXXX") || exit 1
want=("$@"); [ $# -gt 0 ] || want=("${NAMES[@]}")
for n in "${want[@]}"; do
  if ! declare -F "t_$n" >/dev/null; then echo "시험 이름 $n 없음(있는 것: ${NAMES[*]})" >&2; exit 2; fi
  echo "== $n"
  "t_$n"
done
[ "$fails" -eq 0 ] && { echo "selftest 통과"; exit 0; }
echo "selftest 실패 $fails건"; exit 1
