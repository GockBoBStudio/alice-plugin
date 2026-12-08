#!/bin/bash
# dispatch.sh: 실행자를 부르는 유일한 길(D3·E2). 새 위임·재개·수정·인계가 모두 이 경로로 간다.
#   dispatch.sh [옵션] <행> [--resume <세션>] [--fix <지시 파일>]
#   --root <dir>         행 worktree(기본: 지금 git 루트). 설정·브리프 출처를 읽고 실행자가 도는 곳이다
#   --state-dir <dir>    행 상태 디렉터리(기본: rowstate.sh dir). 실행 기록은 그 옆 runs/<행>/ 에 둔다
#   --brief <파일>       brief.sh로 만든 뒤 행 맞춤 지시를 덧붙인 브리프. 머리의 출처 sha256이 지금 출처와 다르면 거부한다.
#                        없으면 brief.sh로 지금 출처에서 새로 만든다
#   --fix <파일>         수정·인계 지시. 기록된 세션이 있으면 같은 실행자의 그 세션을 잇고, 없으면(또는 --skip과 함께면) 새로 고른
#                        실행자에게 인계한다. 인계는 기준 커밋 위에 남은 작업을 이어받아 고친다(깨끗한 트리를 요구하지 않는다)
#   --resume <세션>      기록된 실행자의 이 세션을 잇는다
#   --skip <실행자>      이 실행자를 빼고 새로 고른다(여러 번). 기록된 세션을 잇지 않는다(실행자 교체)
#   --grade 상|중        행 줄에 "등급: 상|중"이 없을 때만 준다
#   --quota-json <파일>  잔량 JSON(시험용). 없으면 python3 -I ~/.claude/scripts/agent-quota.py
#   --dry-run            방식·실행자·모델·명령과 보낼 프롬프트 전문을 stdout에 내고 끝낸다(아무것도 띄우거나 쓰지 않음, exit 0)
#   --sent <실행 디렉터리> [--session <id>]
#                        Claude 차례(exit 20) 뒤 메인이 실제로 보냈음을 적는다: 그 실행의 브리프를 "지난 발송"(재개 때 새 주의사항
#                        차이의 기준)으로 삼고, --session이 있으면 세션(agent id)을 적는다. 셸 실행자는 dispatch.sh가 띄운 뒤 스스로 적는다
# 프롬프트: 브리프 전문. 재개면 앞에 "다시 읽어라" 머리를, 뒤에 지난 발송 뒤 생긴 유효 주의사항을 붙이고, --fix면 그 지시를 붙인다.
#   보내기 전 brief.sh --check를 통과해야 한다.
# 실행자 고르기(새 위임): executors.tsv의 줄 순서(우선순위)대로, 잔량 eligible이고 다른 행이 점유하지 않은 첫 실행자.
#   점유: 다른 행 상태 파일의 실행자 가운데 그 행 상태가 "진행"(구현·리뷰·재개·수정을 기다리는 동안 모두)이거나 pid가 살아 있는
#   dispatch.sh·ap-run.sh인 것. 고르기부터 점유 기록(상태·자기 pid)까지는 전역 잠금(<상태 디렉터리 옆>/dispatch.lock) 안에서 한다.
# 셸 실행자는 ap-run.sh(시간 한도 = 설정 "시간 한도")로 감싸 행 worktree에서 띄우고 끝날 때까지 기다린다.
#   환경에 GIT_CONFIG_PARAMETERS로 core.hooksPath=<스킬>/executor-githooks를 더해 커밋·병합·푸시를 막는다(E2).
#   hook은 AUTOPILOT_GIT_COMMON_DIR(이 저장소의 git common dir)인 저장소만 지킨다(시험이 만드는 임시 저장소는 그대로 둔다).
#   pre-push는 --no-verify로 건너뛸 수 있어서 이 저장소의 원격 push URL(과 이 저장소 경로)을 막힌 URL로 바꾸는 url.<막힘>.pushInsteadOf
#   (pushurl이 따로 있는 원격은 insteadOf)도 함께 넣는다. 이 장치들은 우발적인 커밋·푸시를 막을 뿐, 일부러 끄는 길은 changeset.sh와
#   merge-row 도장 확인이 잡는다.
#   GIT_CONFIG_COUNT/KEY/VALUE는 쓰지 않는다: Codex는 이름에 KEY가 든 환경 변수를 지우고, 그러면 git이 모든 명령에서 멈춘다.
#   dispatch.sh가 TERM·INT·HUP을 받으면 ap-run.sh(와 그 프로세스 그룹)를 멈춘 뒤 끝난다.
# 행 상태 파일(rowstate.sh)에 status·branch·worktree·base·executor·started_at, 도는 동안 pid, 끝나면 session을 쓴다.
#   base는 처음 한 번만 정하고 바꾸지 않는다(changeset.sh가 몰래 커밋을 잡는 기준).
# exit 0  실행자가 exit 0으로 끝남(결과 출력)        1  실행자가 실패(시간 한도 142 포함, 사유 출력)
#      2  거부·쓰는 법·설정 오류(옛 브리프, 브리프 점검 실패, 이미 실행 중, 행 브랜치 아님, 잠금을 못 잡음 등)
#      20 Claude 차례: 메인이 Agent 도구(재개면 SendMessage)로 프롬프트 파일을 보내고 dispatch.sh <행> --sent <실행 디렉터리>를 부른다
#      30 잔량 게이트를 통과한 실행자가 없다(대기, recheck_at 출력)
#      31 통과한 실행자가 모두 다른 행에 점유됨(새 위임), 또는 이어 갈 실행자가 다른 행에 점유됨(재개·수정). 비면 다시 부른다
#      128+신호  dispatch.sh가 신호를 받아 실행을 멈춤
set -u
here=$(cd "$(dirname "$0")" && pwd)
skill=$(cd "$here/.." && pwd -P)
die() { echo "dispatch: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq가 필요하다"

root=""; state_dir=""; brief_in=""; fix=""; resume=""; skips=" "; grade=""; quota_json=""; dry=0; row=""; sent=""; sent_sess=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root|--state-dir|--brief|--fix|--resume|--skip|--grade|--quota-json|--sent|--session)
      [ $# -ge 2 ] || die "$1 에 값이 필요하다"
      case "$1" in
        --root) root="$2" ;; --state-dir) state_dir="$2" ;; --brief) brief_in="$2" ;; --fix) fix="$2" ;;
        --resume) resume="$2" ;; --skip) skips="$skips$2 " ;; --grade) grade="$2" ;; --quota-json) quota_json="$2" ;;
        --sent) sent="$2" ;; --session) sent_sess="$2" ;;
      esac
      shift 2 ;;
    --dry-run) dry=1; shift ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) [ -z "$row" ] || die "행은 하나만 준다"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "사용: dispatch.sh [옵션] <행> [--resume <세션>] [--fix <지시 파일>]"
case "$row" in */*|.*) die "행 ID가 올바르지 않다: '$row'" ;; esac
case "$grade" in ""|상|중) ;; *) die "--grade는 상 또는 중" ;; esac
[ -z "$resume" ] || [ "$skips" = " " ] || die "--resume과 --skip은 함께 줄 수 없다(이어 가기와 실행자 교체)"
[ -z "$sent_sess" ] || [ -n "$sent" ] || die "--session은 --sent와 함께 준다"
[ -z "$fix" ] || [ -f "$fix" ] || die "수정 지시 파일 $fix 이 없다"
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "git 저장소 밖이다: --root <dir>"
fi
root=$(cd "$root" && pwd -P) || die "$root 로 갈 수 없다"
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }
cfg() { "$here/ap-config.sh" --root "$root" "$@"; }
state_dir=$(rs dir) || exit 2
runs="$(dirname "$state_dir")/runs/$row"
tsv="$skill/executors.tsv"
hooks="$skill/executor-githooks"
lock="$(dirname "$state_dir")/dispatch.lock"

# --sent: Claude 차례 뒤 메인이 보냈음을 적는다
if [ -n "$sent" ]; then
  sent_dir=$(cd "$sent" 2>/dev/null && pwd -P) || die "실행 디렉터리 $sent 가 없다"
  runs_p=$(cd "$runs" 2>/dev/null && pwd -P) || die "행 $row 의 실행 기록($runs)이 없다"
  [ "$(dirname "$sent_dir")" = "$runs_p" ] || die "$sent 는 행 $row 의 실행 디렉터리($runs/<시각>-<실행자>)가 아니다"
  [ -f "$sent_dir/brief.md" ] || die "$sent_dir/brief.md 가 없다: dispatch.sh가 만든 실행 디렉터리가 아니다"
  cp "$sent_dir/brief.md" "$runs/sent.md" || die "$runs/sent.md 에 쓰지 못했다"
  if [ -n "$sent_sess" ]; then rs set "$row" session="$sent_sess" || exit 2; fi
  echo "dispatch: 행 $row 발송 기록: $sent_dir${sent_sess:+, 세션 $sent_sess}"
  exit 0
fi

[ -f "$tsv" ] || die "$tsv 가 없다"
[ -x "$hooks/pre-commit" ] && [ -x "$hooks/reference-transaction" ] || die "$hooks 의 hook이 없다"
case "$hooks" in *"'"*) die "hook 경로에 작은따옴표가 있으면 GIT_CONFIG_PARAMETERS에 넣을 수 없다: $hooks" ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/dispatch.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
locked=0; claimed=0; apr=""
# 끝날 때: 잡은 잠금을 풀고, 상태 파일의 pid가 아직 자기 것이면 지운다
on_exit() {
  [ "$locked" = 0 ] || rm -rf "$lock"
  if [ "$claimed" = 1 ] && [ "$(rs get "$row" pid 2>/dev/null || true)" = "$$" ]; then rs unset "$row" pid pid_start >/dev/null 2>&1 || true; fi
  rm -rf "$tmp"
}
trap on_exit EXIT
# 신호를 받으면 ap-run.sh에 넘겨(그룹 전체를 멈춘다) 끝나기를 기다린 뒤 128+신호로 끝난다
on_signal() {
  trap '' TERM INT HUP
  if [ -n "$apr" ]; then kill -TERM "$apr" 2>/dev/null; wait "$apr" 2>/dev/null; rs unset "$row" pid pid_start >/dev/null 2>&1 || true; fi
  echo "dispatch: 신호 $1 을 받아 멈췄다${apr:+(ap-run pid $apr 정리)}" >&2
  exit "$2"
}
trap 'on_signal TERM 143' TERM; trap 'on_signal INT 130' INT; trap 'on_signal HUP 129' HUP
# 전역 잠금: 고르기부터 점유 기록까지. 주인 pid가 죽었으면 깨고, 60초 안에 못 잡으면 거부한다
take_lock() {
  local i holder
  mkdir -p "$(dirname "$lock")" || die "$(dirname "$lock") 를 만들 수 없다"
  for i in $(seq 1 300); do
    if mkdir "$lock" 2>/dev/null; then echo "$$" > "$lock/pid"; locked=1; return 0; fi
    holder=$(cat "$lock/pid" 2>/dev/null || true)
    if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then rm -rf "$lock"; continue; fi
    sleep 0.2
  done
  die "잠금 $lock 을 60초 안에 잡지 못했다(주인 pid $(cat "$lock/pid" 2>/dev/null || echo 없음))"
}
release_lock() { [ "$locked" = 0 ] || { rm -rf "$lock"; locked=0; }; }

# 1. 브리프: --brief는 출처 표지가 지금 출처와 같아야 한다. 없으면 지금 출처에서 만든다.
stale_sources() { # <브리프>: 바뀐 출처를 줄마다. 표지가 하나도 없으면 1
  local h p f cur n=0
  while read -r h p; do
    n=$((n+1))
    case "$p" in /*) f="$p" ;; *) f="$root/$p" ;; esac
    if [ ! -f "$f" ]; then echo "$p(없음)"; continue; fi
    cur=$(shasum -a 256 "$f" | cut -d' ' -f1)
    [ "$cur" = "$h" ] || echo "$p"
  done <<EOF
$(sed -n -E 's/^<!-- 출처: (.*) sha256:([0-9a-f]{64}) -->$/\2 \1/p' "$1")
EOF
  [ "$n" -gt 0 ]
}
if [ -n "$brief_in" ]; then
  [ -f "$brief_in" ] || die "브리프 $brief_in 이 없다"
  grep -qF "<!-- brief.sh 행=$row " "$brief_in" || die "브리프 $brief_in 은 행 $row 를 brief.sh로 만든 것이 아니다(머리 표지 없음)"
  changed=$(stale_sources "$brief_in") || die "브리프 $brief_in 에 출처 표지가 없다: brief.sh $row 로 다시 만든다"
  if [ -n "$changed" ]; then
    echo "dispatch: 새 주의사항: brief.sh 다시. 브리프 $brief_in 을 만든 뒤 바뀐 출처:" >&2
    printf '%s\n' "$changed" | sed 's/^/- /' >&2
    echo "brief.sh $row 로 다시 만들고 행 맞춤 지시를 다시 덧붙인다." >&2
    exit 2
  fi
  cp "$brief_in" "$tmp/brief.md"
else
  "$here/brief.sh" --root "$root" "$row" > "$tmp/brief.md" || exit 2
fi

# 2. 등급: 행 줄의 "등급: 상|중"
row_line=$(awk '/^## 행 \(/ { getline; print; exit }' "$tmp/brief.md")
row_grade=$(printf '%s\n' "$row_line" | sed -n -E 's/.*등급: *(상|중).*/\1/p' | head -1)
if [ -n "$row_grade" ]; then
  [ -z "$grade" ] || [ "$grade" = "$row_grade" ] || die "행 $row 의 등급은 $row_grade 인데 --grade $grade 를 줬다: 행 줄을 고친다"
  grade="$row_grade"
fi
[ -n "$grade" ] || die "행 $row 줄에 '등급: 상|중'이 없다: 계획 행에 적거나 --grade 상|중"

# 3. 행 상태와 방식
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null && ps -o command= -p "$1" 2>/dev/null | grep -qE '(ap-run|dispatch)\.sh'; }
st() { rs get "$row" "$1" 2>/dev/null || true; }
read_state() { st_exec=$(st executor); st_sess=$(st session); st_pid=$(st pid); st_base=$(st base); st_wt=$(st worktree); }
read_state
mode=new; executor=""; session=""
if [ -n "$resume" ]; then
  [ -n "$st_exec" ] || die "행 $row 에 기록된 실행자가 없다: --resume은 같은 실행자의 세션을 잇는다"
  mode=resume; executor="$st_exec"; session="$resume"
elif [ -n "$fix" ] && [ "$skips" = " " ] && [ -n "$st_exec" ] && [ -n "$st_sess" ]; then
  mode=resume; executor="$st_exec"; session="$st_sess"
fi
handover=0; [ "$mode" = new ] && [ -n "$fix" ] && handover=1

# 4. 실행자 표: 주석이 아닌 줄은 머리 뒤에 탭 7칸, 빈 칸 없음
tsv_bad=$(grep -v '^#' "$tsv" | awk -F'\t' 'NR > 1 && NF > 0 { if (NF != 7) { print NR ": 칸 " NF "개"; next } for (i = 1; i <= 7; i++) if ($i == "") { print NR ": " i "번째 칸이 비었다"; next } }')
[ -z "$tsv_bad" ] || die "$tsv 형식 오류(주석을 뺀 줄 번호, 칸은 탭 7개 · 빈 칸 없음, 없는 값은 -): $tsv_bad"
tsv_rows() { grep -v '^#' "$tsv" | awk -F'\t' 'NR > 1 && NF == 7'; }
tsv_names() { tsv_rows | cut -f1; }
busy_by() { # <실행자>: 점유한 다른 행 ID(상태가 진행이거나 pid가 살아 있는 행)
  local r e p
  for r in $(rs rows); do
    [ "$r" != "$row" ] || continue
    e=$(rs get "$r" executor 2>/dev/null) || continue
    [ "$e" = "$1" ] || continue
    if [ "$(rs get "$r" status 2>/dev/null || true)" = 진행 ]; then echo "$r"; return 0; fi
    p=$(rs get "$r" pid 2>/dev/null || true)
    if alive "$p"; then echo "$r"; return 0; fi
  done
  return 1
}
# 잔량은 잠금 밖에서 읽는다(조회가 느릴 수 있다)
if [ "$mode" = new ]; then
  if [ -n "$quota_json" ]; then q=$(cat "$quota_json") || die "잔량 파일 $quota_json 을 못 읽는다"
  else q=$(python3 -I "$HOME/.claude/scripts/agent-quota.py" 2>/dev/null) || q="{}"; fi
  printf '%s' "$q" | jq -e 'type == "object"' >/dev/null 2>&1 || q="{}"
fi
# 여기부터 점유 기록까지 잠금 안(미리보기는 아무것도 쓰지 않으므로 잡지 않는다)
if [ "$dry" -eq 0 ]; then take_lock; read_state; fi
alive "$st_pid" && die "행 $row 은 이미 실행 중이다(pid $st_pid, 실행자 $st_exec). 같은 행을 두 번 띄우지 않는다"
why=""
if [ "$mode" = new ]; then
  any_ok=0
  for n in $(tsv_names); do
    case "$skips" in *" $n "*) why="$why$n: --skip"$'\n'; continue ;; esac
    ok=$(printf '%s' "$q" | jq -r --arg n "$n" '.[$n].eligible // false')
    if [ "$ok" != true ]; then
      why="$why$n: 잔량 미달($(printf '%s' "$q" | jq -r --arg n "$n" '.[$n].reason // .[$n].error // "조회 실패"'))"$'\n'; continue
    fi
    any_ok=1
    if b=$(busy_by "$n"); then why="$why$n: 행 $b 이 점유"$'\n'; continue; fi
    executor="$n"; break
  done
  if [ -z "$executor" ] && [ "$dry" -eq 0 ]; then
    printf '%s' "$why" | sed 's/^/- /'
    if [ "$any_ok" -eq 1 ]; then echo "dispatch: 잔량을 통과한 실행자가 모두 다른 행에 점유돼 있다. 비기를 기다린다(가로채지 않는다)"; exit 31; fi
    echo "dispatch: 잔량 게이트를 통과한 실행자가 없다. 진행 중인 행을 정리하고 다시 볼 시각까지 기다린다:"
    printf '%s' "$q" | jq -r 'to_entries[] | select((.value | type) == "object" and .value.recheck_at != null) | "- \(.key).recheck_at \(.value.recheck_at) (\(.value.recheck_at | todate))"'
    exit 30
  fi
else
  tsv_names | grep -qxF "$executor" || die "기록된 실행자 $executor 가 executors.tsv에 없다"
  case "$skips" in *" $executor "*) die "기록된 실행자 $executor 를 --skip했다" ;; esac
  if b=$(busy_by "$executor"); then
    echo "dispatch: 실행자 $executor 는 행 $b 이 점유하고 있다. 비면 다시 부른다(가로채지 않는다)"; exit 31
  fi
  [ -n "$session" ] || die "이어 갈 세션 ID가 없다"
fi

# 5. 모델과 명령 틀(칸은 cut으로 읽는다: 빈 칸이 뒤 칸을 밀지 않게)
model=""; effort=""; t_start="-"; t_resume="-"; s_spec="-"; r_spec="-"
if [ -n "$executor" ]; then
  line=$(tsv_rows | awk -F'\t' -v n="$executor" '$1 == n' | head -1)
  col() { printf '%s\n' "$line" | cut -f"$1"; }
  m_hi=$(col 2); m_mid=$(col 3); t_start=$(col 4); t_resume=$(col 5); s_spec=$(col 6); r_spec=$(col 7)
  if [ "$grade" = 상 ]; then cell="$m_hi"; else cell="$m_mid"; fi
  model="${cell%@*}"; case "$cell" in *@*) effort="${cell#*@}" ;; esac
fi

# 6. 프롬프트
cautions_of() { awk '/^## 주의사항/ { on = 1; next } /^## / { on = 0 } on && /^- / { print }' "$1"; }
prompt="$tmp/prompt.md"
{
  if [ "$mode" = resume ]; then
    printf '# 이어 가는 지시: 행 %s\n\n' "$row"
    printf '같은 세션을 잇는다. 아래 브리프 전체를 처음부터 다시 읽고 그대로 따른다. 맨 끝의 "새 주의사항"과 "수정 지시"가 이번에 더해진 것이다. 커밋·푸시·병합 금지.\n\n'
  elif [ "$handover" = 1 ]; then
    printf '# 인계: 행 %s\n\n' "$row"
    printf '앞 실행자의 작업을 이어받는다. 이 worktree에는 기준 커밋 위에 앞 실행자가 남긴 변경이 있다(git status·git diff로 본다). 버리거나 처음부터 다시 쓰지 말고, 기준 커밋 위 변경을 이어받아 맨 끝의 "수정 지시"대로 고친다. 아래 브리프 전체를 읽고 그대로 따른다. 커밋·푸시·병합 금지.\n\n'
  fi
  cat "$tmp/brief.md"
  if [ "$mode" = resume ] && [ -f "$runs/sent.md" ]; then
    cautions_of "$runs/sent.md" > "$tmp/old"
    cautions_of "$tmp/brief.md" | grep -vxF -f "$tmp/old" > "$tmp/new" || true
    printf '\n## 새 주의사항 (지난 발송 뒤 더해진 것)\n'
    if [ -s "$tmp/new" ]; then cat "$tmp/new"; else echo "(없음)"; fi
  fi
  if [ -n "$fix" ]; then
    printf '\n## 수정 지시 (%s)\n' "$(basename "$fix")"
    cat "$fix"
  fi
} > "$prompt"
"$here/brief.sh" --root "$root" --check "$prompt" || die "프롬프트가 brief.sh --check를 통과하지 못했다(위 누락 목록)"

# 7. 명령과 환경
secs=$(cfg "시간 한도") || exit 2
# {allow_tests}: 설정 "실행자 시험"(;로 나눈 명령 앞말)을 허용 규칙 JSON 조각 ,"command(<앞말> *)"… 으로.
# 전체 검사(설정 "검사")는 실행자에게 주지 않는다: 실행자는 바꾼 패키지 시험만 돌리고 전체 검사는 메인이 한 번에 하나씩 돈다.
allow_tests=""
exec_tests=$(cfg "실행자 시험" 2>/dev/null || true)
if [ -n "$exec_tests" ]; then
  case "$exec_tests" in *'"'*|*\\*) die "설정 \"실행자 시험\"에 \" 나 \\ 가 있어 허용 규칙(JSON 문자열)에 넣을 수 없다: $exec_tests" ;; esac
  old_ifs=$IFS; IFS=';'
  for c in $exec_tests; do
    c=$(printf '%s' "$c" | sed -e 's/^ *//' -e 's/ *$//')
    [ -n "$c" ] && allow_tests="$allow_tests,\"command($c *)\""
  done
  IFS=$old_ifs
fi
if [ "$mode" = resume ]; then tpl="$t_resume"; else tpl="$t_start"; fi
argv=()
build_argv() { # <틀> <출력 디렉터리>
  local tpl="$1" o="$2" t
  argv=()
  while IFS= read -r t; do
    if [ "$t" = "{prompt}" ]; then argv+=("$(cat "$prompt")"); continue; fi
    t="${t//\{model\}/$model}"; t="${t//\{effort\}/$effort}"; t="${t//\{wt\}/$root}"
    t="${t//\{out\}/$o}"; t="${t//\{session\}/$session}"; t="${t//\{allow_tests\}/$allow_tests}"
    argv+=("$t")
  done <<EOF
$(printf '%s\n' "$tpl" | xargs -n1 printf '%s\n')
EOF
  [ "${#argv[@]}" -gt 0 ] || die "실행자 $executor 의 명령 틀이 비었다"
}
# 실행자 환경(E2): hook 경로, 지킬 저장소, 이 저장소로의 push 차단
common=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && common=$(cd "$common" && pwd -P) || die "$root 의 git common dir을 읽을 수 없다"
blocked="autopilot-executor-no-push::"
cfg_entry() { case "$1$2" in *"'"*) die "작은따옴표가 든 값은 GIT_CONFIG_PARAMETERS에 넣을 수 없다: $1=$2" ;; esac; printf " '%s=%s'" "$1" "$2"; }
push_block=""
for r in $(git -C "$root" remote); do
  urls=$(git -C "$root" config --get-all "remote.$r.pushurl" || true)
  if [ -n "$urls" ]; then key=insteadOf; else key=pushInsteadOf; urls=$(git -C "$root" config --get-all "remote.$r.url" || true); fi
  while IFS= read -r u; do [ -z "$u" ] || push_block="$push_block$(cfg_entry "url.$blocked.$key" "$u")"; done <<EOF
$urls
EOF
done
main_wt=$(git -C "$root" worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
for u in "$root" "$common" ${main_wt:+"$main_wt"}; do push_block="$push_block$(cfg_entry "url.$blocked.pushInsteadOf" "$u")"; done
hooks_env="${GIT_CONFIG_PARAMETERS:+$GIT_CONFIG_PARAMETERS }'core.hooksPath=$hooks'$push_block"

if [ "$dry" -eq 1 ]; then
  echo "== dispatch --dry-run (아무것도 띄우거나 쓰지 않는다)"
  echo "행: $row  방식: $([ "$mode" = resume ] && echo "재개(세션 $session)" || echo "새 위임$([ "$handover" = 1 ] && echo "(인계)")")  등급: $grade"
  [ -z "$why" ] || { echo "고르는 중 건너뛴 실행자:"; printf '%s' "$why" | sed 's/^/- /'; }
  if [ -z "$executor" ]; then
    echo "실행자: 없음(실제로는 exit 30 또는 31)"
  elif [ "$tpl" = "-" ]; then
    echo "실행자: $executor  모델: $model  (메인이 $([ "$mode" = resume ] && echo SendMessage || echo Agent) 도구로 보낸다, 실제로는 exit 20)"
  else
    build_argv "$tpl" "$runs/<시각>-$executor"
    printf '실행자: %s  모델: %s%s  시간 한도: %s초\n' "$executor" "$model" "${effort:+ ($effort)}" "$secs"
    printf '환경: GIT_CONFIG_PARAMETERS=%s AUTOPILOT_GIT_COMMON_DIR=%s AUTOPILOT_EXECUTOR=%s AUTOPILOT_ROW=%s\n' "$hooks_env" "$common" "$executor" "$row"
    printf '명령(worktree %s):' "$root"
    for a in "${argv[@]}"; do case "$a" in *$'\n'*) printf ' <프롬프트 %s바이트>' "$(printf '%s' "$a" | wc -c | tr -d ' ')" ;; *) printf ' %q' "$a" ;; esac; done
    echo
  fi
  echo "== 프롬프트"
  cat "$prompt"
  exit 0
fi

# 8. 실제 발송: worktree·브랜치·기준 확인 뒤 점유를 기록하고(잠금 해제) 띄운다
[ -z "$st_wt" ] || [ "$st_wt" = "$root" ] || die "행 $row 의 기록된 worktree는 $st_wt 다: 그 worktree에서 부른다(--root)"
if [ "$mode" = new ]; then
  pattern=$(cfg "브랜치") || exit 2
  want="${pattern//\{행\}/$row}"
  branch=$(git -C "$root" symbolic-ref --short -q HEAD || true)
  [ "$branch" = "$want" ] || die "행 브랜치 $want 에서 띄운다(지금 '${branch:-분리된 HEAD}')"
  head=$(git -C "$root" rev-parse HEAD) || die "HEAD를 읽을 수 없다"
  base="${st_base:-$head}"
  [ "$head" = "$(git -C "$root" rev-parse "$base" 2>/dev/null)" ] || die "HEAD($head)가 기록된 기준 커밋($base)과 다르다: changeset.sh로 접거나 abort-row.sh로 되돌린 뒤 부른다"
  if [ "$handover" = 0 ]; then
    [ -z "$(git -C "$root" status --porcelain)" ] || die "작업 트리가 깨끗하지 않다: 새 실행자는 기준 커밋의 깨끗한 트리에서 시작한다(abort-row.sh로 되돌리거나 보존). 남은 작업을 이어받게 하려면 --fix <지시 파일>로 인계한다"
  fi
fi
mkdir -p "$runs" || die "$runs 를 만들 수 없다"
out="$runs/$(date -u +%Y%m%dT%H%M%SZ)-$executor"
mkdir -p "$out" || die "$out 을 만들 수 없다"
cp "$prompt" "$out/prompt.md"
cp "$tmp/brief.md" "$out/brief.md"
if [ "$mode" = new ]; then
  rs set "$row" status=진행 branch="$branch" worktree="$root" base="$base" executor="$executor" started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)" || exit 2
  rs unset "$row" pid pid_start session || exit 2
fi

if [ "$tpl" = "-" ]; then
  release_lock
  echo "Claude 차례(모델 $model): 프롬프트 $out/prompt.md"
  if [ "$mode" = resume ]; then
    echo "메인이 SendMessage(to: $session)로 이 파일 전문을 보낸 뒤 dispatch.sh $row --sent $out 을 부른다."
  else
    echo "메인이 Agent 도구(model: $model)로 이 파일 전문을 보낸 뒤 dispatch.sh $row --sent $out --session <agent id>를 부른다."
  fi
  exit 20
fi

build_argv "$tpl" "$out"
# set_pid <pid>: pid와 그 시작 시각(abort-row.sh가 pid 재사용을 가린다)을 함께 적는다
set_pid() {
  local s
  s=$(LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//')
  if [ -n "$s" ]; then rs set "$row" pid="$1" pid_start="$s"; else rs set "$row" pid="$1" && rs unset "$row" pid_start; fi
}
set_pid "$$" || exit 2
claimed=1
release_lock
(
  cd "$root" || exit 2
  export GIT_CONFIG_PARAMETERS="$hooks_env" AUTOPILOT_GIT_COMMON_DIR="$common" AUTOPILOT_EXECUTOR="$executor" AUTOPILOT_ROW="$row"
  exec "$here/ap-run.sh" --out "$out" --split "$secs" -- "${argv[@]}"
) > "$out/ap-run.txt" 2>&1 &
apr=$!
set_pid "$apr" || echo "dispatch: 상태 파일에 pid를 못 썼다" >&2
cp "$tmp/brief.md" "$runs/sent.md"
echo "dispatch: 행 $row → $executor ($model${effort:+ $effort}, $([ "$mode" = resume ] && echo "재개 $session" || echo 새 위임)), ap-run pid $apr, 출력 $out"
wait "$apr"; rc=$?
apr=""
rs unset "$row" pid pid_start || true
cat "$out/ap-run.txt"

new_sess=""
case "$s_spec" in
  json:*) new_sess=$(jq -r "${s_spec#json:} // empty" "$out/output" 2>/dev/null | head -1) ;;
  log:*) new_sess=$(cat "$out/output" "$out/stderr" 2>/dev/null | awk -v p="${s_spec#log:}" '{ i = index($0, p); if (i) { s = substr($0, i + length(p)); sub(/^[ \t]+/, "", s); split(s, a, /[ \t]/); if (a[1] != "") { print a[1]; exit } } }') ;;
esac
if [ -n "$new_sess" ]; then
  rs set "$row" session="$new_sess" && echo "세션: $new_sess"
else
  echo "dispatch: 세션 ID를 읽지 못했다($s_spec). 재개는 --resume <세션>으로 준다" >&2
fi
echo "== 결과"
case "$r_spec" in
  json:*) jq "${r_spec#json:}" "$out/output" 2>/dev/null || echo "(stdout이 JSON이 아니다: $out/output)" ;;
  file:*) cat "$out/${r_spec#file:}" 2>/dev/null || echo "(결과 파일 $out/${r_spec#file:} 없음)" ;;
esac
[ "$rc" -eq 0 ] && exit 0
echo "dispatch: 실행자 $executor 가 exit $rc 로 끝났다($(sed -n 2p "$out/exit" 2>/dev/null)). 쓸 결과가 아니면 abort-row.sh 뒤 --skip $executor 로 다음 실행자에게"
exit 1
