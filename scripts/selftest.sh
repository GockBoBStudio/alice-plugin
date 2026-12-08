#!/bin/bash
# selftest.sh [이름...]: 스크립트별 자체 시험. 이름 없이 부르면 등록된 것을 모두 돈다.
# 새 스크립트는 t_<이름> 함수를 더하고 NAMES에 이름을 적는다.
set -u
here=$(cd "$(dirname "$0")" && pwd)
NAMES=(ap-config changeset rowstate status start brief brief-cautions brief-sources brief-check claude-hook)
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
  chk "core.hookspath 대소문자 무시" 'core.hooksPath 금지' "$(hk Bash - 'git -c core.hookspath=/x status')"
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

sandbox=$(mktemp -d "${TMPDIR:-/tmp}/ap-selftest.XXXXXX") || exit 1
want=("$@"); [ $# -gt 0 ] || want=("${NAMES[@]}")
for n in "${want[@]}"; do
  if ! declare -F "t_$n" >/dev/null; then echo "시험 이름 $n 없음(있는 것: ${NAMES[*]})" >&2; exit 2; fi
  echo "== $n"
  "t_$n"
done
[ "$fails" -eq 0 ] && { echo "selftest 통과"; exit 0; }
echo "selftest 실패 ${fails}건"; exit 1