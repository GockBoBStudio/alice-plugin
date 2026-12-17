# row-check.sh·review-gates.sh·merge-row.sh가 source하는 게이트 도우미. here는 스크립트 디렉터리다.
# gate_environment <설정 루트> <실행 위치> <기록 경로 앞말>
# prep·doctor에 실행 기록, error에 첫 실패 사유를 남긴다. 설정 오류는 2.
gate_environment() {
  local cfg_root="$1" p="$2" prefix="$3" key name cmd result dir
  for key in "env setup" "env doctor"; do
    cmd=$("$here/ap-config.sh" --root "$cfg_root" --optional "$key") || return 2
    [ -n "$cmd" ] || continue
    name=prep; [ "$key" = "env setup" ] || name=doctor
    dir="$prefix-$name"
    result=$(run_gate "$cfg_root" "$p" "$dir" "$cmd") || return 2
    if [ "$name" = prep ]; then prep="$result"; else doctor="$result"; fi
    if ! jq -e '.exit == 0' >/dev/null <<< "$result"; then
      error=$(gate_environment_error "$key" "$dir")
      return 0
    fi
  done
}

gate_environment_error() {
  printf 'ERROR %s 실패(%s)\n' "$1" "$2"
  tail -n 5 "$2/output" 2>/dev/null | tail -c 4000
}

# 명령 출력 전체에서 이유가 있는 첫 표지 줄만 읽는다.
gate_marker() {
  LC_ALL=C awk '/^alice: 전제 없음: [[:space:]]*[^[:space:]]/ { sub(/\r$/, ""); print; exit }' "$1"
}

# run_gate <설정 루트> <실행 위치> <기록 경로> <명령>: 지정한 위치에서 ap-run으로 돌리고 {cmd, exit, out(출력 디렉터리)} JSON을 낸다. 띄우지 못하면 exit null
run_gate() {
  local cfg_root="$1" p="$2" out_dir="$3" cmd="$4" rc
  echo "gate: ${out_dir##*/}: $cmd" >&2
  (cd "$p" && exec "$here/ap-run.sh" --root "$cfg_root" --out "$out_dir" "time limit" -- bash -c "$cmd") >&2
  rc=$?
  [ -f "$out_dir/exit" ] || rc=null
  jq -n --arg cmd "$cmd" --argjson rc "$rc" --arg out "$out_dir" '{cmd: $cmd, exit: $rc, out: $out}'
}

# gate_pick <설정 루트> <바뀐 파일 줄 목록>: 문서만 바뀐 변경의 검사 고르기(사다리). 결과는 전역 pick·pick_cmd에 둔다.
#   pick=검사  설정 "docs check"가 없거나, "stamp check"이 있거나(가벼운 경로는 도장을 남기지 않는다), 바뀐 파일이 없거나,
#              change-kind.sh가 코드·시험을 하나라도 냈다. pick_cmd는 비운다: 부른 쪽이 지금처럼 검사(통합 필요·전체 검사 포함)를 고른다
#   pick=문서  바뀐 파일이 전부 문서·계획이다. pick_cmd = 계획이 바뀌었으면 plan-lint.sh, 그리고 "docs check" 명령(값이 생략이면 없음)을
#              &&로 이은 명령. 둘 다 없으면 pick=생략(돌릴 것이 없다). 문서 경로는 환경 준비·진단도 건너뛴다
#   파일 목록 범위는 부른 쪽이 정한다(row-check: 행 기준 대비+untracked, review-gates: 병합 기준..끝, merge-row: 대상...끝).
#   설정은 늘 대상 쪽(설정 루트)에서 읽는다. 설정 오류는 2
gate_pick() {
  local cfg_root="$1" files="$2" doc stamp kinds
  pick=검사; pick_cmd=""
  doc=$("$here/ap-config.sh" --root "$cfg_root" --optional "docs check") || return 2
  [ -n "$doc" ] || return 0
  stamp=$("$here/ap-config.sh" --root "$cfg_root" --optional "stamp check") || return 2
  [ -z "$stamp" ] || return 0
  [ -n "$(printf '%s' "$files" | tr -d '[:space:]')" ] || return 0
  kinds=$(printf '%s\n' "$files" | "$here/change-kind.sh" --root "$cfg_root") || return 2
  printf '%s\n' "$kinds" | cut -f1 | grep -qvxE '문서|계획' && return 0
  if printf '%s\n' "$kinds" | cut -f1 | grep -qx '계획'; then
    pick_cmd="$(printf '%q' "$here/plan-lint.sh") --root $(printf '%q' "$cfg_root") --dir ."
  fi
  [ "$doc" = skip ] || pick_cmd="${pick_cmd:+$pick_cmd && }$doc"
  if [ -n "$pick_cmd" ]; then pick=문서; else pick=skip; fi
}

# gate_skipped: 생략한 검사의 판정 초안 조각(run_gate와 같은 꼴, exit 0)
gate_skipped() { jq -n '{kind: "skip", cmd: null, exit: 0, out: null}'; }
