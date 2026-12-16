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
계획 파일	필수	계획 파일 경로 glob(루트 기준). 행은 `- [ ] [보류-<종류>(<사유>) ]<ID> <목표> — 인수: <명령|사람: …|비용: …> — 의존: <ID, …|없음>` 한 줄이고 끝난 행은 지운다(ap-status.sh가 읽는다)	docs/plans/plan_*.md
검사	필수	한 줄로 통과/실패가 갈리는 명령. 메인만 돌린다(row-check.sh·merge-row.sh). 서브에이전트 실행자는 claude-hook.sh가 막는다	make verify
전체 검사	선택	통합 시험까지 도는 명령(row-check.sh --full, 도장 확인이 요구할 때 merge-row.sh)	make verify-full
실행자 시험	선택	실행자에게 허락할 시험 명령 앞말(;로 나열, 빈 명령 없이). 브리프의 시험 절(바꾼 패키지·파일에만), agy 허용 목록(앞말 뒤 인자), codex 허용 규칙(그 명령만 샌드박스 밖, 포트·브라우저 시험도 여기에)이 된다. 전체 검사와 make·sh·npx처럼 무엇이든 돌리는 앞말은 넣지 않는다	go test; flutter test
기준선 시험	선택	실행자가 끝내기 전에 바꾼 패키지와 무관하게 늘 돌리는 완전한 명령(;로 나열, 빈 명령 없이. 기준선 파일을 읽는 래칫 시험처럼 바꾼 패키지 밖의 시험). 브리프의 시험 절, agy 허용 목록(그 명령 그대로), codex 허용 규칙이 된다. 전체 검사는 넣지 않는다	go test ./internal/repocheck -count=1 -run '^TestRatchet$'
통합 필요	선택	기준 커밋을 받아 작업 트리가 그 커밋에 비해 바꾼 통합 시험 경로를 내는 명령(빈 출력=일반 검사로 충분). row-check.sh가 --full 없이 불렸을 때 검사 전에 행 worktree에서 행의 기준 커밋으로 부르고, 출력이 있거나 실패하면 전체 검사를 돈다	scripts/verify-stamp.sh needs-full <기준 커밋>
환경 준비	선택	행 검사와 병합 미리보기 검수 전에 의존성을 설치·갱신하는 명령. 실패하면 ERROR	make setup
환경 진단	선택	환경 준비 뒤 도구·세션 등 전제를 확인하는 명령. 실패하면 ERROR	make doctor
미리보기 준비	선택	환경 준비의 옛 이름. 둘 다 있으면 환경 준비만 실행한다	make setup
사전 점검	선택	dispatch.sh가 실행자를 띄우기 전에 행 worktree(--start면 만들기 전이라 같은 트리인 본 worktree)에서 돌리는 명령(디스크·시계 등, 파일을 쓰지 않는다). 실패하면 띄우지 않는다(exit 2)	scripts/preflight.sh
브랜치	필수	행 브랜치 이름 규칙({행}이 행 ID). dispatch.sh --start가 대상에서 이 이름으로 만든다	srd-{행}
병합	선택	병합 방식 옵션(없으면 --no-ff)	--no-ff
도장 확인	선택	브랜치 끝 커밋이 대상에 병합될 만큼 검사를 통과했는지 exit로 답하는 명령(<커밋>·<대상> 자리). merge-row.sh가 대상 worktree에서 돌려 hook을 거치지 않은 끝을 잡는다. 없으면 그 판정을 건너뛴다고 출력한다	scripts/verify-stamp.sh verified <커밋> <대상>
기준선 축소	선택	`<경로 glob …>: <명령>`. 병합 트리에서 상태 기록 뒤 merge-row.sh가 돌리는 기준선 줄이기 명령(줄어든 수만 쓰고 늘었으면 쓰지 않고 실패한다). 경로 glob(루트 기준, 공백으로 나열, `:`·`..`·절대 경로 없이)은 명령이 쓸 수 있는 파일이고, 바뀐 파일은 같은 병합 커밋에 들어간다. 명령 실패·그 밖 경로 변경·새 untracked면 병합하지 않는다(exit 4). 도장 확인이 있으면 바뀐 트리도 통과해야 한다(명령이 도장을 맞춘다). 있으면 병합에 --no-ff가 있어야 한다	baseline/a.txt baseline/b.txt: scripts/shrink-baselines.sh
상태 기록	선택	병합 커밋을 만들기 전 대상 worktree의 병합 트리에서 계획 파일에 행 완료(행 줄 삭제)를 쓰는 명령(<행> 자리 필수, <트레일러>·<끝> 자리 선택). 계획 파일만 쓸 수 있고 실패하면 병합하지 않는다(exit 4). 사용자 승인이 없어 기록하지 않을 때는 exit 3 또는 출력 줄 `<도구>: 사용자 승인 필요: …`로 알린다(merge-row.sh가 "④ 사용자 승인 필요"를 낸다). 있으면 병합에 --no-ff가 있어야 한다. 없으면 계획 파일의 행 줄은 메인이 지운다. 명령 인수 행의 red 요구는 이 키와 무관하다(rowstate.sh fields의 red)	make accept ROW=<행> ARGS="--record <트레일러>"
보호 원칙	필수	브리프에 항상 넣을 규칙이 있는 CLAUDE.md 절 제목	서브에이전트 브리프에 항상 넣을 규칙
주의사항	선택	주의사항 원문 파일(루트 기준). 줄은 `- [유효|메인 전용|만료(<날짜>, <대체한 줄>)] 원문`, 절은 `## 공통`·`## <계획 파일 이름>`. brief.sh가 유효만 싣는다	docs/plans/cautions.md
의도 diff	선택	기준 커밋을 받아 의도 검사·검증 장치의 변경을 내는 명령(빈 출력=변경 없음). 끝에 커밋을 하나 더 주면 작업 트리 대신 그 커밋을 본다(출력이 있으면 merge-row.sh exit 10)	scripts/intent-diff.sh <기준 커밋>
코드 경로	선택	.md·.rst지만 코드로 볼 경로 glob(공백으로 나열, changeset.sh glob 형식). change-kind.sh가 코드로 나눈다: 리뷰 강도와 문서 검사 고르기가 같은 분류를 쓴다	skills/**/SKILL.md prompts/
문서 검사	선택	바뀐 파일이 전부 문서·계획(change-kind.sh)일 때 "검사" 대신 돌리는 가벼운 명령, 또는 `생략`(명령 없음). 계획 파일이 바뀌었으면 그 전에 플러그인 plan-lint.sh가 돈다. 환경 준비·진단도 건너뛴다. 없으면 늘 "검사". "도장 확인"이 있으면 쓰지 않는다(가벼운 경로는 도장을 남기지 않는다. 커밋 hook이 검사 도장을 요구하는 프로젝트도 이 키를 두지 않거나 그 명령이 도장을 남긴다)	make lint-docs
T1 경로	선택	되돌리기 어려운 변경의 경로 glob(공백으로 나열, changeset.sh가 T1 후보로 낸다)	server/internal/store/migrations/ docs/design.md
리뷰 강도	선택	변경 종류별 검수 요구(코드·시험·문서 셋 다, 0 이상의 정수). merge-row.sh가 바뀐 파일 가운데 가장 높은 요구가 0보다 크면 행 상태 verdict가 PASS 판정(verdict.sh)이고 그 트리가 병합할 끝과 같기를 요구한다. 0이면 판정 없이 병합한다(문서만 바꾼 행). 없으면 코드=2 시험=1 문서=0	코드=2 시험=1 문서=0
시간 한도	필수	초 단위 양의 정수(실행자 한 번·검사 한 번, ap-run.sh)	7200
리포트	선택	켜기 또는 끄기(기본 끄기)	켜기
병렬	선택	켬 또는 끔(없으면 켬). 끔이면 dispatch.sh가 다른 행이 진행·병합 대기일 때 새 위임을 미룬다(exit 31)	끔
검사 목표 시간	선택	양의 정수(초). row-check.sh가 통과한 검사가 이보다 길면 경고하고, 메인은 최종 보고에 검사 시간 줄이기 행을 제안한다(없으면 과거 통과 기준선 대비 증가만 경고)	600
검수 계정	선택	PR 모드에서 판정 코멘트로 읽을 GitHub 계정(공백으로 여럿). 없으면 github-actions(workflow 기본 토큰). 검수 job이 다른 토큰(PAT·앱)으로 코멘트하면 그 계정을 적는다. 다른 계정이 단 판정 표지는 무시한다	github-actions
PR 직렬	선택	켬 또는 끔(없으면 켬). PR 모드에서 켬이면 pr-row.sh submit이 다른 행이 PR 대기인 동안 제출을 미룬다(exit 31): 구현·검사는 병렬, 검수 job은 한 번에 하나라 앞 PR 병합 때마다 뒤 PR이 다시 검수받지 않는다	끔
검수 환경	선택	행 검수·병합을 어디서 하나: `로컬`(없으면 이것. 메인이 review 스킬로 검수하고 merge-row.sh로 병합) 또는 `github-pr`(행 브랜치를 push해 PR을 열고 PR 검수 job(review/github/alice-review.yml)의 판정·병합을 따른다. pr-row.sh, SKILL §3b)	github-pr
검사 check	선택	PR 검수(review/github)에서 기계 검사의 정본으로 볼 CI check 이름(GitHub check run 이름, ;로 나열). 있으면 검수 게이트가 "검사"를 다시 돌리지 않고 판정이 그 head의 check 결과를 읽는다(실패면 FAIL, 끝나지 않거나 없으면 ERROR). 없으면 게이트가 "검사"를 돈다	verify; verify-linux
실사용 준비	선택	AI 실사용 QA(PR 검수의 게이트 QA 단계)에서 앱을 띄우는 명령. PR 체크아웃 루트에서 뒤에 띄워 두고(DISPLAY는 Xvfb), QA가 끝나면 끈다. 계획 행에 "— 확인: …" 칸이 있고 이 키가 있을 때만 QA가 돈다(review/github README)	npm run preview -- --port 4173
실사용 준비 ios	선택	macOS 게이트의 iOS 시뮬레이터 QA(능력 ios 행)에서 앱을 빌드·설치·실행하는 명령. 능력 ios 행은 이 키만 본다(없으면 그 행은 QA를 하지 않는다). QA가 만든 기기 id를 ALICE_QA_SIM_UDID로 받는다. 끝나면(exit 0) QA를 시작한다	xcodebuild -scheme App -destination "id=$ALICE_QA_SIM_UDID" -derivedDataPath build build && xcrun simctl install "$ALICE_QA_SIM_UDID" build/Build/Products/Debug-iphonesimulator/App.app && xcrun simctl launch "$ALICE_QA_SIM_UDID" com.example.app
실사용 주소	선택	QA가 브라우저로 열 앱 주소(http:// 또는 https://). 있으면 응답할 때까지 기다린 뒤 QA를 시작하고, 없으면 데스크톱 앱으로 보고 화면 도구만 쓴다	http://127.0.0.1:4173
실사용 시간	선택	QA 한 번의 시간 한도(초, 양의 정수, 없으면 900). 앱 준비 기다림은 따로 120초	600
능력	선택	계획 행에 "— 능력: …" 칸이 없거나 PR이 행에 묶이지 않을 때 쓰는 플랫폼 능력(쉼표로 나열, caps.sh 어휘: gui-macos·ios는 macOS 게이트, android는 Linux 게이트). PR 검수가 게이트 job을 고르고 게이트에 CAPS 환경변수로 넘긴다	android
절전 방지	선택	절전 방지 명령(옵션만). ap-start.sh가 -w <Claude 세션 pid>를 덧붙인다. -t·-d·-w가 든 값은 무시한다. 없으면 caffeinate -ims	caffeinate -ims
EOF
}

# spec <키>: "필수|선택<TAB>형식<TAB>예"를 낸다. 모르는 키면 실패
spec() { spec_rows | awk -F'\t' -v k="$1" '$1 == k { print $2 "\t" $3 "\t" $4; found = 1 } END { exit found ? 0 : 1 }'; }

# valid <키> <값>: 형식에 맞으면 0
valid() {
  local k="$1" v="$2" t seen=" "
  [ -n "$v" ] || return 1
  case "$k" in
    "실사용 주소") case "$v" in http://?*|https://?*) case "$v" in *[[:space:]]*) return 1 ;; esac ;; *) return 1 ;; esac ;;
    "시간 한도"|"검사 목표 시간"|"실사용 시간") case "$v" in *[!0-9]*) return 1 ;; esac; [ "$v" -gt 0 ] ;;
    "리포트") [ "$v" = "켜기" ] || [ "$v" = "끄기" ] ;;
    "병렬"|"PR 직렬") [ "$v" = "켬" ] || [ "$v" = "끔" ] ;;
    "검수 환경") [ "$v" = "로컬" ] || [ "$v" = "github-pr" ] ;;
    "검사 check") printf '%s;' "$v" | awk 'BEGIN { RS = ";" } { gsub(/^[ \t\n]+|[ \t\n]+$/, "") } $0 == "" { bad = 1 } END { exit bad || NR == 0 }' ;;
    "능력") "$(dirname "$0")/caps.sh" norm "$v" >/dev/null 2>&1 ;;
    "브랜치")    case "$v" in *"{행}"*) return 0 ;; *) return 1 ;; esac ;;
    "상태 기록") case "$v" in *"<행>"*) return 0 ;; *) return 1 ;; esac ;;
    "기준선 축소") # <경로 glob …>: <명령>. 경로에는 :가 없으므로 첫 ": "가 나눈다
      case "$v" in *": "*) ;; *) return 1 ;; esac
      t="${v#*: }"; [ -n "${t//[[:space:]]/}" ] || return 1
      local -a gs; read -r -a gs <<< "${v%%: *}"
      [ "${#gs[@]}" -gt 0 ] || return 1
      for t in "${gs[@]}"; do
        case "$t" in /*|*:*|..|../*|*/..|*/../*) return 1 ;; esac
      done ;;
    "실행자 시험"|"기준선 시험") # ;로 나눈 명령 목록: 앞뒤 공백을 뺀 명령이 하나도 비지 않는다.
      # 끝 구분자 하나(뒤 공백 포함)는 빈 명령이 아니다: 끝 공백과 ; 하나를 떼고 나서 모든 명령을 ;로 닫아 본다
      t="${v%"${v##*[![:space:]]}"}"; t="${t%;}"
      printf '%s;' "$t" | awk 'BEGIN { RS = ";" } { gsub(/^[ \t\n]+|[ \t\n]+$/, "") } $0 == "" { bad = 1 } END { exit bad || NR == 0 }' ;;
    "리뷰 강도")
      for t in $v; do
        printf '%s\n' "$t" | grep -Eq '^(코드|시험|문서)=[0-9]+$' || return 1
        case "$seen" in *" ${t%%=*} "*) return 1 ;; esac
        seen="$seen${t%%=*} "
      done
      case "$seen" in *" 코드 "*) ;; *) return 1 ;; esac
      case "$seen" in *" 시험 "*) ;; *) return 1 ;; esac
      case "$seen" in *" 문서 "*) ;; *) return 1 ;; esac ;;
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
  printf '| 키 | 필수 | 값 형식 | 예 |\n|---|---|---|---|\n'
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
    *) # 따옴표 없이 준 "시간 한도"처럼 낱말이 나뉜 키는 공백으로 다시 잇는다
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
    elif [ "$kind" = "필수" ]; then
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
  # 통합 필요가 통합 시험을 요구하면 row-check.sh가 "전체 검사"를 돈다: 키가 없으면 그때 exit 2라 미리 알린다(형식 오류는 아니다)
  if lookup "통합 필요" >/dev/null && ! lookup "전체 검사" >/dev/null; then
    echo "경고: \"통합 필요\"가 있는데 \"전체 검사\"가 없다: 통합 시험이 필요한 행에서 row-check.sh가 멈춘다(검사가 통합까지 돌면 같은 명령을 적는다)" >&2
  fi
  [ "$bad" -eq 0 ] && exit 0
  exit 2
fi

spec "$mode" >/dev/null || { echo "키 $mode: 모르는 키(ap-config.sh --table)" >&2; exit 2; }
case "$mode" in
  "환경 준비"|"미리보기 준비")
    if lookup "환경 준비" >/dev/null; then mode="환경 준비"
    elif lookup "미리보기 준비" >/dev/null; then mode="미리보기 준비"; fi ;;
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
