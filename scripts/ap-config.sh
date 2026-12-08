#!/bin/bash
# ap-config.sh: 프로젝트 CLAUDE.md "## autopilot" 절의 설정 키를 기계 값으로 읽는다.
#   ap-config.sh [--root <dir>] <키>     값(첫 백틱 안)을 stdout에 낸다. 없거나 형식이 틀리면 exit 2
#   ap-config.sh [--root <dir>] --optional <키>
#                                       선택 키 읽기: 키 줄이 없으면 빈 출력으로 exit 0, 줄이 있는데 형식이 틀리거나
#                                       CLAUDE.md·절을 읽지 못하면 exit 2(없는 것과 잘못 적은 것을 가른다)
#   ap-config.sh [--root <dir>] --check  모든 키를 검사한다. 틀린 키마다 한 줄, 하나라도 있으면 exit 2
# 줄 형식: - `키`: `값` (값 뒤의 글은 자유). 프로젝트 루트 기본값은 git rev-parse --show-toplevel.
# 키 목록·형식의 정본은 이 파일의 spec 함수이고 SETUP.md가 같은 목록을 사람에게 보인다.
set -u

# spec <키>: "필수|선택<TAB>형식 설명<TAB>예"를 낸다. 모르는 키면 실패.
spec() {
  case "$1" in
    "계획 파일") printf '필수\t경로 규칙\tdocs/plans/plan_*.md\n' ;;
    "검사")      printf '필수\t한 줄로 통과/실패가 갈리는 명령\tmake verify\n' ;;
    "실행자 시험") printf '선택\t실행자에게 허락할 시험 명령 앞말(;로 나열, 전체 검사는 넣지 않음)\tgo test; flutter test\n' ;;
    "전체 검사") printf '선택\t통합 시험까지 도는 명령\tmake verify-full\n' ;;
    "브랜치")    printf '필수\t행 브랜치 이름 규칙({행}이 행 ID)\tsrd-{행}\n' ;;
    "병합")      printf '선택\t병합 방식 옵션\t--no-ff\n' ;;
    "상태 기록") printf '선택\t병합 커밋을 만들기 전 대상 worktree의 병합 트리에 행 완료를 쓰는 명령(<행> 자리 필수, <트레일러>·<끝> 자리 선택). 실패하면 병합하지 않는다\tmake accept ROW=<행> ARGS="--record <트레일러>"\n' ;;
    "도장 확인") printf '선택\t브랜치 끝 커밋이 대상에 병합될 만큼 검사를 통과했는지 exit로 답하는 명령(<커밋>·<대상> 자리)\tscripts/verify-stamp.sh verified <커밋> <대상>\n' ;;
    "보호 원칙") printf '필수\t브리프에 항상 넣을 규칙이 있는 CLAUDE.md 절 제목\t서브에이전트 브리프에 항상 넣을 규칙\n' ;;
    "주의사항")  printf '선택\t표지 단 주의사항 원문 파일(루트 기준 경로)\tdocs/plans/cautions.md\n' ;;
    "의도 diff") printf '선택\t기준 커밋을 받아 의도 검사(검증 장치 포함)의 변경을 내는 명령. 끝에 커밋을 하나 더 주면 작업 트리 대신 그 커밋을 본다\tscripts/intent-diff.sh <기준 커밋>\n' ;;
    "T1 경로")   printf '선택\t되돌리기 어려운 변경의 경로 glob(공백으로 나열)\tserver/internal/store/migrations/ docs/design.md\n' ;;
    "리뷰 강도") printf '선택\t코드·시험·문서 행별 리뷰 패스(공백으로 나열)\t코드=2 시험=1 문서=0\n' ;;
    "시간 한도") printf '필수\t초 단위 양의 정수(실행자 한 번·검사 한 번)\t3600\n' ;;
    "병렬")      printf '선택\t켬 또는 끔\t끔\n' ;;
    "절전 방지") printf '선택\t절전 방지 명령(옵션만, -w는 ap-start.sh가 덧붙임)\tcaffeinate -ims\n' ;;
    *) return 1 ;;
  esac
}

ALL_KEYS=("계획 파일" "검사" "전체 검사" "실행자 시험" "브랜치" "병합" "도장 확인" "상태 기록" "보호 원칙" "주의사항" "의도 diff" "T1 경로" "리뷰 강도" "시간 한도" "병렬" "절전 방지")

# valid <키> <값>: 형식에 맞으면 0
valid() {
  local k="$1" v="$2"
  [ -n "$v" ] || return 1
  case "$k" in
    "시간 한도") case "$v" in *[!0-9]*) return 1 ;; esac; [ "$v" -gt 0 ] ;;
    "병렬")      [ "$v" = "켬" ] || [ "$v" = "끔" ] ;;
    "브랜치")    case "$v" in *"{행}"*) return 0 ;; *) return 1 ;; esac ;;
    "상태 기록") case "$v" in *"<행>"*) return 0 ;; *) return 1 ;; esac ;;
    *) return 0 ;;
  esac
}

# fail_key <키>: 형식 안내 한 줄을 stderr에
fail_key() {
  local k="$1" s kind desc ex
  s=$(spec "$k") || { echo "키 $k: SETUP.md에 없는 키" >&2; return 0; }
  IFS=$'\t' read -r kind desc ex <<EOF
$s
EOF
  printf '키 %s: SETUP.md 형식(%s, 예 `%s`; %s 키)\n' "$k" "$desc" "$ex" "$kind" >&2
}

root=""
mode=""
optional=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "--root에 디렉터리가 필요하다" >&2; exit 2; }; root="$2"; shift 2 ;;
    --check) mode="--check"; shift ;;
    --optional) optional=1; shift ;;
    -*) echo "알 수 없는 옵션 $1" >&2; exit 2 ;;
    *) # 따옴표 없이 준 "시간 한도"처럼 낱말이 나뉜 키는 공백으로 다시 잇는다
       [ "$mode" != "--check" ] || { echo "--check와 키를 함께 줄 수 없다" >&2; exit 2; }
       mode="${mode:+$mode }$1"; shift ;;
  esac
done
[ -n "$mode" ] || { echo "사용: ap-config.sh [--root <dir>] [--optional] <키>|--check" >&2; exit 2; }
[ "$optional" -eq 0 ] || [ "$mode" != "--check" ] || { echo "--optional은 키 하나를 읽을 때만 준다" >&2; exit 2; }
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "git 저장소 밖이다: --root <dir>로 프로젝트 루트를 준다" >&2; exit 2; }
fi
md="$root/CLAUDE.md"
[ -f "$md" ] || { echo "$md 가 없다" >&2; exit 2; }

# 절 안의 "- `키`: `값`" 줄을 "키<TAB>값"으로 낸다. 값 자리에 백틱 값이 없으면 "키<TAB>"(빈 값)로 낸다.
entries() {
  awk '
    BEGIN { bt = sprintf("%c", 96) }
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
  grep -q '^## autopilot$' "$md" || { echo "$md 에 '## autopilot' 절이 없다" >&2; exit 2; }
  for k in "${ALL_KEYS[@]}"; do
    kind=$(spec "$k" | cut -f1)
    if v=$(lookup "$k"); then
      valid "$k" "$v" || { fail_key "$k"; bad=1; }
    elif [ "$kind" = "필수" ]; then
      fail_key "$k"; bad=1
    fi
  done
  seen="|"
  while IFS=$'\t' read -r k v; do
    [ -n "$k" ] || continue
    if ! spec "$k" >/dev/null; then echo "키 $k: SETUP.md에 없는 키(오타인가)" >&2; bad=1; continue; fi
    case "$seen" in *"|$k|"*) echo "키 $k: 두 번 적혀 있다" >&2; bad=1 ;; esac
    seen="$seen$k|"
  done <<EOF
$ent
EOF
  [ "$bad" -eq 0 ] && exit 0
  exit 2
fi

spec "$mode" >/dev/null || { echo "키 $mode: SETUP.md에 없는 키" >&2; exit 2; }
if v=$(lookup "$mode"); then
  if valid "$mode" "$v"; then printf '%s\n' "$v"; exit 0; fi
elif [ "$optional" -eq 1 ]; then
  grep -q '^## autopilot$' "$md" || { echo "$md 에 '## autopilot' 절이 없다" >&2; exit 2; }
  exit 0
fi
fail_key "$mode"
exit 2
