# Wait interruptibly so cancellation reaches the active ap-run supervisor and its process group.
review_child=""
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

stop_review() {
  local pid
  for pid in "$@"; do
    [ -n "$pid" ] || continue
    kill -TERM "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
  done
}

run_review() {
  local dir="$1" rc
  shift
  (cd "$dir" && exec "$@") &
  review_child=$!
  wait "$review_child"; rc=$?
  review_child=""
  return "$rc"
}
