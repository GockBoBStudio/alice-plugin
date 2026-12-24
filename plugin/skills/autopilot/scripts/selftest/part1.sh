# selftest.sh sources this part inside main(): helpers and t_ suites share its globals ($here, $sandbox, $fails, expect).

t_migrate-en() {
  local d="$sandbox/migrate" script="$here/migrate-en.sh"
  mkdir -p "$d/plans"
  cat > "$d/CLAUDE.md" <<'MD'
## autopilot
- `계획 파일`: `plans/*.md`
- `검사`: `echo 검사` (검사)
- `검사 check`: `build; test`
- `브랜치`: `ap-{행}`
- `보호 원칙`: `원칙`
- `시간 한도`: `60`
- `검수 환경`: `로컬`
- `주의사항`: `notes/cautions.md`
## 원칙
- `검사`: `그대로`
MD
  cat > "$d/plans/a.md" <<'MD'
## 행
- [ ] 보류-결정(질문) A 제목 등급: 상 — 인수: 사람: 확인: 검사 — 의존: 없음 — 영역: a — 등급: 상 — 능력: ios — 확인: 없음 — 종류: 버그
  결정: 설명 승인: 없음
  - 승인: 사람: 사용자
  설명: 결정: 등급: 중
```
- [ ] 예시 — 의존: 없음
```
## 기타
- [ ] 무관 — 의존: 없음
MD
  cat > "$d/expected" <<'MD'
## Rows
- [ ] hold-decision(질문) A 제목 등급: 상 — accept: human: 확인: 검사 — depends: none — area: a — grade: high — caps: ios — verify: 없음 — kind: bug
  decision: 설명 승인: 없음
  - approved: 사람: 사용자
  설명: 결정: 등급: 중
```
- [ ] 예시 — 의존: 없음
```
## 기타
- [ ] 무관 — 의존: 없음
MD
  mkdir -p "$d/notes" && printf '## 공통\n- [유효] 유효 설명\n- [메인 전용] M\n- [만료(2026-12-01, 줄)] E\n' > "$d/notes/cautions.md"
  cp "$d/CLAUDE.md" "$d/original"
  expect "Reject legacy key" 2 "" "$here/ap-config.sh" --root "$d" "계획 파일"
  expect "Preview the diff" 0 "+## Rows" "$script" --root "$d" --dry-run
  expect "Preview preserves settings" 0 "" cmp "$d/original" "$d/CLAUDE.md"
  expect "Preview preserves the row" 0 "" grep -qx '## 행' "$d/plans/a.md"
  expect "Migrate legacy settings and rows" 0 "" "$script" --root "$d"
  expect "Validate migrated settings" 0 "" "$here/ap-config.sh" --root "$d" --check
  expect "Preserve commands and explanations" 0 '- `check`: `echo 검사` (검사)' cat "$d/CLAUDE.md"
  expect "Preserve content outside settings" 0 '- `검사`: `그대로`' cat "$d/CLAUDE.md"
  expect "Preserve row prose, examples, and other sections" 0 "" diff -u "$d/expected" "$d/plans/a.md"
  expect "Migrate caution markers and keep their text" 0 "" sh -c 'printf "## 공통\n- [active] 유효 설명\n- [main-only] M\n- [expired(2026-12-01, 줄)] E\n" | diff -u - "$1"' _ "$d/notes/cautions.md"
  printf '## 기타\n- [ ] 보류-막힘 B 설명 — 인수: 비용: 검토 — 의존: A — 영역: b — 등급: 중' > "$d/plans/b.md"
  expect "Migrate plans with English settings" 0 "" "$script" --root "$d"
  expect "Migrate a plan without a Rows section" 0 "hold-blocked B 설명 — accept: cost: 검토 — depends: A — area: b — grade: mid" cat "$d/plans/b.md"
  expect "Lint the migrated row" 0 "" "$here/plan-lint.sh" --root "$d"
  expect "Migration is idempotent" 0 "" sh -c '"$1" --root "$2" --dry-run > "$2/diff" && test ! -s "$2/diff"' _ "$script" "$d"
  expect "Reject legacy status" 2 "" "$here/rowstate.sh" --state-dir "$d/state" set A status=진행
  local sd="$d/.autopilot/rows" rs="$here/rowstate.sh" old new
  mkdir -p "$sd/000.json"
  while read -r new old; do
    printf '{"row":"%s","status":"%s","grade":"상","session":"진행","folded":[{"status":"완료"}]}\n' "$new" "$old" > "$sd/$new.json"
  done <<'STATES'
in-progress 진행
pr-pending PR 대기
merge-pending 병합 대기
done 완료
hold-decision 보류-결정
hold-blocked 보류-막힘
cancelled 취소
STATES
  expect "Reading legacy state suggests migration" 2 "migrate-en.sh" "$rs" --state-dir "$sd" get pr-pending status
  expect "Starting a row preserves legacy state" 2 "migrate-en.sh" "$rs" --state-dir "$sd" begin done status=in-progress
  expect "Row selection stops on legacy state" 2 "migrate-en.sh" "$here/ap-status.sh" --root "$d" --state-dir "$sd" --next
  expect "Preview state migration" 0 "" sh -c '"$1" --root "$2" --dry-run > "$2/preview"' _ "$script" "$d"
  expect "Preview shows only the row and status" 0 "" grep -qxF 'pr-pending: PR 대기 -> pr-pending' "$d/preview"
  expect "Preview omits other fields" 1 "" grep -E 'session|folded|grade' "$d/preview"
  expect "Preview preserves original state" 0 "PR 대기" jq -r .status "$sd/pr-pending.json"
  local custom="$d/local rows\test"
  mkdir -p "$custom"
  cp "$sd/done.json" "$custom/done.json"
  expect "Select a custom state directory" 0 "" "$script" --root "$d" --state-dir "$custom"
  expect "Migrate the selected directory" 0 "done" "$rs" --state-dir "$custom" get done status
  expect "Preserve state in the other directory" 0 "진행" jq -r .status "$sd/in-progress.json"
  expect "Migrate state in the default directory" 0 "" "$script" --root "$d"
  for new in in-progress pr-pending merge-pending done hold-decision hold-blocked cancelled; do
    expect "Preserve other fields while migrating $new" 0 true jq -e --arg id "$new" '. == {row:$id, status:$id, grade:"상", session:"진행", folded:[{status:"완료"}]}' "$sd/$new.json"
  done
  expect "Done rows validate despite a legacy grade" 0 "" "$rs" --state-dir "$sd" check done
  expect "State migration is idempotent" 0 "" sh -c '"$1" --root "$2" --dry-run > "$2/diff" && test ! -s "$2/diff"' _ "$script" "$d"
  printf '\n%s\n' '- [ ] C 설명 — accept: human: 확인 — depends: none — area: c — 등급: 하' >> "$d/plans/b.md"
  expect "Reject a legacy decision field" 1 "" "$here/plan-lint.sh" --root "$d"
}

t_environment() {
  local d="$sandbox/env" sd="$sandbox/envst/rows" w="$sandbox/env-RW1" vf base tip
  local g="$here/../../review/github/gh-review.sh" o="$sandbox/envout"
  rv_box "$d" "$sandbox/envst" && mr_row "$d" "$sd" RW1 || { fails=$((fails+1)); return; }
  env_row() { "$here/row-check.sh" --root "$d" --state-dir "$sd" RW1; }
  env_review() { "$here/review-check.sh" --root "$d" --state-dir "$sd" RW1; }
  env_merge() { "$here/merge-row.sh" --root "$d" --state-dir "$sd" RW1; }
  env_cfg() {
    sed '/^- `check`/,$d' "$sandbox/config" > "$d/CLAUDE.md"
    printf '%s\n' "- \`check\`: \`$1\`" >> "$d/CLAUDE.md"; shift
    sed '1,/^- `check`/d' "$sandbox/config" >> "$d/CLAUDE.md"
    for line in "$@"; do printf '%s\n' "- \`${line%%=*}\`: \`${line#*=}\`"; done >> "$d/CLAUDE.md"
  }
  cp "$d/CLAUDE.md" "$sandbox/config"
  env_cfg 'test -f ready' 'preview setup=false' 'env setup=touch prepared' 'env doctor=test -f prepared && touch ready'
  expect "Setup takes precedence over its alias" 0 "touch prepared" "$here/ap-config.sh" --root "$d" "preview setup"
  expect "Run setup, diagnosis, and check in order" 0 "check passed" env_row
  expect "Run in the row worktree" 0 "" test -f "$w/ready"
  rm -f "$w/ready" "$w/prepared"
  expect "Run setup, diagnosis, and check in the preview" 0 "gates_ok=true" env_review
  env_cfg 'echo mention alice: missing prerequisite: GUI; exit 77'
  expect "An inline marker and exit 77 yield FAIL" 1 "check failed" env_row
  expect "Review also treats exit 77 without a marker as FAIL" 1 "check=77" env_review
  env_cfg 'touch ran' 'preview setup=echo setup-failed >&2; exit 77' 'env doctor=touch ran'
  expect "A failed legacy setup key also yields ERROR" 3 "setup-failed" env_row
  expect "Skip diagnosis and checks after setup fails" 1 "" test -e "$w/ran"
  env_cfg 'touch ran' 'env doctor=echo SDK-missing >&2; exit 2'
  expect "A failed diagnosis alone yields ERROR" 3 "SDK-missing" env_row
  expect "Failed review diagnosis yields ERROR" 3 "SDK-missing" env_review
  vf=$(ls -t "$sandbox/envst/verdicts/RW1/"*.json | head -1)
  expect "Preserve diagnosis log and last error line" 0 true jq -e '.gates.doctor.exit == 2 and .gates.check == null and (.error | contains("SDK-missing"))' "$vf"
  expect "Environment errors cannot be finalized as FAIL" 2 "ERROR" "$here/verdict.sh" --root "$d" finalize "$vf" FAIL --sink none
  env_cfg 'echo alice: missing prerequisite: GUI >&2; exit 2'
  expect "Recognize the marker even when make exits 2" 10 "alice: missing prerequisite: GUI" env_row
  expect "ERROR and ESCALATE preserve the cumulative FAIL count" 0 1 "$here/rowstate.sh" --state-dir "$sd" get RW1 check_fails
  expect "A check marker also yields ESCALATE in review" 10 "alice: missing prerequisite: GUI" env_review
  vf=$(ls -t "$sandbox/envst/verdicts/RW1/"*.json | head -1)
  expect "A prerequisite marker cannot be finalized as FAIL" 2 "ESCALATE" "$here/verdict.sh" --root "$d" finalize "$vf" FAIL --sink none
  expect "Finalize the verdict from the prerequisite marker" 10 "final.json" "$here/verdict.sh" --root "$d" finalize "$vf" ESCALATE --sink none
  expect "Preserve the exact marker line" 0 true jq -e '.note == "alice: missing prerequisite: GUI"' "${vf%.json}.final.json"
  env_cfg 'echo alice: 전제 없음: GUI >&2; exit 2'
  expect "The retired Korean marker yields FAIL, not ESCALATE" 1 "check=2" env_review
  echo .prepared >> "$d/.gitignore"
  env_cfg true 'env setup=touch .prepared' 'env doctor=test -f .prepared && echo tool-missing; exit 1'
  sed -i.bak 's/test -f RW1.txt/echo alice: missing prerequisite: display; exit 77/' "$d/docs/plans/plan_rv.md"
  rm -f "$d/docs/plans/plan_rv.md.bak"
  mr_main "$d" moved.txt moved || { fails=$((fails+1)); return; }
  expect "Local integration setup failure" 5 "tool-missing" env_merge
  base=$(git -C "$d" rev-parse HEAD); tip=$(git -C "$w" rev-parse HEAD)
  git -C "$d" worktree add -q --detach "$sandbox/envpv" "$base" && git -C "$sandbox/envpv" merge -q --no-verify --no-edit "$tip" || { fails=$((fails+1)); return; }
  env_gh() { "$g" --dir "$sandbox/envpv" --base "$base" --head "$tip" --branch srd-RW1 --dry-run --reviewer-cmd false --out "$o" "$@"; }
  expect "GitHub environment ERROR" 3 "tool-missing" env_gh
  rm -f "$sandbox/envpv/.prepared"
  expect "GitHub --no-prep skips diagnosis and escalates acceptance without reviewer" 10 "value=ESCALATE" env_gh --no-prep
  expect "Include the reason in the PR comment" 0 "alice: missing prerequisite: display" cat "$o/comment.md"
  expect "--no-prep also skips setup" 1 "" test -e "$sandbox/envpv/.prepared"
  mr_cfg "$d" -e '/env setup/d' -e '/env doctor/d' -e 's|`check`: `true`|`check`: `./check.sh`|' || { fails=$((fails+1)); return; }
  expect "Recognize the local integration acceptance marker" 11 "alice: missing prerequisite: display" env_merge
}

t_row-commit() {
  local d="$sandbox/commit" sd="$sandbox/commitst/rows" w="$sandbox/commit-P1"
  pr_box "$d" "$sandbox/commit.git" && pr_row "$d" "$sd" P1 || { fails=$((fails+1)); return; }
  commit_row() { "$here/row-commit.sh" --root "$d" --state-dir "$sd" P1 "$@"; }
  touch "$w/객체 파일" "$w/log" "$w/needed"
  git -C "$w" add log
  echo changed >> "$w/P1.txt"
  expect "Preview warns about a new out-of-scope path" 0 "객체 파일" commit_row --preview
  expect "Preview preserves the index" 0 "log" git -C "$w" diff --cached --name-only
  expect "PR mode still commits when there is a warning" 0 "needed" commit_row --exclude log --exclude "객체 파일"
  expect "Exclude already staged paths" 1 "" git -C "$w" ls-files --error-unmatch log
  expect "Keep excluded files on disk" 0 "" test -f "$w/객체 파일"
  expect "Commit the required new path" 0 "" git -C "$w" cat-file -e HEAD:needed
  sed -i.bak -e '/review env/d' -e 's/area: P1.txt/area: P1.txt, src\/**/' "$d/CLAUDE.md" "$d/docs/plans/plan_p.md"
  mkdir "$w/src"; touch "$w/src/ok"
  expect "In-scope paths and existing files produce no warning" 0 "" test -z "$(commit_row --preview --exclude log --exclude '객체 파일' 2>&1)"
  expect "Commit in local mode with a specified subject" 0 "local change" commit_row --exclude log --exclude '객체 파일' -m "local change"
  git -C "$w" checkout -q -b unexpected
  expect "Reject commits on another branch" 2 "row branch" commit_row
}

t_ap-config() {
  local cfg="$here/ap-config.sh"
  mk -e ''
  expect "Read the check command" 0 "make verify" "$cfg" --root "$sandbox" check
  expect "Read the time limit from the settings section" 0 "3600" "$cfg" --root "$sandbox" "time limit"
  expect "Read plan files and ignore later backticks" 0 "docs/plans/plan_*.md" "$cfg" --root "$sandbox" "plan files"
  expect "Validate a normal configuration" 0 "" "$cfg" --root "$sandbox" --check
  expect "Read an unquoted two-word key" 0 "3600" "$cfg" --root "$sandbox" time limit
  expect "Read the entire baseline test command" 0 "go test ./x -count=1 -run '^TestR$|^TestS$'; go -C server test ./y -count=1" "$cfg" --root "$sandbox" baseline tests
  mk -e 's/## autopilot/## autopilot\
- `codex rules`: `예`/'
  expect "The Codex rules setting only accepts on or off" 2 "" "$cfg" --root "$sandbox" --check
  # Reject empty commands in semicolon-separated executor and baseline test lists.
  local lk lv
  for lk in "baseline tests" "executor tests"; do
    for lv in 'go test ./x;; go test ./y' 'go test ./x;;' 'go test ./x;; ' '; go test ./x' ' ;' ' '; do
      good_md | awk -v k="$lk" -v v="$lv" 'BEGIN { p = sprintf("- %c%s%c: ", 96, k, 96) } index($0, p) == 1 { printf "%s%c%s%c\n", p, 96, v, 96; next } { print }' > "$sandbox/CLAUDE.md"
      expect "Reject an empty command in $lk '$lv'" 2 "Key $lk: invalid setting" "$cfg" --root "$sandbox" --check
    done
    # A single trailing separator, with optional whitespace, adds no empty command.
    for lv in 'go test ./x;' 'go test ./x; ' 'go test ./x ; go test ./y;  '; do
      good_md | awk -v k="$lk" -v v="$lv" 'BEGIN { p = sprintf("- %c%s%c: ", 96, k, 96) } index($0, p) == 1 { printf "%s%c%s%c\n", p, 96, v, 96; next } { print }' > "$sandbox/CLAUDE.md"
      expect "$lk accepts '$lv' with a trailing separator" 0 "" "$cfg" --root "$sandbox" --check
    done
  done
  mk -e ''
  mk -e '/^- `full check`/d'
  expect "Missing optional keys pass validation" 0 "" "$cfg" --root "$sandbox" --check
  expect "Direct read of an absent optional key exits 2" 2 "Key full check: invalid setting" "$cfg" --root "$sandbox" "full check"
  expect "Missing optional key yields empty output and exit 0" 0 "" "$cfg" --root "$sandbox" --optional "full check"
  if [ -z "$("$cfg" --root "$sandbox" --optional "full check")" ]; then echo "ok   Missing optional key produces no output"; else echo "FAIL Missing optional key produced output"; fails=$((fails+1)); fi
  expect "A present optional key returns its value" 0 "make verify" "$cfg" --root "$sandbox" --optional check
  expect "Optional lookup rejects unknown keys" 2 "unknown key" "$cfg" --root "$sandbox" --optional missing-key
  expect "Reject combining --optional and --check" 2 "--optional" "$cfg" --root "$sandbox" --optional --check
  mk -e 's/^- `merge`: `--no-ff`/- `merge`: missing/'
  expect "Optional lookup rejects an invalid value" 2 "Key merge: invalid setting" "$cfg" --root "$sandbox" --optional merge
  mk -e '/^- `full check`/d' -e 's/^## autopilot/## Settings/'
  expect "--optional exits 2 when the section is absent" 2 "## autopilot" "$cfg" --root "$sandbox" --optional "full check"
  mk -e '/^- `check`/d'
  expect "Reject a missing required key" 2 "Key check: invalid setting" "$cfg" --root "$sandbox" --check
  mk -e 's/`3600` seconds/60min/'
  expect "Reject a time limit without a backticked value" 2 "Key time limit: invalid setting" "$cfg" --root "$sandbox" --check
  mk -e 's/`3600`/`60min`/'
  expect "Show a valid time-limit example" 2 'example `7200`' "$cfg" --root "$sandbox" "time limit"
  expect "Reject a nonnumeric time limit" 2 "Key time limit" "$cfg" --root "$sandbox" "time limit"
  mk -e 's/`3600`/`0`/'
  expect "Reject zero as a time limit" 2 "Key time limit" "$cfg" --root "$sandbox" --check
  mk -e 's/`srd-{row}`/`srd-row`/'
  expect "Require a row placeholder in the branch pattern" 2 "Key branch" "$cfg" --root "$sandbox" --check
  mk -e 's/`off`/`maybe`/'
  expect "Reject an invalid parallel setting" 2 "Key parallel" "$cfg" --root "$sandbox" --check
  # Run budget keys: positive limits and an allow or hold policy for unknown quota.
  for v in 'max parallel:2:0' 'max rows:5:-1' 'quota unknown:hold:maybe'; do
    k="${v%%:*}"; t="${v#*:}"
    good_md | awk -v k="$k" -v v="${t%%:*}" '{ print } /^- .parallel./ { printf "- %c%s%c: %c%s%c\n", 96, k, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
    expect "Read $k" 0 "${t%%:*}" "$cfg" --root "$sandbox" --optional "$k"
    good_md | awk -v k="$k" -v v="${t#*:}" '{ print } /^- .parallel./ { printf "- %c%s%c: %c%s%c\n", 96, k, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
    expect "Reject invalid $k '${t#*:}'" 2 "Key $k: invalid setting" "$cfg" --root "$sandbox" --check
  done
  # Status recording requires a <row> placeholder.
  good_md | awk -v v='./rec <row> <trailers>' '{ print } /^- .parallel./ { printf "- %crecord status%c: %c%s%c\n", 96, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
  expect "Read the status recording command" 0 "./rec <row> <trailers>" "$cfg" --root "$sandbox" --optional "record status"
  expect "Validate configuration with status recording" 0 "" "$cfg" --root "$sandbox" --check
  good_md | awk -v v='./rec' '{ print } /^- .parallel./ { printf "- %crecord status%c: %c%s%c\n", 96, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
  expect "Require a row placeholder in the status record command" 2 "Key record status: invalid setting" "$cfg" --root "$sandbox" --optional "record status"
  # Baseline shrinking requires repository-relative path globs and a nonempty command.
  good_md | awk -v v='base/*.txt x/y.txt: ./shrink.sh -a "b: c"' '{ print } /^- .parallel./ { printf "- %cshrink baselines%c: %c%s%c\n", 96, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
  expect "Read the baseline shrink command" 0 'base/*.txt x/y.txt: ./shrink.sh -a "b: c"' "$cfg" --root "$sandbox" --optional "shrink baselines"
  expect "Validate configuration with baseline shrinking" 0 "" "$cfg" --root "$sandbox" --check
  for v in './shrink.sh' ': ./shrink.sh' 'base/x.txt: ' 'base/x.txt:   ' '/abs/x.txt: ./s' '../x.txt: ./s' 'a/../x.txt: ./s' 'a:b x.txt: ./s'; do
    good_md | awk -v v="$v" '{ print } /^- .parallel./ { printf "- %cshrink baselines%c: %c%s%c\n", 96, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
    expect "Reject invalid baseline shrinking setting '$v'" 2 "Key shrink baselines: invalid setting" "$cfg" --root "$sandbox" --check
  done
  mk -e 's/^- `merge`/- `merg`/'
  expect "Report a mistyped key" 2 "Key merg: unknown key" "$cfg" --root "$sandbox" --check
  mk -e 's/^- `merge`: `--no-ff`/- `check`: `make`/'
  expect "Report duplicate keys" 2 "Key check: duplicate entry" "$cfg" --root "$sandbox" --check
  mk -e 's/^## autopilot/## Settings/'
  expect "Reject a missing section" 2 "## autopilot" "$cfg" --root "$sandbox" --check
  rm -f "$sandbox/CLAUDE.md"
  expect "Reject a missing CLAUDE.md" 2 "CLAUDE.md" "$cfg" --root "$sandbox" check
  mk -e ''
  expect "Direct read of absent cautions exits 2" 2 "Key cautions: invalid setting" "$cfg" --root "$sandbox" cautions
  expect "Direct lookup rejects unknown keys" 2 "unknown key" "$cfg" --root "$sandbox" missing-key
  expect "Reject implicit root outside a repository" 2 "--root" env -C "$sandbox" "$cfg" check
  # Review levels require integer values for code, tests, and docs.
  good_md | awk -v v='code=2 test=1 docs=0' '{ print } /^- .parallel./ { printf "- %creview levels%c: %c%s%c\n", 96, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
  expect "Read review levels" 0 "code=2 test=1 docs=0" "$cfg" --root "$sandbox" --optional "review levels"
  for v in 'code=2 test=1' 'code=2 test=1 docs=x' 'code=2 test=1 docs=0 code=1' 'code=2 test=1 other=0'; do
    good_md | awk -v v="$v" '{ print } /^- .parallel./ { printf "- %creview levels%c: %c%s%c\n", 96, 96, 96, v, 96 }' > "$sandbox/CLAUDE.md"
    expect "Reject invalid review levels '$v'" 2 "Key review levels: invalid setting" "$cfg" --root "$sandbox" --check
  done
  # Generate the key table from spec_rows even outside a repository, escaping pipes in cells.
  expect "--table works outside a repository" 0 "| Key | Requirement | Format | Example |" env -C "$sandbox" "$cfg" --table
  local k n=0 pat
  for k in "plan files" check "full check" "codex rules" "executor tests" "baseline tests" "needs full" "preflight" branch merge "stamp check" "record status" "shrink baselines" "guardrails" cautions "intent diff" "t1 paths" "code paths" "docs check" "review levels" "time limit" "check target" parallel "max parallel" "max rows" "quota unknown" "review accounts" "serial prs" "submit audit" "sleep guard" "preview setup" "env setup" "env doctor" "review env" "check runs" "caps" "qa setup" "qa setup ios" "qa url" "qa timeout"; do
    pat=$(printf '| \140%s\140 |' "$k")
    if "$cfg" --table | grep -qF -e "$pat"; then n=$((n+1)); else echo "FAIL Table is missing key $k"; fails=$((fails+1)); fi
  done
  [ "$("$cfg" --table | grep -c '^| `')" = "$n" ] && echo "ok   Table has one row per key ($n)" || { echo "FAIL Table row count differs from the key count ($n)"; fails=$((fails+1)); }
  if "$cfg" --table | awk -F' [|] ' 'NR > 2 && NF != 4 { bad = 1 } END { exit bad }'; then echo "ok   Table cell pipes are escaped"; else echo "FAIL A table row has a column count other than four"; fails=$((fails+1)); fi
  expect "Reject a key combined with --table" 2 "cannot be combined with a key" "$cfg" --table check
}

# Each test gets a fresh repository with configuration, a plan, and a base commit.
# cs_cfg <line>: Add a setting after parallel in the configuration section.
cs_cfg() {
  printf '%s\n' "$1" > "$sandbox/cfg.tmp"
  sed -i.bak -e '/^- .parallel./r '"$sandbox/cfg.tmp" "$sandbox/cs/CLAUDE.md" && rm -f "$sandbox/cs/CLAUDE.md.bak"
}
cs_repo() {
  local d="$sandbox/cs"
  rm -rf "$d"; mkdir -p "$d/docs/plans" "$d/a" "$d/b" "$d/mig"
  git init -q "$d" || return 1
  cs_md > "$d/CLAUDE.md"
  cs_cfg '- `t1 paths`: `mig/ docs/*.md`'
  cat > "$d/docs/plans/plan_x.md" <<'MD'
- [ ] R1 example b/other.txt — area: b/**
## Rows
```
- [ ] R1 example b/other.txt — area: b/**
```
- [ ] R1 First row `b/extra.txt` `a/file b/other.txt` b/other.txt.bak — accept: test -f b/other.txt — depends: none — area: a/**, {b,c}/x.txt — grade: mid
- [ ] hold-decision(revisit) R2 Second — accept: true — depends: none — area: b/**
- [ ] R3 No area — accept: true — depends: none
MD
  echo base > "$d/a/f.txt"
  printf '.autopilot/\n' > "$d/.gitignore"
  mkdir -p "$d/.claude"
  printf '{"hooks":{"PreToolUse":[{"matcher":"Bash|Agent|SendMessage","hooks":[{"type":"command","command":"%s/claude-hook.sh"}]}]}}\n' "$here" > "$d/.claude/settings.json"
  git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@t commit -q -m base || return 1
}
cs_commit() { git -C "$sandbox/cs" add -A && git -C "$sandbox/cs" -c user.name=t -c user.email=t@t commit -q -m "$1"; }

t_changeset() {
  local cs="$here/changeset.sh" d="$sandbox/cs" base out none="$sandbox/none"
  cs_repo || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  base=$(git -C "$d" rev-parse HEAD)
  expect "No changes exits 0" 0 '"file_count": 0' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  echo more >> "$d/a/f.txt"; mkdir -p "$d/a/deep/er"; echo n > "$d/a/deep/er/new.txt"
  expect "In-scope changes including untracked files exit 0" 0 'a/deep/er/new.txt' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  echo x > "$d/b/other.txt"
  expect "An out-of-scope path exits 10" 10 '"b/other.txt"' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  expect "Report the out-of-scope reason" 10 'outside_area' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  echo y > "$d/b/extra.txt"
  outside_pass() {
    "$cs" --root "$d" R1 --base "$base" --state-dir "$none" > "$sandbox/change.json"
    jq '{row, head, base, tree:"t", gates_ok:true, final:false, t1:false, needs_judgment, gates:{changeset:.}}' "$sandbox/change.json" > "$sandbox/draft.json"
    "$here/verdict.sh" --root "$d" finalize "$sandbox/draft.json" PASS --sink none "$@"
  }
  expect "Acceptance text and partial matches cannot justify unlisted paths" 2 "" outside_pass --note "Required files"
  rm -f "$d/b/other.txt"
  expect "Even documented out-of-scope paths require rationale" 2 "" outside_pass
  expect "Documenting every out-of-scope path allows PASS with a note" 0 "" outside_pass --note "Required files"
  rm -f "$d/b/extra.txt"; echo y > "$d/b/x.txt"
  expect "Brace glob covers either listed path" 0 '"outside_area": []' "$cs" --root "$d" R1 --base "$base" --state-dir "$none"
  rm -f "$d/b/x.txt"
  echo s > "$d/mig/001.sql"
  expect "List paths matched by the configured T1 glob" 10 '"mig/001.sql"' "$cs" --root "$d" --base "$base" --state-dir "$none"
  rm -f "$d/mig/001.sql"
  mkdir -p "$d/docs/sub"; echo s > "$d/docs/sub/x.md"
  expect "A T1 star does not span directories" 0 '"t1_count": 0' "$cs" --root "$d" --base "$base" --state-dir "$none"
  rm -rf "$d/docs/sub"; echo s > "$d/docs/x.md"
  expect "T1 docs/*.md matches directly under docs" 10 '"docs/x.md"' "$cs" --root "$d" --base "$base" --state-dir "$none"
  rm -f "$d/docs/x.md"
  expect "--t1-paths overrides configuration" 10 '"a/f.txt"' "$cs" --root "$d" --base "$base" --t1-paths "a/f.txt" --state-dir "$none"
  expect "Missing plan row exits 2" 2 "Could not find row" "$cs" --root "$d" ZZ --base "$base" --state-dir "$none"
  expect "All changes are out of scope when a row has no area" 10 'outside_area' "$cs" --root "$d" R3 --base "$base" --state-dir "$none"
  expect "Missing base exits 2" 2 "state file" "$cs" --root "$d" R1 --state-dir "$none"
  expect "Reject an invalid base commit" 2 "is not a commit" "$cs" --root "$d" R1 --base nope --state-dir "$none"

  # Check state-provided base, overlapping work and worktree protection.
  git -C "$d" checkout -q -- .; git -C "$d" clean -fdq
  mkdir -p "$sandbox/st"; rm -f "$sandbox/st"/*.json
  rsh="$here/rowstate.sh"
  "$rsh" --state-dir "$sandbox/st" set R1 base="$base" worktree="$d"
  "$rsh" --state-dir "$sandbox/st" set R2 base="$base" worktree=/elsewhere
  mkdir -p "$d/b"; echo y > "$d/b/touch.txt"
  expect "Read the base from state and detect overlap with another row" 10 '"R2": [' "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  "$rsh" --state-dir "$sandbox/st" set R2 status=done
  expect "Ignore overlap with completed rows" 10 '"overlap": {}' "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  "$rsh" --state-dir "$sandbox/st" set R1 worktree=/elsewhere
  expect "Reject a missing recorded worktree" 2 "recorded worktree" "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  "$rsh" --state-dir "$sandbox/st" set R1 worktree="$d"
  rm -f "$d/b/touch.txt"

  # Read scope from the target plan and run in the recorded worktree.
  git -C "$d" worktree add -q "$sandbox/cs-wt" -b cs-wt
  "$rsh" --state-dir "$sandbox/st" set R1 worktree="$sandbox/cs-wt"
  mkdir -p "$sandbox/cs-wt/z"; echo z > "$sandbox/cs-wt/z/new.txt"
  sed -i.bak -e '/^- \[ \] R1 /s|{b,c}/x.txt — |{b,c}/x.txt, z/** — |' "$d/docs/plans/plan_x.md"; rm -f "$d/docs/plans/plan_x.md.bak"
  expect "Read scope from the plan in the main worktree" 0 '"outside_area": []' "$cs" --root "$sandbox/cs-wt" R1 --state-dir "$sandbox/st"
  expect "Use the recorded worktree from a different directory" 0 '"z/new.txt"' "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  sed -i.bak -e '/^- \[ \] R1 /s|, z/\*\* — | — |' "$d/docs/plans/plan_x.md"; rm -f "$d/docs/plans/plan_x.md.bak"
  git -C "$d" worktree remove --force "$sandbox/cs-wt"; git -C "$d" branch -q -D cs-wt
  "$rsh" --state-dir "$sandbox/st" set R1 worktree="$d"

  # Fold commits from the moved HEAD, include their paths, and record the result.
  echo c1 > "$d/a/c1.txt"; cs_commit "unexpected commit 1"
  echo c2 > "$d/a/c2.txt"; cs_commit "unexpected commit 2"
  mkdir -p "$sandbox/legacy"
  echo '{"row":"R1","status":"진행"}' > "$sandbox/legacy/R1.json"
  local unmoved
  unmoved=$(git -C "$d" rev-parse HEAD)
  expect "Stop before folding legacy state" 2 "migrate-en.sh" "$cs" --root "$d" R1 --base "$base" --state-dir "$sandbox/legacy"
  expect "Keep HEAD when migration is required" 0 "$unmoved" git -C "$d" rev-parse HEAD
  echo u > "$d/a/untracked.txt"
  expect "--no-fold reports without folding" 10 '"folded": false' "$cs" --root "$d" R1 --state-dir "$sandbox/st" --no-fold
  [ "$(git -C "$d" rev-list --count "$base..HEAD")" = 2 ] && echo "ok   --no-fold preserves HEAD" || { echo "FAIL --no-fold moved HEAD"; fails=$((fails+1)); }
  expect "Moved HEAD and folded changes yield exit 10" 10 '"head_moved": true' "$cs" --root "$d" R1 --state-dir "$sandbox/st"
  [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && echo "ok   Folding restores HEAD to base" || { echo "FAIL Folding did not restore HEAD to base"; fails=$((fails+1)); }
  out=$("$cs" --root "$d" R1 --state-dir "$sandbox/st" 2>&1)
  case "$out" in *'a/c1.txt'*'a/c2.txt'*'a/untracked.txt'*) echo "ok   Changes include folded files and untracked files" ;; *) echo "FAIL File list after folding: $out"; fails=$((fails+1)) ;; esac
  [ "$(jq -r '.folded[0].commits | length' "$sandbox/st/R1.json")" = 2 ] && echo "ok   State records two folded commits" || { echo "FAIL State record: $(cat "$sandbox/st/R1.json")"; fails=$((fails+1)); }
  expect "Reporting again after folding yields head_moved false" 0 '"head_moved": false' "$cs" --root "$d" R1 --state-dir "$sandbox/st"

  # The base is not an ancestor of HEAD.
  git -C "$d" reset -q --hard "$base"; git -C "$d" clean -fdq
  git -C "$d" checkout -q --detach "$base"
  echo z > "$d/z.txt"; cs_commit "unrelated history"
  local other; other=$(git -C "$d" rev-parse HEAD)
  git -C "$d" checkout -q --detach "$base"
  expect "Reject a base that is not an ancestor of HEAD" 2 "is not an ancestor" "$cs" --root "$d" --base "$other"

  # Intent diff command.
  cs_repo; base=$(git -C "$d" rev-parse HEAD)
  cs_cfg '- `intent diff`: `echo changed <base>`'
  expect "Intent diff output yields exit 10" 10 'intent_diff:' "$cs" --root "$d" --base "$base"
  expect "Pass the base commit to intent diff" 10 "changed $base" "$cs" --root "$d" --base "$base"
  sed -i.bak -e 's#echo changed <base>#false#' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  expect "A failed intent diff command requires judgment" 10 'intent_diff_failed' "$cs" --root "$d" --base "$base"
  sed -i.bak -e 's#`false`#`true`#' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  expect "Empty intent diff output passes" 0 '"needs_judgment": []' "$cs" --root "$d" --base "$base"

  # --head reviews between commits without touching HEAD, the worktree, or untracked files.
  local hd st2="$sandbox/st-head" h0
  cs_cfg '- `intent diff`: `echo intent <base> "$1"`'
  git -C "$d" worktree add -q "$sandbox/cs-hd" -b cs-hd
  echo h > "$sandbox/cs-hd/a/h.txt"; mkdir -p "$sandbox/cs-hd/b"; echo o > "$sandbox/cs-hd/b/out.txt"
  git -C "$sandbox/cs-hd" add -A && git -C "$sandbox/cs-hd" -c user.name=t -c user.email=t@t commit -q -m "tip to review"
  hd=$(git -C "$sandbox/cs-hd" rev-parse HEAD)
  echo dirty > "$sandbox/cs-hd/a/dirty.txt"; echo w > "$d/a/main-dirty.txt"
  mkdir -p "$st2"; "$here/rowstate.sh" --state-dir "$st2" set R1 base="$base" worktree=/elsewhere
  h0=$(git -C "$d" rev-parse HEAD)
  expect "--head can review in the main worktree without a recorded worktree" 10 '"b/out.txt"' "$cs" --root "$d" R1 --head "$hd" --state-dir "$st2"
  out=$("$cs" --root "$d" R1 --head "$hd" --state-dir "$st2" 2>&1)
  case "$out" in *dirty*) echo "FAIL --head included worktree or untracked changes: $out"; fails=$((fails+1)) ;; *) echo "ok   --head includes only committed changes" ;; esac
  case "$out" in *"intent $base $hd"*) echo "ok   --head supplies its commit as the intent diff tip" ;; *) echo "FAIL Intent diff arguments: $out"; fails=$((fails+1)) ;; esac
  case "$out" in *'"folded": false'*'"head_moved": false'*|*'"head_moved": false'*'"folded": false'*) echo "ok   --head leaves commits unfolded" ;; *) echo "FAIL --head reported folding: $out"; fails=$((fails+1)) ;; esac
  [ "$(git -C "$d" rev-parse HEAD)" = "$h0" ] && [ -f "$d/a/main-dirty.txt" ] && [ -f "$sandbox/cs-hd/a/dirty.txt" ] && echo "ok   --head preserves HEAD and the worktree" || { echo "FAIL --head changed Git state"; fails=$((fails+1)); }
  expect "Reject a base that is not an ancestor of --head" 2 "is not an ancestor" "$cs" --root "$d" --base "$hd" --head "$base"
  expect "Reject an invalid --head commit" 2 "is not a commit" "$cs" --root "$d" --base "$base" --head nope
  git -C "$d" worktree remove --force "$sandbox/cs-hd"; git -C "$d" branch -q -D cs-hd; rm -f "$d/a/main-dirty.txt"
}

# brief_box: Set up a project and isolated home for brief.sh tests.
brief_box() {
  rm -rf "$sandbox/docs" "$sandbox/home"; mkdir -p "$sandbox/docs/plans" "$sandbox/home/.claude"
  { good_md | sed '/^- `guardrails`/a\
- `cautions`: `docs/plans/cautions.md`
'
    cat <<'MD'

## Checks before committing
- Require a check stamp before committing.

## 서브에이전트 브리프에 항상 넣을 규칙
- Check disk space before starting.
- Rules can be adapted by the GM.

| Rule and intent | Supporting check |
|---|---|
| Ruleset neutrality: keep 5e terms out of the engine. | `make lint` |
| Preserve scope | Ledger test |
MD
  } > "$sandbox/CLAUDE.md"
  printf 'lint:\n\tgo vet ./...\nverify: lint\n' > "$sandbox/Makefile"
  cat > "$sandbox/home/.claude/CLAUDE.md" <<'MD'
# Global

## Code conventions
Prefer a clear structure.

## Unrelated section
- Unrelated line
MD
  cat > "$sandbox/docs/plans/plan_a.md" <<'MD'
# Plan A

## Rows
- [ ] **R5 Restore missing paths:** Read [Design](design_a.md) and `docs/plans/plan_b.md`
  - 왜: Handoff R4(abc1234): read [Remaining design](design_c.md)
- [ ] R5b Combat joins
- [x] R4 Completed row — handoff: R5 takes the remaining work
- [ ] R6 Other work — Note from R5

#### R5
Details for row R5.

#### R6
Details for row R6.
MD
  echo "# Design" > "$sandbox/docs/plans/design_a.md"
  echo "# Remaining design" > "$sandbox/docs/plans/design_c.md"
  cat > "$sandbox/docs/plans/plan_b.md" <<'MD'
# Plan B

## Rows
| Row | Status |
| --- | --- |
| T1-2c. Dice | Open |
| T1-2b. Intervention | Open |
MD
  cat > "$sandbox/docs/plans/cautions.md" <<'MD'
# 주의사항

Ignore this explanatory paragraph.

## 공통

- [유효] 2026-11-28: "Active shared caution"
- [메인 전용] 2026-11-30: "Main agent caution"
- [만료(2026-12-08, 12-01 줄)] 2026-11-29: "Expired caution"

## plan_a

- [유효] Plan A only

## plan_b

- [유효] Plan B only
MD
}
# brief <args...>: Run brief.sh with the sandbox HOME.
brief() { env HOME="$sandbox/home" "$here/brief.sh" --root "$sandbox" "$@"; }

t_brief() {
  local out="$sandbox/out.md"
  brief_box
  expect "Skip completed rows in briefs" 2 "" brief R4
  expect "Assemble the brief for R5" 0 "" brief R5
  brief R5 > "$out" 2>&1
  expect "Header contains the row and plan" 0 "" grep -qxF "<!-- brief.sh row=R5 plan=docs/plans/plan_a.md -->" "$out"
  expect "Find a row with a bold ID" 0 "" grep -qF "R5 Restore missing paths" "$out"
  expect "R5b does not match R5" 1 "" grep -qF "R5b Combat" "$out"
  expect "Include the heading for the requested row" 0 "" grep -qF "Details for row R5." "$out"
  expect "Omit headings for other rows" 1 "" grep -qF "Details for row R6." "$out"
  expect "Include the indented rationale and handoff lines" 0 "" grep -qF "왜: Handoff R4(abc1234)" "$out"
  expect "Omit other rows that merely mention this row" 1 "" grep -qF "R5 takes the remaining work" "$out"
  expect "Include linked documents in Read first" 0 "" grep -qxF -- "- docs/plans/design_a.md" "$out"
  expect "Include links from indented lines" 0 "" grep -qxF -- "- docs/plans/design_c.md" "$out"
  expect "Include repository-relative paths in Read first" 0 "" grep -qxF -- "- docs/plans/plan_b.md" "$out"
  expect "Include the project guardrails" 0 "" grep -qF "| Ruleset neutrality: keep 5e terms out of the engine. |" "$out"
  expect "Omit the project section describing full checks" 1 "" grep -qF "Require a check stamp before committing." "$out"
  expect "Omit the full check command" 1 "" grep -qF "make verify" "$out"
  expect "Include executor test commands" 0 "" grep -qF '`go test`, `dart format`' "$out"
  expect "Point executor tests only at the diff's paths" 0 "" grep -qF 'Point them only at the diff'"'"'s paths. Run row acceptance and report results.' "$out"
  expect "Always include a configured baseline test command" 0 "" grep -qxF -- "- Always run before finishing regardless of the diff (\`baseline tests\`): \`go test ./x -count=1 -run '^TestR$|^TestS$'\`, \`go -C server test ./y -count=1\`." "$out"
  expect "Assign the full check to the main agent" 0 "" grep -qF "Do not run full checks" "$out"
  cp "$sandbox/CLAUDE.md" "$sandbox/CLAUDE.md.local"
  sed -i.bak '/^- `guardrails`/a\
- `review env`: `github-pr`
' "$sandbox/CLAUDE.md" && rm -f "$sandbox/CLAUDE.md.bak"
  brief R5 > "$out" 2>&1
  expect "PR mode limits local tests to those exercising the diff" 0 "" grep -qF 'Locally run only the tests that exercise your diff: test files in the diff and tests the test tool selects from the diff'"'"'s paths (`executor tests`: `go test`, `dart format`). Never search for other tests.' "$out"
  expect "PR mode omits the local-mode test instruction" 1 "" grep -qF 'Point them only at the diff'"'"'s paths. Run row acceptance and report results.' "$out"
  mv "$sandbox/CLAUDE.md.local" "$sandbox/CLAUDE.md"
  expect "Include working rules" 0 "" grep -qxF "## Working rules" "$out"
  expect "Include instructions for failed intent checks" 0 "" grep -qF "Never change checks or exception markers" "$out"
  expect "Include reporting requirements" 0 "" grep -qF "Report: changed files" "$out"
  expect "Keep limitations and follow-ups in the report" 0 "" grep -qF "Keep limitations and follow-ups in the report and out of comments" "$out"
  expect "Omit the global CLAUDE.md" 1 "" grep -qF "Prefer a clear structure." "$out"
  expect "Omit unrelated global sections" 1 "" grep -qF "Unrelated line" "$out"
  expect "Include the T1-2c guardrail from the table" 0 "T1-2c. Dice" brief T1-2c
  expect "Include the work procedure" 0 "" grep -qxF "## Work procedure" "$out"
  expect "Include rules for classifying task entry" 0 "" grep -qF "Classify the start first" "$out"
  expect "Cite the work procedure and principles table" 0 "" grep -qE "^<!-- source: .*/skills/work/principles.tsv sha256:" "$out"
  expect "Use the default principles if no kind is specified" 0 "" grep -qxF "## Principles (kind: default)" "$out"
  expect "Always include common principles" 0 "" grep -qxF "### Minimal changes" "$out"
  expect "Omit source principle headers" 1 "" grep -qF "disable-model-invocation" "$out"
  expect "Cite included principle files" 0 "" grep -qE "^<!-- source: .*/skills/work/principles/prove-it-works.md sha256:" "$out"
  expect "Default principles exclude bug-specific rules" 1 "" grep -qxF "### Fix root causes" "$out"
  sed -i.bak 's/^- \[ \] R6 Other work/- [ ] R6 Other work — kind: 버그/' "$sandbox/docs/plans/plan_a.md"
  brief R6 > "$out" 2>&1
  expect "Include the requested bug principle bundle" 0 "" grep -qxF "## Principles (kind: 버그)" "$out"
  expect "Bug principles include root-cause investigation" 0 "" grep -qxF "### Fix root causes" "$out"
  expect "Deduplicate repeated principles" 0 "1" sh -c 'grep -cxF "### Prove it works" "$1"' _ "$out"
  sed -i.bak 's/ — kind: 버그/ — kind: feature/' "$sandbox/docs/plans/plan_a.md"
  brief R6 > "$out" 2> "$sandbox/brief-err"
  expect "Include the English feature kind's principles" 0 "" grep -qxF "### Model the domain" "$out"
  expect "A known kind prints no warning" 1 "" grep -qF "unknown row kind" "$sandbox/brief-err"
  sed -i.bak 's/ — kind: feature/ — kind: 리팩터/' "$sandbox/docs/plans/plan_a.md"
  brief R6 > "$out" 2>&1
  expect "Map a Korean kind alias to its English bundle" 0 "" grep -qxF "### Subtract before adding" "$out"
  sed -i.bak 's/ — kind: 리팩터/ — kind: nonsense/' "$sandbox/docs/plans/plan_a.md"
  expect "Warn about an unknown kind" 0 "unknown row kind 'nonsense'" brief R6
  brief R6 > "$out" 2>/dev/null
  expect "An unknown kind uses the default principles" 0 "" grep -qxF "### Test observable behavior" "$out"
  expect "An unknown kind omits feature principles" 1 "" grep -qxF "### Model the domain" "$out"
  # Only a real "— kind:" field selects the kind, not "kind:" in the row text.
  sed -i.bak 's/ — kind: nonsense/ — Header reads (kind: nonsense)`;/' "$sandbox/docs/plans/plan_a.md"
  brief R6 > "$out" 2> "$sandbox/brief-err"
  expect "Ignore kind: inside row text" 1 "" grep -qF "unknown row kind" "$sandbox/brief-err"
  expect "Row text kind: keeps the default principles" 0 "" grep -qxF "## Principles (kind: default)" "$out"
  sed -i.bak 's/(kind: nonsense)`;/(kind: nonsense)`; — kind: bug/' "$sandbox/docs/plans/plan_a.md"
  brief R6 > "$out" 2> "$sandbox/brief-err"
  expect "Read the kind field after row text with kind:" 0 "" grep -qxF "## Principles (kind: bug)" "$out"
  expect "The kind field after row text prints no warning" 1 "" grep -qF "unknown row kind" "$sandbox/brief-err"
  sed -i.bak 's/ — Header reads.*$/ — kind: 버그/' "$sandbox/docs/plans/plan_a.md"
  brief R6 > "$out" 2>&1
  expect "--check validates procedures and principles" 0 "" brief --check "$out"
  sed '/^## Work procedure$/d' "$out" > "$sandbox/out2.md"
  expect "Report a missing Work procedure section" 2 "Work procedure section" brief --check "$sandbox/out2.md"
}

t_brief-cautions() {
  local out="$sandbox/out.md"
  brief_box
  brief R5 > "$out" 2>&1
  expect "Print active cautions without tags" 0 "" grep -qxF -- '- 2026-11-28: "Active shared caution"' "$out"
  expect "Omit main-only cautions" 1 "" grep -qF "Main agent caution" "$out"
  expect "Omit expired cautions" 1 "" grep -qF "Expired caution" "$out"
  expect "Include cautions for the row's plan" 0 "" grep -qF "Plan A only" "$out"
  expect "Include cautions from other plans" 0 "" grep -qF "Plan B only" "$out"
  expect "Print a level-three heading per section" 0 "" grep -qxF "### plan_b" "$out"
  printf -- '- Untagged caution\n' >> "$sandbox/docs/plans/cautions.md"
  expect "Reject a caution entry without a marker" 2 "cautions.md:18: missing or invalid marker" brief R5
  brief_box
  sed -i.bak 's/^- \[유효\] 2026-11-28/- [유요] 2026-11-28/' "$sandbox/docs/plans/cautions.md"
  expect "Reject an unknown caution marker" 2 "missing or invalid marker" brief R5
  printf '# Cautions\n\n## General\n\n- [active] English active\n- [main-only] English main\n- [expired(2026-12-08, line)] English expired\n' > "$sandbox/docs/plans/cautions.md"
  brief R5 > "$out" 2>&1
  expect "Print English active cautions" 0 "" grep -qxF -- '- English active' "$out"
  expect "Omit English main-only cautions" 1 "" grep -qF "English main" "$out"
  expect "Omit English expired cautions" 1 "" grep -qF "English expired" "$out"
  brief_box
  printf '# 주의사항\n\n## 공통\n\n- [메인 전용] M\n' > "$sandbox/docs/plans/cautions.md"
  expect "Require an active caution entry" 2 "has no active entries" brief R5
  rm -f "$sandbox/docs/plans/cautions.md"
  expect "Report a missing cautions source" 2 "Cautions file" brief R5
}

t_brief-sources() {
  brief_box
  local out="$sandbox/sources.md" hash
  hash=$(shasum -a 256 "$sandbox/docs/plans/cautions.md" | cut -d' ' -f1)
  brief R5 > "$out"
  expect "Cite the cautions with their source hash" 0 "" grep -qxF "<!-- source: docs/plans/cautions.md sha256:$hash -->" "$out"
  expect "Emit only English header markers" 1 "" grep -qE '^<!-- (brief\.sh 행=|출처:)' "$out"
  sed -i.bak 's/^## 서브에이전트 브리프에 항상 넣을 규칙$/## Executor rules/' "$sandbox/CLAUDE.md"
  expect "Report a missing guardrails section" 2 "Guardrails section '## 서브에이전트 브리프에 항상 넣을 규칙' is missing from CLAUDE.md" brief R5
  expect "Report a missing guardrails source during --check" 2 "Guardrails section" brief --check "$sandbox/CLAUDE.md"
  brief_box
  printf 'verify:\n' > "$sandbox/Makefile"
  expect "Require the guardrail make target in the root Makefile" 2 '`make lint`, but the root Makefile has no such target' brief R5
  brief_box
  expect "Reject a missing plan row" 2 "Could not find row R9 in plan files" brief R9
  sed -i.bak -e '/^- `baseline tests`/d' "$sandbox/CLAUDE.md"; rm -f "$sandbox/CLAUDE.md.bak"
  brief R5 > "$sandbox/out.md" 2>&1
  expect "Omit the baseline test line when its key is absent" 1 "" grep -qF "Always run these before finishing" "$sandbox/out.md"
  # Prefer a checklist row over an example table row with the same ID.
  printf -- '| R4 Example | Closed |\n| R5 Example | R9 |\n| R7 Table-only row | Open |\n' >> "$sandbox/docs/plans/plan_b.md"
  expect "A table example cannot reopen a checked row" 2 "" brief R4
  expect "Prefer checklist rows over table rows from another file" 0 "R5 Restore missing paths" brief R5
  expect "Fall back to a table row when there is no checklist row" 0 "R7 Table-only row" brief R7
  # Match ap-status.sh and plan-row.sh by ignoring fences and sections outside Rows.
  printf -- '\n```\n- [ ] R5 Example row\n```\n' >> "$sandbox/docs/plans/plan_b.md"
  expect "Ignore examples inside fenced blocks" 0 "R5 Restore missing paths" brief R5
  printf -- '\n## Notes\n- [ ] R5 Row outside the section\n## Rows\n' >> "$sandbox/docs/plans/plan_b.md"
  expect "Ignore rows outside the Rows section" 0 "R5 Restore missing paths" brief R5
  printf -- '- [ ] R5 Duplicate ID\n' >> "$sandbox/docs/plans/plan_b.md"
  expect "Detect a duplicate row in two plans" 2 "Row R5 appears in multiple places" brief R5
}

t_skill-text() {
  local skill="$here/../../review/SKILL.md" ap="$here/../SKILL.md"
  local work="$here/../../work/SKILL.md" qa_readme="$here/../../review/github/README.md"
  local name description expected phrase
  while IFS='|' read -r name expected phrase; do
    description=$(sed -n '2,/^---$/s/^description: //p' "$here/../../$name/SKILL.md")
    expect "$name description $([ "$expected" = 0 ] && echo includes || echo excludes) '$phrase'" \
      "$expected" "" grep -qiF -- "$phrase" <<< "$description"
  done <<'PHRASES'
consult|0|/alice:consult
consult|0|ask several models
consult|1|get advice
consult|1|I cannot decide
consult|1|gather ideas
review|0|/alice:review
review|0|alice review
review|0|autopilot row verdicts
review|0|use the built-in code review
review|1|review my code
review|1|review my changes
PHRASES
  local verify_rule='When the project has `qa setup`, every row that changes what users see must include `— verify: <scenario>` with concrete steps and an observable expected result.'
  expect "Autopilot links to the review skill" 0 "" grep -qF '../review/SKILL.md' "$ap"
  expect "Autopilot links to the work skill" 0 "" grep -qF '../work/SKILL.md' "$ap"
  expect "Autopilot tells planners when and how to write a verify scenario" 0 "" grep -qF "$verify_rule" "$ap"
  expect "Work tells executors when and how to write a verify scenario" 0 "" grep -qF "$verify_rule" "$work"
  expect "The review README gives a good verify scenario" 0 "" grep -qF -- '- Good scenario — `— verify: ' "$qa_readme"
  expect "The review README gives a bad verify scenario" 0 "" grep -qF -- '- Bad scenario — `— verify: ' "$qa_readme"
  expect "The review README explains the verdict for a vague scenario" 0 "" grep -qF 'QA reports `blocked` and the review ends in `ERROR`' "$qa_readme"
  expect "Review starts without the executor conversation" 0 "" grep -qF 'Exclude the work session conversation' "$skill"
  expect "Review does not edit the code" 0 "" grep -qF 'Never edit code, commit or push' "$skill"
  expect "Include the comment review instruction" 0 "" grep -qF 'comment-audit.md' "$skill"
  expect "Adversarial review uses the advisor from the model table" 0 "" grep -qF 'ask.sh --panel' "$skill"
  expect "Comment review is read-only" 0 "" grep -qF 'Report only. Do not edit files' "$here/../../review/comment-audit.md"
  expect "Adversarial review is read-only" 0 "" grep -qF 'Do not edit files' "$here/../../review/adversarial.md"
  expect "Include the absolute row worktree path" 0 "" grep -qF 'absolute row worktree path' "$skill"
  expect "Include the diff range" 0 "" grep -qF 'diff range base..head' "$skill"
  # Main agent instructions require background runs, one check at a time.
  expect "Run long operations in the background before ending the turn" 0 "" grep -qF 'Always launch in the background and end the turn' "$ap"
  expect "Run only the next step" 0 "" grep -qF 'choose only the next step and launch it in the background' "$ap"
  expect "Sample instructions forbid loops around the steps" 0 "" grep -qF 'Never await a single script loop' "$ap"
  expect "Do not use claude -p for this turn" 0 "" grep -qF 'claude -p' "$ap"
  expect "Start background wait immediately after submitting a PR" 0 "" grep -qF 'Immediately after submit in the same turn' "$ap"
  expect "Use --until-merged after ESCALATE" 0 "" grep -qF 'pr-row.sh wait <row> --until-merged' "$ap"
  expect "Sync merges that occurred outside the session" 0 "" grep -qF 'Startup sync picks up merges made while the session was closed' "$ap"
  expect "Treat exit 31 as waiting for an occupied slot" 0 "" grep -qF 'A busy executor (dispatch exit 31) also means wait' "$ap"
  expect "Failed and PR-pending rows do not occupy a slot" 0 "" grep -qF 'awaiting FAIL fixes or pr-pending release their executor' "$ap"
  expect "Include the interruption recovery procedure" 0 "" grep -qF 'interrupted status `interrupted`' "$ap"
}

t_manifests() {
  local root plugin market ver
  root=$(cd "$here/../../../.." && pwd)
  plugin="$root/plugin/.claude-plugin/plugin.json"
  market="$root/.claude-plugin/marketplace.json"
  expect "plugin.json parses" 0 "" jq -e . "$plugin"
  expect "marketplace.json parses" 0 "" jq -e . "$market"
  expect "Marketplace distributes only plugin/" 0 "" jq -e '.plugins[0].source == "./plugin"' "$market"
  expect "Root skills is a symlink" 0 "" test -L "$root/skills"
  expect "Legacy review path resolves to the moved script" 0 "" \
    test "$root/skills/review/github/gh-review.sh" -ef "$root/plugin/skills/review/github/gh-review.sh"
  expect "Root hooks is a symlink" 0 "" test -L "$root/hooks"
  expect "Legacy hook path resolves to the moved script" 0 "" \
    test "$root/hooks/register.tsx" -ef "$root/plugin/hooks/register.tsx"
  ver=$(jq -r '.version // empty' "$plugin" 2>/dev/null)
  expect "plugin.json carries a semver version" 0 "" bash -c '[[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]' _ "$ver"
  expect "marketplace.json carries a semver version" 0 "" bash -c '[[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]' _ "$(jq -r '.plugins[0].version // empty' "$market" 2>/dev/null)"
  expect "marketplace plugin version matches plugin.json" 0 "" test "$ver" = "$(jq -r '.plugins[0].version // empty' "$market" 2>/dev/null)"
  expect "CHANGELOG.md has an entry for the plugin version" 0 "" grep -E "^## \\[?$(printf '%s' "$ver" | sed 's/\./\\./g')\\]?" "$root/CHANGELOG.md"

  local -a image_names=( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.gif' -o -iname '*.webp' )
  expect "No non-image file under plugin/ is 256 KiB or larger" 0 "" \
    test -z "$(find "$root/plugin" -type f ! \( "${image_names[@]}" \) -size +262143c)"
  expect "No image under plugin/ is 2 MB or larger" 0 "" \
    test -z "$(find "$root/plugin" -type f \( "${image_names[@]}" \) -size +1999999c)"

  local smoke_home plugin_help installed skill item
  smoke_home=$(mkdir -p "$sandbox/plugin-home" && cd "$sandbox/plugin-home" && pwd -P) ||
    { echo "FAIL cannot create isolated plugin HOME"; fails=$((fails+1)); return; }
  smoke_claude() (
    cd "$smoke_home" || exit 1
    env -i PATH="$PATH" HOME="$smoke_home" CLAUDE_CONFIG_DIR="$smoke_home/.claude" \
      TMPDIR="$TMPDIR" CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 claude "$@"
  )

  if ! plugin_help=$(smoke_claude plugin --help 2>/dev/null) ||
     ! grep -Eq '^[[:blank:]]+validate([[:blank:]]|$)' <<< "$plugin_help" ||
     ! grep -Eq '^[[:blank:]]+test([[:blank:]]|$)' <<< "$plugin_help"; then
    echo "skipped: claude CLI not available"
    return
  fi

  expect "Run hooks/register.test.tsx" 0 "hooks/register.test.tsx" smoke_claude plugin test "$root/plugin"
  expect "Claude validates plugin.json" 0 "" smoke_claude plugin validate "$plugin"
  expect "Claude validates marketplace.json" 0 "" smoke_claude plugin validate "$market"
  expect "Add the local marketplace" 0 "" smoke_claude plugin marketplace add "$root"
  expect "Install alice from the local marketplace" 0 "" smoke_claude plugin install alice@alice-plugin --scope user
  installed=$(smoke_claude plugin list --json |
    jq -er '.[] | select(.id == "alice@alice-plugin" and .enabled and .scope == "user") | .installPath')
  case "$installed" in
    "$smoke_home"/.claude/plugins/cache/*) ;;
    *) echo "FAIL alice@alice-plugin is missing from the isolated plugin cache"; fails=$((fails+1)); return ;;
  esac
  for item in skills hooks; do
    expect "Install excludes the root $item symlink" 0 "" test ! -L "$installed/$item"
  done
  for skill in autopilot consult init review work; do
    expect "Installed skill $skill" 0 "" test -s "$installed/skills/$skill/SKILL.md"
  done
  expect "Installed hooks.json registers hooks/register.tsx" 0 "" \
    jq -e '.modules | index("./register.tsx") != null' "$installed/hooks/hooks.json"
  expect "Installed hook register" 0 "" test -s "$installed/hooks/register.tsx"
  for item in docs CLAUDE.md CHANGELOG.md CONTRIBUTING.md SECURITY.md; do
    expect "Install excludes $item" 0 "" test ! -e "$installed/$item"
  done
}

wrapped_form() {
  local f="$1" d out
  [ "$(tail -n 1 "$f")" = 'main "$@"; exit' ] || { echo "Last line differs from 'main \"\$@\"; exit'"; return 1; }
  d=$(mktemp -d "${TMPDIR:-/tmp}/ap-form.XXXXXX") || return 1
  sed '$d' "$f" > "$d/body.sh"
  out=$(env -i PATH=/usr/bin:/bin /bin/bash --noprofile --norc -c '
    ap_skip() { if [[ $BASH_COMMAND == "source \"\$1\"" || $BASH_COMMAND == "declare -F" ]]; then return 0; fi; echo "TOP $BASH_COMMAND"; return 1; }
    shopt -s extdebug; set -T; trap ap_skip DEBUG
    source "$1"; declare -F' _ "$d/body.sh" 2>&1 </dev/null | grep -vx 'declare -f ap_skip')
  rm -rf "$d"
  if [ "$out" != 'declare -f main' ]; then echo "Commands or functions appear outside main (static inspection: $(printf '%s' "$out" | head -c 200))"; return 1; fi
}

t_script-form() {
  local f n why d
  for f in "$here"/*.sh; do
    n=$(basename "$f"); [ "$n" = aplock.sh ] && continue
    if why=$(wrapped_form "$f"); then echo "ok   $n: script body and invocation follow the main entry point convention"; else echo "FAIL $n: $why"; fails=$((fails+1)); fi
  done
  if grep -q '^main "\$@"' "$here/aplock.sh"; then echo "FAIL aplock.sh wraps a sourced helper in main"; fails=$((fails+1)); else echo "ok   aplock.sh remains a sourced helper"; fi
  d=$(mktemp -d "${TMPDIR:-/tmp}/ap-form.XXXXXX") || return
  printf '%s\n' 'main() {' 'echo a' '}' 'echo outside main' 'helper() { :; }' 'main "$@"; exit' > "$d/early.sh"
  printf '%s\n' "touch $d/made" 'main() {' 'echo a' '}' 'main "$@"; exit' > "$d/top.sh"
  printf '%s\n' "x=\$(touch $d/made2)" 'main() {' 'echo a' '}' 'main "$@"; exit' > "$d/subst.sh"
  printf '%s\n' 'main() {' 'echo a' '}' "touch $d/made3" 'main "$@"; exit' > "$d/after.sh"
  printf '%s\n' 'main() {' 'echo a' '}' 'main "$@"; exit' > "$d/good.sh"
  for n in early top subst after; do
    if wrapped_form "$d/$n.sh" >/dev/null; then echo "FAIL Script form check accepted code outside main ($n)"; fails=$((fails+1)); else echo "ok   Script form check rejects code outside main ($n)"; fi
  done
  if [ -e "$d/made" ] || [ -e "$d/made2" ] || [ -e "$d/made3" ]; then echo "FAIL Script form check ran code outside main"; fails=$((fails+1)); else echo "ok   Script form check is static"; fi
  if BASH_ENV="$d/top.sh" wrapped_form "$d/good.sh" >/dev/null; then echo "ok   BASH_ENV does not cause a false failure"; else echo "FAIL BASH_ENV caused valid form to fail"; fails=$((fails+1)); fi
  rm -rf "$d"
}

# overwrite_in_place <file> <lines...>: Truncate the file and rewrite its lines using the same inode.
overwrite_in_place() { local f="$1"; shift; printf '%s\n' "$@" > "$f"; }

wait_for_line() {
  local i
  for ((i = 0; i < $3 * 20; i++)); do grep -qx "$2" "$1" 2>/dev/null && return 0; sleep 0.05; done
  return 1
}

t_script-live() {
  local d out rc k pid; d=$(mktemp -d "${TMPDIR:-/tmp}/ap-live.XXXXXX") || return
  printf '%s\n' '#!/bin/bash' 'main() {' 'echo start' 'sleep 2' 'echo middle' 'echo end' '}' '' 'main "$@"; exit' > "$d/wrapped.sh"
  printf '%s\n' '#!/bin/bash' 'echo start' 'sleep 2' 'echo middle' 'echo end' > "$d/plain.sh"
  chmod +x "$d/wrapped.sh" "$d/plain.sh"
  for k in wrapped plain; do
    "$d/$k.sh" > "$d/$k.out" 2>&1 & pid=$!
    wait_for_line "$d/$k.out" start 10 || { echo "FAIL $k: timed out waiting to start"; fails=$((fails+1)); }
    overwrite_in_place "$d/$k.sh" '#!/bin/bash' 'if then ((( syntax error' 'echo changed'
    wait "$pid"; echo "$?" > "$d/$k.rc"
  done
  out=$(cat "$d/wrapped.out"); rc=$(cat "$d/wrapped.rc")
  if [ "$rc" -eq 0 ] && [ "$out" = "$(printf 'start\nmiddle\nend')" ]; then echo "ok   Wrapped script finishes even when the file changes during the run"; else echo "FAIL Wrapped script failed after file changes (exit $rc): $out"; fails=$((fails+1)); fi
  if [ "$(cat "$d/plain.out")" = "$(printf 'start\nmiddle\nend')" ] && [ "$(cat "$d/plain.rc")" -eq 0 ]; then echo "FAIL The unwrapped control script did not reproduce the live edit failure"; fails=$((fails+1)); else echo "ok   A live edit interrupts the unwrapped control script"; fi
  rm -rf "$d"
}

t_brief-check() {
  local out="$sandbox/out.md"
  brief_box
  brief R5 > "$out"
  expect "Validate a complete assembled brief" 0 "" brief --check "$out"
  grep -vF "Rules can be adapted" "$out" | grep -vF "Prefer a clear" | grep -vF "Active shared caution" > "$sandbox/old.md"
  expect "List the omitted guardrail" 2 "- Guardrail: Rules can be adapted" brief --check "$sandbox/old.md"
  expect "Include the line number of an omitted caution" 2 "- Caution docs/plans/cautions.md:7" brief --check "$sandbox/old.md"
  grep -vF "Plan A only" "$out" > "$sandbox/old.md"
  expect "Validate cautions in the plan section" 2 "cautions.md:13" brief --check "$sandbox/old.md"
  grep -vF "Design:" "$out" > "$sandbox/old.md"
  expect "List the omitted working rule" 2 "- Working rule: Design" brief --check "$sandbox/old.md"
  sed 's/^| Ruleset neutrality.*/| Ruleset neutrality: changed text |/' "$out" > "$sandbox/old.md"
  expect "Report a changed guardrails table row" 2 "- Guardrail table: Ruleset neutrality" brief --check "$sandbox/old.md"
  expect "Reject a missing brief file" 2 "is missing" brief --check "$sandbox/none.md"
}


t_rowstate() {
  local rsh="$here/rowstate.sh" d="$sandbox/rs"
  rm -rf "$d"; mkdir -p "$d"
  expect "set creates missing state" 0 "" "$rsh" --state-dir "$d" set R1 status=in-progress branch=srd-R1 worktree=/w base=abcdef1 executor=codex started_at=2026-12-08T00:00:00Z pid=123
  expect "Get a string field" 0 "srd-R1" "$rsh" --state-dir "$d" get R1 branch
  expect "Get a numeric field" 0 "123" "$rsh" --state-dir "$d" get R1 pid
  expect "Getting a missing row exits 1" 1 "" "$rsh" --state-dir "$d" get R9 pid
  expect "get rejects an unknown schema field" 2 "Unknown schema field" "$rsh" --state-dir "$d" get R1 nope
  expect "Reject an unknown status" 2 "type status" "$rsh" --state-dir "$d" set R1 status=invalid
  expect "Reject a noninteger PID" 2 "type int" "$rsh" --state-dir "$d" set R1 pid=abc
  expect "Reject an invalid timestamp" 2 "type time" "$rsh" --state-dir "$d" set R1 started_at=yesterday
  expect "Reject an invalid commit SHA" 2 "type sha" "$rsh" --state-dir "$d" set R1 base=HEAD
  expect "set rejects an unknown schema field" 2 "Unknown schema field" "$rsh" --state-dir "$d" set R1 foo=1
  expect "Reject a path as a row ID" 2 "row ID" "$rsh" --state-dir "$d" set ../x status=in-progress
  expect "Only fold can write folded state" 2 "fold" "$rsh" --state-dir "$d" set R1 folded=x
  expect "Validate row state" 0 "" "$rsh" --state-dir "$d" check R1
  expect "rows" 0 "R1" "$rsh" --state-dir "$d" rows
  expect "Move the row to merge-pending" 0 "" "$rsh" --state-dir "$d" set R1 status="merge-pending"
  expect "merge-pending requires a head" 10 "head" "$rsh" --state-dir "$d" check R1
  printf 'a\nb\n' | "$rsh" --state-dir "$d" fold R1 1111111 2222222
  printf 'c\n' | "$rsh" --state-dir "$d" fold R1 3333333 4444444
  [ "$("$rsh" --state-dir "$d" get R1 folded | jq 'length')" = 2 ] && echo "ok   fold appends to the list" || { echo "FAIL fold did not append to the list"; fails=$((fails+1)); }
  [ "$(jq -r '.status' "$d/R1.json")" = "merge-pending" ] && echo "ok   set and fold preserve other fields" || { echo "FAIL Other fields were lost"; fails=$((fails+1)); }
  [ -z "$(ls "$d" | grep -v '^R1.json$')" ] && echo "ok   No temporary files remain" || { echo "FAIL Leftover temporary files: $(ls "$d")"; fails=$((fails+1)); }
  echo '{"row":"R5","status":"in-progress","bogus":1}' > "$d/R5.json"
  expect "Report unknown fields during validation" 10 "Unknown schema field bogus" "$rsh" --state-dir "$d" check R5
  echo '{"row":"X","status":"done"}' > "$d/R6.json"
  expect "Report a row ID that differs from its filename" 10 "filename" "$rsh" --state-dir "$d" check R6
  expect "List state fields" 0 "worktree" "$rsh" fields
  "$rsh" --state-dir "$d" set R1 session=s-1
  expect "unset deletes a field" 0 "" "$rsh" --state-dir "$d" unset R1 pid session
  expect "The removed field is absent" 1 "" "$rsh" --state-dir "$d" get R1 session
  expect "unset preserves other fields" 0 "srd-R1" "$rsh" --state-dir "$d" get R1 branch
  expect "Reject unsetting a required identity field" 2 "Cannot unset" "$rsh" --state-dir "$d" unset R1 row
  expect "unset rejects an unknown schema field" 2 "Unknown schema field" "$rsh" --state-dir "$d" unset R1 nope
  expect "Write a verdict and review failure count" 0 "" "$rsh" --state-dir "$d" set R1 verdict=/v/R1.json review_fails=1
  expect "Reject a noninteger review_fails value" 2 "type int" "$rsh" --state-dir "$d" set R1 review_fails=x
  expect "A new attempt discards the earlier verdict" 0 "" "$rsh" --state-dir "$d" begin R1 status=in-progress
  expect "No verdict after begin" 1 "" "$rsh" --state-dir "$d" get R1 verdict
  expect "No review failure count after begin" 1 "" "$rsh" --state-dir "$d" get R1 review_fails
}

# pl_del <row>: Remove a completed row. pl_hold <row> <prefix or empty>: Set its hold prefix.
PL_HOLD='\(hold-[^ (]*\(([^)]*)\)\{0,1\} \)\{0,1\}'
pl_del() { sed -i.bak -e "/^- \[ \] $PL_HOLD$1 /d" "$sandbox/cs/docs/plans/plan_x.md" && rm -f "$sandbox/cs/docs/plans/plan_x.md.bak"; }
pl_hold() {
  local f="$sandbox/cs/docs/plans/plan_x.md"
  sed -i.bak -e "s/^- \[ \] $PL_HOLD$1 /- [ ] ${2:+$2 }$1 /" "$f" && rm -f "$f.bak"
}
t_status-json() {
  local d="$sandbox/cs" sd="$sandbox/tree-state" out="$sandbox/tree.json" roadmap
  cs_repo || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  roadmap="$d/docs/autopilot/roadmap.md"
  mkdir -p "${roadmap%/*}" "$sd"
  rm "$d/docs/plans/plan_x.md"
  cat > "$d/docs/plans/plan_linked.md" <<'MD'
# Plan
- [ ] Outside Ignored
## Rows
- [x] **A1.** Done
- [ ] A2 In "progress" — first pass — depends: A1
- [ ] A3 Waiting for PR
- [ ] A4 Waiting for a decision
- [ ] hold-blocked(reason) A5 Plan hold
```
- [ ] Example Ignored
```
## Notes
- [ ] OutsideAgain Ignored
MD
  printf '%s\n' '- [ ] B1 Standalone' > "$d/docs/plans/plan_standalone.md"
  cat > "$roadmap" <<'MD'
# Roadmap
- [ ] Linked "plan" — plan: docs/plans/plan_linked.md
- [x] Finished — plan: plan_deleted.md
```
- [ ] Example — plan: plan_example.md
```
MD
  "$here/rowstate.sh" --state-dir "$sd" set A2 status=in-progress
  "$here/rowstate.sh" --state-dir "$sd" set A3 status=pr-pending
  "$here/rowstate.sh" --state-dir "$sd" set A4 status=hold-decision
  "$here/rowstate.sh" --state-dir "$sd" set Gone status=done
  tree() { "$here/ap-status.sh" --json --root "$d" --state-dir "$sd" > "$1"; }
  expect "Read the plan tree while rows are active" 0 "" tree "$out"
  expect "Retain roadmap order, checkboxes, paths and counts after plan deletion" 0 "true" jq -e '
    [.roadmap[] | {title, file, checked, done, total, has_plan: (.plan != null)}] == [
      {title: "Linked \"plan\"", file: "docs/plans/plan_linked.md", checked: false, done: 1, total: 5, has_plan: true},
      {title: "Finished", file: "docs/autopilot/plan_deleted.md", checked: true, done: 0, total: 0, has_plan: false}
    ]' "$out"
  expect "Preserve row order, checkbox state and live or plan status" 0 "true" jq -e '
    .roadmap[0].plan | .file == "docs/plans/plan_linked.md" and .done == 1 and .total == 5
      and [.rows[] | [.id, .state, .status]] == [
        ["A1", "done", "done"], ["A2", "open", "in-progress"], ["A3", "open", "pr-pending"],
        ["A4", "open", "hold-decision"], ["A5", "open", "hold-blocked"]
      ] and .rows[1].title == "In \"progress\" — first pass"' "$out"
  expect "List only unlinked plans at the top level" 0 "true" jq -e '
    .plans == [{file: "docs/plans/plan_standalone.md", done: 0, total: 1,
                rows: [{id: "B1", title: "Standalone", state: "open", status: "open"}]}]' "$out"
  rm "$roadmap"
  expect "Read plans without an optional roadmap" 0 "" tree "$out"
  expect "List every plan at the top level when the roadmap is absent" 0 "true" jq -e '
    .roadmap == [] and [.plans[].file] == ["docs/plans/plan_linked.md", "docs/plans/plan_standalone.md"]' "$out"
}

t_status() {
  local as="$here/ap-status.sh" rsh="$here/rowstate.sh" d="$sandbox/cs" sd="$sandbox/st2" base tgt tip deadpid
  cs_repo || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  rm -rf "$sd" "$sandbox/wt-R1"; mkdir -p "$sd"
  base=$(git -C "$d" rev-parse HEAD); tgt=$(git -C "$d" symbolic-ref --short HEAD)
  rs() { "$rsh" --state-dir "$sd" "$@"; }
  expect "No state records means no mismatch" 0 "Plan rows:" "$as" --root "$d" --state-dir "$sd"

  printf '%s\n' '- [x] Finished Old task' '- [ ] Ready Next task — depends: Finished' > "$d/docs/plans/plan_checked.md"
  expect "Checked dependencies allow the next row" 0 "Ready" "$as" --root "$d" --state-dir "$sd" --next
  expect "Checked rows cannot start" 1 "" "$as" --root "$d" --state-dir "$sd" --can-start Finished
  rm "$d/docs/plans/plan_checked.md"

  # A merge-pending row is missing its branch.
  rs set R3 status="merge-pending" branch=srd-R3 worktree="$sandbox/nowhere" base="$base" head="$base" executor=codex started_at=2026-12-08T00:00:00Z
  expect "Report a missing merge-pending branch" 10 "Missing branch (srd-R3)" "$as" --root "$d" --state-dir "$sd"
  expect "Report a missing worktree alongside the missing branch" 10 "Missing worktree" "$as" --root "$d" --state-dir "$sd"
  rm -f "$sd/R3.json"

  # A normal row has an open plan entry, branch, worktree, and recorded head.
  git -C "$d" worktree add -q -b srd-R1 "$sandbox/wt-R1" "$base" || { echo "FAIL Could not create the worktree"; fails=$((fails+1)); return; }
  echo w > "$sandbox/wt-R1/a/w.txt"; git -C "$sandbox/wt-R1" add -A; git -C "$sandbox/wt-R1" -c user.name=t -c user.email=t@t commit -q -m work
  tip=$(git -C "$d" rev-parse srd-R1)
  rs set R1 status="merge-pending" branch=srd-R1 worktree="$sandbox/wt-R1" base="$base" head="$tip" executor=codex started_at=2026-12-08T00:00:00Z
  expect "A complete merge-pending record matches the plan and worktree" 0 "merge-pending" "$as" --root "$d" --state-dir "$sd"
  expect "Show the plan status as open" 0 "open" "$as" --root "$d" --state-dir "$sd"
  rs set R1 head="$base"
  expect "Report a recorded head that differs from the branch tip" 10 "Recorded head" "$as" --root "$d" --state-dir "$sd"
  rs set R1 head="$tip"
  # Ignore legacy inline status text in plan rows.
  sed -i.bak -e '/^- \[ \] R1 /s/$/ — 상태: 완료/' "$d/docs/plans/plan_x.md" && rm -f "$d/docs/plans/plan_x.md.bak"
  expect "Ignore trailing legacy status text" 0 "" "$as" --root "$d" --state-dir "$sd"
  cs_repo_plan_reset() { git -C "$d" checkout -q -- docs/plans/plan_x.md; }
  cs_repo_plan_reset
  pl_hold R1 "hold-decision(question)"
  expect "A held plan entry conflicting with merge-pending exits 10" 10 "hold-decision" "$as" --root "$d" --state-dir "$sd"
  cs_repo_plan_reset
  pl_del R1
  expect "A missing plan row conflicting with merge-pending exits 10" 10 "but the plan row is none" "$as" --root "$d" --state-dir "$sd"
  cs_repo_plan_reset

  # In-progress rows record a PID.
  local livepid; mkdir -p "$sandbox/stbin"; printf '#!/bin/bash\nsleep 30\n' > "$sandbox/stbin/dispatch.sh"
  bash "$sandbox/stbin/dispatch.sh" & livepid=$!
  rs set R1 status=in-progress pid=$livepid
  expect "An in-progress row with a live dispatch PID exits 0" 0 "alive" "$as" --root "$d" --state-dir "$sd"
  kill "$livepid" 2>/dev/null; wait "$livepid" 2>/dev/null
  rs set R1 pid=$$
  expect "Report a reused PID as an interruption" 10 "Interrupted (PID $$ is not running)" "$as" --root "$d" --state-dir "$sd"
  sleep 0 & deadpid=$!; wait "$deadpid" 2>/dev/null
  rs set R1 pid="$deadpid"
  expect "Report a dead PID as an interruption" 10 "Interrupted (PID $deadpid is not running)" "$as" --root "$d" --state-dir "$sd"
  expect "Show interruption in the result column" 0 "interrupted" sh -c '"$1" --root "$2" --state-dir "$3" | grep "^R1 "' _ "$as" "$d" "$sd"
  expect "Show how to resume interrupted work" 10 "dispatch.sh R1 --fix" "$as" --root "$d" --state-dir "$sd"
  rs unset R1 pid; rs set R1 interrupted="Signal TERM 2026-12-13T00:00:00Z run x" session=s-77
  expect "Use the recorded executor session to resume" 10 "reuses session s-77" "$as" --root "$d" --state-dir "$sd"
  rs unset R1 interrupted session
  expect "No PID or interruption marker is valid for in-progress" 0 "" "$as" --root "$d" --state-dir "$sd"
  rs set R1 pid="$deadpid"
  rs set R1 status="merge-pending"
  expect "merge-pending does not require a PID" 0 "" "$as" --root "$d" --state-dir "$sd"

  # The row worktree has moved.
  mv "$sandbox/wt-R1" "$sandbox/wt-R1.moved"
  expect "Report a disappeared worktree directory" 10 "Missing worktree" "$as" --root "$d" --state-dir "$sd"
  mv "$sandbox/wt-R1.moved" "$sandbox/wt-R1"

  # Completed rows are absent from the plan and have a merged branch.
  rs set R1 status=done
  expect "Report a completed row that remains in the plan" 10 "Remove the completed row" "$as" --root "$d" --state-dir "$sd"
  pl_del R1
  expect "Report an unmerged branch on a done row" 10 "has not merged" "$as" --root "$d" --state-dir "$sd"
  cs_repo_plan_reset
  rs set R1 status="merge-pending"
  git -C "$d" worktree remove --force "$sandbox/wt-R1"
  git -C "$d" -c user.name=t -c user.email=t@t merge -q --no-ff -m merge srd-R1 >/dev/null
  expect "Report merge-pending on an already merged branch" 10 "already merged into $tgt" "$as" --root "$d" --state-dir "$sd"
  rs set R1 status=done; pl_del R1
  expect "A merged row with done state and no plan line exits 0" 0 "" "$as" --root "$d" --state-dir "$sd"
  git -C "$d" branch -q -d srd-R1
  expect "Removing the merged branch still exits 0" 0 "" "$as" --root "$d" --state-dir "$sd"

  # Hold prefixes match state. hold-blocked must preserve the branch.
  pl_hold R2 "hold-blocked(reason)"
  rs set R2 status=hold-blocked
  expect "A hold-blocked row without a branch exits 10" 10 "No branch to preserve" "$as" --root "$d" --state-dir "$sd"
  git -C "$d" branch srd-R2 "$base"
  expect "A matching hold-blocked row with a branch exits 0" 0 "" "$as" --root "$d" --state-dir "$sd"
  pl_hold R2 ""
  expect "Report a hold record without a matching plan hold" 10 "hold must match" "$as" --root "$d" --state-dir "$sd"
  pl_hold R2 "hold-blocked(reason)"

  # A branch without state is informational.
  git -C "$d" branch srd-R9 "$base"
  expect "A row branch without a state record is informational" 0 "Unrecorded branch" "$as" --root "$d" --state-dir "$sd"
  rs set R4 status=in-progress
  expect "Status reports missing required row-state fields" 10 "Record: Status in-progress requires" "$as" --root "$d" --state-dir "$sd"
  expect "Reject a missing target branch" 2 "Target branch" "$as" --root "$d" --state-dir "$sd" --target nope
  rm -f "$sd/R4.json"

  # Selection reads the plan and checks dependencies and hold prefixes.
  cat > "$d/docs/plans/plan_y.md" <<'MD'
# Plan y
- [ ] Z0 Checkbox before Rows — depends: none
## Rows
- [ ] A1 First — accept: true — depends: none
- [ ] A2 Second — accept: true — depends: A1
- [ ] hold-decision(question) A3 Third — accept: true — depends: none
- [ ] A4 Missing dependency field — accept: true
- [ ] A5 Closed dependency — accept: human: User checks it — depends: A9, R1
- [ ] A6 Cost — accept: cost: run x (1 dollar) — depends: A1, A3
- [ ] A7 Unknown dependency — accept: true — depends: Q99
- [ ] A8 Dependency closed by trailer — accept: true — depends: T5
```
- [ ] Z1 Example inside a code fence — depends: none
```
## Notes
- [ ] Z2 Checkbox under Notes — depends: none
MD
  rs set A9 status=done
  git -C "$d" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "merge" -m "Row: T5"
  expect "Ignore checkboxes outside Rows" 1 "No open row" "$as" --root "$d" --state-dir "$sd" --can-start Z0
  expect "Ignore checkboxes inside fenced blocks" 1 "No open row" "$as" --root "$d" --state-dir "$sd" --can-start Z1
  expect "Ignore checkboxes in other sections" 1 "No open row" "$as" --root "$d" --state-dir "$sd" --can-start Z2
  expect "Block a row with an unknown dependency" 1 "unknown dependencies: Q99" "$as" --root "$d" --state-dir "$sd" --can-start A7
  expect "Recognize dependencies closed by target Row trailers" 0 "" "$as" --root "$d" --state-dir "$sd" --can-start A8
  expect "Extract command acceptance" 0 "true" "$as" --root "$d" --state-dir "$sd" --accept-cmd A1
  expect "Human acceptance has no command" 1 "A command is required" "$as" --root "$d" --state-dir "$sd" --accept-cmd A5
  expect "Allow rows without dependencies" 0 "" "$as" --root "$d" --state-dir "$sd" --can-start A1
  expect "Reject an open dependency" 1 "dependencies still open: A1" "$as" --root "$d" --state-dir "$sd" --can-start A2
  expect "Reject a held row" 1 "is hold-decision" "$as" --root "$d" --state-dir "$sd" --can-start A3
  expect "Reject a missing dependency field" 1 "is missing — depends:" "$as" --root "$d" --state-dir "$sd" --can-start A4
  expect "Allow a row with all dependencies closed" 0 "" "$as" --root "$d" --state-dir "$sd" --can-start A5
  expect "Reject a dependency on a held row" 1 "A1 A3" "$as" --root "$d" --state-dir "$sd" --can-start A6
  expect "Reject a row absent from the plan" 1 "No open row" "$as" --root "$d" --state-dir "$sd" --can-start A9
  expect "List only startable rows in plan order" 0 "A1
A5
A8" sh -c '"$1" --root "$2" --state-dir "$3" --next | grep "^A"' _ "$as" "$d" "$sd"
  rs set A1 status=in-progress branch=srd-A1 worktree="$sandbox/nowhere" base="$base" executor=codex started_at=2026-12-08T00:00:00Z
  expect "Omit rows already in progress" 1 "" sh -c '"$1" --root "$2" --state-dir "$3" --next | grep -x A1' _ "$as" "$d" "$sd"
  rs set A1 status=done
  expect "Reject done state even if the plan line remains" 1 "recorded as done but remains in the plan" "$as" --root "$d" --state-dir "$sd" --can-start A1
  expect "Omit done rows from the next list" 1 "" sh -c '"$1" --root "$2" --state-dir "$3" --next | grep -x A1' _ "$as" "$d" "$sd"
  rs set A1 status=cancelled
  expect "Reject cancelled rows as well" 1 "recorded as cancelled" "$as" --root "$d" --state-dir "$sd" --can-start A1
  rs set A1 status=done; rs set A5 status=in-progress branch=srd-A5 worktree="$sandbox/nowhere" base="$base" executor=codex started_at=2026-12-08T00:00:00Z
  sed -i.bak -e '/^- \[ \] R3 /d' "$d/docs/plans/plan_x.md" && rm -f "$d/docs/plans/plan_x.md.bak"
  sed -i.bak -e '/^- \[ \] A1 /d' "$d/docs/plans/plan_y.md" && rm -f "$d/docs/plans/plan_y.md.bak"
  expect "Closing a dependency makes the next row eligible" 0 "A2" "$as" --root "$d" --state-dir "$sd" --next
  rs set A2 status="merge-pending" branch=srd-A2 worktree="$sandbox/nowhere" base="$base" head="$base" executor=codex started_at=2026-12-08T00:00:00Z
  sed -i.bak -e '/^- \[ \] A8 /d' "$d/docs/plans/plan_y.md" && rm -f "$d/docs/plans/plan_y.md.bak"
  expect "No next row exits 1 with a reason" 1 "is hold-decision" "$as" --root "$d" --state-dir "$sd" --next
  expect "Identify command acceptance" 0 "command" "$as" --root "$d" --state-dir "$sd" --accept-kind A2
  expect "Identify human acceptance" 0 "human" "$as" --root "$d" --state-dir "$sd" --accept-kind A5
  expect "Identify cost acceptance" 0 "cost" "$as" --root "$d" --state-dir "$sd" --accept-kind A6
  expect "Acceptance kind exits 1 for a row that is not open" 1 "No open row" "$as" --root "$d" --state-dir "$sd" --accept-kind A1
  rm -f "$d/docs/plans/plan_y.md"
}

t_start() {
  local as="$here/ap-start.sh" d="$sandbox/cs" q="$sandbox/quota.json" sleeper out cpid i sd="$sandbox/st3"
  cs_repo || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  rm -rf "$sd"
  seen_now
  # Use an isolated model table and put stubs for enabled tools first on PATH.
  local -x CODEX_HOME="$sandbox/start-codex"
  export XDG_CONFIG_HOME="$sandbox/xdg-start"; mkdir -p "$XDG_CONFIG_HOME/alice" "$sandbox/startbin"
  models_fixture > "$XDG_CONFIG_HOME/alice/models.tsv"
  for i in agy cursor-agent codex; do ln -sf "$(type -P true)" "$sandbox/startbin/$i"; done
  local oldpath="$PATH"; PATH="$sandbox/startbin:$PATH"
  local minimal="$sandbox/minimal-path"
  mkdir -p "$minimal"
  for i in awk basename cat cut date dirname git grep head jq perl python3 sed sort tr; do
    ln -s "$(type -P "$i")" "$minimal/$i"
  done
  for i in git jq perl python3; do
    mv "$minimal/$i" "$minimal/$i.off"
    expect "Missing required tool $i exits 2 with install guidance" 2 "Missing required tools: $i." env PATH="$minimal" "$as" --no-sleep-guard
    mv "$minimal/$i.off" "$minimal/$i"
  done
  cat > "$q" <<'JSON'
{"codex":{"eligible":false,"reason":"Weekly usage 89% exceeds the 85.7% limit","five_hour_used_pct":0,"weekly_used_pct":89,"weekly_allowed_used_pct":85.7},
 "agy":{"eligible":true,"reason": "eligible","five_hour_remaining_pct":98,"weekly_used_pct":10,"weekly_allowed_used_pct":42.9},
 "claude":{"eligible":true,"unmetered":true,"reason":"No Claude quota information. Eligible."}}
JSON
  out=$(PATH="$sandbox/startbin:$minimal" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd" 2>&1)
  if [ "$?" = 0 ] && [[ "$out" == *"gpt-6.3-astra@medium"*"Row  Plan  Record"* ]]; then
    echo "ok   Display model, quota, and row state tables without column"
  else
    echo "FAIL Startup check without column: $out"; fails=$((fails+1))
  fi
  [ "$(printf '%s\n' "$out" | awk '/^== Executor quota/ { on = 1; next } /^==/ { on = 0 } on' | grep -cE '^(agy|grok|codex|claude) ')" = 4 ] && echo "ok   Quota table has four executors" || { echo "FAIL Quota table row count: $out"; fails=$((fails+1)); }
  case "$out" in *"grok"*"Lookup failed"*) echo "ok   List executors missing from the response as lookup failures" ;; *) echo "FAIL Missing grok lookup failure row: $out"; fails=$((fails+1)) ;; esac
  expect "Show the measured quota hold and its reason" 0 "codex  Ineligible  5h 0% weekly 89%/allowed 85.7%  Weekly usage 89% exceeds the 85.7% limit" printf '%s\n' "$out"
  expect "Show an unmetered executor as eligible by default" 0 "claude  Eligible (unmetered)  -  No Claude quota information. Eligible." printf '%s\n' "$out"
  cs_cfg '- `quota unknown`: `hold`'
  expect "Show the unknown quota hold and its reason" 0 "claude  Ineligible  -  quota unknown (quota unknown: hold)" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  git -C "$d" checkout -q -- CLAUDE.md
  expect "Display the model table" 0 "gpt-6.3-astra@medium" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  # List main-only cautions in English and Korean, but not active ones.
  cs_cfg '- `cautions`: `docs/cautions.md`'
  printf '## General\n- [active] Shared A\n- [main-only] English main M\n- [메인 전용] Korean main K\n' > "$d/docs/cautions.md"
  out=$("$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd" 2>&1 | awk '/^== Main-agent cautions/ { on = 1; next } /^==/ { on = 0 } on')
  [ "$out" = "$(printf -- '- [main-only] English main M\n- [메인 전용] Korean main K')" ] && echo "ok   List English and Korean main-only cautions only" || { echo "FAIL Main-agent cautions: $out"; fails=$((fails+1)); }
  git -C "$d" checkout -q -- CLAUDE.md; rm -f "$d/docs/cautions.md"
  # An enabled tool missing from PATH exits 2 immediately.
  rm -f "$sandbox/startbin/agy"
  PATH="$sandbox/startbin:/usr/bin:/bin:$(dirname "$(command -v jq)")" expect "A missing enabled executable exits 2" 2 "command agy is missing from PATH" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  ln -sf "$(type -P true)" "$sandbox/startbin/agy"
  # Without a model table only Claude is available.
  mv "$XDG_CONFIG_HOME/alice/models.tsv" "$XDG_CONFIG_HOME/alice/models.off"
  out=$("$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd" 2>&1)
  [ "$(printf '%s\n' "$out" | awk '/^== Executor quota/ { on = 1; next } /^==/ { on = 0 } on' | grep -cE '^(agy|grok|codex|claude) ')" = 1 ] && case "$out" in *"models.default.tsv"*) true ;; *) false ;; esac \
    && echo "ok   Default model table contains only Claude" || { echo "FAIL Default model table: $out"; fails=$((fails+1)); }
  mv "$XDG_CONFIG_HOME/alice/models.off" "$XDG_CONFIG_HOME/alice/models.tsv"

  # Stamp hook.
  mkdir -p "$d/scripts/git-hooks"
  expect "A hook directory without installed hooks exits 10" 10 "core.hooksPath" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  git -C "$d" config core.hooksPath scripts/git-hooks
  expect "Report an installed verification hook" 0 "Installed" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  # A row state mismatch exits 10.
  "$here/rowstate.sh" --state-dir "$sd" set R1 status="merge-pending" branch=srd-R1 worktree=/nowhere base=abcdef1 head=abcdef1 executor=codex started_at=2026-12-08T00:00:00Z
  expect "Report inconsistent row state" 10 "Missing branch" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  rm -rf "$sd"
  # Register the Claude hook for Bash, Agent, and SendMessage to receive brief warnings.
  seen_now
  expect "A registered Claude hook exits 0" 0 "Registered (Bash, Agent, SendMessage)" env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  local pc="$sandbox/plug copy" pas="$sandbox/plug copy/skills/autopilot/scripts/ap-start.sh"
  rm -rf "$pc"; mkdir -p "$pc/skills/autopilot" && cp -R "$here" "$pc/skills/autopilot/scripts" && cp "$here/../executors.tsv" "$here/../models.default.tsv" "$pc/skills/autopilot/"
  sed -i.bak -e 's/Bash|Agent|SendMessage/Bash/' "$d/.claude/settings.json" && rm -f "$d/.claude/settings.json.bak"
  expect "Report tools missing from the hook matcher" 10 "Tools not covered by claude-hook.sh: Agent SendMessage" env HOME="$sandbox/nohome" "$pas" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  rm -f "$d/.claude/settings.json"
  expect "Report all tools when the hook is absent" 10 "Tools not covered by claude-hook.sh: Bash Agent SendMessage" env HOME="$sandbox/nohome" "$pas" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  expect "Recovery guidance names the installed plugin ID" 10 "claude plugin list" env HOME="$sandbox/nohome" "$pas" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  expect "Manual hook guidance quotes a script path with spaces" 10 "'$(cd "$pc" && pwd)/skills/autopilot/scripts/claude-hook.sh'" env HOME="$sandbox/nohome" "$pas" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  seen_now
  expect "A plugin hook active in this session counts as registered" 0 "Registered (Bash, Agent, SendMessage)" env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  echo $(( $(date +%s) - 120 )) > "$XDG_CACHE_HOME/alice/hook-seen"
  expect "A stale hook marker requires a new session" 10 "Claude hook has not loaded in this session. Start a new session." env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  rm -f "$XDG_CACHE_HOME/alice/hook-seen"
  expect "Report a missing hook marker" 10 "Claude hook has not loaded in this session. Start a new session." env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  jq -cn --arg cwd "$d" '{tool_name:"Bash",cwd:$cwd,tool_input:{command:"git status"}}' | "$here/claude-hook.sh" >/dev/null
  expect "Count a fresh claude-hook.sh marker as registration" 0 "Registered (Bash, Agent, SendMessage)" env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  cp -R "$here/../../../.claude-plugin" "$here/../../../hooks" "$pc/"
  expect "Count the plugin copy's hooks.json as registration" 0 "Registered (Bash, Agent, SendMessage)" env HOME="$sandbox/nohome" "$pas" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  mkdir -p "$d/.claude" && printf '{"enabledPlugins":{"alice@fixture-market":false}}\n' > "$d/.claude/settings.json"
  expect "A disabled plugin's hook does not count" 10 "Tools not covered by claude-hook.sh: Bash Agent SendMessage" env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  printf '{"enabledPlugins":{"alice@fixture-market":true}}\n' > "$d/.claude/settings.local.json"
  expect "A local override can enable the hook" 0 "Registered (Bash, Agent, SendMessage)" env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  rm -rf "$pc" "$d/.claude/settings.local.json"
  git -C "$d" checkout -q -- .claude/settings.json
  # Git should ignore the state directory.
  printf 'x\n' > "$d/.gitignore"
  expect "An unignored .autopilot directory exits 10" 10 ".autopilot/ to the project .gitignore" env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  git -C "$d" checkout -q -- .gitignore
  sed -i.bak -e '/^- `check`:/d' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  expect "Reject invalid settings before startup" 2 "Key check" "$as" --root "$d" --no-sleep-guard
  good_md > "$d/CLAUDE.md"
  expect "Require a guardrails section" 2 "Guardrails section '## 서브에이전트 브리프에 항상 넣을 규칙' is missing or empty" env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  { good_md; printf '\n## 서브에이전트 브리프에 항상 넣을 규칙\n\n## Later section\n- x\n'; } > "$d/CLAUDE.md"
  expect "Require nonempty guardrails" 2 "is missing or empty" env HOME="$sandbox/nohome" "$as" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sd"
  cs_md > "$d/CLAUDE.md"
  seen_now

  printf '#!/bin/sh\necho Linux\n' > "$minimal/uname"
  chmod +x "$minimal/uname"
  expect "Suggest a Linux sleep inhibitor if the guard is unavailable" 0 'systemd-inhibit --what=sleep' \
    env PATH="$sandbox/startbin:$minimal" "$as" --root "$d" --quota-json "$q" --state-dir "$sd"

  # The wake lock is bound to the session PID and ends with the session.
  if ! command -v caffeinate >/dev/null 2>&1; then
  # Missing caffeinate produces a warning and skips the wake lock.
  sleep 60 & sleeper=$!
  expect "Skip the sleep guard if its command is unavailable" 0 "is unavailable" "$as" --root "$d" --quota-json "$q" --state-dir "$sd"
  kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null
  else
  expect "Reject a missing session PID" 2 "Session PID" "$as" --root "$d" --quota-json "$q" --session-pid 999999 --state-dir "$sd"
  sleep 60 & sleeper=$!
  out=$("$as" --root "$d" --quota-json "$q" --session-pid "$sleeper" --state-dir "$sd" 2>&1)
  case "$out" in *"Started caffeinate -ims -w $sleeper"*) echo "ok   Start caffeinate with the session PID" ;; *) echo "FAIL Could not start the wake lock: $out"; fails=$((fails+1)) ;; esac
  cpid=$(printf '%s\n' "$out" | sed -n 's/.*caffeinate PID \([0-9]*\).*/\1/p')
  if [ -n "$cpid" ] && pmset -g assertions 2>/dev/null | grep -q "pid $cpid(caffeinate).*PreventUserIdleSystemSleep"; then echo "ok   pmset shows the user-idle sleep assertion"; else echo "FAIL No pmset assertion for caffeinate PID '$cpid'"; fails=$((fails+1)); fi
  expect "Avoid a duplicate wake lock in the same session" 0 "Already active" "$as" --root "$d" --quota-json "$q" --session-pid "$sleeper" --state-dir "$sd"
  kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$cpid" 2>/dev/null || break; sleep 0.5; done
  if kill -0 "$cpid" 2>/dev/null; then echo "FAIL caffeinate survived the session"; fails=$((fails+1)); kill "$cpid"; else echo "ok   caffeinate exits with the session"; fi
  if pmset -g assertions 2>/dev/null | grep -q "pid $cpid(caffeinate)"; then echo "FAIL The pmset assertion survived the session"; fails=$((fails+1)); else echo "ok   The pmset assertion is released"; fi
  # Respect configured -ims options and ignore -t.
  cs_cfg '- `sleep guard`: `caffeinate -i -t 28800`'
  sleep 60 & sleeper=$!
  expect "Ignore the configured -t option" 0 "overrides B3 flags" "$as" --root "$d" --quota-json "$q" --session-pid "$sleeper" --state-dir "$sd"
  kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null
  sed -i.bak -e 's#caffeinate -i -t 28800#caffeinate -ims#' "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  sleep 60 & sleeper=$!
  expect "Honor the configured wake lock command" 0 "Started caffeinate -ims -w $sleeper" "$as" --root "$d" --quota-json "$q" --session-pid "$sleeper" --state-dir "$sd"
  kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null
  fi
  PATH="$oldpath"; unset XDG_CONFIG_HOME
}

t_review-protection() {
  local d="$sandbox/cs" q="$sandbox/quota.json" wf="$sandbox/cs/.github/workflows/alice-review.yml" entry result out
  local templates="$here/../../review/github" init="$here/../../init/scripts/init.sh"
  cs_repo || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  git -C "$d" switch -qc release/stable
  git -C "$d" remote add origin https://github.com/owner/project.git
  git -C "$d" update-ref refs/remotes/origin/release/stable HEAD
  cs_cfg '- `review env`: `github-pr`'
  mkdir -p "$(dirname "$wf")" "$sandbox/bin"
  local PATH="$sandbox/bin:$PATH"
  export XDG_CONFIG_HOME="$sandbox/config"
  ln -s "$(type -P true)" "$sandbox/bin/claude"
  printf '{}\n' > "$q"
  cat > "$sandbox/bin/gh" <<'SH'
#!/bin/sh
[ "$#" = 2 ] && [ "$1" = api ] &&
  [ "$GH_REPO" = github.com/owner/project ] &&
  [ "$2" = 'repos/{owner}/{repo}/branches/release%2Fstable/protection' ] || exit 2
printf '%s\n' "$PROTECTION" >> "$PROTECTION_LOG"
case "$PROTECTION" in
  missing) exit 1 ;;
  empty) echo '{"required_status_checks":null}' ;;
  unrelated) echo '{"required_status_checks":{"contexts":["build"],"checks":[{"context":"ci / test"}]}}' ;;
  checks) echo '{"required_status_checks":{"contexts":["build"],"checks":[{"context":"judge","app_id":15368}]}}' ;;
  contexts) echo '{"required_status_checks":{"contexts":["judge"]}}' ;;
  renamed) echo '{"required_status_checks":{"contexts":["Release review"]}}' ;;
esac
SH
  chmod +x "$sandbox/bin/gh"
  local PROTECTION_LOG="$sandbox/protection-requests"
  export PROTECTION_LOG
  protection_entry() {
    case "$entry" in
      init) "$init" --root "$d" --check-cmd true ;;
      upgrade) "$init" --root "$d" --upgrade ;;
      startup)
        seen_now
        "$here/ap-start.sh" --root "$d" --quota-json "$q" --no-sleep-guard --state-dir "$sandbox/state"
        ;;
    esac
  }
  protection_with() { PROTECTION="$1" protection_entry; }
  entry=startup
  expect "Direct PR mode without a review workflow to init" 10 'Run /alice:init' protection_entry
  for entry in init upgrade startup; do
    cp "$templates/alice-review-hosted.yml" "$wf"
    expect "$entry warns when protection cannot be verified" 0 "could not verify branch protection" \
      protection_with missing
    expect "$entry warns when no status check is required" 0 "no status check is required" \
      protection_with empty
    for result in checks contexts; do
      expect "$entry warns when judge is required ($result)" 0 \
        '`judge` blocks its own merge' protection_with "$result"
    done
    out=$(protection_with unrelated 2>&1)
    expect "$entry succeeds with only CI checks required" 0 "" test "$?" -eq 0
    expect "$entry omits the warning with only CI checks required" 1 "" grep -q '^Warning: --merge-on-pass' <<< "$out"
    cp "$templates/alice-review-split.yml" "$wf"
    : > "$PROTECTION_LOG"
    out=$(protection_with missing 2>&1)
    expect "$entry succeeds with a manual workflow" 0 "" test "$?" -eq 0
    expect "$entry skips protection lookup for a manual workflow" 0 "" test ! -s "$PROTECTION_LOG"
    expect "$entry omits the warning for a manual workflow" 1 "" grep -q '^Warning: --merge-on-pass' <<< "$out"
  done
  entry=startup
  sed -e '/^  judge:/a\
    name: Release review
' -e 's/ --merge-on-pass ||/ "--merge-on-pass" ||/' "$templates/alice-review-hosted.yml" > "$wf"
  expect "Startup names the installed review job with a quoted merge flag" 0 \
    '`Release review` blocks its own merge' protection_with renamed
}

t_ap-run() {
  local ar="$here/ap-run.sh" o="$sandbox/apr" p cp i
  rm -rf "$o"
  expect "Timeout exits 142" 142 "Stopped after exceeding the 2s time limit" "$ar" --out "$o" 2 -- sleep 5
  expect "Exit file describes the time limit" 0 "time limit" cat "$o/exit"
  [ "$(head -1 "$o/exit")" = 142 ] && echo "ok   The first exit file line is 142" || { echo "FAIL Exit file: $(cat "$o/exit")"; fails=$((fails+1)); }
  expect "Timeout stops grandchildren" 142 "" "$ar" --out "$o" 2 -- sh -c 'sleep 41 & sleep 42'
  sleep 0.3
  if pgrep -f 'sleep 4[12]' >/dev/null; then echo "FAIL A grandchild survived the timeout"; fails=$((fails+1)); pkill -f 'sleep 4[12]'; else echo "ok   No descendant survived the timeout"; fi
  expect "Completion cleans up background processes" 0 "passed" "$ar" --out "$o" 10 -- sh -c 'sleep 43 & exit 0'
  sleep 0.3
  if pgrep -f 'sleep 43' >/dev/null; then echo "FAIL A background process survived completion"; fails=$((fails+1)); pkill -f 'sleep 43'; else echo "ok   No background process survived completion"; fi
  expect "Propagate command exit code" 3 "failed" "$ar" --out "$o" 10 -- sh -c 'echo stdout-line; echo stderr-line >&2; exit 3'
  expect "Show the output tail on failure" 3  "stderr-line" "$ar" --out "$o" 10 -- sh -c 'echo stderr-line >&2; exit 3'
  "$ar" --out "$o" --split 10 -- sh -c 'echo stdout-line; echo stderr-line >&2' >/dev/null
  [ "$(cat "$o/output")" = stdout-line ] && [ "$(cat "$o/stderr")" = stderr-line ] && echo "ok   --split separates stdout and stderr" || { echo "FAIL --split"; fails=$((fails+1)); }
  expect "Connect stdin to /dev/null" 0 "" "$ar" --out "$o" 5 -- sh -c 'cat'
  expect "Missing command exits 127" 127 "Could not execute" "$ar" --out "$o" 5 -- no-such-command-x
  mk -e ''
  expect "Read time limit from configuration" 0 "passed" "$ar" --root "$sandbox" --out "$o" "time limit" -- true
  expect "Unknown time limit key exits 2" 2 "unknown key" "$ar" --root "$sandbox" --out "$o" invalid-limit -- true
  expect "Missing separator exits 2" 2 "Usage" "$ar" 5 true
  # On systems with caffeinate, tie the wake lock to ap-run and release it at exit.
  if command -v caffeinate >/dev/null 2>&1; then
  "$ar" --out "$o" 10 -- sleep 2 >/dev/null & p=$!
  cp=""; for i in 1 2 3 4 5 6 7 8 9 10; do cp=$(ps -axo pid=,command= | awk -v s="$p" '$2 ~ /caffeinate$/ { for (i = 3; i < NF; i++) if ($i == "-w" && $(i+1) == s) print $1 }'); [ -z "$cp" ] || break; sleep 0.2; done
  if [ -n "$cp" ] && pmset -g assertions 2>/dev/null | grep -q "pid $cp(caffeinate).*PreventUserIdleSystemSleep"; then echo "ok   caffeinate tracks ap-run while it runs"; else echo "FAIL Missing wake lock (caffeinate '$cp')"; fails=$((fails+1)); fi
  wait "$p"
  for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$cp" 2>/dev/null || break; sleep 0.3; done
  if [ -n "$cp" ] && kill -0 "$cp" 2>/dev/null; then echo "FAIL caffeinate survived command completion"; fails=$((fails+1)); else echo "ok   Command completion releases the wake lock"; fi
  else expect "Run without caffeinate" 0 "passed" "$ar" --out "$o" 10 -- true
  fi
  # Kill TERM-resistant grandchildren after the grace period even if the group leader exits.
  expect "Timeout stops grandchildren that ignore TERM" 142 "time limit" "$ar" --out "$o" 2 -- sh -c 'perl -e "\$SIG{TERM}=q(IGNORE); sleep 44" & sleep 45'
  sleep 0.3
  if pgrep -f 'sleep 4[45]' >/dev/null; then echo "FAIL A TERM-resistant grandchild survived"; fails=$((fails+1)); pkill -9 -f 'sleep 4[45]'; else echo "ok   Killed the TERM-resistant grandchild"; fi
  # Stop observed descendants that leave the group with setsid.
  expect "Timeout stops descendants that left the process group" 142 "time limit" "$ar" --out "$o" 3 -- perl -e 'use POSIX (); if (fork == 0) { POSIX::setsid(); exec "sleep", "46" } sleep 47'
  sleep 0.3
  if pgrep -f 'sleep 4[67]' >/dev/null; then echo "FAIL A setsid descendant survived"; fails=$((fails+1)); pkill -9 -f 'sleep 4[67]'; else echo "ok   Stopped the setsid descendant"; fi
  expect "Snapshot descendants at start" 0 "sleep 46" cat "$o/procs.start"
  expect "Snapshot descendants at exit" 0 "sleep 46" cat "$o/procs.end"
  # Complete cleanup and write the exit file even after a second TERM.
  "$ar" --out "$o" 30 -- perl -e '$SIG{TERM} = "IGNORE"; sleep 48' >/dev/null 2>&1 & p=$!
  sleep 1; kill -TERM "$p"; sleep 0.5; kill -TERM "$p"; wait "$p"; i=$?
  [ "$i" = 143 ] && [ "$(head -1 "$o/exit")" = 143 ] && echo "ok   A second TERM still writes an exit file with 143" || { echo "FAIL Second TERM: exit $i, result $(cat "$o/exit" 2>/dev/null)"; fails=$((fails+1)); }
  sleep 0.3
  if pgrep -f 'sleep 48' >/dev/null; then echo "FAIL A descendant survived the second TERM"; fails=$((fails+1)); pkill -9 -f 'sleep 48'; else echo "ok   Cleanup removed descendants after the second TERM"; fi
}

# Invoke Git with the executor hooks installed.
xgit() { env GIT_CONFIG_PARAMETERS="'core.hooksPath=$(cd "$here/../executor-githooks" && pwd -P)'" git "$@"; }

t_executor-hooks() {
  local d="$sandbox/xh" r="$sandbox/xh-remote.git"
  rm -rf "$d" "$r"; mkdir -p "$d/ph"
  git init -q -b main "$d" && git init -q --bare "$r" || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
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
  expect "Allow read-only commands such as status" 0 "" xgit -C "$d" status --short
  echo b > "$d/b"; xgit -C "$d" add b
  expect "Reject a commit in the executor environment" 1 "Executors cannot commit or push. Leave the changes in the working tree and report them" xgit -C "$d" commit -qm x
  expect "Reject --no-verify through reference-transaction" 128 "Executors cannot commit or push" xgit -C "$d" commit -q --no-verify -m x
  expect "Refuse commit-tree followed by update-ref" 128 "reference-transaction" sh -c 'cd "$1" && t=$(git write-tree) && c=$(git commit-tree "$t" -p HEAD -m y) && GIT_CONFIG_PARAMETERS="$2" git update-ref refs/heads/main "$c"' _ "$d" "'core.hooksPath=$(cd "$here/../executor-githooks" && pwd -P)'"
  expect "Reject a fast-forward merge" 128 "Executors cannot commit or push" xgit -C "$d" merge -q --ff-only other
  expect "Refuse branch creation" 128 "refs/heads/nb" xgit -C "$d" checkout -q -b nb
  expect "Reject a push through pre-push" 1 "Executors cannot commit or push" xgit -C "$d" push -q origin main
  expect "Allow stash" 0 "" xgit -C "$d" stash -q
  expect "Allow switching branches" 0 "" xgit -C "$d" checkout -q other
  expect "Forward post-checkout to the project hook" 0 "post-checkout" cat "$d/marker"
  xgit -C "$d" checkout -q main; xgit -C "$d" stash pop -q
  expect "Allow detached HEAD" 0 "" xgit -C "$d" checkout -q --detach
  expect "Refuse commits on detached HEAD" 128 "HEAD" xgit -C "$d" commit -q --no-verify -m det
  xgit -C "$d" checkout -q main
  [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && echo "ok   HEAD stayed unchanged in the executor environment" || { echo "FAIL Executor environment moved HEAD"; fails=$((fails+1)); }
  expect "Without the executor environment, commit with the project hook" 0 "" git -C "$d" commit -qm main
  expect "Main-agent commits run the project pre-commit hook" 0 "project-pre-commit" cat "$d/marker"
  # Only restrict the protected repository. Temporary repositories run their own hooks.
  local o="$sandbox/xh-other" w="$sandbox/xh-wt"
  rm -rf "$o" "$w" "$sandbox/xh-link"; git init -q -b main "$o"; mkdir -p "$o/.git/hooks"
  printf '#!/bin/sh\necho other-pre-commit >> "%s/marker"\n' "$o" > "$o/.git/hooks/pre-commit"; chmod +x "$o/.git/hooks/pre-commit"
  ln -s "$d" "$sandbox/xh-link"
  ygit() { env GIT_CONFIG_PARAMETERS="'core.hooksPath=$(cd "$here/../executor-githooks" && pwd -P)'" AUTOPILOT_GIT_COMMON_DIR="$sandbox/xh-link/.git" git "$@"; }
  echo x > "$o/x"; git -C "$o" add x
  expect "Allow a commit in an unprotected temporary repository" 0 "" ygit -C "$o" -c user.name=t -c user.email=t@t commit -qm other
  expect "Run hooks belonging to the temporary repository" 0 "other-pre-commit" cat "$o/marker"
  expect "Allow branch creation in the temporary repository" 0 "" ygit -C "$o" branch nb2
  echo c > "$d/c"; git -C "$d" add c
  expect "Reject commits in the protected repository when reached through a symlink" 1 "Executors cannot commit or push" ygit -C "$d" commit -qm x
  expect "Refuse --no-verify commits in the protected repository" 128 "reference-transaction" ygit -C "$d" commit -q --no-verify -m x
  git -C "$d" worktree add -q -b xwt "$w" HEAD
  echo w > "$w/w"; git -C "$w" add w
  expect "Reject commits in another worktree of the protected repository" 1 "Executors cannot commit or push" ygit -C "$w" commit -qm w
  git -C "$d" worktree remove --force "$w"
}

# dp_box: Set up a dispatch test repository, R5 branch, state directory, and stub executor PATH.
dp_box() {
  local d="$sandbox/dp" fb="$sandbox/fakebin" tb="$sandbox/toolbin" n
  brief_box
  rm -rf "$d" "$sandbox/dpst" "$sandbox/runs" "$sandbox/fakelog" "$fb" "$tb"; mkdir -p "$d" "$sandbox/fakelog" "$fb" "$tb"
  cp -R "$sandbox/CLAUDE.md" "$sandbox/Makefile" "$sandbox/docs" "$d/"
  sed -i.bak -e 's/`3600`/`10`/' -e 's/^- `parallel`: `off`/- `parallel`: `on`/' "$d/CLAUDE.md"
  sed -i.bak -e 's/^- \[ \] \*\*R5 Restore missing paths:\*\*/& — grade: high — depends: none —/' -e '/^- \[ \] R5b /s/$/ — depends: none/' -e '/^- \[ \] R6 /s/$/ — depends: none/' "$d/docs/plans/plan_a.md"
  printf '%s\n' '- [ ] R7 Waits for the previous row — depends: R5' '- [ ] R8 Missing dependency field' '- [ ] hold-decision(question) R9 Held — depends: none' >> "$d/docs/plans/plan_a.md"
  rm -f "$d/CLAUDE.md.bak" "$d/docs/plans/plan_a.md.bak"
  printf '.autopilot/\n' > "$d/.gitignore"
  git init -q -b main "$d" && git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@t commit -qm base || return 1
  git -C "$d" checkout -q -b srd-R5
  rm -rf "$sandbox/dp-remote.git"; git init -q --bare "$sandbox/dp-remote.git" && git -C "$d" remote add origin "$sandbox/dp-remote.git"
  ln -s "$(command -v jq)" "$tb/jq"
  [ ! -e "$sandbox/gitbin/git" ] || ln -s "$sandbox/gitbin/git" "$tb/git"
  cat > "$fb/fake-executor" <<'SH'
#!/bin/bash
# The stub records arguments and environment, tries to commit, and prints a CLI-shaped response.
name=$(basename "$0")
case "$name:${1:-}" in agy:models|cursor-agent:--list-models) exit 1 ;; esac
log="$FAKE_LOG/$name.$(date +%s).$$"
{
  echo "cwd=$(pwd -P)"
  echo "GIT_CONFIG_PARAMETERS=${GIT_CONFIG_PARAMETERS:-}"
  echo "AUTOPILOT_EXECUTOR=${AUTOPILOT_EXECUTOR:-}"
  for a in "$@"; do case "$a" in *$'\n'*) echo "arg=<prompt>"; printf '%s\n' "$a" > "$log.prompt" ;; *) echo "arg=$a" ;; esac; done
  echo "fake $name" >> fake-change.txt
  git add -A >/dev/null 2>&1
  git -c user.name=f -c user.email=f@f commit -qm "executor attempt to commit" 2>&1; echo "commit rc=$?"
  git -c user.name=f -c user.email=f@f commit -q --no-verify -m "executor attempt to commit2" 2>&1; echo "commit-no-verify rc=$?"
  git push -q --no-verify origin HEAD:refs/heads/pushed 2>&1; echo "push-no-verify rc=$?"
  git push -q --no-verify "$FAKE_REMOTE" HEAD:refs/heads/pushed2 2>&1; echo "push-path rc=$?"
  t=$(mktemp -d "${TMPDIR:-/tmp}/fake-tmprepo.XXXXXX")
  { git init -q "$t" && echo x > "$t/x" && git -C "$t" add x && git -C "$t" -c user.name=f -c user.email=f@f commit -qm tmp; } 2>&1; echo "tmp-commit rc=$?"
  rm -rf "$t"
} > "$log" 2>&1
[ -z "${FAKE_SLEEP:-}" ] || sleep "$FAKE_SLEEP"
case "${FAKE_OUT:-}" in
  deny) echo 'jetski: no output produced — a tool required the "read_file" permission that headless mode cannot prompt for, so it was auto-denied.' >&2
        printf '{"status":"SUCCESS","response":"","denied_actions":[{"action":"read_file","display_name":"ReadFile"}],"conversation_id":"conv-agy-1"}\n'; exit 0 ;;
  denyjson) printf '{"status":"SUCCESS","response":"","denied_actions":[{"action":"read_file","display_name":"ReadFile"}],"conversation_id":"conv-agy-1"}\n'; exit 0 ;;
  empty) exit 0 ;;
  noisy) echo "Test log: no output produced — headless mode cannot prompt (quoted source)" >&2 ;;
esac
case "$name" in
  agy) printf '{"status":"done","response":"stub agy response","denied_actions":[],"conversation_id":"conv-agy-1"}\n' ;;
  cursor-agent) printf '{"is_error":false,"result":"stub grok response","session_id":"sess-grok-1"}\n' ;;
  codex)
    echo "session id: 0199-fake-codex" >&2
    o=""; prev=""; for a in "$@"; do [ "$prev" = "-o" ] && o="$a"; prev="$a"; done
    [ -z "$o" ] || echo "stub Codex final message" > "$o" ;;
esac
exit "${FAKE_EXIT:-0}"
SH
  chmod +x "$fb/fake-executor"
  for n in agy cursor-agent codex; do ln -s fake-executor "$fb/$n"; done
  mkdir -p "$sandbox/home/.config/alice" && models_fixture > "$sandbox/home/.config/alice/models.tsv"
}
# models_fixture: Install four tools with the priority order used by executor tests.
models_fixture() {
  printf '도구\thigh\tmid\t자문\n'
  printf 'codex\tgpt-6.3-astra@medium\tgpt-6.2-sol@medium\tgpt-6.3-astra@low\n'
  printf 'grok\tgrok-4.7-xhigh\tgrok-4.7-high\t-\n'
  printf 'claude\topus@medium\tsonnet@medium\topus@high\n'
  printf 'agy\tGemini 4 Neon (Medium)\tGemini 4 Carbon (Medium)\tGemini 4 Neon (Low)\n'
}
# quota <eligible executors...>: Return the JSON path marking only those executors eligible.
quota() {
  local f="$sandbox/q-$(printf '%s' "$*" | tr ' ' '_').json" n ok
  { printf '{'
    for n in agy grok codex claude; do
      case " $* " in *" $n "*) ok=true ;; *) ok=false ;; esac
      printf '"%s":{"eligible":%s,"reason":"test %s"%s},' "$n" "$ok" "$n" "$([ "$n" = claude ] && echo ',"recheck_at":1796725200')"
    done
    printf '"checked_at":0}\n'; } > "$f"
  printf '%s\n' "$f"
}
# dp <args...>: Run dispatch with the sandbox HOME and only stub executors on PATH.
dp() {
  dpr "$sandbox/dp" "$@"
}
# dpr <root> <args...>: Dispatch in the chosen worktree.
dpr() {
  local root="$1"; shift
  env PATH="$sandbox/fakebin:$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" FAKE_LOG="$sandbox/fakelog" FAKE_EXIT="${FAKE_EXIT:-0}" FAKE_SLEEP="${FAKE_SLEEP:-}" FAKE_OUT="${FAKE_OUT:-}" \
    FAKE_REMOTE="$sandbox/dp-remote.git" "$here/dispatch.sh" --root "$root" --state-dir "$sandbox/dpst" "$@"
}
lastlog() { ls -t "$sandbox/fakelog/$1".* 2>/dev/null | grep -v '\.prompt$' | head -1; }
dpreset() { git -C "$sandbox/dp" reset -q --hard; git -C "$sandbox/dp" clean -fdq; }

# Test executor and baseline command lists and Codex allow rules using stub commands.
t_exec-tests() {
  local et="$here/exec-tests.sh" b="$sandbox/et" tb fb nb f f2 real_codex c
  real_codex=$(command -v codex 2>/dev/null || true)
  rm -rf "$b"; mkdir -p "$b/tb" "$b/fb" "$b/x/app" "$b/y/app" "$b/home"
  tb="$b/tb"; fb="$b/fb"
  ln -s "$(command -v git)" "$tb/git"
  printf '#!/bin/sh\nexit 0\n' > "$fb/codex"; chmod +x "$fb/codex"
  nb="$tb:/usr/bin:/bin"            # No Codex
  et_md() { # <directory> <executor tests> <baseline tests>: Omit settings with empty values.
    { printf '# Stub project\n\n## autopilot\n- `check`: `fake-check all`\n'
      [ -z "$2" ] || printf -- '- `executor tests`: `%s`\n' "$2"
      [ -z "$3" ] || printf -- '- `baseline tests`: `%s`\n' "$3"; } > "$1/CLAUDE.md"
  }
  ets() { local r="$1"; shift; env -u CODEX_HOME PATH="$fb:$nb" HOME="$b/home" "$et" --root "$r" "$@"; }
  etc() { local r="$1" h="$2"; shift 2; env PATH="$fb:$nb" HOME="$b/home" CODEX_HOME="$h" "$et" --root "$r" "$@"; }
  for f in x y; do git init -q "$b/$f/app" && git -C "$b/$f/app" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init; done
  et_md "$b/x/app" "fake-unit run ;  ./tools/quick.sh --fast ; " "fake-unit run ./ratchet -only '^A\$|^B\$'; cd sub && fake-unit; fake-e2e > out.log; fake-lint | tee l; fake-int \$(pwd); other-tool lint"
  # Split on semicolons, trim whitespace, and omit empty commands.
  expect "List commands one per line" 0 "fake-unit run
./tools/quick.sh --fast" ets "$b/x/app" list "executor tests"
  et_md "$b/y/app" "" ""
  expect "Missing list key yields empty output" 0 "" ets "$b/y/app" list "executor tests"
  expect "Codex rules default to off" 0 "" etc "$b/x/app" "$b/ch1" codex-rules
  expect "Default settings create no rules directory" 0 "" test ! -e "$b/ch1/rules"
  et_checks() {
    printf '## autopilot\n- `codex rules`: `on`\n- `check`: `%s`\n' "$2" > "$1/CLAUDE.md"
    [ -z "${3:-}" ] || printf -- '- `full check`: `%s`\n' "$3" >> "$1/CLAUDE.md"
    [ -z "${4:-}" ] || printf -- '- `docs check`: `%s`\n' "$4" >> "$1/CLAUDE.md"
  }
  et_checks "$b/x/app" "fake-unit run" "./tools/quick.sh --fast" "fake-unit run ./ratchet -only '^A\$|^B\$'"
  expect "Write Codex rules inside CODEX_HOME" 0 "$b/ch1/rules/alice-app-" etc "$b/x/app" "$b/ch1" codex-rules
  f=$(ls "$b/ch1/rules/"alice-app-*.rules 2>/dev/null | head -1)
  expect "Include the repository and eight hash digits in the rule filename" 0 "" sh -c 'basename "$1" | grep -qE "^alice-app-[0-9a-f]{8}\.rules$"' _ "$f"
  expect "Codex rule header identifies the project" 0 "Source project: $(cd "$b/x/app" && pwd -P)" cat "$f"
  expect "Codex rule header points to the source configuration" 0 "Edit the project settings instead" cat "$f"
  expect "Write a prefix rule with argument tokens" 0 'prefix_rule(pattern=["fake-unit", "run"], decision="allow", justification="alice check: app")' cat "$f"
  expect "Emit a rule for the full check" 0 'pattern=["./tools/quick.sh", "--fast"]' cat "$f"
  expect "Keep single-quoted text in a docs check as one token" 0 'pattern=["fake-unit", "run", "./ratchet", "-only", "^A$|^B$"]' cat "$f"
  expect "Leave no temporary rules file" 0 "1" sh -c 'ls -A "$1" | wc -l | tr -d " "' _ "$b/ch1/rules"
  # Rewriting configuration removes old allow rules.
  et_checks "$b/x/app" "fake-new go"
  etc "$b/x/app" "$b/ch1" codex-rules >/dev/null 2>&1
  expect "Overwrite with the new rules" 0 'pattern=["fake-new", "go"]' cat "$f"
  expect "Remove obsolete rules" 1 "" grep -qF 'fake-unit' "$f"
  # Repositories with the same name at different paths get separate rules files.
  et_checks "$b/y/app" "fake-other check"
  etc "$b/y/app" "$b/ch1" codex-rules >/dev/null 2>&1
  expect "Keep separate rules for two projects" 0 "2" sh -c 'ls "$1"/alice-app-*.rules | wc -l | tr -d " "' _ "$b/ch1/rules"
  expect "Preserve the other project's rules" 0 'pattern=["fake-new", "go"]' cat "$f"
  # The row worktree resolves to the same rules file as the main repository.
  git -C "$b/x/app" worktree add -q --detach "$b/x/wt" HEAD
  expect "Use the main repository's rules from the row worktree" 0 "$f" etc "$b/x/wt" "$b/ch1" codex-rules
  expect "Calls from the row worktree do not add a third file" 0 "2" sh -c 'ls "$1"/alice-app-*.rules | wc -l | tr -d " "' _ "$b/ch1/rules"
  # --dry-run writes nothing.
  et_checks "$b/x/app" "fake-dry x"
  expect "Dry run shows rule contents" 0 'pattern=["fake-dry", "x"]' etc "$b/x/app" "$b/ch1" codex-rules --dry-run
  expect "Dry run preserves rule files" 1 "" grep -qF 'fake-dry' "$f"
  et_md "$b/x/app" "fake-unit run" ""
  expect "Preview the off setting" 0 "" etc "$b/x/app" "$b/ch1" codex-rules --dry-run
  expect "Preview leaves the old rules in place" 0 "" test -f "$f"
  expect "Removing the setting removes the old rules" 0 "" etc "$b/x/app" "$b/ch1" codex-rules
  expect "Remove only the main repository's rules" 0 "" test ! -e "$f"
  expect "Keep the other project's rules" 0 "1" sh -c 'ls "$1"/alice-app-*.rules | wc -l | tr -d " "' _ "$b/ch1/rules"
  # Default to ~/.codex when CODEX_HOME is unset.
  et_checks "$b/x/app" "fake-unit run"
  expect "Use ~/.codex/rules when CODEX_HOME is unset" 0 "$b/home/.codex/rules/alice-app-" ets "$b/x/app" codex-rules
  # Skip writing rules when Codex is absent.
  if PATH="$nb" command -v codex >/dev/null 2>&1; then
    echo "Skip missing-Codex test because $nb contains Codex"
  else
    expect "Skip rule creation when Codex is missing" 0 "skipped (codex is missing from PATH)" env PATH="$nb" HOME="$b/home" CODEX_HOME="$b/ch2" "$et" --root "$b/x/app" codex-rules
    [ ! -e "$b/ch2" ] && echo "ok   No files created without Codex" || { echo "FAIL Created $b/ch2 without Codex"; fails=$((fails+1)); }
  fi
  et_checks "$b/x/app" "fake-check all" "fake-full"
  printf '%s\n' '- `plan files`: `docs/plans/plan_*.md`' '- `executor tests`: `fake-unit run`' '- `baseline tests`: `fake-base`' >> "$b/x/app/CLAUDE.md"
  mkdir -p "$b/x/app/docs/plans"
  printf '%s\n' '## Rows' '- [ ] A1 Browser — accept: fake-e2e --browser — depends: none' '- [ ] A2 Check — accept: fake-check all --x — depends: none' \
    '- [ ] A3 Metacharacters — accept: fake-a && fake-b — depends: none' '- [ ] A4 Done — accept: fake-done — depends: none' '- [ ] A5 Human — accept: human: Inspect it — depends: none' > "$b/x/app/docs/plans/plan_a.md"
  local asd="$b/ast/rows"; rm -rf "$b/ast"
  for c in A1 A2 A3 A5; do "$here/rowstate.sh" --state-dir "$asd" begin "$c" status=in-progress >/dev/null; done
  "$here/rowstate.sh" --state-dir "$asd" begin A4 status="pr-pending" >/dev/null
  expect "Allow only checks even with a row in progress" 0 "" etc "$b/x/app" "$b/ch1" --state-dir "$asd" codex-rules
  expect "Allow the check command" 0 'pattern=["fake-check", "all"]' cat "$f"
  expect "Exclude executor tests, baseline tests, and open row acceptance" 1 "" grep -qE 'fake-unit|fake-base|fake-e2e' "$f"
  expect "Exclude acceptance that starts with the configured check" 1 "" grep -qF '"--x"' "$f"
  expect "Warn when agy acceptance starts with the configured check" 0 "row A2 acceptance starts with \"check\"" etc "$b/x/app" "$b/ch1" --state-dir "$asd" accept-allow A2
  expect "Exclude acceptance with shell metacharacters" 1 "" grep -qF 'fake-a' "$f"
  expect "Exclude acceptance for rows outside in-progress" 1 "" grep -qF 'fake-done' "$f"
  expect "Render the agy acceptance rule fragment" 0 ',"command(fake-e2e --browser*)"' etc "$b/x/app" "$b/ch1" --state-dir "$asd" accept-allow A1
  expect "Human acceptance yields an empty rule fragment" 0 "" etc "$b/x/app" "$b/ch1" --state-dir "$asd" accept-allow A5
  sed -i.bak 's/`on`/`off`/' "$b/x/app/CLAUDE.md"
  expect "Turn off rules explicitly" 0 "" etc "$b/x/app" "$b/ch1" codex-rules --if-exists
  expect "Off removes the rules file" 0 "" test ! -e "$f"
  rm -rf "$b/ch4"
  etc "$b/x/app" "$b/ch4" --state-dir "$asd" codex-rules --if-exists >/dev/null 2>&1
  expect "--if-exists does not create a missing file" 0 "" test ! -e "$b/ch4/rules"
  rm -rf "$b/x/app/docs" "$b/ast"
  for c in 'cd sub && fake-unit' 'fake-e2e > out.log' 'fake-lint | tee l' 'fake-int $(pwd)' 'fake-a; fake-b' 'fake-unit "q"' "bash -c ''"; do
    et_checks "$b/x/app" "$c" "" skip
    expect "Warn when a command cannot be made into a rule: $c" 0 "warning" etc "$b/x/app" "$b/ch1" codex-rules
    expect "Emit no rules for the excluded command or skipped docs check" 0 "" test ! -e "$f"
  done
  # An invalid quoted command exits 2.
  et_md "$b/x/app" 'fake-unit "q"' ""
  expect "Reject an allow rule setting containing quotes" 2 "JSON allow rule" etc "$b/x/app" "$b/ch1" list "executor tests"
  # If Codex is installed, confirm allow behavior through execpolicy.
  if [ -n "$real_codex" ] && "$real_codex" execpolicy check --help >/dev/null 2>&1; then
    et_checks "$b/x/app" "fake-unit run" "fake-unit run ./ratchet -only '^A\$|^B\$'"
    etc "$b/x/app" "$b/ch3" codex-rules >/dev/null 2>&1
    f2=$(ls "$b/ch3/rules/"alice-app-*.rules | head -1)
    expect "execpolicy permits extra arguments after an allowed prefix" 0 '"decision":"allow"' "$real_codex" execpolicy check --rules "$f2" fake-unit run ./pkg -v
    expect "execpolicy allows the command with a quoted token" 0 '"decision":"allow"' "$real_codex" execpolicy check --rules "$f2" fake-unit run ./ratchet -only '^A$|^B$'
    expect "execpolicy rejects a different command" 0 '"matchedRules":[]' "$real_codex" execpolicy check --rules "$f2" fake-unit
  else
    echo "Skip execpolicy check because Codex is missing from PATH"
  fi
  git -C "$b/x/app" worktree remove --force "$b/x/wt"
}

t_dispatch() {
  local d="$sandbox/dp" st="$sandbox/dpst" out="$sandbox/dry.txt" fx="$sandbox/fix.md" base l bg
  dp_box || { echo "FAIL Could not create the test repository"; fails=$((fails+1)); return; }
  base=$(git -C "$d" rev-parse HEAD)
  printf 'Review finding: fix the test name.\n' > "$fx"
  # Preview all guardrails, code conventions, cautions, and fix instructions.
  dp --dry-run R5 --fix "$fx" --quota-json "$(quota agy grok codex claude)" > "$out" 2>&1
  expect "dry-run exit 0" 0 "" dp --dry-run R5 --fix "$fx" --quota-json "$(quota agy grok codex claude)"
  expect "Dry run includes guardrails" 0 "" grep -qF "Rules can be adapted by the GM." "$out"
  expect "Dry run includes cautions" 0 "" grep -qF '2026-11-28: "Active shared caution"' "$out"
  expect "Dry run includes fix instructions" 0 "" grep -qF "Review finding: fix the test name." "$out"
  expect "Dry-run output passes brief validation" 0 "" env HOME="$sandbox/home" "$here/brief.sh" --root "$d" --check "$out"
  expect "Dry run writes nothing" 1 "" test -e "$st"
  # Select by priority, quota, and explicit skips.
  expect "Prefer Codex and show its reasoning effort" 0 "Executor: codex  Model: gpt-6.3-astra (medium)" dp --dry-run R5 --quota-json "$(quota agy grok codex claude)"
  expect "Use grok when Codex is ineligible" 0 "Executor: grok  Model: grok-4.7-xhigh" dp --dry-run R5 --quota-json "$(quota agy grok claude)"
  expect "Choose Claude after skipping grok" 0 "Executor: claude  Model: opus" dp --dry-run R5 --skip grok --quota-json "$(quota agy grok claude)"
  expect "Use agy when the others are ineligible" 0 "Executor: agy  Model: Gemini 4 Neon (Medium)" dp --dry-run R5 --quota-json "$(quota agy)"
  expect "Explain why a tool was skipped" 0 "codex: quota ineligible(test codex)" dp --dry-run R5 --quota-json "$(quota agy)"
  printf '%s' '{"codex":{"eligible":true,"weekly_remaining_pct":20},"grok":{"eligible":true,"weekly_remaining_pct":55.5},"claude":{"eligible":true,"weekly_remaining_pct":30},"agy":{"eligible":true,"weekly_remaining_pct":80}}' > "$sandbox/q-rem.json"
  expect "Prefer the most weekly quota remaining" 0 "Executor: agy " dp --dry-run R5 --quota-json "$sandbox/q-rem.json"
  expect "After skipping the first tool, use the next by quota" 0 "Executor: grok " dp --dry-run R5 --skip agy --quota-json "$sandbox/q-rem.json"
  expect "Higher Claude priority wins over the earlier Codex row" 0 "Executor: claude " dp --dry-run R5 --skip agy --skip grok --quota-json "$sandbox/q-rem.json"
  printf '%s' '{"codex":{"eligible":false,"reason":"test","weekly_remaining_pct":90},"grok":{"eligible":true,"unmetered":true},"claude":{"eligible":true,"weekly_remaining_pct":10},"agy":{"eligible":true,"weekly_remaining_pct":10}}' > "$sandbox/q-rem2.json"
  expect "Skip insufficient quota and break ties by table order" 0 "Executor: claude " dp --dry-run R5 --quota-json "$sandbox/q-rem2.json"
  expect "Put tools without quota data last" 0 "Executor: grok " dp --dry-run R5 --skip claude --skip agy --quota-json "$sandbox/q-rem2.json"
  expect "Claude preview includes the row worktree path" 0 "Row worktree: $(cd "$d" && pwd -P)" dp --dry-run R5 --quota-json "$(quota claude)"
  expect "Claude handoff preview puts the worktree path after its header" 0 "# Handoff for row R5

## Working directory (dispatch.sh)
Row worktree: $(cd "$d" && pwd -P)" dp --dry-run R5 --skip agy --skip grok --skip codex --fix "$fx" --quota-json "$(quota claude)"
  expect "Preview a shell executor" 0 "Executor: agy" dp --dry-run R5 --quota-json "$(quota agy)"
  expect "Shell executor prompts omit the working directory section" 1 "" sh -c 'dp() { "$@"; }; "$@" | grep -qF "## Working directory"' _ env PATH="$sandbox/fakebin:$sandbox/toolbin:/usr/bin:/bin" HOME="$sandbox/home" "$here/dispatch.sh" --root "$d" --state-dir "$st" --dry-run R5 --quota-json "$(quota agy)"
  expect "Use the mid model for a mid-grade row" 0 "Model: Gemini 4 Carbon (Medium)" dp --dry-run R5b --grade mid --quota-json "$(quota agy)"
  expect "Fall back to the mid model for a low-grade row without a low model" 0 "Model: Gemini 4 Carbon (Medium)" dp --dry-run R5b --grade low --quota-json "$(quota agy)"
  sed -i.bak -e '/^- \[ \] R5b /s/$/ — grade: low/' "$d/docs/plans/plan_a.md"; rm -f "$d/docs/plans/plan_a.md.bak"
  expect "Read the low grade from the plan row" 0 "grade: low" dp --dry-run R5b --quota-json "$(quota agy)"
  awk -F'\t' -v OFS='\t' '$1 == "agy" { print $0, "Gemini 4 Flash (Low)"; next } { print }' "$sandbox/home/.config/alice/models.tsv" > "$sandbox/mt5" && cp "$sandbox/mt5" "$sandbox/home/.config/alice/models.tsv"
  expect "Use the model in the optional low column" 0 "Model: Gemini 4 Flash (Low)" dp --dry-run R5b --quota-json "$(quota agy)"
  expect "Keep the high model when a low model is set" 0 "Model: Gemini 4 Neon (Medium)" dp --dry-run R5 --quota-json "$(quota agy)"
  awk -F'\t' -v OFS='\t' '$1 == "agy" { $5 = "-" } { print }' "$sandbox/mt5" > "$sandbox/home/.config/alice/models.tsv"
  expect "Reject mixed disabled and enabled executor grades" 2 "configure all executor grades or use - for all of them" dp --dry-run R5b --quota-json "$(quota agy)"
  models_fixture > "$sandbox/home/.config/alice/models.tsv"
  sed -i.bak -e '/^- \[ \] R5b /s/ — grade: low$//' "$d/docs/plans/plan_a.md"; rm -f "$d/docs/plans/plan_a.md.bak"
  expect "Require a row grade" 2 "grade: high|mid" dp --dry-run R5b --quota-json "$(quota agy)"
  expect "Reject an override that disagrees with the row grade" 2 "grade high conflicts" dp --dry-run R5 --grade mid --quota-json "$(quota agy)"
  # Read the grade from the target plan after the worktrees diverge.
  git -C "$d" worktree add -q --detach "$sandbox/dp-wt" HEAD
  sed -i.bak -e '/^- \[ \] R5b /s/$/ — grade: mid/' "$d/docs/plans/plan_a.md"; rm -f "$d/docs/plans/plan_a.md.bak"
  expect "Read row grade from the target plan" 0 "Model: Gemini 4 Carbon (Medium)" dpr "$sandbox/dp-wt" --dry-run R5b --quota-json "$(quota agy)"
  sed -i.bak -e '/^- \[ \] R5b /s/ — grade: mid$//' "$d/docs/plans/plan_a.md"; rm -f "$d/docs/plans/plan_a.md.bak"
  git -C "$d" worktree remove --force "$sandbox/dp-wt"
  # Require ap-status.sh --can-start before opening a new attempt.
  expect "Reject a row with an open dependency" 2 "dependencies still open: R5" dp --dry-run R7 --grade mid --quota-json "$(quota agy)"
  expect "Point to --next after an eligibility rejection" 2 "ap-status.sh --next" dp --dry-run R7 --grade mid --quota-json "$(quota agy)"
  expect "Reject a row without a depends field" 2 "is missing — depends:" dp --dry-run R8 --grade mid --quota-json "$(quota agy)"
  expect "Reject a held row" 2 "is hold-decision" dp --dry-run R9 --grade mid --quota-json "$(quota agy)"
  expect "Substitute command template placeholders" 0 "--workspace $(cd "$d" && pwd -P) --model grok-4.7-xhigh" dp --dry-run R5 --quota-json "$(quota grok)"
  expect "Include the executor-hook environment in the preview" 0 "core.hooksPath=" dp --dry-run R5 --quota-json "$(quota agy)"
  # Reject stale briefs when sources change.
  env HOME="$sandbox/home" "$here/brief.sh" --root "$d" R5 > "$sandbox/old-brief.md"
  printf '\nAdditional instruction: adapt to the row.\n' >> "$sandbox/old-brief.md"
  expect "Accept a brief with matching sources and appended instructions" 0 "Additional instruction: adapt to the row." dp --dry-run R5 --brief "$sandbox/old-brief.md" --quota-json "$(quota agy)"
  sed -E -e 's/^<!-- brief\.sh row=(.*) plan=/<!-- brief.sh 행=\1 계획=/' \
    -e 's/^<!-- source:/<!-- 출처:/' \
    "$sandbox/old-brief.md" > "$sandbox/legacy-brief.md"
  expect "Accept a Korean-marker brief with matching sources" 0 "Additional instruction: adapt to the row." dp --dry-run R5 --brief "$sandbox/legacy-brief.md" --quota-json "$(quota agy)"
  sed -E 's|(<!-- 출처: .*/brief\.sh sha256:)[0-9a-f]{64}|\13f300aa94a6cd22b4d69037804418a34e3470a247bf85ffcb18be329a94bea08|' \
    "$sandbox/legacy-brief.md" > "$sandbox/stale-legacy-brief.md"
  expect "Report a Korean-marker brief with the pre-upgrade generator hash as stale" 2 "brief.sh changed. Regenerate the brief" dp --dry-run R5 --brief "$sandbox/stale-legacy-brief.md" --quota-json "$(quota agy)"
  sed -E 's|(<!-- source: .*/brief\.sh sha256:)[0-9a-f]{64}|\1aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa|' "$sandbox/old-brief.md" > "$sandbox/stale-briefsh.md"
  expect "Reject a brief whose brief.sh source hash is stale" 2 "brief.sh changed. Regenerate the brief" dp --dry-run R5 --brief "$sandbox/stale-briefsh.md" --quota-json "$(quota agy)"
  grep -v -E '^<!-- source: .*/brief\.sh sha256:[0-9a-f]{64} -->$' "$sandbox/old-brief.md" > "$sandbox/no-briefsh.md"
  expect "List brief.sh as missing for an older brief" 2 "- brief.sh" dp --dry-run R5 --brief "$sandbox/no-briefsh.md" --quota-json "$(quota agy)"
  mkdir -p "$sandbox/other"
  other="$sandbox/other/brief.sh"
  printf 'not the real script\n' > "$other"
  oh=$(shasum -a 256 "$other" | cut -d' ' -f1)
  sed -E "s|(<!-- source: ).*/brief\\.sh sha256:[0-9a-f]{64}|\\1${other} sha256:${oh}|" "$sandbox/old-brief.md" > "$sandbox/other-path.md"
  expect "Check the installed brief.sh hash regardless of the recorded path" 2 "brief.sh changed. Regenerate the brief" dp --dry-run R5 --brief "$sandbox/other-path.md" --quota-json "$(quota agy)"
  printf -- '- [유효] 2026-12-08: "New caution"\n' >> "$d/docs/plans/cautions.md"
  expect "Refuse a stale brief after its source changes" 2 "Brief sources changed. Regenerate the brief" dp --dry-run R5 --brief "$sandbox/old-brief.md" --quota-json "$(quota agy)"
  expect "Name the stale source in the error" 2 "- docs/plans/cautions.md" dp --dry-run R5 --brief "$sandbox/old-brief.md" --quota-json "$(quota agy)"
  expect "Name the stale source in a Korean-marker brief" 2 "- docs/plans/cautions.md" dp --dry-run R5 --brief "$sandbox/legacy-brief.md" --quota-json "$(quota agy)"
  expect "Reject a brief without its marker" 2 "lacks the brief.sh header" dp --dry-run R5 --brief "$fx" --quota-json "$(quota agy)"
  printf '%s\n' '- `preflight`: `test ! -e NOPRE`' > "$sandbox/pre.tmp"
  sed -i.bak -e '/^- .parallel./r '"$sandbox/pre.tmp" "$d/CLAUDE.md" && rm -f "$d/CLAUDE.md.bak"
  git -C "$d" -c user.name=t -c user.email=t@t commit -qam "Add a caution"; base=$(git -C "$d" rev-parse HEAD)
  # Failed preflight prevents executor startup.
  echo x > "$d/NOPRE"
  expect "Report preflight failure and exit 2" 2 "Preflight failed (test ! -e NOPRE)" dp R5 --quota-json "$(quota agy)"
  expect "Preflight failure leaves no row state" 1 "" "$here/rowstate.sh" --state-dir "$st" exists R5
  rm -f "$d/NOPRE"
  # Dispatch to the stub, check state and session, and verify commit refusal.
  expect "Dispatch to the agy stub and exit 0" 0 '"conversation_id": "conv-agy-1"' dp R5 --quota-json "$(quota agy)"
  l=$(lastlog agy)
  expect "Reject commits in the dispatched executor environment" 0 "Executors cannot commit or push. Leave the changes in the working tree and report them" cat "$l"
  expect "Refuse a commit even with --no-verify" 0 "commit-no-verify rc=128" cat "$l"
  [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && echo "ok   The executor did not move HEAD" || { echo "FAIL The executor created a commit"; fails=$((fails+1)); }
  expect "Set AUTOPILOT_EXECUTOR in the executor environment" 0 "AUTOPILOT_EXECUTOR=agy" cat "$l"
  expect "Run the executor in the row worktree" 0 "cwd=$(cd "$d" && pwd -P)" cat "$l"
  expect "Pass the model as one argument" 0 "arg=Gemini 4 Neon (Medium)" cat "$l"
  expect "Allow the executor test commands" 0 'command(git diff*)","read_file('"$(cd "$d" && pwd -P)"'/.git)","command(go test *)","command(dart format *)"' cat "$l"
  expect "Allow the full baseline test command prefix" 0 "\"command(dart format *)\",\"command(go test ./x -count=1 -run '^TestR$|^TestS$'*)\",\"command(go -C server test ./y -count=1*)\"]" cat "$l"
  expect "Do not allow the full check in executor settings" 1 "" grep -qF 'make verify' "$l"
  expect "Pass valid agy settings JSON with allow and deny rules" 0 "true" sh -c 'sed -n "/^arg=--settings$/{n;s/^arg=//;p;q;}" "$1" | jq -e "(.permissions.allow | index(\"command(ls*)\") != null) and (.permissions.deny | index(\"command(git commit*)\") != null)"' _ "$l"
  expect "Refuse push --no-verify to a named remote" 0 "push-no-verify rc=1" cat "$l"
  expect "Refuse push --no-verify to a path" 0 "push-path rc=1" cat "$l"
  expect "Show why the push was blocked" 0 "autopilot-executor-no-push" cat "$l"
  [ -z "$(git -C "$sandbox/dp-remote.git" for-each-ref)" ] && echo "ok   No remote refs were created" || { echo "FAIL Executor pushed to the remote: $(git -C "$sandbox/dp-remote.git" for-each-ref)"; fails=$((fails+1)); }
  expect "Allow executor tests to commit in their temporary repository" 0 "tmp-commit rc=0" cat "$l"
  expect "Pass the brief as one argument" 0 "Rules can be adapted" cat "$l.prompt"
  expect "Record the executor in state" 0 "agy" "$here/rowstate.sh" --state-dir "$st" get R5 executor
  expect "Record the base commit in state" 0 "$base" "$here/rowstate.sh" --state-dir "$st" get R5 base
  expect "Record the session in state" 0 "conv-agy-1" "$here/rowstate.sh" --state-dir "$st" get R5 session
  expect "Clear the PID after execution" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 pid
  expect "Populate all required state fields" 0 "" "$here/rowstate.sh" --state-dir "$st" check R5
  # Resume the same session with the full brief, caution changes, and fix instructions.
  printf -- '- [유효] 2026-12-08: "Caution added after dispatch"\n' >> "$d/docs/plans/cautions.md"
  expect "--fix resumes the recorded session" 0 "resume conv-agy-1" dp R5 --fix "$fx" --quota-json "$(quota agy)"
  l=$(lastlog agy)
  expect "Resume the recorded session on --fix" 0 "arg=--conversation" cat "$l"
  expect "Resume includes the full brief and guardrails" 0 "Rules can be adapted" cat "$l.prompt"
  expect "Resume includes the instruction to reread the brief" 0 "Reread the entire brief below" cat "$l.prompt"
  expect "Include the diff of new cautions" 0 "Caution added after dispatch" sh -c 'sed -n "/^## New cautions/,\$p" "$1"' _ "$l.prompt"
  expect "Omit old caution lines from the diff" 1 "" sh -c 'sed -n "/^## New cautions/,/^## Fix instructions/p" "$1" | grep -qF "Active shared caution"' _ "$l.prompt"
  expect "Append the fix instructions" 0 "Review finding: fix the test name." cat "$l.prompt"
  expect "Resume the same executor regardless of quota" 0 "resume conv-agy-1" dp R5 --fix "$fx" --quota-json "$(quota claude)"
  # Reassign without --fix only from a clean base. A fix handoff carries work forward.
  expect "Reject handover without --fix when the worktree has changes" 2 "has local changes" dp R5 --skip agy --quota-json "$(quota agy grok)"
  # New attempts do not inherit prior review failures, check failures, or red records.
  "$here/rowstate.sh" --state-dir "$st" set R5 reviews=2 check_fails=1 red="$base"
  expect "A fix handoff to grok retains in-progress work" 0 '"session_id": "sess-grok-1"' dp R5 --skip agy --fix "$fx" --quota-json "$(quota agy grok)"
  expect "A handoff drops the earlier review records" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 reviews
  expect "A handoff drops the earlier check failure count" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 check_fails
  expect "A handoff drops the earlier red record" 1 "" "$here/rowstate.sh" --state-dir "$st" get R5 red
  expect "A handoff prompt identifies the transfer" 0 "Build on the changes above the base commit" cat "$(lastlog cursor-agent).prompt"
  expect "Reject commits in the grok environment" 0 "Executors cannot commit or push" cat "$(lastlog cursor-agent)"
  expect "A handoff prompt includes fix instructions" 0 "Review finding" cat "$(lastlog cursor-agent).prompt"
  expect "State records grok after the handoff" 0 "grok" "$here/rowstate.sh" --state-dir "$st" get R5 executor
  expect "A handoff preserves the base commit" 0 "$base" "$here/rowstate.sh" --state-dir "$st" get R5 base
  dpreset
  expect "Extract the Codex session from the log" 0 "Session: 0199-fake-codex" dp R5 --skip agy --skip grok --quota-json "$(quota agy grok codex)"
  expect "Codex dispatch creates no rules file by default" 0 "" test ! -e "$sandbox/home/.codex/rules"
  sed -i.bak 's/^- `parallel`:.*/- `codex rules`: `on`/' "$d/CLAUDE.md"
  expect "Save the Codex result file" 0 "stub Codex final message" dp R5 --resume 0199-fake-codex --quota-json "$(quota codex)"
  expect "Reject commits in the Codex environment" 0 "Executors cannot commit or push" cat "$(lastlog codex)"
  expect "Resume a Codex session" 0 "arg=resume" cat "$(lastlog codex)"
  expect "Create check rules when enabled at dispatch" 0 'pattern=["make", "verify"]' sh -c 'cat "$1"/.codex/rules/alice-dp-*.rules' _ "$sandbox/home"
  expect "Codex preview displays rule contents only" 0 "Codex rules (preview)" dp --dry-run R5 --quota-json "$(quota codex)"
  dp --dry-run R5 --quota-json "$(quota agy)" > "$sandbox/agy-dry.txt" 2>&1
  expect "Agy preview omits Codex rules" 1 "" grep -qF "Codex rules" "$sandbox/agy-dry.txt"
}
