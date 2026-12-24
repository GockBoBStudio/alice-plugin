t_ports() {
  local url
  for url in 'http://localhost:4173/path?$top=1' 'https://localhost:${ALICE_PORT_BASE}/'; do
    printf '## autopilot\n- `qa url`: `%s`\n' "$url" > "$sandbox/CLAUDE.md"
    expect "valid QA URL $url" 0 "$url" "$here/ap-config.sh" --root "$sandbox" 'qa url'
  done
  for url in 'http://localhost:${OTHER}' 'https://localhost/${ALICE_PORT_BASE}'; do
    printf '## autopilot\n- `qa url`: `%s`\n' "$url" > "$sandbox/CLAUDE.md"
    expect "invalid QA URL $url" 2 "" "$here/ap-config.sh" --root "$sandbox" 'qa url'
  done
  expect "guard and all 19 ports stay in allowed non-ephemeral ranges" 0 "" python3 -B - "$here/with-ports.py" <<'PY'
import runpy, sys

candidates = runpy.run_path(sys.argv[1])["candidates"]
for low, high in ((32768, 60999), (10000, 32767), (49152, 65535)):
    guards = candidates(low, high)
    assert guards, (low, high)
    for guard in guards:
        for port in range(guard, guard + 20):
            assert 10100 <= port <= 32767 or 61000 <= port <= 65535, port
            assert not low <= port <= high, (port, low, high)
PY
  expect "QA setup and browser use the same port" 0 true ports_qa
  expect "concurrent runs hold separate blocks and skip busy ports" 0 "" python3 -B - "$here/with-ports.py" <<'PY'
import runpy, socket, subprocess, sys

wrapper = sys.argv[1]
ports = runpy.run_path(wrapper)
command = [sys.executable, wrapper, "bash", "-c"]
with subprocess.Popen(command + ['echo "$ALICE_PORT_BASE"; read -r line; exit 17'],
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE) as first:
    base = int(first.stdout.readline())
    try:
        ports["reserve"]([base - 1])
    except OSError:
        pass
    else:
        raise AssertionError("active guard was available")
    other = int(subprocess.check_output(command + ['echo "$ALICE_PORT_BASE"']))
    assert abs(other - base) >= 20
    socket.create_connection(("127.0.0.1", base - 1), timeout=2).close()
    first.communicate(b"done\n", timeout=5)
    assert first.returncode == 17

guards = ports["candidates"](*ports["ephemeral_range"]())
with ports["reserve"](guards) as lock:
    guard = lock.getsockname()[1]
    with socket.socket() as busy:
        busy.bind(("127.0.0.1", guard + 19))
        lock.close()
        with ports["reserve"]([guard] + guards) as chosen:
            assert chosen.getsockname()[1] != guard
        try:
            ports["reserve"]([guard])
        except OSError:
            pass
        else:
            raise AssertionError("accepted busy block")
PY
}

ports_qa() {
  cat > "$sandbox/curl" <<'SH'
#!/bin/bash
read -r port < "${0%/*}/app.port" || exit 1
[[ "$port" =~ ^[0-9]+$ && "${!#}" = "http://127.0.0.1:$port/" ]]
SH
  chmod +x "$sandbox/curl" || return 1
  cat > "$sandbox/gate.json" <<'JSON'
{"platform":"linux","qa":{"state":"pending","scenario":"Open the app",
 "setup":"echo \"$ALICE_PORT_BASE\" > app.port && exec python3 -c 'import signal; signal.pause()'",
 "url":"http://127.0.0.1:${ALICE_PORT_BASE}/"}}
JSON
  PATH="$sandbox:$PATH" ALICE_QA_NO_X=1 ALICE_QA_READY_WAIT=10 bash "$here/../../review/github/qa.sh" \
    --dir "$sandbox" --gate "$sandbox" --claude-cmd '
      [ "$ALICE_PORT_BASE" = "$(cat ../app.port)" ] || exit 1
      grep -Fq "http://127.0.0.1:$ALICE_PORT_BASE/" || exit 1
      echo "{\"result\":\"ok\",\"summary\":\"matched\",\"findings\":[],\"shots\":[]}"' &&
    jq -e '.qa.result == "ok"' "$sandbox/gate.json"
}
