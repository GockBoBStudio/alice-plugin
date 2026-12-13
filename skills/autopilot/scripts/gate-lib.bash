# row-check.sh·review-gates.sh·merge-row.sh가 source하는 게이트 도우미. here는 스크립트 디렉터리다.
# gate_environment <설정 루트> <실행 위치> <기록 경로 앞말>
# prep·doctor에 실행 기록, error에 첫 실패 사유를 남긴다. 설정 오류는 2.
gate_environment() {
  local cfg_root="$1" p="$2" prefix="$3" key name cmd result dir
  for key in "환경 준비" "환경 진단"; do
    cmd=$("$here/ap-config.sh" --root "$cfg_root" --optional "$key") || return 2
    [ -n "$cmd" ] || continue
    name=prep; [ "$key" = "환경 준비" ] || name=doctor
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
  (cd "$p" && exec "$here/ap-run.sh" --root "$cfg_root" --out "$out_dir" "시간 한도" -- bash -c "$cmd") >&2
  rc=$?
  [ -f "$out_dir/exit" ] || rc=null
  jq -n --arg cmd "$cmd" --argjson rc "$rc" --arg out "$out_dir" '{cmd: $cmd, exit: $rc, out: $out}'
}
