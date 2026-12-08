#!/bin/bash
# selftest.sh [이름...]: 스크립트별 자체 시험. 이름 없이 부르면 등록된 것을 모두 돈다.
# 새 스크립트는 t_<이름> 함수를 더하고 NAMES에 이름을 적는다.
set -u
here=$(cd "$(dirname "$0")" && pwd)
NAMES=(ap-config changeset brief brief-cautions brief-sources brief-check)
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
  expect "선택 키 읽기: 주의사항" 2 "키 주의사항: SETUP.md 형식" "$cfg" --root "$sandbox" 주의사항
  expect "모르는 키 직접 읽기" 2 "SETUP.md에 없는 키" "$cfg" --root "$sandbox" 없는키
  expect "저장소 밖 기본 루트" 2 "--root" env -C "$sandbox" "$cfg" 검사
}

# 모래상자 저장소 하나: CLAUDE.md(설정)·계획 파일·기준 커밋 하나. 시험마다 새로 만든다.
# cs_cfg <줄>: 설정 절의 "병렬" 줄 뒤에 키 줄을 더한다
cs_cfg() {
  printf '%s\n' "$1" > "$sandbox/cfg.tmp"
  sed -i.bak -e '/^- .병렬./r '"$sandbox/cfg.tmp" "$sandbox/cs/CLAUDE.md" && rm -f "$sandbox/cs/CLAUDE.md.bak"
}
cs_repo() {
  local d="$sandbox/cs"
  rm -rf "$d"; mkdir -p "$d/docs/plans" "$d/a" "$d/b" "$d/mig"
  git init -q "$d" || return 1
  good_md > "$d/CLAUDE.md"
  cs_cfg '- `T1 경로`: `mig/ docs/*.md`'
  cat > "$d/docs/plans/plan_x.md" <<'MD'
## 행
- [ ] R1 첫 행 — 인수: true — 의존: 없음 — 영역: a/**, {b,c}/x.txt
- [ ] 보류-결정(나중에 다시) R2 둘째 — 인수: true — 의존: 없음 — 영역: b/**
- [ ] R3 영역 없음 — 인수: true — 의존: 없음
MD
  echo base > "$d/a/f.txt"
  git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@t commit -q -m base || return 1
}
cs_commit() { git -C "$sandbox/cs" add -A && git -C "$sandbox/cs" -c user.name=t -c user.email=t@t commit -q -m "$1"; }

t_changeset() {
  local cs="$here/changeset.sh" d="$sandbox/cs" base out none="$sandbox/none"
  cs_repo || { echo "FAIL 모래상자 저장소를 못 만듦"; fails=$((fails+1)); return; }
  base=$(git -C "$d" rev-parse HEAD)
  expect "변경 없음 exit 0" 0 '"file_count": 0' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  echo more >> "$d/a/f.txt"; mkdir -p "$d/a/deep/er"; echo n > "$d/a/deep/er/new.txt"
  expect "영역 안 수정·untracked 포함 exit 0" 0 'a/deep/er/new.txt' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  echo x > "$d/b/other.txt"
  expect "영역 밖 파일 exit 10" 10 '"b/other.txt"' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  expect "영역 밖 사유" 10 'outside_area' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  rm -f "$d/b/other.txt"; echo y > "$d/b/x.txt"
  expect "중괄호 영역 {b,c}/x.txt 안은 통과" 0 '"outside_area": []' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  rm -f "$d/b/x.txt"
  echo s > "$d/mig/001.sql"
  expect "T1 경로(설정 키)에 걸린 파일" 10 '"mig/001.sql"' "$cs" --root "$d" --base "$base" --state-dir "$none"
  rm -f "$d/mig/001.sql"
  mkdir -p "$d/docs/sub"; echo s > "$d/docs/sub/x.md"
  expect "T1 *는 하위 디렉터리를 넘지 않는다" 0 '"t1_count": 0' "$cs" --root "$d" --base "$base" --state-dir "$none"
  rm -rf "$d/docs/sub"; echo s > "$d/docs/x.md"
  expect "T1 docs/*.md는 docs 바로 아래에 걸린다" 10 '"docs/x.md"' "$cs" --root "$d" --base "$base" --state-dir "$none"
  rm -f "$d/docs/x.md"
  expect "--t1-paths가 설정을 덮어쓴다" 10 '"a/f.txt"' "$cs" --root "$d" --base "$base" --t1-paths "a/f.txt" --state-dir "$none"
  expect "행이 계획에 없음 exit 2" 2 "찾지 못했다" "$cs" --root "$d" ZZ --base "$base" --state-dir "$none"
  expect "영역 없는 행은 모든 파일이 영역 밖" 10 'outside_area' "$cs" --root "$d" R3 --base "$base" --state-dir "$none"
  expect "기준 없음 exit 2" 2 "상태 파일" "$cs" --root "$d" R1 --state-dir "$none"
  expect "기준이 커밋 아님 exit 2" 2 "커밋이 아니다" "$cs" --root "$d" R1 --base nope --state-dir "$none"

  # 상태 파일: 기준 읽기, 겹침, worktree 보호
  git -C "$d" checkout -q -- .; git -C "$d" clean -fdq
  mkdir -p "$sandbox/st"; rm -f "$sandbox/st"/*.json
  printf '{"base":"%s","worktree":"%s"}\n' "$base" "$d" > "$sandbox/st/R1.json"
  printf '{"base":"%s","worktree":"/elsewhere"}\n' "$base" > "$sandbox/st/R2.json"
  mkdir -p "$d/b"; echo y > "$d/b/touch.txt"
  expect "상태 파일에서 기준 읽기 + 다른 행 영역과 겹침" 10 '"R2": [' "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  printf '{"base":"%s","status":"완료"}\n' "$base" > "$sandbox/st/R2.json"
  expect "완료된 행과는 겹침으로 안 본다" 10 '"overlap": {}' "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  printf '{"base":"%s","worktree":"/elsewhere"}\n' "$base" > "$sandbox/st/R1.json"
  expect "기록된 worktree가 아니면 exit 2" 2 "기록한 worktree" "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  printf '{"base":"%s","worktree":"%s"}\n' "$base" "$d" > "$sandbox/st/R1.json"
  rm -f "$d/b/touch.txt"

  # HEAD 이동: 커밋을 접고 파일에 포함, 상태 파일에 기록
  echo c1 > "$d/a/c1.txt"; cs_commit "몰래 커밋 1"
  echo c2 > "$d/a/c2.txt"; cs_commit "몰래 커밋 2"
  echo u > "$d/a/untracked.txt"
  expect "--no-fold는 접지 않고 보고만" 10 '"folded": false' "$cs" --root "$d" R1 --state-dir "$sandbox/st" --no-fold
  [ "$(git -C "$d" rev-list --count "$base..HEAD")" = 2 ] && echo "ok   --no-fold는 HEAD를 안 움직임" || { echo "FAIL --no-fold가 HEAD를 움직임"; fails=$((fails+1)); }
  expect "HEAD 이동 exit 10 + 접힘" 10 '"head_moved": true' "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && echo "ok   접은 뒤 HEAD = 기준" || { echo "FAIL HEAD가 기준으로 안 돌아옴"; fails=$((fails+1)); }
  out=$("$cs" --root "$d" R1 --state-dir "$sandbox/st" 2>&1)
  case "$out" in *'a/c1.txt'*'a/c2.txt'*'a/untracked.txt'*) echo "ok   접은 커밋의 파일과 untracked가 변경 집합에 있다" ;; *) echo "FAIL 접은 뒤 파일 목록: $out"; fails=$((fails+1)) ;; esac
  [ "$(jq -r '.folded[0].commits | length' "$sandbox/st/R1.json")" = 2 ] && echo "ok   상태 파일에 접은 커밋 2개 기록" || { echo "FAIL 상태 파일 기록: $(cat "$sandbox/st/R1.json")"; fails=$((fails+1)); }
  expect "접은 뒤 두 번째 실행은 head_moved false" 0 '"head_moved": false' "$cs" --root "$d" R1 --state-dir "$sandbox/st"

  # 기준이 HEAD의 조상이 아님
  git -C "$d" reset -q --hard "$base"; git -C "$d" clean -fdq
  git -C "$d" checkout -q --detach "$base"
  echo z > "$d/z.txt"; cs_commit "다른 줄기"
  local other; other=$(git -C "$d" rev-parse HEAD)
  git -C "$d" checkout -q --detach "$base"
  expect "기준이 HEAD의 조상이 아니면 exit 2" 2 "조상이 아니다" "$cs" --root "$d" --base "$other"

  # 의도 diff 명령
  cs_repo; base=$(git -C "$d" rev-parse HEAD)
  cs_cfg '- `의도 diff`: `echo changed <기준 커밋>`'
  expect "의도 diff 출력이 있으면 exit 10" 10 'intent_diff:' "$cs" --root "$d" --base "$base"
  expect "의도 diff에 기준 커밋이 들어간다" 10 "changed $base" "$cs" --root "$d" --base "$base"
  sed -i.bak -e 's#echo changed <기준 커밋>#false#' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  expect "의도 diff 명령 실패도 판단 사유" 10 'intent_diff_failed' "$cs" --root "$d" --base "$base"
  sed -i.bak -e 's#`false`#`true`#' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  expect "의도 diff 출력이 비면 통과" 0 '"needs_judgment": []' "$cs" --root "$d" --base "$base"
}

# brief_box: brief.sh 시험용 모래상자(프로젝트 루트 $sandbox, 전역 HOME $sandbox/home)
brief_box() {
  rm -rf "$sandbox/docs" "$sandbox/home"; mkdir -p "$sandbox/docs/plans" "$sandbox/home/.claude"
  { good_md | sed '/^- `보호 원칙`/a\
- `주의사항`: `docs/plans/cautions.md`
'
    cat <<'MD'

## 검사 (커밋 전)
- 검사 도장 없이 커밋하지 않는다.

## 서브에이전트 브리프에 항상 넣을 규칙
- 시작 전 디스크를 본다.
- 준용 자유: GM은 규칙을 빌려 쓴다.

| 규칙과 의도 | 지키는 검사 |
|---|---|
| 룰셋 중립: 엔진에 5e 어휘를 두지 않는다. | `make lint` |
| 범위 축소 금지 | 장부 시험 |
MD
  } > "$sandbox/CLAUDE.md"
  printf 'lint:\n\tgo vet ./...\nverify: lint\n' > "$sandbox/Makefile"
  cat > "$sandbox/home/.claude/CLAUDE.md" <<'MD'
# 전역

## 코드 형태
가장 깔끔한 구조가 정답이다.

## 다른 것
- 무관한 줄
MD
  cat > "$sandbox/docs/plans/plan_a.md" <<'MD'
# 계획 A

## 행
- [ ] **R5 빠진 경로 재건:** [설계](design_a.md)와 `docs/plans/plan_b.md`를 본다
- [ ] R5b 전투 합류
- [x] R4 끝난 행 — 넘김: 남은 몫은 R5로
- [ ] R6 다른 일 — R5로부터 받은 메모

#### R5
행 R5의 상세.

#### R6
행 R6의 상세.
MD
  echo "# 설계" > "$sandbox/docs/plans/design_a.md"
  cat > "$sandbox/docs/plans/plan_b.md" <<'MD'
# 계획 B

## 행
| 행 | 상태 |
| --- | --- |
| T1-2c. 주사위 | 남음 |
| T1-2b. 개입 | 남음 |
MD
  cat > "$sandbox/docs/plans/cautions.md" <<'MD'
# 주의사항

설명 문단은 읽지 않는다.

## 공통

- [유효] 2026-11-28: "공통 유효 줄"
- [메인 전용] 2026-11-30: "메인 전용 줄"
- [만료(2026-12-08, 12-01 줄)] 2026-11-29: "만료된 줄"

## plan_a

- [유효] 계획 A만의 줄

## plan_b

- [유효] 계획 B만의 줄
MD
}
# brief <인자...>: 모래상자 HOME으로 brief.sh를 부른다
brief() { env HOME="$sandbox/home" "$here/brief.sh" --root "$sandbox" "$@"; }

t_brief() {
  local out="$sandbox/out.md"
  brief_box
  expect "R5 조립" 0 "" brief R5
  brief R5 > "$out" 2>&1
  expect "머리: 행과 계획" 0 "" grep -qF "<!-- brief.sh 행=R5 계획=docs/plans/plan_a.md -->" "$out"
  expect "머리: 출처 해시" 0 "" grep -qE "^<!-- 출처: docs/plans/cautions.md sha256:[0-9a-f]{64} -->$" "$out"
  expect "행 줄(굵은 ID)" 0 "" grep -qF "R5 빠진 경로 재건" "$out"
  expect "R5b는 R5가 아니다" 1 "" grep -qF "R5b 전투" "$out"
  expect "행 ID 제목 절" 0 "" grep -qF "행 R5의 상세." "$out"
  expect "다른 행 제목 절은 없음" 1 "" grep -qF "행 R6의 상세." "$out"
  expect "넘김 메모" 0 "" grep -qF "남은 몫은 R5로" "$out"
  expect "'R5로부터'는 넘김이 아니다" 1 "" grep -qF "R5로부터" "$out"
  expect "먼저 읽을 문서(링크)" 0 "" grep -qxF -- "- docs/plans/design_a.md" "$out"
  expect "먼저 읽을 문서(루트 경로)" 0 "" grep -qxF -- "- docs/plans/plan_b.md" "$out"
  expect "보호 원칙 표" 0 "" grep -qF "| 룰셋 중립: 엔진에 5e 어휘를 두지 않는다. |" "$out"
  expect "검사 명령과 절" 0 "" grep -qF "검사 도장 없이 커밋하지 않는다." "$out"
  expect "전역 코드 형태" 0 "" grep -qF "가장 깔끔한 구조가 정답이다." "$out"
  expect "전역 다른 절은 없음" 1 "" grep -qF "무관한 줄" "$out"
  expect "표지 T1-2c(표 행)" 0 "T1-2c. 주사위" brief T1-2c
}

t_brief-cautions() {
  local out="$sandbox/out.md"
  brief_box
  brief R5 > "$out" 2>&1
  expect "유효 줄은 표지 없이" 0 "" grep -qxF -- '- 2026-11-28: "공통 유효 줄"' "$out"
  expect "메인 전용 빠짐" 1 "" grep -qF "메인 전용 줄" "$out"
  expect "만료 빠짐" 1 "" grep -qF "만료된 줄" "$out"
  expect "행의 계획 절 포함" 0 "" grep -qF "계획 A만의 줄" "$out"
  expect "다른 계획 절도 포함" 0 "" grep -qF "계획 B만의 줄" "$out"
  expect "절마다 ### 제목" 0 "" grep -qxF "### plan_b" "$out"
  printf -- '- 표지 없는 줄\n' >> "$sandbox/docs/plans/cautions.md"
  expect "표지 없는 줄은 exit 2" 2 "cautions.md:18: 표지가 없거나 틀리다" brief R5
  brief_box
  sed -i.bak 's/^- \[유효\] 2026-11-28/- [유요] 2026-11-28/' "$sandbox/docs/plans/cautions.md"
  expect "모르는 표지는 exit 2" 2 "표지가 없거나 틀리다" brief R5
  brief_box
  printf '# 주의사항\n\n## 공통\n\n- [메인 전용] M\n' > "$sandbox/docs/plans/cautions.md"
  expect "유효 줄 0은 exit 2" 2 "유효 줄이 없다" brief R5
  rm -f "$sandbox/docs/plans/cautions.md"
  expect "키가 가리키는 파일 없음" 2 "주의사항 키의 파일" brief R5
}

t_brief-sources() {
  brief_box
  sed -i.bak 's/^## 서브에이전트 브리프에 항상 넣을 규칙$/## 실행자 규칙/' "$sandbox/CLAUDE.md"
  expect "보호 원칙 제목을 바꾼 사본" 2 "보호 원칙 절 '## 서브에이전트 브리프에 항상 넣을 규칙'이 CLAUDE.md에 없다" brief R5
  expect "--check도 같은 출처 오류" 2 "보호 원칙 절" brief --check "$sandbox/CLAUDE.md"
  brief_box
  printf '# 전역\n' > "$sandbox/home/.claude/CLAUDE.md"
  expect "전역 코드 형태 없음" 2 "'## 코드 형태' 절이 없다" brief R5
  brief_box
  printf 'verify:\n' > "$sandbox/Makefile"
  expect "표의 make 타깃이 Makefile에 없음" 2 '`make lint`: 루트 Makefile에 그 타깃이 없다' brief R5
  brief_box
  expect "없는 행" 2 "행 R9 를 계획 파일" brief R9
  printf -- '- [ ] R5 같은 ID\n' >> "$sandbox/docs/plans/plan_b.md"
  expect "두 곳에 있는 행" 2 "행 R5 가 여러 곳에 있다" brief R5
}

t_brief-check() {
  local out="$sandbox/out.md"
  brief_box
  brief R5 > "$out"
  expect "조립한 브리프는 완전" 0 "" brief --check "$out"
  grep -vF "준용 자유" "$out" | grep -vF "가장 깔끔한" | grep -vF "공통 유효 줄" > "$sandbox/old.md"
  expect "누락 목록: 보호 원칙 이름" 2 "- 보호 원칙: 준용 자유" brief --check "$sandbox/old.md"
  expect "누락 목록: 코드 형태" 2 "- 코드 형태" brief --check "$sandbox/old.md"
  expect "누락 목록: 주의사항 줄 번호" 2 "- 주의사항 docs/plans/cautions.md:7" brief --check "$sandbox/old.md"
  grep -vF "계획 A만의 줄" "$out" > "$sandbox/old.md"
  expect "계획 절 주의사항도 본다" 2 "cautions.md:13" brief --check "$sandbox/old.md"
  sed 's/^| 룰셋 중립.*/| 룰셋 중립: 바뀐 글 |/' "$out" > "$sandbox/old.md"
  expect "표 행이 바뀌면 누락" 2 "- 보호 원칙 표: 룰셋 중립" brief --check "$sandbox/old.md"
  expect "없는 파일" 2 "없다" brief --check "$sandbox/none.md"
}

sandbox=$(mktemp -d "${TMPDIR:-/tmp}/ap-selftest.XXXXXX") || exit 1
want=("$@"); [ $# -gt 0 ] || want=("${NAMES[@]}")
for n in "${want[@]}"; do
  if ! declare -F "t_$n" >/dev/null; then echo "시험 이름 $n 없음(있는 것: ${NAMES[*]})" >&2; exit 2; fi
  echo "== $n"
  "t_$n"
done
[ "$fails" -eq 0 ] && { echo "selftest 통과"; exit 0; }
echo "selftest 실패 ${fails}건"; exit 1
