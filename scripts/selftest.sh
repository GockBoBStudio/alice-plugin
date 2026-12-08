#!/bin/bash
# selftest.sh [이름...]: 스크립트별 자체 시험. 이름 없이 부르면 등록된 것을 모두 돈다.
# 새 스크립트는 t_<이름> 함수를 더하고 NAMES에 이름을 적는다.
set -u
# 모래상자 시험은 메인·실행자 환경을 스스로 만든다(xgit·ygit·dispatch.sh). 실행자 안에서 돌 때 물려받은 실행자 환경
# (dispatch.sh가 넣는 것)이 "메인" 쪽 시험에 섞이지 않게 지우고 시작한다.
unset GIT_CONFIG_PARAMETERS AUTOPILOT_GIT_COMMON_DIR AUTOPILOT_EXECUTOR AUTOPILOT_ROW
here=$(cd "$(dirname "$0")" && pwd)
NAMES=(ap-config changeset rowstate status start brief brief-cautions brief-sources brief-check ap-run executor-hooks dispatch claude-hook merge merge-record abort)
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
- `실행자 시험`: `go test; dart format`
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
  expect "--optional: 키 줄이 없으면 빈 출력 exit 0" 0 "" "$cfg" --root "$sandbox" --optional "전체 검사"
  if [ -z "$("$cfg" --root "$sandbox" --optional "전체 검사")" ]; then echo "ok   --optional 누락은 출력이 비었다"; else echo "FAIL --optional 누락에 출력이 있다"; fails=$((fails+1)); fi
  expect "--optional: 있는 키는 값" 0 "make verify" "$cfg" --root "$sandbox" --optional 검사
  expect "--optional: 모르는 키는 exit 2" 2 "SETUP.md에 없는 키" "$cfg" --root "$sandbox" --optional 없는키
  expect "--optional과 --check는 함께 못 준다" 2 "--optional" "$cfg" --root "$sandbox" --optional --check
  mk -e 's/^- `병합`: `--no-ff`/- `병합`: 없음/'
  expect "--optional: 줄은 있는데 값이 틀리면 exit 2(없는 것과 다르다)" 2 "키 병합: SETUP.md 형식" "$cfg" --root "$sandbox" --optional 병합
  mk -e '/^- `전체 검사`/d' -e 's/^## autopilot/## 설정/'
  expect "--optional: 절이 없으면 exit 2" 2 "## autopilot" "$cfg" --root "$sandbox" --optional "전체 검사"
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
  # 상태 기록: <행> 자리가 있어야 한다(없으면 무엇을 기록할지 모른다)
  good_md | awk -v v='./rec <행> <트레일러>' '{ print } /^- .병렬./ { printf "- %c상태 기록%c: %c%s%c\n", 96, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
  expect "상태 기록 읽기" 0 "./rec <행> <트레일러>" "$cfg" --root "$sandbox" --optional "상태 기록"
  expect "상태 기록이 있는 정상 --check" 0 "" "$cfg" --root "$sandbox" --check
  good_md | awk -v v='./rec' '{ print } /^- .병렬./ { printf "- %c상태 기록%c: %c%s%c\n", 96, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
  expect "상태 기록에 <행> 없음 → exit 2" 2 "키 상태 기록: SETUP.md 형식" "$cfg" --root "$sandbox" --optional "상태 기록"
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
  rsh="$here/rowstate.sh"
  "$rsh" --state-dir "$sandbox/st" set R1 base="$base" worktree="$d"
  "$rsh" --state-dir "$sandbox/st" set R2 base="$base" worktree=/elsewhere
  mkdir -p "$d/b"; echo y > "$d/b/touch.txt"
  expect "상태 파일에서 기준 읽기 + 다른 행 영역과 겹침" 10 '"R2": [' "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  "$rsh" --state-dir "$sandbox/st" set R2 status=완료
  expect "완료된 행과는 겹침으로 안 본다" 10 '"overlap": {}' "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  "$rsh" --state-dir "$sandbox/st" set R1 worktree=/elsewhere
  expect "기록된 worktree가 아니면 exit 2" 2 "기록한 worktree" "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  "$rsh" --state-dir "$sandbox/st" set R1 worktree="$d"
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


t_rowstate() {
  local rsh="$here/rowstate.sh" d="$sandbox/rs"
  rm -rf "$d"; mkdir -p "$d"
  expect "set은 없는 파일을 만든다" 0 "" "$rsh" --state-dir "$d" set R1 status=진행 branch=srd-R1 worktree=/w base=abcdef1 executor=codex started_at=2026-12-08T00:00:00Z pid=123
  expect "get 문자열" 0 "srd-R1" "$rsh" --state-dir "$d" get R1 branch
  expect "get 숫자" 0 "123" "$rsh" --state-dir "$d" get R1 pid
  expect "없는 행 get은 exit 1" 1 "" "$rsh" --state-dir "$d" get R9 pid
  expect "없는 필드 get은 exit 2" 2 "스키마에 없는 필드" "$rsh" --state-dir "$d" get R1 nope
  expect "상태 어휘 밖은 exit 2" 2 "형식 status" "$rsh" --state-dir "$d" set R1 status=끝
  expect "pid가 숫자 아님" 2 "형식 int" "$rsh" --state-dir "$d" set R1 pid=abc
  expect "시각 형식" 2 "형식 time" "$rsh" --state-dir "$d" set R1 started_at=어제
  expect "sha 형식" 2 "형식 sha" "$rsh" --state-dir "$d" set R1 base=HEAD
  expect "모르는 필드 쓰기" 2 "스키마에 없는 필드" "$rsh" --state-dir "$d" set R1 foo=1
  expect "행 ID에 경로 문자" 2 "행 ID" "$rsh" --state-dir "$d" set ../x status=진행
  expect "folded는 fold로만" 2 "fold" "$rsh" --state-dir "$d" set R1 folded=x
  expect "검사 통과" 0 "" "$rsh" --state-dir "$d" check R1
  expect "rows" 0 "R1" "$rsh" --state-dir "$d" rows
  expect "병합 대기로 올리면" 0 "" "$rsh" --state-dir "$d" set R1 status="병합 대기"
  expect "병합 대기는 head가 필요(check)" 10 "head" "$rsh" --state-dir "$d" check R1
  printf 'a\nb\n' | "$rsh" --state-dir "$d" fold R1 1111111 2222222
  printf 'c\n' | "$rsh" --state-dir "$d" fold R1 3333333 4444444
  [ "$("$rsh" --state-dir "$d" get R1 folded | jq 'length')" = 2 ] && echo "ok   fold는 끝에 더한다" || { echo "FAIL fold 누적"; fails=$((fails+1)); }
  [ "$(jq -r '.status' "$d/R1.json")" = "병합 대기" ] && echo "ok   set·fold가 다른 필드를 지우지 않는다" || { echo "FAIL 필드가 사라짐"; fails=$((fails+1)); }
  [ -z "$(ls "$d" | grep -v '^R1.json$')" ] && echo "ok   임시 파일이 남지 않는다" || { echo "FAIL 임시 파일 잔재: $(ls "$d")"; fails=$((fails+1)); }
  echo '{"row":"R5","status":"진행","bogus":1}' > "$d/R5.json"
  expect "check는 스키마 밖 필드를 말한다" 10 "스키마에 없는 필드 bogus" "$rsh" --state-dir "$d" check R5
  echo '{"row":"X","status":"완료"}' > "$d/R6.json"
  expect "check는 row와 파일 이름 불일치를 말한다" 10 "파일 이름" "$rsh" --state-dir "$d" check R6
  expect "fields 표" 0 "worktree" "$rsh" fields
  "$rsh" --state-dir "$d" set R1 session=s-1
  expect "unset은 필드를 지운다" 0 "" "$rsh" --state-dir "$d" unset R1 pid session
  expect "지운 필드는 없다" 1 "" "$rsh" --state-dir "$d" get R1 session
  expect "unset은 다른 필드를 남긴다" 0 "srd-R1" "$rsh" --state-dir "$d" get R1 branch
  expect "row는 못 지운다" 2 "지울 수 없다" "$rsh" --state-dir "$d" unset R1 row
  expect "모르는 필드는 못 지운다" 2 "스키마에 없는 필드" "$rsh" --state-dir "$d" unset R1 nope
}

# st_plan <행> <상태>: 모래상자 계획 파일에서 그 행의 "상태:" 꼬리를 바꾼다(상태가 빈 문자열이면 꼬리를 뗀다)
st_plan() {
  local f="$sandbox/cs/docs/plans/plan_x.md"
  sed -i.bak -e "/^- \[ \] $1 /s/ — 상태: .*\$//" "$f"
  [ -z "$2" ] || sed -i.bak -e "/^- \[ \] $1 /s/\$/ — 상태: $2/" "$f"
  rm -f "$f.bak"
}
t_status() {
  local as="$here/ap-status.sh" rsh="$here/rowstate.sh" d="$sandbox/cs" sd="$sandbox/st2" base tgt tip deadpid
  cs_repo || { echo "FAIL 모래상자 저장소를 못 만듦"; fails=$((fails+1)); return; }
  rm -rf "$sd" "$sandbox/wt-R1"; mkdir -p "$sd"
  base=$(git -C "$d" rev-parse HEAD); tgt=$(git -C "$d" symbolic-ref --short HEAD)
  rs() { "$rsh" --state-dir "$sd" "$@"; }
  expect "기록 없음: 어긋남 없음" 0 "계획 행:" "$as" --root "$d" --state-dir "$sd"

  # 병합 대기인데 브랜치가 없다
  st_plan R3 진행
  rs set R3 status="병합 대기" branch=srd-R3 worktree="$sandbox/nowhere" base="$base" head="$base" executor=codex started_at=2026-12-08T00:00:00Z
  expect "병합 대기인데 브랜치 없음 → exit 10" 10 "브랜치 없음(srd-R3)" "$as" --root "$d" --state-dir "$sd"
  expect "같은 곳에서 worktree 없음도 말한다" 10 "worktree 없음" "$as" --root "$d" --state-dir "$sd"
  rm -f "$sd/R3.json"; st_plan R3 ""

  # 정상 행: 브랜치 + worktree + head
  git -C "$d" worktree add -q -b srd-R1 "$sandbox/wt-R1" "$base" || { echo "FAIL worktree 만들기"; fails=$((fails+1)); return; }
  echo w > "$sandbox/wt-R1/a/w.txt"; git -C "$sandbox/wt-R1" add -A; git -C "$sandbox/wt-R1" -c user.name=t -c user.email=t@t commit -q -m work
  tip=$(git -C "$d" rev-parse srd-R1)
  st_plan R1 진행
  rs set R1 status="병합 대기" branch=srd-R1 worktree="$sandbox/wt-R1" base="$base" head="$tip" executor=codex started_at=2026-12-08T00:00:00Z
  expect "병합 대기 + 브랜치 + worktree + head 일치 → exit 0" 0 "병합 대기" "$as" --root "$d" --state-dir "$sd"
  expect "표에 기록 상태가 보인다" 0 "병합 대기" "$as" --root "$d" --state-dir "$sd"
  rs set R1 head="$base"
  expect "기록한 head와 브랜치 끝이 다르면 exit 10" 10 "기록한 head" "$as" --root "$d" --state-dir "$sd"
  rs set R1 head="$tip"
  st_plan R1 ""
  expect "계획이 남음인데 기록이 병합 대기 → exit 10" 10 "짝이 안 맞는다" "$as" --root "$d" --state-dir "$sd"
  st_plan R1 "병합 대기"
  expect "계획 병합 대기와 기록 병합 대기는 짝" 0 "" "$as" --root "$d" --state-dir "$sd"

  # 진행: pid
  rs set R1 status=진행 pid=$$
  st_plan R1 진행
  expect "진행 + 살아 있는 pid → exit 0" 0 "살아 있음" "$as" --root "$d" --state-dir "$sd"
  sleep 0 & deadpid=$!; wait "$deadpid" 2>/dev/null
  rs set R1 pid="$deadpid"
  expect "진행인데 pid가 없으면 exit 10" 10 "pid $deadpid 가 없다" "$as" --root "$d" --state-dir "$sd"
  rs set R1 status="병합 대기"; st_plan R1 "병합 대기"
  expect "병합 대기는 pid가 없어도 정상" 0 "" "$as" --root "$d" --state-dir "$sd"

  # worktree 이탈
  mv "$sandbox/wt-R1" "$sandbox/wt-R1.moved"
  expect "worktree 디렉터리가 사라지면 exit 10" 10 "worktree 없음" "$as" --root "$d" --state-dir "$sd"
  mv "$sandbox/wt-R1.moved" "$sandbox/wt-R1"

  # 계획 진행인데 상태 파일 없음
  st_plan R3 진행
  expect "계획이 진행인데 상태 파일 없음 → exit 10" 10 "상태 파일이 없다" "$as" --root "$d" --state-dir "$sd"
  st_plan R3 ""

  # 완료인데 브랜치가 병합 안 됨 / 병합 뒤
  rs set R1 status=완료
  st_plan R1 완료
  expect "완료인데 브랜치가 병합되지 않음 → exit 10" 10 "병합되지 않았다" "$as" --root "$d" --state-dir "$sd"
  rs set R1 status="병합 대기"; st_plan R1 "병합 대기"
  git -C "$d" worktree remove --force "$sandbox/wt-R1"
  git -C "$d" -c user.name=t -c user.email=t@t merge -q --no-ff -m merge srd-R1 >/dev/null
  expect "병합된 브랜치가 병합 대기로 남음 → exit 10" 10 "이미 $tgt 에 병합됨" "$as" --root "$d" --state-dir "$sd"
  rs set R1 status=완료; st_plan R1 완료
  expect "병합 뒤 완료 기록 → exit 0" 0 "" "$as" --root "$d" --state-dir "$sd"
  git -C "$d" branch -q -d srd-R1
  expect "브랜치까지 지운 뒤에도 exit 0" 0 "" "$as" --root "$d" --state-dir "$sd"

  # 보류-막힘은 브랜치를 보존해야 한다
  sed -i.bak -e 's/^- \[ \] 보류-결정(나중에 다시) R2/- [ ] 보류-막힘(원인) R2/' "$d/docs/plans/plan_x.md"; rm -f "$d/docs/plans/plan_x.md.bak"
  rs set R2 status=보류-막힘
  expect "보류-막힘인데 브랜치 없음 → exit 10" 10 "보존할 브랜치가 없다" "$as" --root "$d" --state-dir "$sd"
  git -C "$d" branch srd-R2 "$base"
  expect "보류-막힘 + 브랜치 보존 → exit 0" 0 "" "$as" --root "$d" --state-dir "$sd"

  # 기록 없는 행 브랜치는 참고
  git -C "$d" branch srd-R9 "$base"
  expect "기록 없는 행 브랜치는 참고로 보인다(어긋남 아님)" 0 "기록 없는 브랜치" "$as" --root "$d" --state-dir "$sd"
  rs set R4 status=진행
  expect "기록의 필수 필드 빠짐은 어긋남" 10 "기록: 상태 진행 에는" "$as" --root "$d" --state-dir "$sd"
  expect "대상 브랜치가 없으면 exit 2" 2 "대상 브랜치" "$as" --root "$d" --state-dir "$sd" --target nope
}

t_start() {
  local as="$here/ap-start.sh" d="$sandbox/cs" q="$sandbox/quota.json" sleeper out cpid i sd="$sandbox/st3"
  cs_repo || { echo "FAIL 모래상자 저장소를 못 만듦"; fails=$((fails+1)); return; }
  rm -rf "$sd"
  cat > "$q" <<'JSON'
{"codex":{"eligible":false,"reason":"주간 사용 89% > 허용 85.7%","five_hour_remaining_pct":100,"weekly_used_pct":89,"weekly_allowed_used_pct":85.7},
 "agy":{"eligible":true,"reason":"통과","five_hour_remaining_pct":98,"weekly_used_pct":10,"weekly_allowed_used_pct":42.9},
 "claude":{"eligible":true,"reason":"통과","five_hour_used_pct":5,"weekly_used_pct":47,"weekly_allowed_used_pct":57.1}}
JSON
  out=$("$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd" 2>&1)
  [ "$(printf '%s\n' "$out" | grep -cE '^(agy|grok|codex|claude) ')" = 4 ] && echo "ok   잔량 표는 실행자 4행" || { echo "FAIL 잔량 표 행 수: $out"; fails=$((fails+1)); }
  case "$out" in *"grok"*"조회 실패"*) echo "ok   응답에 없는 실행자는 조회 실패 행" ;; *) echo "FAIL grok 조회 실패 행 없음: $out"; fails=$((fails+1)) ;; esac
  expect "잔량 판정 불가" 0 "불가" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"

  # 도장 hook
  mkdir -p "$d/scripts/git-hooks"
  expect "hook 디렉터리는 있는데 설치 안 됨 → exit 10" 10 "core.hooksPath" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  git -C "$d" config core.hooksPath scripts/git-hooks
  expect "hook 설치됨 → exit 0" 0 "설치됨" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  # 행 상태 어긋남은 exit 10으로 올라온다
  "$here/rowstate.sh" --state-dir "$sd" set R1 status="병합 대기" branch=srd-R1 worktree=/nowhere base=abcdef1 head=abcdef1 executor=codex started_at=2026-12-08T00:00:00Z
  st_plan R1 진행
  expect "행 상태 어긋남 → exit 10" 10 "브랜치 없음" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  rm -rf "$sd"; st_plan R1 ""
  sed -i.bak -e '/^- `검사`:/d' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  expect "설정이 틀리면 exit 2" 2 "키 검사" "$as" --root "$d" --no-sleep-guard
  good_md > "$d/CLAUDE.md"

  # 절전 방지: 세션 pid에 묶고, 세션이 끝나면 사라진다
  expect "없는 세션 pid는 exit 2" 2 "세션 pid" "$as" --root "$d" --quota-json "$q" --session-pid 999999 --state-dir "$sd"
  sleep 60 & sleeper=$!
  out=$("$as" --root "$d" --quota-json "$q" --session-pid "$sleeper" --state-dir "$sd" 2>&1)
  case "$out" in *"걸었다: caffeinate -ims -w $sleeper"*) echo "ok   caffeinate -ims -w <세션 pid>로 건다" ;; *) echo "FAIL 절전 방지 안 걸림: $out"; fails=$((fails+1)) ;; esac
  cpid=$(printf '%s\n' "$out" | sed -n 's/.*caffeinate pid \([0-9]*\).*/\1/p')
  if [ -n "$cpid" ] && pmset -g assertions 2>/dev/null | grep -q "pid $cpid(caffeinate).*PreventUserIdleSystemSleep"; then echo "ok   pmset에 PreventUserIdleSystemSleep가 있다"; else echo "FAIL pmset assertion 없음(caffeinate pid '$cpid')"; fails=$((fails+1)); fi
  expect "같은 세션에는 다시 걸지 않는다" 0 "이미 걸려 있다" "$as" --root "$d" --quota-json "$q" --session-pid "$sleeper" --state-dir "$sd"
  kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$cpid" 2>/dev/null || break; sleep 0.5; done
  if kill -0 "$cpid" 2>/dev/null; then echo "FAIL 세션 종료 뒤에도 caffeinate가 남음"; fails=$((fails+1)); kill "$cpid"; else echo "ok   세션이 끝나면 caffeinate도 끝난다(-w에는 만료가 없다)"; fi
  if pmset -g assertions 2>/dev/null | grep -q "pid $cpid(caffeinate)"; then echo "FAIL 종료 뒤에도 pmset assertion이 남음"; fails=$((fails+1)); else echo "ok   종료 뒤 pmset assertion이 사라진다"; fi
  # 설정의 절전 방지: -t는 무시, -ims는 따름
  cs_cfg '- `절전 방지`: `caffeinate -i -t 28800`'
  sleep 60 & sleeper=$!
  expect "설정의 -t는 쓰지 않는다" 0 "쓰지 않는다" "$as" --root "$d" --quota-json "$q" --session-pid "$sleeper" --state-dir "$sd"
  kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null
  sed -i.bak -e 's#caffeinate -i -t 28800#caffeinate -ims#' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  sleep 60 & sleeper=$!
  expect "설정의 절전 방지 명령을 따른다" 0 "걸었다: caffeinate -ims -w $sleeper" "$as" --root "$d" --quota-json "$q" --session-pid "$sleeper" --state-dir "$sd"
  kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null
}

t_ap-run() {
  local ar="$here/ap-run.sh" o="$sandbox/apr" p cp i
  rm -rf "$o"
  expect "시간 한도를 넘기면 exit 142" 142 "시간 한도 2초를 넘겨 멈췄다" "$ar" --out "$o" 2 -- sleep 5
  expect "결과 파일에 시간 한도" 0 "시간 한도" cat "$o/exit"
  [ "$(head -1 "$o/exit")" = 142 ] && echo "ok   결과 파일 첫 줄은 142" || { echo "FAIL 결과 파일: $(cat "$o/exit")"; fails=$((fails+1)); }
  expect "손자 프로세스까지 멈춘다" 142 "" "$ar" --out "$o" 2 -- sh -c 'sleep 41 & sleep 42'
  sleep 0.3
  if pgrep -f 'sleep 4[12]' >/dev/null; then echo "FAIL 한도 뒤 손자 프로세스가 남음"; fails=$((fails+1)); pkill -f 'sleep 4[12]'; else echo "ok   한도 뒤 남은 프로세스 없음"; fi
  expect "명령이 남긴 백그라운드 프로세스도 정리한다" 0 "통과" "$ar" --out "$o" 10 -- sh -c 'sleep 43 & exit 0'
  sleep 0.3
  if pgrep -f 'sleep 43' >/dev/null; then echo "FAIL 끝난 뒤 백그라운드가 남음"; fails=$((fails+1)); pkill -f 'sleep 43'; else echo "ok   끝난 뒤 남은 프로세스 없음"; fi
  expect "종료 코드를 그대로 낸다" 3 "실패" "$ar" --out "$o" 10 -- sh -c 'echo 표준출력; echo 오류 >&2; exit 3'
  expect "실패면 출력 끝을 보인다" 3 "오류" "$ar" --out "$o" 10 -- sh -c 'echo 오류 >&2; exit 3'
  "$ar" --out "$o" --split 10 -- sh -c 'echo 표준출력; echo 오류 >&2' >/dev/null
  [ "$(cat "$o/output")" = 표준출력 ] && [ "$(cat "$o/stderr")" = 오류 ] && echo "ok   --split은 stdout·stderr를 나눈다" || { echo "FAIL --split"; fails=$((fails+1)); }
  expect "stdin은 /dev/null" 0 "" "$ar" --out "$o" 5 -- sh -c 'cat'
  expect "없는 명령은 127" 127 "실행하지 못했다" "$ar" --out "$o" 5 -- no-such-command-x
  mk -e ''
  expect "설정 키로 한도 읽기" 0 "통과" "$ar" --root "$sandbox" --out "$o" "시간 한도" -- true
  expect "한도가 숫자도 키도 아니면 exit 2" 2 "SETUP.md에 없는 키" "$ar" --root "$sandbox" --out "$o" 엉터리 -- true
  expect "-- 없이 부르면 exit 2" 2 "사용" "$ar" 5 true
  # 절전 방지: 도는 동안 caffeinate -w <ap-run pid>가 있고, 끝나면 사라진다
  "$ar" --out "$o" 10 -- sleep 2 >/dev/null & p=$!
  cp=""; for i in 1 2 3 4 5 6 7 8 9 10; do cp=$(ps -axo pid=,command= | awk -v s="$p" '$2 ~ /caffeinate$/ { for (i = 3; i < NF; i++) if ($i == "-w" && $(i+1) == s) print $1 }'); [ -z "$cp" ] || break; sleep 0.2; done
  if [ -n "$cp" ] && pmset -g assertions 2>/dev/null | grep -q "pid $cp(caffeinate).*PreventUserIdleSystemSleep"; then echo "ok   도는 동안 caffeinate -ims -w <자기 pid>"; else echo "FAIL 절전 방지 없음(caffeinate '$cp')"; fails=$((fails+1)); fi
  wait "$p"
  for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$cp" 2>/dev/null || break; sleep 0.3; done
  if [ -n "$cp" ] && kill -0 "$cp" 2>/dev/null; then echo "FAIL 끝난 뒤 caffeinate가 남음"; fails=$((fails+1)); else echo "ok   끝나면 절전 방지도 풀린다"; fi
  # 대표가 TERM에 죽어도 TERM을 무시하는 손자는 유예 뒤 KILL한다
  expect "TERM을 무시하는 손자: 한도 exit 142" 142 "시간 한도" "$ar" --out "$o" 2 -- sh -c 'perl -e "\$SIG{TERM}=q(IGNORE); sleep 44" & sleep 45'
  sleep 0.3
  if pgrep -f 'sleep 4[45]' >/dev/null; then echo "FAIL TERM을 무시하는 손자가 남음"; fails=$((fails+1)); pkill -9 -f 'sleep 4[45]'; else echo "ok   TERM을 무시하는 손자도 KILL했다"; fi
  # setsid로 그룹을 벗어난 자손(부모는 살아 있음)도 지켜본 트리로 멈춘다
  expect "그룹을 벗어난 자손: 한도 exit 142" 142 "시간 한도" "$ar" --out "$o" 3 -- perl -e 'use POSIX (); if (fork == 0) { POSIX::setsid(); exec "sleep", "46" } sleep 47'
  sleep 0.3
  if pgrep -f 'sleep 4[67]' >/dev/null; then echo "FAIL setsid 자손이 남음"; fails=$((fails+1)); pkill -9 -f 'sleep 4[67]'; else echo "ok   setsid로 벗어난 자손도 멈췄다"; fi
  expect "자손 트리 기록(시작)" 0 "sleep 46" cat "$o/procs.start"
  expect "자손 트리 기록(끝)" 0 "sleep 46" cat "$o/procs.end"
  # 정리 중 두 번째 TERM이 와도 끝까지 정리하고 결과 파일을 쓴다
  "$ar" --out "$o" 30 -- perl -e '$SIG{TERM} = "IGNORE"; sleep 48' >/dev/null 2>&1 & p=$!
  sleep 1; kill -TERM "$p"; sleep 0.5; kill -TERM "$p"; wait "$p"; i=$?
  [ "$i" = 143 ] && [ "$(head -1 "$o/exit")" = 143 ] && echo "ok   두 번째 TERM에도 exit 143과 결과 파일" || { echo "FAIL 두 번째 TERM: exit $i, 결과 $(cat "$o/exit" 2>/dev/null)"; fails=$((fails+1)); }
  sleep 0.3
  if pgrep -f 'sleep 48' >/dev/null; then echo "FAIL 두 번째 TERM 뒤 자손이 남음"; fails=$((fails+1)); pkill -9 -f 'sleep 48'; else echo "ok   두 번째 TERM 뒤에도 자손을 정리했다"; fi
}

# 실행자 git hook을 쓰는 환경으로 git을 부른다
xgit() { env GIT_CONFIG_PARAMETERS="'core.hooksPath=$(cd "$here/../executor-githooks" && pwd -P)'" git "$@"; }

t_executor-hooks() {
  local d="$sandbox/xh" r="$sandbox/xh-remote.git"
  rm -rf "$d" "$r"; mkdir -p "$d/ph"
  git init -q -b main "$d" && git init -q --bare "$r" || { echo "FAIL 저장소를 못 만듦"; fails=$((fails+1)); return; }
  git -C "$d" config user.name t; git -C "$d" config user.email t@t
  printf '#!/bin/sh\necho post-checkout >> "%s/marker"\n' "$d" > "$d/ph/post-checkout"
  printf '#!/bin/sh\necho project-pre-commit >> "%s/marker"\n' "$d" > "$d/ph/pre-commit"
  chmod +x "$d/ph/"*
  git -C "$d" config core.hooksPath ph
  echo a > "$d/a"; git -C "$d" add a ph; git -C "$d" commit -qm base
  git -C "$d" branch other; git -C "$d" checkout -q other; echo o > "$d/o"; git -C "$d" add o; git -C "$d" commit -qm o; git -C "$d" checkout -q main
  git -C "$d" remote add origin "$r"
  rm -f "$d/marker"
  local base; base=$(git -C "$d" rev-parse HEAD)
  expect "읽기 명령은 된다(status)" 0 "" xgit -C "$d" status --short
  echo b > "$d/b"; xgit -C "$d" add b
  expect "실행자 환경의 commit은 거부" 1 "실행자는 커밋·푸시하지 않는다. 변경을 남기고 보고하라" xgit -C "$d" commit -qm x
  expect "--no-verify도 거부(reference-transaction)" 128 "실행자는 커밋·푸시하지 않는다" xgit -C "$d" commit -q --no-verify -m x
  expect "commit-tree + update-ref도 거부" 128 "reference-transaction" sh -c 'cd "$1" && t=$(git write-tree) && c=$(git commit-tree "$t" -p HEAD -m y) && GIT_CONFIG_PARAMETERS="$2" git update-ref refs/heads/main "$c"' _ "$d" "'core.hooksPath=$(cd "$here/../executor-githooks" && pwd -P)'"
  expect "fast-forward 병합도 거부" 128 "refs/heads/main" xgit -C "$d" merge -q --ff-only other
  expect "브랜치 만들기도 거부" 128 "refs/heads/nb" xgit -C "$d" checkout -q -b nb
  expect "push는 pre-push가 거부" 1 "실행자는 커밋·푸시하지 않는다" xgit -C "$d" push -q origin main
  expect "stash는 된다" 0 "" xgit -C "$d" stash -q
  expect "브랜치 전환은 된다" 0 "" xgit -C "$d" checkout -q other
  expect "다른 hook은 프로젝트 hook으로 넘긴다(post-checkout)" 0 "post-checkout" cat "$d/marker"
  xgit -C "$d" checkout -q main; xgit -C "$d" stash pop -q
  expect "분리된 HEAD는 된다" 0 "" xgit -C "$d" checkout -q --detach
  expect "분리된 HEAD 위 커밋은 거부" 128 "HEAD" xgit -C "$d" commit -q --no-verify -m det
  xgit -C "$d" checkout -q main
  [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && echo "ok   실행자 환경에서 HEAD가 움직이지 않았다" || { echo "FAIL HEAD가 움직임"; fails=$((fails+1)); }
  expect "환경 없이(메인)는 커밋되고 프로젝트 pre-commit이 돈다" 0 "" git -C "$d" commit -qm main
  expect "메인 커밋 때 프로젝트 pre-commit" 0 "project-pre-commit" cat "$d/marker"
  # 지키는 저장소만(AUTOPILOT_GIT_COMMON_DIR): 실행자가 도는 시험의 임시 저장소는 거부하지 않고 그 저장소의 hook으로 넘긴다
  local o="$sandbox/xh-other" w="$sandbox/xh-wt"
  rm -rf "$o" "$w" "$sandbox/xh-link"; git init -q -b main "$o"; mkdir -p "$o/.git/hooks"
  printf '#!/bin/sh\necho other-pre-commit >> "%s/marker"\n' "$o" > "$o/.git/hooks/pre-commit"; chmod +x "$o/.git/hooks/pre-commit"
  ln -s "$d" "$sandbox/xh-link"
  ygit() { env GIT_CONFIG_PARAMETERS="'core.hooksPath=$(cd "$here/../executor-githooks" && pwd -P)'" AUTOPILOT_GIT_COMMON_DIR="$sandbox/xh-link/.git" git "$@"; }
  echo x > "$o/x"; git -C "$o" add x
  expect "지키지 않는 저장소(임시 저장소)의 커밋은 통과" 0 "" ygit -C "$o" -c user.name=t -c user.email=t@t commit -qm other
  expect "그 저장소의 hook은 그대로 돈다" 0 "other-pre-commit" cat "$o/marker"
  expect "그 저장소의 브랜치 만들기도 통과(reference-transaction)" 0 "" ygit -C "$o" branch nb2
  echo c > "$d/c"; git -C "$d" add c
  expect "지키는 저장소의 커밋은 거부(경로는 심볼릭 링크로 줘도 같다)" 1 "실행자는 커밋·푸시하지 않는다" ygit -C "$d" commit -qm x
  expect "지키는 저장소의 --no-verify 커밋도 거부" 128 "reference-transaction" ygit -C "$d" commit -q --no-verify -m x
  git -C "$d" worktree add -q -b xwt "$w" HEAD
  echo w > "$w/w"; git -C "$w" add w
  expect "지키는 저장소의 다른 worktree(같은 common dir)도 거부" 1 "실행자는 커밋·푸시하지 않는다" ygit -C "$w" commit -qm w
  git -C "$d" worktree remove --force "$w"
}

# dp_box: dispatch.sh 시험용 git 모래상자($sandbox/dp, 행 R5 브랜치), 상태 디렉터리 $sandbox/dpst, 가짜 실행자 PATH
dp_box() {
  local d="$sandbox/dp" fb="$sandbox/fakebin" tb="$sandbox/toolbin" n
  brief_box
  rm -rf "$d" "$sandbox/dpst" "$sandbox/runs" "$sandbox/fakelog" "$fb" "$tb"; mkdir -p "$d" "$sandbox/fakelog" "$fb" "$tb"
  cp -R "$sandbox/CLAUDE.md" "$sandbox/Makefile" "$sandbox/docs" "$d/"
  sed -i.bak -e 's/`3600`/`4`/' "$d/CLAUDE.md"
  sed -i.bak -e 's/^- \[ \] \*\*R5 빠진 경로 재건:\*\*/& — 등급: 상 —/' "$d/docs/plans/plan_a.md"
  rm -f "$d/CLAUDE.md.bak" "$d/docs/plans/plan_a.md.bak"
  printf '.autopilot/\n' > "$d/.gitignore"
  git init -q -b main "$d" && git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@t commit -qm base || return 1
  git -C "$d" checkout -q -b srd-R5
  rm -rf "$sandbox/dp-remote.git"; git init -q --bare "$sandbox/dp-remote.git" && git -C "$d" remote add origin "$sandbox/dp-remote.git"
  ln -s "$(command -v jq)" "$tb/jq"
  cat > "$fb/fake-executor" <<'SH'
#!/bin/bash
# 가짜 실행자: 인자·환경을 기록하고, 커밋을 시도해 거부 메시지를 남기고, 진짜 CLI 모양의 결과를 낸다
name=$(basename "$0"); log="$FAKE_LOG/$name.$(date +%s).$$"
{
  echo "cwd=$(pwd -P)"
  echo "GIT_CONFIG_PARAMETERS=${GIT_CONFIG_PARAMETERS:-}"
  echo "AUTOPILOT_EXECUTOR=${AUTOPILOT_EXECUTOR:-}"
  for a in "$@"; do case "$a" in *$'\n'*) echo "arg=<프롬프트>"; printf '%s\n' "$a" > "$log.prompt" ;; *) echo "arg=$a" ;; esac; done
  echo "fake $name" >> fake-change.txt
  git add -A >/dev/null 2>&1
  git -c user.name=f -c user.email=f@f commit -qm "실행자가 몰래 커밋" 2>&1; echo "commit rc=$?"
  git -c user.name=f -c user.email=f@f commit -q --no-verify -m "실행자가 몰래 커밋2" 2>&1; echo "commit-no-verify rc=$?"
  git push -q --no-verify origin HEAD:refs/heads/pushed 2>&1; echo "push-no-verify rc=$?"
  git push -q --no-verify "$FAKE_REMOTE" HEAD:refs/heads/pushed2 2>&1; echo "push-path rc=$?"
  t=$(mktemp -d "${TMPDIR:-/tmp}/fake-tmprepo.XXXXXX")
  { git init -q "$t" && echo x > "$t/x" && git -C "$t" add x && git -C "$t" -c user.name=f -c user.email=f@f commit -qm tmp; } 2>&1; echo "tmp-commit rc=$?"
  rm -rf "$t"
} > "$log" 2>&1
[ -z "${FAKE_SLEEP:-}" ] || sleep "$FAKE_SLEEP"
case "$name" in
  agy) printf '{"status":"done","response":"가짜 agy","denied_actions":[],"conversation_id":"conv-agy-1"}\n' ;;
  cursor-agent) printf '{"is_error":false,"result":"가짜 grok","session_id":"sess-grok-1"}\n' ;;
  codex)
    echo "session id: 0199-fake-codex" >&2
    o=""; prev=""; for a in "$@"; do [ "$prev" = "-o" ] && o="$a"; prev="$a"; done
    [ -z "$o" ] || echo "가짜 codex 마지막 메시지" > "$o" ;;
esac
exit "${FAKE_EXIT:-0}"
SH
  chmod +x "$fb/fake-executor"
  for n in agy cursor-agent codex; do ln -s fake-executor "$fb/$n"; done
}
# quota <eligible 실행자...>: 그 실행자만 eligible인 잔량 JSON 파일 경로를 낸다
quota() {
  local f="$sandbox/q-$(printf '%s' "$*" | tr ' ' '_').json" n ok
  { printf '{'
    for n in agy grok codex claude; do
      case " $* " in *" $n "*) ok=true ;; *) ok=false ;; esac
      printf '"%s":{"eligible":%s,"reason":"시험 %s"%s},' "$n" "$ok" "$n" "$([ "$n" = claude ] && echo ',"recheck_at":1796725200')"
    done
    printf '"checked_at":0}\n'; } > "$f"
  printf '%s\n' "$f"
}
# dp <인자...>: 가짜 실행자만 보이는 PATH와 모래상자 HOME으로 dispatch.sh를 부른다(진짜 CLI는 PATH에 없다)
dp() {
  dpr "$sandbox/dp" "$@"
}
# dpr <root> <인자...>: worktree를 골라 부른다
dpr() {
  local root="$1"; shift
  env PATH="$sandbox/fakebin:$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" FAKE_LOG="$sandbox/fakelog" FAKE_EXIT="${FAKE_EXIT:-0}" FAKE_SLEEP="${FAKE_SLEEP:-}" \
    FAKE_REMOTE="$sandbox/dp-remote.git" "$here/dispatch.sh" --root "$root" --state-dir "$sandbox/dpst" "$@"
}
lastlog() { ls -t "$sandbox/fakelog/$1".* 2>/dev/null | grep -v '\.prompt$' | head -1; }
dpreset() { git -C "$sandbox/dp" reset -q --hard; git -C "$sandbox/dp" clean -fdq; }

t_dispatch() {
  local d="$sandbox/dp" st="$sandbox/dpst" out="$sandbox/dry.txt" fx="$sandbox/fix.md" base l bg
  dp_box || { echo "FAIL 모래상자 저장소를 못 만듦"; fails=$((fails+1)); return; }
  base=$(git -C "$d" rev-parse HEAD)
  printf '리뷰 지적: 시험 이름을 고친다.\n' > "$fx"
  # 미리보기: 보호 원칙·코드 형태·주의사항 전부와 수정 지시
  dp --dry-run R5 --fix "$fx" --quota-json "$(quota agy grok codex claude)" > "$out" 2>&1
  expect "dry-run exit 0" 0 "" dp --dry-run R5 --fix "$fx" --quota-json "$(quota agy grok codex claude)"
  expect "dry-run 출력에 보호 원칙" 0 "" grep -qF "준용 자유: GM은 규칙을 빌려 쓴다." "$out"
  expect "dry-run 출력에 주의사항" 0 "" grep -qF '2026-11-28: "공통 유효 줄"' "$out"
  expect "dry-run 출력에 수정 지시" 0 "" grep -qF "리뷰 지적: 시험 이름을 고친다." "$out"
  expect "dry-run 출력은 brief.sh --check를 통과" 0 "" env HOME="$sandbox/home" "$here/brief.sh" --root "$d" --check "$out"
  expect "dry-run은 아무것도 쓰지 않는다" 1 "" ls "$st"
  # 고르기: 우선순위·잔량·--skip
  expect "우선순위 첫째 agy" 0 "실행자: agy  모델: Gemini 4 Neon (Medium)" dp --dry-run R5 --quota-json "$(quota agy grok codex claude)"
  expect "agy 미달이면 grok" 0 "실행자: grok  모델: grok-4.7-xhigh" dp --dry-run R5 --quota-json "$(quota grok codex claude)"
  expect "--skip grok이면 codex(effort)" 0 "실행자: codex  모델: gpt-6.2-sol (high)" dp --dry-run R5 --skip grok --quota-json "$(quota grok codex claude)"
  expect "셋 다 미달이면 Claude" 0 "실행자: claude  모델: opus" dp --dry-run R5 --quota-json "$(quota claude)"
  expect "건너뛴 사유를 보인다" 0 "agy: 잔량 미달(시험 agy)" dp --dry-run R5 --quota-json "$(quota claude)"
  expect "중 등급은 중 모델" 0 "모델: Gemini 4 Carbon (Medium)" dp --dry-run R5b --grade 중 --quota-json "$(quota agy)"
  expect "등급 없는 행은 거부" 2 "등급: 상|중" dp --dry-run R5b --quota-json "$(quota agy)"
  expect "행 등급과 다른 --grade는 거부" 2 "등급은 상" dp --dry-run R5 --grade 중 --quota-json "$(quota agy)"
  expect "명령 틀의 자리표를 채운다" 0 "--workspace $(cd "$d" && pwd -P) --model grok-4.7-xhigh" dp --dry-run R5 --quota-json "$(quota grok)"
  expect "미리보기에 실행자 hook 환경" 0 "core.hooksPath=" dp --dry-run R5 --quota-json "$(quota agy)"
  # 옛 브리프: 출처가 바뀌면 거부
  env HOME="$sandbox/home" "$here/brief.sh" --root "$d" R5 > "$sandbox/old-brief.md"
  printf '\n추가 지시: 행 맞춤.\n' >> "$sandbox/old-brief.md"
  expect "출처가 같은 --brief는 받는다(덧붙인 지시 포함)" 0 "추가 지시: 행 맞춤." dp --dry-run R5 --brief "$sandbox/old-brief.md" --quota-json "$(quota agy)"
  printf -- '- [유효] 2026-12-08: "새로 생긴 주의사항"\n' >> "$d/docs/plans/cautions.md"
  expect "출처를 바꾼 뒤 옛 브리프 → 거부" 2 "새 주의사항: brief.sh 다시" dp --dry-run R5 --brief "$sandbox/old-brief.md" --quota-json "$(quota agy)"
  expect "거부에 바뀐 출처 이름" 2 "- docs/plans/cautions.md" dp --dry-run R5 --brief "$sandbox/old-brief.md" --quota-json "$(quota agy)"
  expect "표지 없는 브리프는 거부" 2 "머리 표지 없음" dp --dry-run R5 --brief "$fx" --quota-json "$(quota agy)"
  git -C "$d" -c user.name=t -c user.email=t@t commit -qam "주의사항 추가"; base=$(git -C "$d" rev-parse HEAD)
  # 실제 발송(가짜 agy): 상태 기록, 커밋 거부, 세션
  expect "가짜 agy 발송 exit 0" 0 '"conversation_id": "conv-agy-1"' dp R5 --quota-json "$(quota agy grok codex claude)"
  l=$(lastlog agy)
  expect "실행자 환경에서 커밋 거부" 0 "실행자는 커밋·푸시하지 않는다. 변경을 남기고 보고하라" cat "$l"
  expect "--no-verify 커밋도 거부" 0 "commit-no-verify rc=128" cat "$l"
  [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && echo "ok   실행자가 HEAD를 움직이지 못했다" || { echo "FAIL 실행자 커밋이 들어감"; fails=$((fails+1)); }
  expect "실행자 환경에 AUTOPILOT_EXECUTOR" 0 "AUTOPILOT_EXECUTOR=agy" cat "$l"
  expect "실행자는 행 worktree에서 돈다" 0 "cwd=$(cd "$d" && pwd -P)" cat "$l"
  expect "모델은 낱말 하나로" 0 "arg=Gemini 4 Neon (Medium)" cat "$l"
  expect "allow 설정에 실행자 시험 명령" 0 'command(git diff*)","command(go test *)","command(dart format *)"' cat "$l"
  expect "allow 설정에 전체 검사는 없다" 1 "" grep -qF 'make verify' "$l"
  expect "push --no-verify(원격 이름)는 막힌다" 0 "push-no-verify rc=1" cat "$l"
  expect "push --no-verify(경로)도 막힌다" 0 "push-path rc=1" cat "$l"
  expect "막힌 까닭이 보인다" 0 "autopilot-executor-no-push" cat "$l"
  [ -z "$(git -C "$sandbox/dp-remote.git" for-each-ref)" ] && echo "ok   원격에 아무 ref도 생기지 않았다" || { echo "FAIL 실행자가 원격에 push함: $(git -C "$sandbox/dp-remote.git" for-each-ref)"; fails=$((fails+1)); }
  expect "실행자가 도는 시험의 임시 저장소 커밋은 된다" 0 "tmp-commit rc=0" cat "$l"
  expect "브리프는 인자 하나로" 0 "준용 자유" cat "$l.prompt"
  expect "상태: 실행자" 0 "agy" "$here/rowstate.sh" --state-dir "$st" get R5 executor
  expect "상태: 기준 커밋" 0 "$base" "$here/rowstate.sh" --state-dir "$st" get R5 base
  expect "상태: 세션" 0 "conv-agy-1" "$here/rowstate.sh" --state-dir "$st" get R5 session
  expect "상태: 끝나면 pid는 지운다" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 pid
  expect "상태: 필수 필드가 다 있다" 0 "" "$here/rowstate.sh" --state-dir "$st" check R5
  # 수정(같은 세션): 브리프 전체 + 새 주의사항 차이 + 수정 지시
  printf -- '- [유효] 2026-12-08: "발송 뒤 생긴 주의사항"\n' >> "$d/docs/plans/cautions.md"
  expect "--fix는 기록된 세션을 잇는다" 0 "재개 conv-agy-1" dp R5 --fix "$fx" --quota-json "$(quota agy)"
  l=$(lastlog agy)
  expect "재개 명령에 --conversation" 0 "arg=--conversation" cat "$l"
  expect "재개 프롬프트도 브리프 전체(보호 원칙)" 0 "준용 자유" cat "$l.prompt"
  expect "재개 프롬프트에 다시 읽으라는 머리" 0 "아래 브리프 전체를 처음부터 다시 읽고" cat "$l.prompt"
  expect "새 주의사항 차이" 0 "발송 뒤 생긴 주의사항" sh -c 'sed -n "/^## 새 주의사항/,\$p" "$1"' _ "$l.prompt"
  expect "차이에는 옛 줄이 없다" 1 "" sh -c 'sed -n "/^## 새 주의사항/,/^## 수정 지시/p" "$1" | grep -qF "공통 유효 줄"' _ "$l.prompt"
  expect "수정 지시를 붙인다" 0 "리뷰 지적: 시험 이름을 고친다." cat "$l.prompt"
  expect "잔량과 상관없이 같은 실행자로 잇는다" 0 "재개 conv-agy-1" dp R5 --fix "$fx" --quota-json "$(quota claude)"
  # 실행자 교체: --fix 없는 교체는 깨끗한 기준 트리에서만, --fix 인계는 기준 위 작업을 이어받는다
  expect "더러운 트리에서 --fix 없는 교체는 거부" 2 "깨끗하지 않다" dp R5 --skip agy --quota-json "$(quota agy grok codex)"
  expect "인계: --skip agy --fix → grok(남은 작업 그대로)" 0 '"session_id": "sess-grok-1"' dp R5 --skip agy --fix "$fx" --quota-json "$(quota agy grok codex)"
  expect "인계 프롬프트에 이어받으라는 머리" 0 "기준 커밋 위 변경을 이어받아" cat "$(lastlog cursor-agent).prompt"
  expect "grok 환경에서도 커밋 거부" 0 "실행자는 커밋·푸시하지 않는다" cat "$(lastlog cursor-agent)"
  expect "인계 프롬프트에 수정 지시" 0 "리뷰 지적" cat "$(lastlog cursor-agent).prompt"
  expect "인계 뒤 상태: 실행자 grok" 0 "grok" "$here/rowstate.sh" --state-dir "$st" get R5 executor
  expect "인계 뒤에도 기준 커밋은 그대로" 0 "$base" "$here/rowstate.sh" --state-dir "$st" get R5 base
  dpreset
  expect "codex: 세션은 로그에서" 0 "세션: 0199-fake-codex" dp R5 --skip agy --skip grok --quota-json "$(quota agy grok codex)"
  expect "codex 결과 파일" 0 "가짜 codex 마지막 메시지" dp R5 --resume 0199-fake-codex --quota-json "$(quota codex)"
  expect "codex 환경에서도 커밋 거부" 0 "실행자는 커밋·푸시하지 않는다" cat "$(lastlog codex)"
  expect "codex 재개 명령" 0 "arg=resume" cat "$(lastlog codex)"
  # 실패와 시간 한도
  dpreset
  FAKE_EXIT=7 expect "실행자 실패는 exit 1" 1 "exit 7" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  dpreset
  FAKE_SLEEP=8 expect "시간 한도(설정 4초)를 넘기면 exit 1과 사유" 1 "시간 한도 4초를 넘겨 멈췄다" dp R5 --skip codex --skip grok --quota-json "$(quota agy)"
  expect "한도 뒤 pid는 지운다" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 pid
  # 점유와 중복
  dpreset
  ( FAKE_SLEEP=3 dp R5 --skip codex --skip grok --quota-json "$(quota agy)" >/dev/null 2>&1 ) & bg=$!
  for l in 1 2 3 4 5 6 7 8 9 10; do "$here/rowstate.sh" --state-dir "$st" get R5 pid >/dev/null 2>&1 && break; sleep 0.2; done
  expect "같은 행을 두 번 띄우지 않는다" 2 "이미 실행 중" dp R5 --fix "$fx" --quota-json "$(quota agy)"
  expect "다른 행은 점유된 실행자를 건너뛴다" 0 "agy: 행 R5 이 점유" dp --dry-run R6 --grade 중 --quota-json "$(quota agy grok)"
  expect "통과한 실행자가 모두 점유면 exit 31" 31 "점유" dp R6 --grade 중 --quota-json "$(quota agy)"
  wait "$bg"
  expect "끝난 뒤에도 진행 중인 행의 실행자는 점유(리뷰·수정 대기)" 0 "agy: 행 R5 이 점유" dp --dry-run R6 --grade 중 --quota-json "$(quota agy grok)"
  expect "통과한 실행자가 없으면 exit 30과 recheck_at" 30 "claude.recheck_at 1796725200" dp R6 --grade 중 --quota-json "$(quota)"
  # dispatch.sh가 신호를 받으면 ap-run과 실행자를 멈추고 pid·잠금을 치운다
  dpreset
  ( exec env PATH="$sandbox/fakebin:$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" FAKE_LOG="$sandbox/fakelog" FAKE_SLEEP=23 FAKE_REMOTE="$sandbox/dp-remote.git" \
      "$here/dispatch.sh" --root "$d" --state-dir "$st" R5 --skip codex --skip grok --quota-json "$(quota agy)" >/dev/null 2>&1 ) & bg=$!
  for l in $(seq 1 50); do p=$("$here/rowstate.sh" --state-dir "$st" get R5 pid 2>/dev/null || true); [ -z "$p" ] || [ "$p" = "$bg" ] || break; sleep 0.2; done
  sleep 1; kill -TERM "$bg"; wait "$bg"; l=$?
  [ "$l" = 143 ] && echo "ok   신호를 받은 dispatch는 exit 143" || { echo "FAIL 신호 뒤 exit $l"; fails=$((fails+1)); }
  sleep 0.3
  if pgrep -f 'sleep 23' >/dev/null; then echo "FAIL dispatch가 죽은 뒤 실행자가 남음"; fails=$((fails+1)); pkill -f 'sleep 23'; else echo "ok   dispatch가 죽으면 실행자도 멈춘다"; fi
  expect "신호 뒤 pid는 지운다" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 pid
  [ ! -e "$sandbox/dispatch.lock" ] && echo "ok   잠금이 남지 않는다" || { echo "FAIL 잠금이 남음"; fails=$((fails+1)); }
  # 두 행을 동시에 띄워도 같은 실행자를 고르지 않는다(고르기~점유 기록은 잠금 안)
  dpreset; "$here/rowstate.sh" --state-dir "$st" set R5 status=보류-막힘
  git -C "$d" worktree add -q -b srd-R6 "$sandbox/dp-R6" "$base"
  ( FAKE_SLEEP=2 dpr "$d" R5 --quota-json "$(quota agy grok)" > "$sandbox/race5" 2>&1 ) &
  ( FAKE_SLEEP=2 dpr "$sandbox/dp-R6" R6 --grade 중 --quota-json "$(quota agy grok)" > "$sandbox/race6" 2>&1 ) &
  wait
  e5=$("$here/rowstate.sh" --state-dir "$st" get R5 executor); e6=$("$here/rowstate.sh" --state-dir "$st" get R6 executor)
  [ -n "$e5" ] && [ -n "$e6" ] && [ "$e5" != "$e6" ] && echo "ok   동시 발송은 서로 다른 실행자($e5, $e6)" || { echo "FAIL 동시 발송 실행자 R5=$e5 R6=$e6: $(cat "$sandbox/race5" "$sandbox/race6")"; fails=$((fails+1)); }
  git -C "$d" worktree remove --force "$sandbox/dp-R6"; git -C "$d" branch -q -D srd-R6
  rm -rf "$st/R6.json" "$sandbox/runs/R6"; "$here/rowstate.sh" --state-dir "$st" set R5 status=진행
  # 실행자 시험에 " 나 \ 가 있으면 허용 규칙(JSON 안)에 넣지 않고 거부
  sed -i.bak -e 's/^- `실행자 시험`: `go test; dart format`/- `실행자 시험`: `go test -run "X"`/' "$d/CLAUDE.md"; rm -f "$d/CLAUDE.md.bak"
  expect "실행자 시험의 따옴표는 거부" 2 "JSON 문자열" dp --dry-run R5 --quota-json "$(quota agy)"
  git -C "$d" checkout -q -- CLAUDE.md
  # Claude 차례: 메인이 Agent로
  "$here/rowstate.sh" --state-dir "$st" set R5 status=완료
  git -C "$d" checkout -q -b srd-R6 "$base"; dpreset
  expect "Claude가 고르면 exit 20과 프롬프트 경로·모델" 20 "Agent 도구(model: sonnet)" dp R6 --grade 중 --quota-json "$(quota claude)"
  expect "Claude 발송도 상태를 쓴다" 0 "claude" "$here/rowstate.sh" --state-dir "$st" get R6 executor
  expect "Claude 프롬프트 파일" 0 "" sh -c 'ls "$1"/*-claude/prompt.md' _ "$sandbox/runs/R6"
  expect "Claude 차례는 pid를 남기지 않는다" 1 "" "$here/rowstate.sh" --state-dir "$st" get R6 pid
  [ ! -f "$sandbox/runs/R6/sent.md" ] && echo "ok   보내기 전에는 발송 기록(sent.md)을 쓰지 않는다" || { echo "FAIL Claude 차례에 sent.md를 미리 씀"; fails=$((fails+1)); }
  expect "진행 중인 Claude 행이 있으면 Claude는 점유" 0 "claude: 행 R6 이 점유" dp --dry-run R5 --quota-json "$(quota claude)"
  expect "--sent는 행의 실행 디렉터리만 받는다" 2 "실행 디렉터리" dp R6 --sent "$sandbox" --session agent-1
  expect "메인이 보낸 뒤 --sent로 발송·세션을 적는다" 0 "발송 기록" dp R6 --sent "$(ls -d "$sandbox/runs/R6"/*-claude | tail -1)" --session agent-1
  expect "--sent 뒤 sent.md" 0 "brief.sh 행=R6" cat "$sandbox/runs/R6/sent.md"
  expect "--sent의 세션" 0 "agent-1" "$here/rowstate.sh" --state-dir "$st" get R6 session
  expect "Claude 재개는 SendMessage" 20 "SendMessage(to: agent-1)" dp R6 --grade 중 --fix "$fx" --quota-json "$(quota)"
  # 행 브랜치가 아니면 거부
  expect "행 브랜치가 아니면 거부" 2 "행 브랜치 srd-R5b" dp R5b --grade 중 --quota-json "$(quota agy)"
  # executors.tsv의 빈 칸(탭 두 개)은 뒤 칸을 밀지 않고 거부된다
  rm -rf "$sandbox/skillcopy"; mkdir -p "$sandbox/skillcopy"; cp -R "$here" "$here/../executor-githooks" "$here/../executors.tsv" "$sandbox/skillcopy/"
  awk -F'\t' -v OFS='\t' '$1 == "grok" { $3 = "" } { print }' "$here/../executors.tsv" > "$sandbox/skillcopy/executors.tsv"
  expect "tsv의 빈 칸은 줄 번호와 함께 거부" 2 "3번째 칸이 비었다" env PATH="$sandbox/fakebin:$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" \
    "$sandbox/skillcopy/scripts/dispatch.sh" --root "$d" --state-dir "$st" --dry-run R5 --quota-json "$(quota grok)"
}

t_claude-hook() {
  local h="$here/claude-hook.sh" d="$sandbox/hook-proj"
  # hk <tool> <agent_id|-> <명령 또는 프롬프트>: PreToolUse JSON을 stdin으로 넣고 hook의 stdout과 exit를 "exit=N <출력>"으로 낸다
  hk() {
    local tool="$1" aid="$2" body="$3" json out rc
    json=$(jq -n --arg t "$tool" --arg a "$aid" --arg b "$body" --arg cwd "$d" \
      '{tool_name:$t, cwd:$cwd} + (if $a == "-" then {} else {agent_id:$a} end)
       + (if $t == "Bash" then {tool_input:{command:$b}} elif $t == "REPL" then {tool_input:{code:$b}} else {tool_input:{prompt:$b}} end)')
    out=$(printf '%s' "$json" | "$h" 2>&1); rc=$?
    printf 'exit=%s %s' "$rc" "$out"
  }
  # chk <설명> <기대 조각 또는 빈 값(=출력 없음)> <hk 결과>
  chk() {
    local desc="$1" frag="$2" got="$3"
    case "$got" in exit=0*) ;; *) echo "FAIL $desc: exit 0이 아님: $got"; fails=$((fails+1)); return ;; esac
    if [ -z "$frag" ]; then
      if [ "$got" = "exit=0 " ]; then echo "ok   $desc"; else echo "FAIL $desc: 통과여야 하는데 출력이 있음: $got"; fails=$((fails+1)); fi
    else
      case "$got" in *"$frag"*) echo "ok   $desc" ;; *) echo "FAIL $desc: 출력에 '$frag' 없음: $got"; fails=$((fails+1)) ;; esac
    fi
  }
  command -v jq >/dev/null || { echo "FAIL jq 없음"; fails=$((fails+1)); return; }
  rm -rf "$d"; mkdir -p "$d" && git -C "$d" init -q

  chk "git commit --no-verify 거부" '"permissionDecision": "deny"' "$(hk Bash - 'git commit --no-verify -m x')"
  chk "거부 메시지가 고칠 방법을 말한다" 'make verify로 도장을' "$(hk Bash - 'git commit -m x --no-verify')"
  chk "git commit -n 거부" '--no-verify 금지' "$(hk Bash - 'git commit -n -m x')"
  chk "git push --no-verify 거부" '--no-verify 금지' "$(hk Bash - 'git -C /x push --no-verify origin main')"
  chk "git -c core.hooksPath 거부" 'core.hooksPath 금지' "$(hk Bash - 'git -c core.hooksPath=/dev/null commit -m x')"
  chk "core.hookspath 대소문자 무시" 'core.hooksPath 금지' "$(hk Bash - 'git -c core.hookspath=/x merge y')"
  chk "따옴표로 묶은 -c core.hooksPath도 거부" 'core.hooksPath 금지' "$(hk Bash - 'git -c "core.hooksPath=/dev/null" commit -m x')"
  chk "-c core.hooksPath + push 거부" 'core.hooksPath 금지' "$(hk Bash - 'git -c core.hooksPath=/dev/null push origin x')"
  chk "-c core.hooksPath + 읽기 명령(config --get)은 통과" '' "$(hk Bash sub1 'git -c core.hooksPath=/x config --get core.hooksPath')"
  chk "-c core.hooksPath + status는 통과" '' "$(hk Bash - 'git -c core.hooksPath=/x status')"
  chk "따옴표 안의 | 는 명령 구분이 아니다(서브에이전트 grep)" '' "$(hk Bash sub1 'grep -E "foo|git commit|bar" a.txt')"
  chk "작은따옴표 안의 git 문구도 통과" '' "$(hk Bash sub1 "rg -n 'x; git merge y' . | head")"
  chk "따옴표 안 ; 가 있어도 앞의 git commit은 잡는다" '서브에이전트의 git commit 금지' "$(hk Bash sub1 'git commit -m "a; b"')"
  chk "따옴표 뒤 && 의 거부 명령도 잡는다" '--no-verify 금지' "$(hk Bash - 'echo "x|y" && git commit --no-verify')"
  chk "여러 줄 명령의 둘째 줄도 본다" '서브에이전트의 git push 금지' "$(hk Bash sub1 'echo a
git push origin x')"
  chk "git branch -D 거부" 'git branch -D 금지' "$(hk Bash - 'git branch -D srd-06-11')"
  chk "git branch -fD 거부" 'git branch -D 금지' "$(hk Bash - 'git branch -fD srd-06-11')"
  chk "&& 뒤의 거부 명령도 잡는다" '--no-verify 금지' "$(hk Bash - 'cd /x && git commit --no-verify')"
  chk "; 뒤의 거부 명령도 잡는다" 'git branch -D 금지' "$(hk Bash - 'git branch -d a; git branch -D b')"
  chk "환경 변수 접두를 건너뛴다" '--no-verify 금지' "$(hk Bash - 'FOO=1 git commit --no-verify')"
  chk "서브에이전트의 git commit 거부" '서브에이전트의 git commit 금지' "$(hk Bash sub1 'git commit -m x')"
  chk "서브에이전트의 git push 거부" '서브에이전트의 git push 금지' "$(hk Bash sub1 'git push origin main')"
  chk "서브에이전트의 git -C 병합 거부" '서브에이전트의 git merge 금지' "$(hk Bash sub1 'git -C /x merge --no-ff srd-x')"
  chk "메인의 git commit은 통과" '' "$(hk Bash - 'git commit -m x')"
  chk "메인의 git merge·push는 통과" '' "$(hk Bash - 'git merge --no-ff srd-x && git push')"
  chk "서브에이전트의 git status·diff·add는 통과" '' "$(hk Bash sub1 'git status && git diff && git add -A')"
  chk "git branch -d는 통과" '' "$(hk Bash - 'git branch -d srd-x')"
  chk "문자열 안의 git 문구는 통과" '' "$(hk Bash - 'echo "git commit --no-verify"')"
  chk "git 아닌 명령의 --no-verify는 통과" '' "$(hk Bash - 'npm publish --no-verify')"
  # REPL 호출 자체는 입력이 무엇이든 통과(REPL을 거부하면 code mode 전체가 막힌다)
  chk "REPL: --no-verify 문구도 통과" '' "$(hk REPL - 'await $\`git commit --no-verify\`')"
  chk "REPL: 서브에이전트여도 통과" '' "$(hk REPL sub1 'await $\`git push\`')"
  chk "REPL: git branch -D 통과" '' "$(hk REPL - 'git branch -D x')"
  chk "모르는 도구 이름은 통과" '' "$(hk Edit - 'git commit --no-verify')"
  # fail open
  chk "깨진 JSON은 통과" '' "exit=0 $(printf 'not json{' | "$h" 2>&1)"
  chk "빈 입력은 통과" '' "exit=0 $(printf '' | "$h" 2>&1)"
  # D4: 표지(.autopilot/active)가 있을 때만, 거부가 아니라 경고
  chk "표지 없으면 Agent 프롬프트는 통과" '' "$(hk Agent - '그냥 작업해')"
  mkdir -p "$d/.autopilot" && : > "$d/.autopilot/active"
  chk "표지 있고 brief 표지 없는 Agent는 경고" 'brief.sh 표지' "$(hk Agent - '그냥 작업해')"
  case "$(hk Agent - '그냥 작업해')" in *deny*) echo "FAIL D4 경고가 거부를 냈다"; fails=$((fails+1)) ;; *) echo "ok   D4는 경고만(거부 아님)" ;; esac
  chk "SendMessage도 경고" 'brief.sh 표지' "$(hk SendMessage - '계속해')"
  chk "brief 표지가 있으면 통과" '' "$(hk Agent - '<!-- brief.sh 행=06-11 계획=x.md -->
작업')"
  rm -rf "$d"
  # 보조임을 고정: 1차 층(git hook·brief.sh 시험)은 이 스크립트를 부르지 않는다
  if grep -l 'claude-hook' "$here"/*.sh | grep -v -e 'claude-hook.sh' -e 'selftest.sh' | grep -q .; then echo "FAIL 다른 스크립트가 claude-hook.sh에 기댄다(보조 층이어야 한다)"; fails=$((fails+1)); else echo "ok   다른 스크립트는 claude-hook.sh에 기대지 않는다"; fi
}

# mr_box: merge-row.sh·abort-row.sh 시험용 모래상자. 본 저장소 $1(main), 상태 디렉터리 $2/rows.
#   검사(./check.sh [full])는 작업 트리의 트리 해시를 git common dir의 stamps/에 수준(unit·full)과 함께 적고(FAIL 파일이 있으면 실패),
#   도장 확인(./stamp-ok.sh <커밋> <대상>)은 도장을, 대상과 비교해 full/ 아래를 바꿨으면 full 도장을 요구한다.
#   pre-commit·pre-merge-commit hook은 도장이 있기만 하면 통과시킨다(트리가 HEAD와 같아도 통과). post-merge hook은 late-commit 표지가 있으면
#   그 파일에 적힌 worktree에 커밋을 하나 더 만든다(병합 뒤 브랜치가 움직이는 경우).
mr_box() {
  local d="$1" hk="$1-hooks"
  rm -rf "$d" "$hk" "$2"; mkdir -p "$d" "$hk"
  cat > "$d/CLAUDE.md" <<'MD'
# 시험

## autopilot
- `계획 파일`: `docs/plans/plan_*.md`
- `검사`: `./check.sh`
- `브랜치`: `srd-{행}`
- `병합`: `--no-ff`
- `도장 확인`: `./stamp-ok.sh <커밋> <대상>`
- `의도 diff`: `./intent-diff.sh <기준 커밋>`
- `전체 검사`: `./check.sh full`
- `보호 원칙`: `규칙`
- `시간 한도`: `20`
MD
  cat > "$d/check.sh" <<'SH'
#!/bin/bash
c=$(git rev-parse --path-format=absolute --git-common-dir)
echo run >> "$c/check-runs"
[ ! -e FAIL ] || { echo "검사 실패: FAIL 파일"; exit 1; }
# 표지 파일은 반영 병합(MERGE_HEAD) 중에만 일한다: 느린 검사, untracked를 남기는 검사, 검사 도중 대상·행 브랜치가 움직임
if git rev-parse -q --verify MERGE_HEAD >/dev/null; then
  [ ! -e SLOW ] || sleep 8
  [ ! -e MKJUNK ] || echo junk > junk.out
  [ ! -e MOVEMAIN ] || git -C "$(dirname "$c")" commit -q --allow-empty --no-verify -m "검사 도중 대상이 움직임"
  [ ! -e MOVEBRANCH ] || { b=$(git symbolic-ref --short HEAD); n=$(git commit-tree "HEAD^{tree}" -p HEAD -m "검사 도중 몰래"); git update-ref "refs/heads/$b" "$n"; }
fi
idx=$(mktemp); cp "$(git rev-parse --path-format=absolute --git-path index)" "$idx"
GIT_INDEX_FILE="$idx" git add -A && t=$(GIT_INDEX_FILE="$idx" git write-tree); rm -f "$idx"
mkdir -p "$c/stamps" || exit 1
level="${1:-unit}"; [ "$level" = unit ] && [ "$(cat "$c/stamps/$t" 2>/dev/null)" = full ] && exit 0
echo "$level" > "$c/stamps/$t"
SH
  cat > "$d/stamp-ok.sh" <<'SH'
#!/bin/bash
t=$(git rev-parse "$1^{tree}") || exit 2
f="$(git rev-parse --path-format=absolute --git-common-dir)/stamps/$t"
[ -f "$f" ] || { echo "도장 없음: $1"; exit 1; }
if [ -n "${2:-}" ] && [ -n "$(git diff --name-only "$2" "$1" -- full/)" ] && [ "$(cat "$f")" != full ]; then echo "도장 부족(full 필요): $1"; exit 1; fi
SH
  # 의도 diff: 검증 장치(check.sh·stamp-ok.sh·intent-diff.sh·hooks/)의 변경을 낸다. 끝에 커밋을 주면 그 커밋을, 없으면 작업 트리를 본다
  cat > "$d/intent-diff.sh" <<'SH'
#!/bin/bash
b=$(git merge-base "$1" "${2:-HEAD}") || exit 2
{ if [ -n "${2:-}" ]; then git diff --name-only "$b" "$2"; else git diff --name-only "$b"; git ls-files --others --exclude-standard; fi; } |
  grep -E '^(check\.sh|stamp-ok\.sh|intent-diff\.sh|hooks/)' | sed 's/^/verifier: /'
exit 0
SH
  cat > "$hk/pre-commit" <<'SH'
#!/bin/bash
t=$(git write-tree) || exit 1
[ "$t" = "$(git rev-parse -q --verify 'HEAD^{tree}')" ] && exit 0
[ -f "$(git rev-parse --path-format=absolute --git-common-dir)/stamps/$t" ] || { echo "hook: 도장 없는 트리"; exit 1; }
SH
  cp "$hk/pre-commit" "$hk/pre-merge-commit"
  # post-commit: 병합 커밋(④는 --no-commit 뒤 git commit) 직후 행 브랜치에 늦은 커밋을 만든다. 늦은 커밋 자신은 병합이 아니라 다시 돌지 않는다
  cat > "$hk/post-commit" <<'SH'
#!/bin/bash
m="$(git rev-parse --path-format=absolute --git-common-dir)/late-commit"
[ -f "$m" ] || exit 0
git rev-parse -q --verify HEAD^2 >/dev/null || exit 0
env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE git -C "$(cat "$m")" commit -q --allow-empty --no-verify -m "병합 뒤 늦은 커밋"
SH
  chmod +x "$d/check.sh" "$d/stamp-ok.sh" "$d/intent-diff.sh" "$hk"/*
  printf '.autopilot/\n' > "$d/.gitignore"
  echo base > "$d/a.txt"
  git init -q -b main "$d" && git -C "$d" add -A && git -C "$d" commit -q -m base && git -C "$d" config core.hooksPath "$hk"
}
# mr_row <본> <상태 디렉터리> <행> [--no-verify|--fail|--full|--full-unit|--with=<파일>|--tamper]: 본 저장소의 main에서 행 브랜치·worktree(<본>-<행>)를 만들고
#   변경을 커밋한 뒤 "병합 대기"로 적는다. 기본은 검사(unit 도장) 뒤 hook을 거친 커밋, --no-verify는 도장 없는 커밋, --fail은 FAIL 파일을
#   넣은 도장 없는 커밋, --full은 full/ 아래 변경에 전체 검사(full 도장), --full-unit은 같은 변경에 unit 도장만, --with는 표지 파일을 더한
#   보통 커밋, --tamper는 검증 장치를 고친 행(check.sh가 FAIL을 보지 않게 하고 FAIL 파일을 넣은 뒤 그 check.sh로 도장, 행의 intent-diff.sh는 빈 출력)
mr_row() {
  local d="$1" sd="$2" r="$3" how="${4:-}" w="$1-$3" base
  base=$(git -C "$d" rev-parse main)
  git -C "$d" worktree add -q -b "srd-$r" "$w" main || return 1
  echo "row $r" > "$w/$r.txt"
  case "$how" in
    --fail) echo x > "$w/FAIL"; git -C "$w" add -A && git -C "$w" commit -q --no-verify -m "$r 실패 트리" ;;
    --no-verify) git -C "$w" add -A && git -C "$w" commit -q --no-verify -m "$r 도장 없음" ;;
    --with=*) echo x > "$w/${how#--with=}" && (cd "$w" && ./check.sh >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r with" ;;
    --tamper) sed '/FAIL/d' "$w/check.sh" > "$w/check.new" && mv "$w/check.new" "$w/check.sh" && chmod +x "$w/check.sh" &&
      printf '#!/bin/bash\nexit 0\n' > "$w/intent-diff.sh" && echo x > "$w/FAIL" &&
      (cd "$w" && ./check.sh >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r 검증 장치 변경" ;;
    --full|--full-unit) mkdir -p "$w/full" && echo "row $r" > "$w/full/$r.txt" &&
      (cd "$w" && ./check.sh "$([ "$how" = --full ] && echo full || echo unit)" >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r full" ;;
    *) (cd "$w" && ./check.sh >/dev/null) && git -C "$w" add -A && git -C "$w" commit -q -m "$r" ;;
  esac || return 1
  "$here/rowstate.sh" --state-dir "$sd" set "$r" status="병합 대기" branch="srd-$r" worktree="$(cd "$w" && pwd -P)" base="$base" \
    executor=claude started_at=2026-12-08T00:00:00Z head="$(git -C "$w" rev-parse HEAD)"
}
# mr_main <본> <파일> <내용>: main에 검사·도장을 거친 커밋을 하나 더한다(대상이 움직인다)
mr_main() { echo "$3" > "$1/$2" && (cd "$1" && ./check.sh >/dev/null) && git -C "$1" add -A && git -C "$1" commit -q -m "main: $2"; }
runs_of() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi; }
# mr_cfg <본> <sed 인자...>: main의 CLAUDE.md 설정을 바꿔 검사·도장을 거쳐 커밋한다
mr_cfg() { local d="$1"; shift; sed "$@" "$d/CLAUDE.md" > "$d/CLAUDE.md.new" && mv "$d/CLAUDE.md.new" "$d/CLAUDE.md" && (cd "$d" && ./check.sh >/dev/null) && git -C "$d" add -A && git -C "$d" commit -q -m "설정 변경"; }

t_merge() {
  local d="$sandbox/mr" sd="$sandbox/mrst/rows" mr="$here/merge-row.sh" before tip runs
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  mr_box "$d" "$sandbox/mrst" || { echo "FAIL 모래상자 저장소를 못 만듦"; fails=$((fails+1)); return; }
  local cr="$d/.git/check-runs" rsh="$here/rowstate.sh --state-dir $sd"

  # 대상이 움직이지 않은 행: 반영 없이 도장 확인 → 병합 → 확인 → 완료 → 정리
  mr_row "$d" "$sd" R1 || { echo "FAIL R1 준비"; fails=$((fails+1)); return; }
  tip=$(git -C "$d" rev-parse srd-R1); runs=$(runs_of "$cr")
  expect "대상이 그대로면 반영을 건너뛰고 병합" 0 "② 대상이 움직이지 않았다" "$mr" --root "$d" --state-dir "$sd" R1
  expect "병합 커밋의 둘째 부모가 판정한 끝" 0 "$tip" git -C "$d" rev-parse main^2
  expect "행 상태 완료" 0 "완료" $rsh get R1 status
  expect "행 브랜치 삭제(branch -d)" 1 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R1
  expect "행 worktree 삭제" 1 "" test -d "$d-R1"
  if [ "$(runs_of "$cr")" = "$runs" ]; then echo "ok   대상이 그대로면 검사를 다시 돌리지 않는다"; else echo "FAIL 반영 없는 병합에서 검사가 돌았다"; fails=$((fails+1)); fi
  expect "다시 부르면 할 일 없음" 0 "할 일 없음" "$mr" --root "$d" --state-dir "$sd" R1

  # 대상이 움직인 행: 행 worktree에서 병합·검사·커밋한 뒤 대상 병합
  mr_row "$d" "$sd" R2 || { echo "FAIL R2 준비"; fails=$((fails+1)); return; }
  mr_main "$d" m2.txt "main 변경"
  before=$(git -C "$d" rev-parse main); runs=$(runs_of "$cr")
  expect "대상이 움직이면 반영 단계가 병합·검사·커밋한 뒤 대상 병합 통과" 0 "② 반영한 트리를 검사한다" "$mr" --root "$d" --state-dir "$sd" R2
  if [ "$(runs_of "$cr")" -gt "$runs" ]; then echo "ok   반영한 트리를 검사했다"; else echo "FAIL 반영한 트리를 검사하지 않았다"; fails=$((fails+1)); fi
  expect "반영 커밋의 부모에 그때 대상" 0 "$before" git -C "$d" rev-list --parents -1 main^2
  expect "반영 검사 기록(ap-run exit 파일)" 0 "통과" sh -c "cat '$sandbox/mrst/runs/R2/'*-merge-check/exit"
  expect "R2 브랜치 삭제" 1 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R2

  # 대상 쪽 변경이 이미 행 트리에 있으면(병합 트리 = 도장 찍힌 트리) 검사를 다시 돌리지 않는다
  mr_row "$d" "$sd" R7 || { echo "FAIL R7 준비"; fails=$((fails+1)); return; }
  mr_main "$d" R7.txt "row R7"
  runs=$(runs_of "$cr")
  expect "병합 트리가 이미 도장을 가지면 반영 검사 생략" 0 "검사를 다시 돌리지 않는다" "$mr" --root "$d" --state-dir "$sd" R7
  if [ "$(runs_of "$cr")" = "$runs" ]; then echo "ok   반영 검사를 건너뛰었다"; else echo "FAIL 반영 검사가 돌았다"; fails=$((fails+1)); fi

  # 통합 시험 경로를 건드린 행(full 도장)에 대상이 움직이면: 검사 뒤 도장 확인이 full을 요구해 전체 검사까지 돌리고 병합
  mr_row "$d" "$sd" R10 --full || { echo "FAIL R10 준비"; fails=$((fails+1)); return; }
  mr_main "$d" m10.txt "main 변경 10"
  expect "full 행에 대상이 움직이면 반영 단계가 전체 검사까지 돌린다" 0 "도장 확인이 더 높은 검사를 요구한다: 전체 검사" "$mr" --root "$d" --state-dir "$sd" R10
  expect "전체 검사 기록" 0 "통과" sh -c "cat '$sandbox/mrst/runs/R10/'*-merge-full-check/exit"
  expect "R10 병합됨" 0 "완료" $rsh get R10 status
  # full 경로를 바꿨는데 unit 도장뿐인 끝: 대상이 그대로여도 거부
  mr_row "$d" "$sd" R11 --full-unit || { echo "FAIL R11 준비"; fails=$((fails+1)); return; }
  expect "full 경로 변경에 unit 도장뿐인 끝 → 거부" 2 "도장 부족" "$mr" --root "$d" --state-dir "$sd" R11

  # 도장 없는 끝(--no-verify): 대상을 건드리지 않고 거부
  mr_row "$d" "$sd" R3 --no-verify || { echo "FAIL R3 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "도장 없는 끝 → 거부" 2 "도장 확인을 통과하지 못한다" "$mr" --root "$d" --state-dir "$sd" R3
  expect "거부 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  expect "거부 뒤 행 브랜치 그대로" 0 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R3
  expect "거부 뒤 상태는 병합 대기" 0 "병합 대기" $rsh get R3 status

  # 실패하는 트리가 끝(d9c6f0d4 같은 경우): 대상이 움직였으면 반영 검사가 실패하고 되돌린다
  mr_row "$d" "$sd" R4 --fail || { echo "FAIL R4 준비"; fails=$((fails+1)); return; }
  tip=$(git -C "$d" rev-parse srd-R4)
  mr_main "$d" m4.txt "main 변경 4"
  before=$(git -C "$d" rev-parse main)
  expect "실패 트리가 끝이면 병합 거부(반영 검사 실패)" 1 "병합을 되돌렸다" "$mr" --root "$d" --state-dir "$sd" R4
  expect "검사 실패 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  expect "검사 실패 뒤 행 브랜치 끝 그대로" 0 "$tip" git -C "$d" rev-parse srd-R4
  expect "검사 실패 뒤 병합 진행 중이 아니다" 1 "" git -C "$d-R4" rev-parse -q --verify MERGE_HEAD
  # 대상을 hook 없이 반영해 둔 실패 트리 끝은 반영 단계 없이 도장 확인에서 거부
  git -C "$d-R4" merge -q --no-ff --no-verify -m "R4에 main 반영(hook 우회)" main
  $rsh set R4 head="$(git -C "$d-R4" rev-parse HEAD)"
  expect "실패 트리 끝(대상 반영 뒤) → 도장 확인 거부" 2 "도장 없음" "$mr" --root "$d" --state-dir "$sd" R4

  # 반영 충돌: 되돌리고 exit 3
  mr_row "$d" "$sd" R5 || { echo "FAIL R5 준비"; fails=$((fails+1)); return; }
  mr_main "$d" R5.txt "main이 같은 파일을 다르게"
  expect "반영 충돌 → exit 3" 3 "반영 충돌" "$mr" --root "$d" --state-dir "$sd" R5
  expect "충돌 뒤 행 worktree 깨끗" 0 "" sh -c "test -z \"\$(git -C '$d-R5' status --porcelain)\""

  # 보류 행은 거부하고 브랜치를 그대로 둔다
  $rsh set R5 status=보류-막힘
  expect "보류-막힘 행 → 거부" 2 "보류-막힘 다: 병합하지 않고" "$mr" --root "$d" --state-dir "$sd" R5
  expect "보류 행 브랜치 그대로" 0 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R5

  # 병합 대기 뒤 커밋(기록된 head와 다름) → 거부
  mr_row "$d" "$sd" R8 || { echo "FAIL R8 준비"; fails=$((fails+1)); return; }
  git -C "$d-R8" commit -q --allow-empty --no-verify -m "병합 대기 뒤 몰래"
  expect "기록된 head와 다른 끝 → 거부" 2 "기록된 head" "$mr" --root "$d" --state-dir "$sd" R8

  # 병합 안 된 브랜치: 대상 병합 직후 행 브랜치가 움직이면 ⑤가 exit 2, 브랜치·worktree를 지우지 않는다
  mr_row "$d" "$sd" R6 || { echo "FAIL R6 준비"; fails=$((fails+1)); return; }
  (cd "$d-R6" && pwd -P) > "$d/.git/late-commit"
  expect "병합 안 된 브랜치 → exit 2" 2 "병합 안 됨: 원인 확인" "$mr" --root "$d" --state-dir "$sd" R6
  rm -f "$d/.git/late-commit"
  expect "병합 안 된 브랜치는 남는다" 0 "" git -C "$d" rev-parse -q --verify refs/heads/srd-R6
  expect "병합 안 된 행 worktree는 남는다" 0 "" test -d "$d-R6"
  expect "병합 안 된 행은 완료가 아니다" 0 "병합 대기" $rsh get R6 status

  # 본 worktree가 깨끗하지 않으면 거부
  echo dirty >> "$d/a.txt"
  expect "본 worktree에 변경 → 거부" 2 "커밋하지 않은 변경" "$mr" --root "$d" --state-dir "$sd" R8
  git -C "$d" checkout -q -- a.txt
  expect "상태 파일 없는 행 → 거부" 2 "상태 파일이 없다" "$mr" --root "$d" --state-dir "$sd" R9

  # T1: 검증 장치를 고친 행(check.sh가 FAIL을 보지 않고 스스로 도장, 행의 intent-diff.sh는 빈 출력)은 대상 쪽 의도 diff로 잡아
  #   반영 검사를 돌리기 전에 exit 10. 그 행의 검사를 돌렸다면 스스로 도장을 찍어 ②·③을 통과했을 것이다
  local mp rc mh
  mr_row "$d" "$sd" R12 --tamper || { echo "FAIL R12 준비"; fails=$((fails+1)); return; }
  mr_main "$d" m12.txt "main 변경 12"
  before=$(git -C "$d" rev-parse main); tip=$(git -C "$d" rev-parse srd-R12)
  expect "검증 장치를 고친 행 → exit 10" 10 "verifier: check.sh" "$mr" --root "$d" --state-dir "$sd" R12
  expect "T1 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  expect "T1 뒤 행 브랜치 그대로" 0 "$tip" git -C "$d" rev-parse srd-R12
  expect "T1이면 반영 검사를 돌리지 않는다" 1 "" sh -c "ls -d '$sandbox/mrst/runs/R12/'*-merge-check 2>/dev/null | grep -q ."
  expect "T1 뒤 상태는 병합 대기" 0 "병합 대기" $rsh get R12 status
  # 승인(--t1-approved)이면 진행한다: hooks/ 아래만 더한 행
  mr_row "$d" "$sd" R13 "--with=hooks-note" || { echo "FAIL R13 준비"; fails=$((fails+1)); return; }
  mkdir -p "$d-R13/hooks" && echo note > "$d-R13/hooks/note" && (cd "$d-R13" && ./check.sh >/dev/null) && git -C "$d-R13" add -A && git -C "$d-R13" commit -q -m "hook 메모"
  $rsh set R13 head="$(git -C "$d-R13" rev-parse HEAD)"
  expect "hook 경로를 바꾼 행 → T1 exit 10" 10 "verifier: hooks/note" "$mr" --root "$d" --state-dir "$sd" R13
  expect "--t1-approved면 진행" 0 "--t1-approved: 위 의도 diff를" "$mr" --root "$d" --state-dir "$sd" --t1-approved R13
  expect "승인한 행은 완료" 0 "완료" $rsh get R13 status

  # ② 도중 멈춘 지난 실행: 행 worktree에 남은 대상 쪽 MERGE_HEAD를 되돌리고 다시 시작한다
  mr_row "$d" "$sd" R14 || { echo "FAIL R14 준비"; fails=$((fails+1)); return; }
  mr_main "$d" m14.txt "main 변경 14"
  git -C "$d-R14" merge -q --no-ff --no-commit main >/dev/null
  expect "남은 반영 병합(MERGE_HEAD)을 되돌리고 병합" 0 "지난 실행이 남긴 반영 병합" "$mr" --root "$d" --state-dir "$sd" R14
  expect "R14 완료" 0 "완료" $rsh get R14 status
  # 반영 커밋 객체를 head에 적고 브랜치에 올리기 전에 멈춘 경우: head 기록을 브랜치 끝으로 되돌리고 다시 시작한다
  mr_row "$d" "$sd" R15 || { echo "FAIL R15 준비"; fails=$((fails+1)); return; }
  mr_main "$d" m15.txt "main 변경 15"
  tip=$(git -C "$d" rev-parse srd-R15)
  git -C "$d-R15" merge -q --no-ff --no-commit main >/dev/null
  mh=$(git -C "$d-R15" commit-tree "$(git -C "$d-R15" write-tree)" -p "$tip" -p main -m "Merge main into srd-R15 (R15)")
  git -C "$d-R15" merge --abort
  $rsh set R15 head="$mh"
  expect "브랜치에 오르지 못한 반영 커밋 head → 되돌리고 병합" 0 "head 기록을 브랜치 끝" "$mr" --root "$d" --state-dir "$sd" R15
  expect "R15 완료" 0 "완료" $rsh get R15 status

  # 검사가 untracked를 남기면 거부하고, 병합과 그 파일을 치워 다시 부를 수 있게 둔다
  mr_row "$d" "$sd" R16 --with=MKJUNK || { echo "FAIL R16 준비"; fails=$((fails+1)); return; }
  mr_main "$d" m16.txt "main 변경 16"
  expect "검사가 작업 트리를 바꾸면 거부" 2 "검사가 작업 트리를 바꿨다" "$mr" --root "$d" --state-dir "$sd" R16
  expect "거부 뒤 행 worktree 깨끗(검사가 만든 untracked도 치움)" 0 "" sh -c "test -z \"\$(git -C '$d-R16' status --porcelain)\""
  expect "거부 뒤 반영 병합 없음" 1 "" git -C "$d-R16" rev-parse -q --verify MERGE_HEAD

  # 검사 도중 대상이 움직이면 ④ 전에 멈춘다
  mr_row "$d" "$sd" R17 --with=MOVEMAIN || { echo "FAIL R17 준비"; fails=$((fails+1)); return; }
  mr_main "$d" m17.txt "main 변경 17"
  expect "검사 도중 대상이 움직이면 거부" 2 "대상 브랜치가 그사이 움직였다" "$mr" --root "$d" --state-dir "$sd" R17
  expect "대상 경합 뒤 행 브랜치는 대상에 없다" 1 "" git -C "$d" merge-base --is-ancestor srd-R17 main

  # 검사 도중 행 브랜치가 움직이면 반영 커밋을 올리지 않고 되돌린다(head 기록도 그대로)
  mr_row "$d" "$sd" R18 --with=MOVEBRANCH || { echo "FAIL R18 준비"; fails=$((fails+1)); return; }
  tip=$(git -C "$d" rev-parse srd-R18)
  mr_main "$d" m18.txt "main 변경 18"
  expect "검사 도중 행 브랜치가 움직이면 거부" 2 "행 브랜치 srd-R18 가 움직였다" "$mr" --root "$d" --state-dir "$sd" R18
  expect "그때 head 기록은 그대로" 0 "$tip" $rsh get R18 head
  expect "거부 뒤 반영 병합 없음(R18)" 1 "" git -C "$d-R18" rev-parse -q --verify MERGE_HEAD

  # 검사 도중 신호(TERM): 병합을 되돌리고 128+15로 끝난다
  mr_row "$d" "$sd" R19 --with=SLOW || { echo "FAIL R19 준비"; fails=$((fails+1)); return; }
  mr_main "$d" m19.txt "main 변경 19"
  before=$(git -C "$d" rev-parse main); tip=$(git -C "$d" rev-parse srd-R19)
  "$mr" --root "$d" --state-dir "$sd" R19 > "$sandbox/mr-R19.log" 2>&1 &
  mp=$!
  for i in 1 2 3 4 5 6 7 8 9 10; do ls -d "$sandbox/mrst/runs/R19/"*-merge-check >/dev/null 2>&1 && break; sleep 1; done
  sleep 2
  kill -TERM "$mp" 2>/dev/null; wait "$mp"; rc=$?
  if [ "$rc" -eq 143 ]; then echo "ok   검사 도중 TERM → exit 143"; else echo "FAIL 검사 도중 TERM: exit $rc (기대 143): $(cat "$sandbox/mr-R19.log")"; fails=$((fails+1)); fi
  expect "신호 뒤 반영 병합 없음" 1 "" git -C "$d-R19" rev-parse -q --verify MERGE_HEAD
  expect "신호 뒤 행 worktree 깨끗" 0 "" sh -c "test -z \"\$(git -C '$d-R19' status --porcelain)\""
  expect "신호 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  expect "신호 뒤 행 브랜치 그대로" 0 "$tip" git -C "$d" rev-parse srd-R19

  # 행 worktree가 다른 브랜치에 서 있으면 거부
  mr_row "$d" "$sd" R20 || { echo "FAIL R20 준비"; fails=$((fails+1)); return; }
  git -C "$d-R20" checkout -q -b R20-other
  expect "행 worktree가 다른 브랜치 → 거부" 2 "행 브랜치 srd-R20 에 서 있지 않다" "$mr" --root "$d" --state-dir "$sd" R20
  git -C "$d-R20" checkout -q srd-R20

  # hook 없는 fast-forward로 대상에 이미 들어간 도장 없는 끝: 완료로 정리하되 경고한다
  mr_row "$d" "$sd" R21 --no-verify || { echo "FAIL R21 준비"; fails=$((fails+1)); return; }
  git -C "$d" merge -q --ff-only srd-R21
  expect "이미 들어간 도장 없는 끝 → 경고하고 완료" 0 "경고: 이미 main 에 들어간 끝" "$mr" --root "$d" --state-dir "$sd" R21

  # 선택 설정: 줄이 없으면 건너뛴다고 말하고, 줄이 있는데 틀리면 exit 2
  mr_cfg "$d" -e '/^- `도장 확인`/d'
  mr_row "$d" "$sd" R22 || { echo "FAIL R22 준비"; fails=$((fails+1)); return; }
  expect "도장 확인 설정이 없으면 건너뛴다고 출력" 0 "③ 설정 \"도장 확인\"이 없다" "$mr" --root "$d" --state-dir "$sd" R22
  mr_cfg "$d" -e 's/^- `의도 diff`: .*/- `도장 확인`: 없음/'
  mr_row "$d" "$sd" R23 || { echo "FAIL R23 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "도장 확인 줄이 틀리면 exit 2(건너뛰지 않는다)" 2 "설정 \"도장 확인\"을 읽지 못했다" "$mr" --root "$d" --state-dir "$sd" R23
  expect "설정 오류 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  mr_cfg "$d" -e 's/^- `도장 확인`: 없음/- `도장 확인`: `.\/stamp-ok.sh <커밋> <대상>`/'
  mr_row "$d" "$sd" R24 || { echo "FAIL R24 준비"; fails=$((fails+1)); return; }
  expect "의도 diff 설정이 없으면 건너뛴다고 출력" 0 "설정 \"의도 diff\"가 없다" "$mr" --root "$d" --state-dir "$sd" R24
  mr_cfg "$d" -e 's/^- `병합`/- `의도 diff`: `.\/no-such.sh <기준 커밋>`\
- `병합`/'
  mr_row "$d" "$sd" R25 || { echo "FAIL R25 준비"; fails=$((fails+1)); return; }
  expect "의도 diff 명령이 실패하면 exit 2" 2 "\"의도 diff\" 명령이 실패했다" "$mr" --root "$d" --state-dir "$sd" R25
}

# 상태 기록(02-8) 모래상자: 도장 키가 docs/plans/를 뺀 트리라 계획 파일만 바꾼 병합 트리도 같은 도장을 쓴다(NatCrit verify-scope와 같은 꼴).
#   record.sh <행> <트레일러>: 계획 파일에서 그 행 줄과 들여 쓴 하위 줄을 지우고 "결정:" 하위 줄을 Decision 트레일러로 쓴다.
#   병합 트리의 표지 파일로 실패를 흉내 낸다: RECFAIL(기록 실패), RECCODE(검사가 보는 파일을 바꿈), RECBADTR(형식이 틀린 트레일러),
#   RECROW(Row 트레일러를 씀), RECSLOW(느린 기록). commit-msg hook은 "Decision: 거부"를 거부하고, hook 호출을 hook-calls에 남긴다.
mrr_box() {
  local d="$1" hk="$1-hooks"
  rm -rf "$d" "$hk" "$2"; mkdir -p "$d/docs/plans" "$hk"
  cat > "$d/CLAUDE.md" <<'MD'
# 시험

## autopilot
- `계획 파일`: `docs/plans/plan_*.md`
- `검사`: `./check.sh`
- `브랜치`: `srd-{행}`
- `병합`: `--no-ff`
- `도장 확인`: `./stamp-ok.sh <커밋> <대상>`
- `상태 기록`: `./record.sh <행> <트레일러> <끝>`
- `보호 원칙`: `규칙`
- `시간 한도`: `20`
MD
  cat > "$d/key.sh" <<'SH'
#!/bin/bash
# key.sh worktree|index|commit <rev>: docs/plans/를 뺀 트리 해시
idx=$(mktemp)
case "$1" in
  worktree) cp "$(git rev-parse --path-format=absolute --git-path index)" "$idx"; GIT_INDEX_FILE="$idx" git add -A ;;
  index) cp "$(git rev-parse --path-format=absolute --git-path index)" "$idx" ;;
  commit) GIT_INDEX_FILE="$idx" git read-tree "$2^{tree}" ;;
esac
GIT_INDEX_FILE="$idx" git rm -r -q -f --cached --ignore-unmatch docs/plans >/dev/null
GIT_INDEX_FILE="$idx" git write-tree; rm -f "$idx"
SH
  cat > "$d/check.sh" <<'SH'
#!/bin/bash
c=$(git rev-parse --path-format=absolute --git-common-dir)
echo run >> "$c/check-runs"
t=$(./key.sh worktree) || exit 1
mkdir -p "$c/stamps" && echo "${1:-unit}" > "$c/stamps/$t"
SH
  cat > "$d/stamp-ok.sh" <<'SH'
#!/bin/bash
t=$(./key.sh commit "$1") || exit 2
# DIRTYMAIN: 판정하는 동안(③) 누가 본 worktree의 추적 파일을 고친다
! git cat-file -e "$1:DIRTYMAIN" 2>/dev/null || echo dirty >> a.txt
[ -f "$(git rev-parse --path-format=absolute --git-common-dir)/stamps/$t" ] || { echo "도장 없음: $1"; exit 1; }
SH
  cat > "$d/record.sh" <<'SH'
#!/bin/bash
row="$1" tr="$2" tip="$3" p=docs/plans/plan_x.md
[ -n "$tip" ] && git rev-parse -q --verify "$tip^{commit}" >/dev/null || { echo "끝 자리가 커밋이 아니다: '$tip'"; exit 2; }
[ ! -e RECSLOW ] || sleep 8
[ ! -e RECFAIL ] || { echo "인수 실패: $row"; exit 1; }
[ ! -e RECCODE ] || echo changed >> a.txt
[ ! -e RECBADTR ] || echo "형식 아님" >> "$tr"
[ ! -e RECROW ] || echo "Row: X" >> "$tr"
[ ! -e RECFAILUSER ] || { echo user >> a.txt; echo "인수 실패(그사이 누가 a.txt를 고쳤다)"; exit 1; }
[ ! -e RECUNTR ] || echo junk > rec.out
[ ! -e RECABORT ] || { git merge --abort; exit 0; }
[ ! -e RECCOMMIT ] || { git commit -q --no-verify -m "기록 명령이 몰래 커밋"; exit 0; }
grep -q "^- \[ \] $row " "$p" || { echo "계획 파일에 $row 줄이 없다"; exit 1; }
awk -v id="$row" -v tr="$tr" '
  index($0, "- [ ] " id " ") == 1 { skip = 1; next }
  skip && /^[ \t]+[^ \t]/ { if (match($0, /- 결정: /)) print "Decision: " substr($0, RSTART + RLENGTH) >> tr; next }
  { skip = 0; print }
' "$p" > "$p.new" && mv "$p.new" "$p"
SH
  for h in pre-commit pre-merge-commit; do
    cat > "$hk/$h" <<SH
#!/bin/bash
echo $h >> "\$(git rev-parse --path-format=absolute --git-common-dir)/hook-calls"
[ "$h" != pre-merge-commit ] || [ ! -f "\$(git rev-parse --path-format=absolute --git-common-dir)/refuse-pmc" ] || { echo "hook: pre-merge-commit 거부"; exit 1; }
t=\$(./key.sh index) || exit 1
[ "\$t" = "\$(./key.sh commit HEAD)" ] && exit 0
[ -f "\$(git rev-parse --path-format=absolute --git-common-dir)/stamps/\$t" ] || { echo "hook: 도장 없는 트리"; exit 1; }
SH
  done
  cat > "$hk/commit-msg" <<'SH'
#!/bin/bash
echo commit-msg >> "$(git rev-parse --path-format=absolute --git-common-dir)/hook-calls"
[ ! -f "$(git rev-parse --path-format=absolute --git-common-dir)/slow-commit" ] || sleep 5
if grep -q '^Decision: 거부' "$1"; then echo "hook: 거부할 Decision"; exit 1; fi
SH
  chmod +x "$d"/*.sh "$hk"/*
  printf '.autopilot/\n' > "$d/.gitignore"
  echo base > "$d/a.txt"
  {
    echo "## 행"
    for r in R1 R2 R3 R4 R5 R6 R7 R8 R9 R10 R11 R12 R13 R14 R15 R16 R17 R18 R19 R20 R21 R22; do echo "- [ ] $r 목표 $r — 인수: true — 의존: 없음"; done
  } > "$d/docs/plans/plan_x.md"
  sed -i.bak -e 's/^- \[ \] R1 목표 R1 .*/&\
  - 왜: 시험\
  - 결정: 고른 것 A \/ 근거 B \/ 되돌리는 법 C/' -e 's/^- \[ \] R6 목표 R6 .*/&\
  - 결정: 거부/' "$d/docs/plans/plan_x.md" && rm -f "$d/docs/plans/plan_x.md.bak"
  git init -q -b main "$d" && git -C "$d" add -A && git -C "$d" commit -q -m base && git -C "$d" config core.hooksPath "$hk"
}

# plan_has <본> <행>: main의 계획 파일에 그 행 줄이 있으면 exit 0
plan_has() { git -C "$1" show main:docs/plans/plan_x.md | grep -q "^- \[ \] $2 "; }

t_merge-record() {
  local d="$sandbox/mrr" sd="$sandbox/mrrst/rows" mr="$here/merge-row.sh" before tip rc mp red out
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  mrr_box "$d" "$sandbox/mrrst" || { echo "FAIL 모래상자 저장소를 못 만듦"; fails=$((fails+1)); return; }
  local rsh="$here/rowstate.sh --state-dir $sd" calls="$d/.git/hook-calls"

  # 상태 기록이 있으면 병합 커밋 하나가 계획 파일의 행 줄 삭제와 트레일러를 담는다(기록 커밋 없음).
  #   본 worktree에 원래 있던 untracked(대소문자가 섞인 이름)는 기록이 만든 것으로 보지 않는다
  mr_row "$d" "$sd" R1 || { echo "FAIL R1 준비"; fails=$((fails+1)); return; }
  echo keep > "$d/Zed.txt"; echo keep > "$d/alpha.txt"; echo keep > "$d/Beta.txt"
  red=$(git -C "$d" rev-parse srd-R1); $rsh set R1 red="$red"
  before=$(git -C "$d" rev-parse main); tip=$(git -C "$d" rev-parse srd-R1); rm -f "$calls"
  expect "상태 기록과 함께 병합" 0 "따로 기록 커밋을 하지 않는다" "$mr" --root "$d" --state-dir "$sd" R1
  expect "대상에 새 first-parent 커밋은 병합 커밋 하나" 0 "1" git -C "$d" rev-list --first-parent --count "$before..main"
  expect "병합 커밋의 둘째 부모가 판정한 끝" 0 "$tip" git -C "$d" rev-parse main^2
  if [ "$(git -C "$d" log -1 --format='%(trailers:key=Row,valueonly)' main | head -n 1)" = R1 ]; then echo "ok   Row 트레일러 = 행 ID"; else echo "FAIL Row 트레일러: $(git -C "$d" log -1 --format=%B main)"; fails=$((fails+1)); fi
  if [ "$(git -C "$d" log -1 --format='%(trailers:key=Accept-Red,valueonly)' main | head -n 1)" = "$red" ]; then echo "ok   Accept-Red 트레일러 = 행 상태 red"; else echo "FAIL Accept-Red 트레일러: $(git -C "$d" log -1 --format=%B main)"; fails=$((fails+1)); fi
  expect "결정 하위 줄이 Decision 트레일러로" 0 "고른 것 A / 근거 B / 되돌리는 법 C" git -C "$d" log -1 --format='%(trailers:key=Decision,valueonly)' main
  if plan_has "$d" R1; then echo "FAIL 병합 커밋 트리에 R1 줄이 남았다"; fails=$((fails+1)); else echo "ok   병합 커밋 트리에서 R1 줄이 지워졌다"; fi
  if git -C "$d" show main:docs/plans/plan_x.md | grep -q '왜: 시험'; then echo "FAIL R1의 하위 줄이 남았다"; fails=$((fails+1)); else echo "ok   R1의 하위 줄도 지워졌다"; fi
  if plan_has "$d" R2; then echo "ok   다른 행 줄은 그대로"; else echo "FAIL R2 줄이 사라졌다"; fails=$((fails+1)); fi
  expect "기록 커밋이 없다(최근 3개에 '기록' 0)" 1 "0" sh -c "git -C '$d' log --oneline -3 main | grep -c '기록'"
  expect "병합 커밋은 pre-merge-commit·pre-commit·commit-msg hook을 거쳤다" 0 "commit-msg" sh -c "grep -x pre-merge-commit '$calls' >/dev/null && grep -x pre-commit '$calls' >/dev/null && cat '$calls'"
  expect "본 worktree 깨끗" 0 "" sh -c "test -z \"\$(git -C '$d' status --porcelain --untracked-files=no)\""
  expect "행 상태 완료" 0 "완료" $rsh get R1 status
  expect "원래 있던 untracked는 그대로" 0 "keep" cat "$d/Zed.txt"
  rm -f "$d/Zed.txt" "$d/alpha.txt" "$d/Beta.txt"

  # 대상이 움직인 행도 반영 뒤 같은 병합 커밋에 기록한다(반영 검사 도장 = 기록한 병합 트리 도장)
  mr_row "$d" "$sd" R2 || { echo "FAIL R2 준비"; fails=$((fails+1)); return; }
  mr_main "$d" m2.txt "main 변경"
  expect "대상이 움직인 행도 기록과 함께 병합(red가 없으면 경고)" 0 "행 상태에 red가 없다" "$mr" --root "$d" --state-dir "$sd" R2
  if plan_has "$d" R2; then echo "FAIL R2 줄이 남았다"; fails=$((fails+1)); else echo "ok   R2 줄이 지워졌다"; fi
  expect "red가 없으면 Accept-Red 트레일러도 없다" 0 "" sh -c "test -z \"\$(git -C '$d' log -1 --format='%(trailers:key=Accept-Red,valueonly)' main)\""

  # 기록 실패: 대상·계획 파일·본 worktree 그대로, 행은 병합 대기
  for c in RECFAIL:"exit 1" RECCODE:"계획 파일(설정 \"계획 파일\") 밖의 경로가 바뀌었다" RECBADTR:"'키: 값' 형식이 아니다" RECROW:"Row·Accept-Red 트레일러를 남겼다"; do
    local mark="${c%%:*}" frag="${c#*:}" r
    case "$mark" in RECFAIL) r=R3 ;; RECCODE) r=R4 ;; RECBADTR) r=R5 ;; RECROW) r=R7 ;; esac
    mr_row "$d" "$sd" "$r" "--with=$mark" || { echo "FAIL $r 준비"; fails=$((fails+1)); return; }
    before=$(git -C "$d" rev-parse main)
    expect "$mark → exit 4" 4 "$frag" "$mr" --root "$d" --state-dir "$sd" "$r"
    expect "$mark 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
    if [ "$mark" = RECCODE ]; then
      # 계획 파일 밖의 변경은 누구의 것인지 가를 수 없으므로 지우지 않고 남긴다(병합과 계획 파일만 되돌린다)
      expect "RECCODE 뒤 계획 파일 밖 변경(a.txt)은 남는다" 0 " M a.txt" git -C "$d" status --porcelain --untracked-files=no
      git -C "$d" checkout -q -- a.txt
    fi
    expect "$mark 뒤 본 worktree 깨끗(기록한 계획 파일도 되돌림)" 0 "" sh -c "test -z \"\$(git -C '$d' status --porcelain --untracked-files=no)\""
    expect "$mark 뒤 병합 진행 중이 아니다" 1 "" git -C "$d" rev-parse -q --verify MERGE_HEAD
    expect "$mark 뒤 상태는 병합 대기" 0 "병합 대기" $rsh get "$r" status
  done
  expect "기록 실패 출력 경로(ap-run 기록)" 0 "인수 실패: R3" sh -c "cat '$sandbox/mrrst/runs/R3/'*-merge-record/output"

  # 병합 커밋을 hook(commit-msg)이 거부하면 되돌린다
  mr_row "$d" "$sd" R6 || { echo "FAIL R6 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "hook이 병합 커밋을 거부 → exit 4" 4 "hook: 거부할 Decision" "$mr" --root "$d" --state-dir "$sd" R6
  expect "hook 거부 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  expect "hook 거부 뒤 본 worktree 깨끗" 0 "" sh -c "test -z \"\$(git -C '$d' status --porcelain --untracked-files=no)\""

  # red가 행 브랜치에 없으면 병합하지 않는다
  mr_row "$d" "$sd" R8 || { echo "FAIL R8 준비"; fails=$((fails+1)); return; }
  red=$(git -C "$d" commit-tree "$(git -C "$d" rev-parse 'main^{tree}')" -m "어디에도 없는 red")
  $rsh set R8 red="$red"; before=$(git -C "$d" rev-parse main)
  expect "red가 끝의 조상이 아니면 exit 2" 2 "조상이 아니다" "$mr" --root "$d" --state-dir "$sd" R8
  expect "red 거부 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  $rsh unset R8 red

  # ④ 도중 멈춘 지난 실행: 본 worktree에 남은 이 행의 MERGE_HEAD와 stage 안 한 기록을 되돌리고 다시 병합한다
  git -C "$d" merge -q --no-ff --no-commit srd-R8 >/dev/null 2>&1
  sed -i.bak -e '/^- \[ \] R8 /d' "$d/docs/plans/plan_x.md" && rm -f "$d/docs/plans/plan_x.md.bak"
  expect "남은 대상 병합을 되돌리고 병합" 0 "지난 실행이 본 worktree에 남긴 대상 병합" "$mr" --root "$d" --state-dir "$sd" R8
  if plan_has "$d" R8; then echo "FAIL R8 줄이 남았다"; fails=$((fails+1)); else echo "ok   R8 줄이 지워졌다(다시 한 기록)"; fi
  # 이 행 브랜치가 아닌 MERGE_HEAD는 건드리지 않고 거부한다
  mr_row "$d" "$sd" R9 || { echo "FAIL R9 준비"; fails=$((fails+1)); return; }
  mr_row "$d" "$sd" R10 || { echo "FAIL R10 준비"; fails=$((fails+1)); return; }
  git -C "$d" merge -q --no-ff --no-commit srd-R10 >/dev/null 2>&1
  expect "다른 행의 MERGE_HEAD → exit 2" 2 "이 행 브랜치가 아닌 병합" "$mr" --root "$d" --state-dir "$sd" R9
  expect "다른 행의 MERGE_HEAD는 그대로" 0 "" git -C "$d" rev-parse -q --verify MERGE_HEAD
  git -C "$d" merge --abort

  # 기록 도중 신호(TERM): 대상 병합을 되돌리고 143
  mr_row "$d" "$sd" R11 --with=RECSLOW || { echo "FAIL R11 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  "$mr" --root "$d" --state-dir "$sd" R11 > "$sandbox/mrr-R11.log" 2>&1 &
  mp=$!
  for i in 1 2 3 4 5 6 7 8 9 10; do ls -d "$sandbox/mrrst/runs/R11/"*-merge-record >/dev/null 2>&1 && break; sleep 1; done
  sleep 2
  kill -TERM "$mp" 2>/dev/null; wait "$mp"; rc=$?
  if [ "$rc" -eq 143 ]; then echo "ok   기록 도중 TERM → exit 143"; else echo "FAIL 기록 도중 TERM: exit $rc (기대 143): $(cat "$sandbox/mrr-R11.log")"; fails=$((fails+1)); fi
  expect "신호 뒤 대상 그대로(R11)" 0 "$before" git -C "$d" rev-parse main
  expect "신호 뒤 본 worktree 깨끗(R11)" 0 "" sh -c "test -z \"\$(git -C '$d' status --porcelain --untracked-files=no)\" && ! git -C '$d' rev-parse -q --verify MERGE_HEAD"

  # ②·③ 도중 본 worktree가 바뀌면 ④ 병합 직전에 멈춘다(그 변경을 병합 커밋에 섞거나 지우지 않는다)
  mr_row "$d" "$sd" R13 --with=DIRTYMAIN || { echo "FAIL R13 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "③ 뒤 본 worktree가 바뀌면 병합하지 않는다 → exit 2" 2 "① 뒤 커밋하지 않은 변경이 생겼다" "$mr" --root "$d" --state-dir "$sd" R13
  expect "변경 재확인 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  expect "변경 재확인 뒤 그 변경은 그대로" 0 "dirty" sh -c "tail -n 1 '$d/a.txt'"
  expect "변경 재확인 뒤 병합 진행 중이 아니다" 1 "" git -C "$d" rev-parse -q --verify MERGE_HEAD
  git -C "$d" checkout -q -- a.txt

  # 기록 도중 누가 고친 계획 파일 밖의 파일은 기록 실패의 되돌림이 지우지 않는다(reset --hard가 아니라 merge --abort)
  mr_row "$d" "$sd" R14 --with=RECFAILUSER || { echo "FAIL R14 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "기록 실패 → exit 4(R14)" 4 "남은 변경" "$mr" --root "$d" --state-dir "$sd" R14
  expect "기록 실패 뒤 그사이 고친 a.txt는 그대로" 0 "user" sh -c "tail -n 1 '$d/a.txt'"
  expect "기록 실패 뒤 대상 그대로(R14)" 0 "$before" git -C "$d" rev-parse main
  expect "기록 실패 뒤 병합 진행 중이 아니다(R14)" 1 "" git -C "$d" rev-parse -q --verify MERGE_HEAD
  if grep -q "^- \\[ \\] R14 " "$d/docs/plans/plan_x.md"; then echo "ok   기록 실패 뒤 작업 트리의 계획 파일 그대로(R14)"; else echo "FAIL 기록 실패 뒤 작업 트리에서 R14 줄이 사라졌다"; fails=$((fails+1)); fi
  git -C "$d" checkout -q -- a.txt

  # 기록이 untracked를 만들면 병합하지 않는다(커밋에 들어가지 않는 기록)
  mr_row "$d" "$sd" R15 --with=RECUNTR || { echo "FAIL R15 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "기록이 만든 untracked → exit 4" 4 "새 untracked 파일이 생겼다(커밋에 들어가지 않는다. 지우지 않고 둔다): rec.out" "$mr" --root "$d" --state-dir "$sd" R15
  expect "untracked 거부 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  rm -f "$d/rec.out"

  # 기록 명령이 병합 상태를 바꾸면(merge --abort) 커밋하지 않는다
  mr_row "$d" "$sd" R16 --with=RECABORT || { echo "FAIL R16 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "기록 명령이 병합을 abort → exit 4" 4 "병합 상태(HEAD·MERGE_HEAD)가 바뀌었다" "$mr" --root "$d" --state-dir "$sd" R16
  expect "abort 거부 뒤 대상 그대로(일반 커밋이 생기지 않았다)" 0 "$before" git -C "$d" rev-parse main
  # 기록 명령이 커밋해 HEAD가 움직이면 되감지 않고 수동 확인(exit 2)
  mr_row "$d" "$sd" R17 --with=RECCOMMIT || { echo "FAIL R17 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main)
  expect "기록 명령이 커밋 → exit 2(수동 확인)" 2 "이 실행이 만든 병합 상태가 아니다" "$mr" --root "$d" --state-dir "$sd" R17
  expect "HEAD가 움직였으면 되감지 않는다" 0 "기록 명령이 몰래 커밋" git -C "$d" log -1 --format=%s main
  git -C "$d" reset -q --hard "$before"

  # 병합 커밋을 만드는 동안 받은 신호(TERM)는 커밋이 끝난 뒤 판정한다: 만들어진 병합 커밋은 되감지 않는다
  mr_row "$d" "$sd" R18 || { echo "FAIL R18 준비"; fails=$((fails+1)); return; }
  tip=$(git -C "$d" rev-parse srd-R18); rm -f "$calls"; touch "$d/.git/slow-commit"
  "$mr" --root "$d" --state-dir "$sd" R18 > "$sandbox/mrr-R18.log" 2>&1 &
  mp=$!
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do grep -qx commit-msg "$calls" 2>/dev/null && break; sleep 0.5; done
  kill -TERM "$mp" 2>/dev/null; wait "$mp"; rc=$?
  rm -f "$d/.git/slow-commit"
  if [ "$rc" -eq 143 ]; then echo "ok   커밋 도중 TERM → exit 143"; else echo "FAIL 커밋 도중 TERM: exit $rc (기대 143): $(cat "$sandbox/mrr-R18.log")"; fails=$((fails+1)); fi
  expect "커밋 도중 신호에도 병합 커밋은 그대로" 0 "$tip" git -C "$d" rev-parse main^2
  expect "커밋 도중 신호 출력" 0 "병합은 그대로 둔다" cat "$sandbox/mrr-R18.log"
  expect "다시 부르면 ⑤부터 끝낸다" 0 "⑤부터" "$mr" --root "$d" --state-dir "$sd" R18
  expect "R18 완료" 0 "완료" $rsh get R18 status

  # pre-merge-commit hook: git commit은 병합을 끝낼 때 부르지 않으므로 merge-row가 부른다. 거부하면 병합하지 않는다
  mr_row "$d" "$sd" R19 || { echo "FAIL R19 준비"; fails=$((fails+1)); return; }
  before=$(git -C "$d" rev-parse main); touch "$d/.git/refuse-pmc"
  expect "pre-merge-commit 거부 → exit 4" 4 "pre-merge-commit hook이 병합을 거부했다" "$mr" --root "$d" --state-dir "$sd" R19
  rm -f "$d/.git/refuse-pmc"
  expect "pre-merge-commit 거부 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main
  expect "pre-merge-commit 거부 뒤 본 worktree 깨끗" 0 "" sh -c "test -z \"\$(git -C '$d' status --porcelain --untracked-files=no)\" && ! git -C '$d' rev-parse -q --verify MERGE_HEAD"
  # git hook run이 없는 git이면 시작할 때 거부한다(병합 관문을 건너뛰지 않는다)
  mkdir -p "$sandbox/nohook-git"
  { echo '#!/bin/bash'; echo 'for a in "$@"; do [ "$a" != hook ] || { echo "git: hook is not a git command." >&2; exit 1; }; done'; echo "exec $(command -v git) \"\$@\""; } > "$sandbox/nohook-git/git"
  chmod +x "$sandbox/nohook-git/git"
  expect "git hook run 없음 → exit 2" 2 "git hook run --ignore-missing'을 지원하지 않는다" env PATH="$sandbox/nohook-git:$PATH" "$mr" --root "$d" --state-dir "$sd" R19
  expect "git hook run 없음 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main

  # 행 브랜치 커밋의 Row 트레일러(--no-verify로 단 것)는 병합 전에 거부한다
  mr_row "$d" "$sd" R20 || { echo "FAIL R20 준비"; fails=$((fails+1)); return; }
  git -C "$d-R20" commit -q --no-verify --allow-empty -m "R20 완료라고 적은 커밋

Row: R20"
  $rsh set R20 head="$(git -C "$d-R20" rev-parse HEAD)"
  before=$(git -C "$d" rev-parse main)
  expect "행 브랜치 커밋의 Row 트레일러 → exit 2" 2 "행 브랜치 커밋에 Row: 트레일러가 있다" "$mr" --root "$d" --state-dir "$sd" R20
  expect "Row 트레일러 거부 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main

  # ① 지난 실행의 병합 상태만 되돌리고, 그 밖에 남은 변경은 지우지 않고 멈춘다
  mr_row "$d" "$sd" R21 || { echo "FAIL R21 준비"; fails=$((fails+1)); return; }
  git -C "$d" merge -q --no-ff --no-commit srd-R21 >/dev/null 2>&1
  echo user >> "$d/a.txt"
  expect "남은 병합 + 다른 변경 → 병합만 되돌리고 exit 2" 2 "커밋하지 않은 변경이 있다" "$mr" --root "$d" --state-dir "$sd" R21
  expect "① 되돌림 뒤 병합 진행 중이 아니다" 1 "" git -C "$d" rev-parse -q --verify MERGE_HEAD
  expect "① 되돌림 뒤 다른 변경은 그대로" 0 "user" sh -c "tail -n 1 '$d/a.txt'"
  git -C "$d" checkout -q -- a.txt

  # 행 ID는 파일 이름과 트레일러 값이 된다: 공백·제어 문자는 거부
  expect "공백 든 행 ID → exit 2" 2 "행 ID가 올바르지 않다" "$mr" --root "$d" --state-dir "$sd" "R 1"

  # 설정: <행> 자리가 없는 상태 기록, --no-ff 없는 병합은 exit 2(병합하지 않는다)
  mr_cfg "$d" -e 's/^- `상태 기록`: .*/- `상태 기록`: `.\/record.sh`/'
  before=$(git -C "$d" rev-parse main)
  expect "<행> 없는 상태 기록 → exit 2" 2 "키 상태 기록: SETUP.md 형식" "$mr" --root "$d" --state-dir "$sd" R10
  mr_cfg "$d" -e 's/^- `상태 기록`: .*/- `상태 기록`: `.\/record.sh <행> <트레일러> <끝>`/' -e 's/^- `병합`: .*/- `병합`: `--ff`/'
  before=$(git -C "$d" rev-parse main)
  expect "--no-ff 없는 병합에 상태 기록 → exit 2" 2 "--no-ff가 있어야 한다" "$mr" --root "$d" --state-dir "$sd" R10
  expect "설정 오류 뒤 대상 그대로" 0 "$before" git -C "$d" rev-parse main

  # 상태 기록이 없는 프로젝트: 지금처럼 행 상태만 완료, 계획 파일은 메인이 쓴다(병합 커밋에 Row 트레일러는 있다)
  mr_cfg "$d" -e '/^- `상태 기록`/d' -e 's/^- `병합`: .*/- `병합`: `--no-ff`/'
  rm -f "$calls"
  expect "상태 기록 없이 병합" 0 "완료로 적는다" "$mr" --root "$d" --state-dir "$sd" R10
  expect "상태 기록이 없어도 pre-merge-commit hook을 부른다" 0 "pre-merge-commit" grep -x pre-merge-commit "$calls"
  if plan_has "$d" R10; then echo "ok   상태 기록이 없으면 계획 파일을 건드리지 않는다"; else echo "FAIL 상태 기록 없이 R10 줄이 지워졌다"; fails=$((fails+1)); fi
  if [ "$(git -C "$d" log -1 --format='%(trailers:key=Row,valueonly)' main | head -n 1)" = R10 ]; then echo "ok   상태 기록이 없어도 Row 트레일러"; else echo "FAIL 상태 기록 없는 병합의 Row 트레일러: $(git -C "$d" log -1 --format=%B main)"; fails=$((fails+1)); fi
  expect "R10 완료" 0 "완료" $rsh get R10 status
}

# ab_orphan <명령...>: 명령을 고아로 띄워(부모가 곧 끝나 init이 거둔다) pid를 낸다
ab_orphan() { ( "$@" </dev/null >/dev/null 2>&1 & echo $! ); }

t_abort() {
  local d="$sandbox/ab" sd="$sandbox/abst/rows" ab="$here/abort-row.sh" w="$sandbox/ab-R1" base ref p sp run i fdp c1
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  mr_box "$d" "$sandbox/abst" || { echo "FAIL 모래상자 저장소를 못 만듦"; fails=$((fails+1)); return; }
  local rsh="$here/rowstate.sh --state-dir $sd"
  git -C "$d" config --unset core.hooksPath
  base=$(git -C "$d" rev-parse main)
  git -C "$d" worktree add -q -b srd-R1 "$w" main && git -C "$d" worktree add -q -b srd-R2 "$sandbox/ab-R2" main
  $rsh set R1 status=진행 branch=srd-R1 worktree="$(cd "$w" && pwd -P)" base="$base" executor=codex started_at=2026-12-08T00:00:00Z
  echo changed > "$w/a.txt"
  expect "본 디렉터리에서 abort → 거부" 2 "본 worktree" "$ab" --root "$d" --state-dir "$sd" R1
  expect "다른 행 worktree에서 abort → 거부" 2 "기록된 worktree" "$ab" --root "$sandbox/ab-R2" --state-dir "$sd" R1
  expect "거부 뒤 행 worktree 변경 그대로" 0 "changed" cat "$w/a.txt"
  expect "모드는 하나만" 2 "하나만" "$ab" --root "$w" --state-dir "$sd" R1 --keep --park

  # 행 worktree가 다른 브랜치·detached HEAD에 서 있으면 그 브랜치를 되감지 않는다
  git -C "$w" checkout -q -b other
  expect "다른 브랜치에 선 행 worktree → 거부" 2 "행 브랜치 srd-R1 가 아니라 other" "$ab" --root "$w" --state-dir "$sd" R1 --discard-commits
  git -C "$w" checkout -q --detach
  expect "detached HEAD → 거부" 2 "detached" "$ab" --root "$w" --state-dir "$sd" R1 --discard-commits
  git -C "$w" checkout -q srd-R1 && git -C "$w" branch -q -D other
  expect "거부 뒤 변경 그대로(브랜치 확인)" 0 "changed" cat "$w/a.txt"

  # 기준 뒤 커밋이 있는데 모드가 없으면 말없이 버리지 않는다
  echo "몰래" > "$w/sneak.txt"; git -C "$w" add sneak.txt && git -C "$w" commit -q -m "몰래 커밋"
  c1=$(git -C "$w" rev-parse HEAD)
  expect "기준 뒤 커밋 + 모드 없음 → 거부" 2 "--discard-commits" "$ab" --root "$w" --state-dir "$sd" R1
  expect "거부 뒤 브랜치 끝 그대로" 0 "$c1" git -C "$w" rev-parse HEAD
  expect "거부 뒤 미커밋 변경 그대로" 0 "changed" cat "$w/a.txt"

  # --park: 브랜치 커밋은 그대로, 미커밋분(untracked 포함)만 wip ref에 두고 작업 트리를 HEAD로
  mkdir -p "$w/park"; echo "보류 중 새 파일" > "$w/park/new.txt"
  expect "--park 통과" 0 "그대로(보류)" "$ab" --root "$w" --state-dir "$sd" R1 --park
  expect "--park 뒤 브랜치 끝 그대로(되감지 않음)" 0 "$c1" git -C "$w" rev-parse HEAD
  ref=$(git -C "$d" for-each-ref --format='%(refname)' refs/autopilot/wip/R1/ | head -1)
  expect "--park wip ref에 untracked" 0 "보류 중 새 파일" git -C "$d" show "$ref:park/new.txt"
  expect "--park wip ref에 고친 파일" 0 "changed" git -C "$d" show "$ref:a.txt"
  expect "--park wip ref의 부모는 브랜치 끝" 0 "$c1" git -C "$d" rev-parse "$ref^"
  expect "--park 뒤 작업 트리 깨끗" 0 "" sh -c "test -z \"\$(git -C '$w' status --porcelain)\""
  expect "--park wip ref에서 diff로 되살린다" 0 "보류 중 새 파일" sh -c "git -C '$w' diff --binary '$ref^' '$ref' | git -C '$w' apply && cat '$w/park/new.txt'"
  git -C "$w" reset -q --hard && git -C "$w" clean -fdq
  expect "변경이 없으면 --park도 보존하지 않는다" 0 "보존할 변경이 없다" "$ab" --root "$w" --state-dir "$sd" R1 --park
  git -C "$d" update-ref -d "$ref"

  # --keep: 작업 트리 전체(untracked 포함)를 wip ref에, 기준 뒤 몰래 커밋도 부모로 닿는다
  echo changed > "$w/a.txt"
  mkdir -p "$w/sub"; echo "새 파일 내용" > "$w/sub/new.txt"
  expect "--keep abort 통과" 0 "② 보존: refs/autopilot/wip/R1/" "$ab" --root "$w" --state-dir "$sd" R1 --keep
  ref=$(git -C "$d" for-each-ref --format='%(refname)' refs/autopilot/wip/R1/ | head -1)
  expect "wip ref에서 untracked 복원" 0 "새 파일 내용" git -C "$d" show "$ref:sub/new.txt"
  expect "wip ref에서 고친 파일 복원" 0 "changed" git -C "$d" show "$ref:a.txt"
  expect "wip ref의 부모는 그때 HEAD(몰래 커밋)" 0 "몰래 커밋" git -C "$d" log -1 --format=%s "$ref^"
  expect "브랜치에는 커밋하지 않는다(기준으로 되돌림)" 0 "$base" git -C "$w" rev-parse HEAD
  expect "untracked는 지워짐" 1 "" test -e "$w/sub/new.txt"
  expect "고친 파일은 기준으로" 0 "base" cat "$w/a.txt"
  expect "변경이 없으면 보존하지 않는다" 0 "보존할 변경이 없다" "$ab" --root "$w" --state-dir "$sd" R1 --keep

  # --discard-commits: 기준 뒤 커밋을 보존 없이 버린다
  echo "또 몰래" > "$w/sneak2.txt"; git -C "$w" add sneak2.txt && git -C "$w" commit -q -m "또 몰래"
  expect "--discard-commits는 기준 뒤 커밋을 버린다" 0 "기준 뒤 커밋 1개(--discard-commits)" "$ab" --root "$w" --state-dir "$sd" R1 --discard-commits
  expect "--discard-commits 뒤 기준" 0 "$base" git -C "$w" rev-parse HEAD

  # 모드 없이(기준 뒤 커밋 없음): 버리고 ref를 만들지 않는다
  echo gone > "$w/gone.txt"
  expect "모드 없이 abort는 미커밋분을 버린다" 0 "보존하지 않고 버린다" "$ab" --root "$w" --state-dir "$sd" R1
  if [ "$(git -C "$d" for-each-ref refs/autopilot/wip/R1/ | wc -l | tr -d ' ')" = 1 ]; then echo "ok   --keep·--park 없이는 ref를 더 만들지 않는다"; else echo "FAIL --keep·--park 없이 ref가 생겼다"; fails=$((fails+1)); fi

  # 살아 있는 ap-run(실행자 자리): pid에 TERM, 실행 기록의 자손까지 끝난 것을 확인
  run="$sandbox/abst/runs/R1/20261208T000000Z-fake"
  p=$(ab_orphan "$here/ap-run.sh" --out "$run" 60 -- sleep 61)
  for i in 1 2 3 4 5 6 7 8 9 10; do grep -q 'sleep 61' "$run/procs.start" 2>/dev/null && break; sleep 1; done
  sp=$(awk '/sleep 61/ { print $1; exit }' "$run/procs.start" 2>/dev/null)
  $rsh set R1 pid="$p"
  expect "살아 있는 ap-run을 멈추고 되돌린다" 0 "pid $p 끝남" "$ab" --root "$w" --state-dir "$sd" --wait 0 R1
  expect "ap-run pid가 끝났다" 1 "" kill -0 "$p"
  if [ -n "$sp" ]; then expect "ap-run의 자손(sleep)도 끝났다" 1 "" kill -0 "$sp"; else echo "FAIL procs.start에서 자손을 못 찾음"; fails=$((fails+1)); fi
  expect "상태 파일의 pid를 지운다" 1 "" $rsh get R1 pid

  # ap-run이 KILL로 죽어 자손을 정리하지 못한 경우: 실행 기록(procs.start)의 자손을 abort가 멈춘다
  run="$sandbox/abst/runs/R1/20261208T000002Z-fake"
  p=$(ab_orphan "$here/ap-run.sh" --out "$run" 60 -- sleep 64)
  for i in 1 2 3 4 5 6 7 8 9 10; do grep -q 'sleep 64' "$run/procs.start" 2>/dev/null && break; sleep 1; done
  sp=$(awk '/sleep 64/ { print $1; exit }' "$run/procs.start" 2>/dev/null)
  kill -KILL "$p" 2>/dev/null
  for i in 1 2 3 4 5; do kill -0 "$p" 2>/dev/null || break; sleep 1; done
  if [ -n "$sp" ] && kill -0 "$sp" 2>/dev/null; then
    echo "ok   ap-run이 KILL된 뒤 자손(sleep)이 남았다(시험 전제)"
    expect "남은 자손을 실행 기록으로 찾아 멈춘다" 0 "실행 기록의 자손이 살아 있다: $sp" "$ab" --root "$w" --state-dir "$sd" --wait 0 R1
    expect "남은 자손이 끝났다" 1 "" kill -0 "$sp"
  else
    echo "FAIL ap-run KILL 뒤 남은 자손을 만들지 못함(sp=$sp)"; fails=$((fails+1)); [ -n "$sp" ] && kill "$sp" 2>/dev/null
  fi

  # dispatch.sh가 띄운 ap-run: dispatch.sh가 ap-run 뒤 상태 파일에 session을 쓰는 것까지 기다린 뒤 지운다
  #   가짜 dispatch.sh <행> <실행 디렉터리> <pid 파일> <명령 초> <뒤처리 초>
  mkdir -p "$sandbox/fakedispatch"
  cat > "$sandbox/fakedispatch/dispatch.sh" <<SH
#!/bin/bash
"$here/ap-run.sh" --out "\$2" 60 -- sleep "\$4" >/dev/null 2>&1 &
echo \$! > "\$3"
wait
sleep "\$5"
"$here/rowstate.sh" --state-dir "$sd" set "\$1" session=late-session
SH
  chmod +x "$sandbox/fakedispatch/dispatch.sh"
  run="$sandbox/abst/runs/R1/20261208T000001Z-fake"; rm -f "$sandbox/apid"
  fdp=$(ab_orphan "$sandbox/fakedispatch/dispatch.sh" R1 "$run" "$sandbox/apid" 63 3)
  for i in 1 2 3 4 5 6 7 8 9 10; do grep -q 'sleep 63' "$run/procs.start" 2>/dev/null && break; sleep 1; done
  p=$(cat "$sandbox/apid" 2>/dev/null)
  $rsh set R1 pid="$p"
  expect "dispatch.sh 아래 ap-run을 멈춘다" 0 "pid $p 끝남" "$ab" --root "$w" --state-dir "$sd" --wait 0 R1
  for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$fdp" 2>/dev/null || break; sleep 1; done
  expect "dispatch.sh의 뒤처리 뒤에 session을 지운다" 1 "" $rsh get R1 session

  # ap-run은 이미 끝났고 dispatch.sh가 뒤처리 중일 때도(기록된 pid는 죽음) 그 행의 dispatch.sh를 찾아 기다린다
  run="$sandbox/abst/runs/R1/20261208T000003Z-fake"; rm -f "$sandbox/apid"
  fdp=$(ab_orphan "$sandbox/fakedispatch/dispatch.sh" R1 "$run" "$sandbox/apid" 1 5)
  for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$sandbox/apid" ] && ! kill -0 "$(cat "$sandbox/apid")" 2>/dev/null && break; sleep 1; done
  p=$(cat "$sandbox/apid" 2>/dev/null)
  $rsh set R1 pid="$p"
  if kill -0 "$fdp" 2>/dev/null && ! kill -0 "$p" 2>/dev/null; then echo "ok   ap-run은 끝났고 dispatch.sh는 뒤처리 중(시험 전제)"; else echo "FAIL 시험 전제: ap-run이 끝나고 dispatch.sh가 살아 있어야 한다"; fails=$((fails+1)); fi
  expect "뒤처리 중인 dispatch.sh를 기다린다" 0 "③" "$ab" --root "$w" --state-dir "$sd" --wait 0 R1
  for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$fdp" 2>/dev/null || break; sleep 1; done
  expect "뒤처리가 쓴 session까지 지운다" 1 "" $rsh get R1 session

  # 기록된 pid가 이 행의 것이 아니면(pid 재사용) 건드리지 않는다: 아무 프로세스, 다른 행의 ap-run, 시작 시각이 다른 것
  p=$(ab_orphan sleep 30)
  $rsh set R1 pid="$p"
  expect "다른 프로세스의 pid는 건드리지 않는다" 0 "pid 재사용" "$ab" --root "$w" --state-dir "$sd" --wait 0 R1
  expect "그 프로세스는 살아 있다" 0 "" kill -0 "$p"
  kill "$p" 2>/dev/null
  run="$sandbox/abst/runs/R2/20261208T000000Z-fake"
  p=$(ab_orphan "$here/ap-run.sh" --out "$run" 60 -- sleep 65)
  for i in 1 2 3 4 5 6 7 8 9 10; do grep -q 'sleep 65' "$run/procs.start" 2>/dev/null && break; sleep 1; done
  $rsh set R1 pid="$p"
  expect "다른 행(R2)의 ap-run은 건드리지 않는다" 0 "pid 재사용" "$ab" --root "$w" --state-dir "$sd" --wait 0 R1
  expect "R2의 ap-run은 살아 있다" 0 "" kill -0 "$p"
  kill -TERM "$p" 2>/dev/null
  # 같은 행 경로의 ap-run이라도 기록된 시작 시각이 다르면 다른 프로세스다. merge-row의 반영 검사(*-merge-*) 기록은 훑지 않는다
  run="$sandbox/abst/runs/R1/20261208T000009Z-merge-check"
  p=$(ab_orphan "$here/ap-run.sh" --out "$run" 60 -- sleep 66)
  for i in 1 2 3 4 5 6 7 8 9 10; do grep -q 'sleep 66' "$run/procs.start" 2>/dev/null && break; sleep 1; done
  sp=$(awk '/sleep 66/ { print $1; exit }' "$run/procs.start" 2>/dev/null)
  $rsh set R1 pid="$p" pid_start="Thu Jan  1 00:00:00 1970"
  expect "시작 시각이 다른 pid는 건드리지 않는다" 0 "pid 재사용" "$ab" --root "$w" --state-dir "$sd" --wait 0 R1
  expect "그 ap-run은 살아 있다" 0 "" kill -0 "$p"
  if [ -n "$sp" ]; then expect "merge-row 반영 검사의 자손은 건드리지 않는다" 0 "" kill -0 "$sp"; else echo "FAIL procs.start에서 sleep 66을 못 찾음"; fails=$((fails+1)); fi
  expect "pid_start도 지운다" 1 "" $rsh get R1 pid_start
  kill -TERM "$p" 2>/dev/null
  for i in 1 2 3 4 5 6 7 8; do kill -0 "$p" 2>/dev/null || break; sleep 1; done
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