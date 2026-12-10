#!/usr/bin/env bats
# Tests of mcp-keep. A fake MCP server (fake-mcp-server, driven by env) stands in for the
# real server. mcp-keep runs as a coproc: the tests write JSON-RPC lines to it, as Claude
# does, and read its answers.
# Run: ASDF_BATS_VERSION=1.8.2 bats bin.symlink/test/mcp-keep.bats
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.
bats_require_minimum_version 1.5.0

setup() {
  export LC_ALL=C
  unset MCP_KEEP_DIRECT
  KEEP_BIN="$BATS_TEST_DIRNAME/../mcp-keep"
  FAKE="$BATS_TEST_DIRNAME/fake-mcp-server"
  export FAKE_DIR="$BATS_TEST_TMPDIR/fake"
  export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
  SEEN="$BATS_TEST_TMPDIR/seen"
  ALL="$BATS_TEST_TMPDIR/all"
  ERR="$BATS_TEST_TMPDIR/keep.err"
  mkdir -p "$FAKE_DIR"
  : >"$SEEN"
  : >"$ALL"
  : >"$FAKE_DIR/starts"
  : >"$FAKE_DIR/received"
}

teardown() {
  if [ -n "${KPID:-}" ]; then
    kill -9 "$KPID" 2>/dev/null || true
    wait "$KPID" 2>/dev/null || true
  fi
  local pid
  while read -r pid; do kill -9 "$pid" 2>/dev/null || true; done <"$FAKE_DIR/starts"
  [ ! -e "$FAKE_DIR/orphans" ] ||
    while read -r pid; do kill -9 "$pid" 2>/dev/null || true; done <"$FAKE_DIR/orphans"
}

# start_keep ARGS...: run mcp-keep ARGS... -- fake-mcp-server as the coproc KEEP.
start_keep() {
  # fd 3 closed: bats waits for each process that holds it.
  coproc KEEP { exec "$KEEP_BIN" "$@" -- "$FAKE" 2>"$ERR" 3>&-; }
  # shellcheck disable=SC2153 # coproc sets KEEP_PID.
  KPID=$KEEP_PID
  # Copies of the coproc fds: a command substitution does not get the coproc fds.
  exec {KEEP_IN}>&"${KEEP[1]}" {KEEP_OUT}<&"${KEEP[0]}"
  # Close the coproc fd of the input, so that a close of KEEP_IN closes the pipe.
  eval "exec ${KEEP[1]}>&-"
}

send() { printf '%s\n' "$1" >&"$KEEP_IN"; }

now() { printf '%s\n' "${EPOCHREALTIME/,/.}"; }

# expect FILTER [SECS]: print the first line of mcp-keep for which the jq FILTER is true.
# Fail after SECS (default 5). Lines that do not match stay in $SEEN for a later expect.
expect() {
  local filter=$1 secs=${2:-5} line deadline left rest
  line=$(jq -c "select($filter)" "$SEEN" | head -n 1)
  if [ -n "$line" ]; then
    rest=$(jq -c "select(($filter) | not)" "$SEEN")
    printf '%s\n' "$rest" | sed '/^$/d' >"$SEEN"
    printf '%s\n' "$line"
    return 0
  fi
  deadline=$(awk -v n="$(now)" -v s="$secs" 'BEGIN { printf "%.3f", n + s }')
  while :; do
    left=$(awk -v d="$deadline" -v n="$(now)" 'BEGIN { x = d - n; printf "%.3f", (x > 0 ? x : 0) }')
    if [ "$left" = 0.000 ]; then
      echo "expect: no line with $filter in ${secs} s" >&2
      return 1
    fi
    if IFS= read -r -t "$left" -u "$KEEP_OUT" line; then
      printf '%s\n' "$line" >>"$ALL"
      if jq -e "$filter" <<<"$line" >/dev/null 2>&1; then
        printf '%s\n' "$line"
        return 0
      fi
      printf '%s\n' "$line" >>"$SEEN"
    elif [ $? -le 128 ]; then
      echo "expect: mcp-keep closed its output" >&2
      return 1
    fi
  done
}

# expect_id ID [SECS]: the answer with that id (ID is JSON: 1 or '"fake-1"').
expect_id() { expect ".id == $1" "${2:-5}"; }

# expect_method METHOD [SECS]: the first notification or request with that method.
expect_method() { expect ".method == \"$1\"" "${2:-5}"; }

# no_method METHOD SECS: fail when a line with that method comes within SECS.
no_method() {
  if expect_method "$1" "$2" 2>/dev/null; then
    echo "no_method: got $1" >&2
    return 1
  fi
}

# handshake [SECS]: initialize (id 1) and initialized, as Claude does. The answer is in $INIT.
handshake() {
  send '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2026-07-28","capabilities":{"roots":{}},"clientInfo":{"name":"bats","version":"1"}}}'
  INIT=$(expect_id 1 "${1:-5}")
  send '{"jsonrpc":"2.0","method":"notifications/initialized"}'
}

# call ID NAME TEXT: a tools/call of NAME with the argument text.
call() {
  send "{\"jsonrpc\":\"2.0\",\"id\":$1,\"method\":\"tools/call\",\"params\":{\"name\":\"$2\",\"arguments\":{\"text\":\"$3\"}}}"
}

# tools ID: send tools/list with that id and print the tool names as a JSON list.
tools() {
  send "{\"jsonrpc\":\"2.0\",\"id\":$1,\"method\":\"tools/list\"}"
  expect_id "$1" "${2:-5}" | jq -c '[.result.tools[].name]'
}

# text_of: the first text of the result on stdin.
text_of() { jq -r '.result.content[0].text'; }

# wait_for SECS CMD...: run CMD each 0.1 s until it succeeds; fail after SECS.
wait_for() {
  local secs=$1 deadline
  shift
  deadline=$(awk -v n="$(now)" -v s="$secs" 'BEGIN { printf "%.3f", n + s }')
  until "$@"; do
    awk -v d="$deadline" -v n="$(now)" 'BEGIN { exit !(n < d) }' || return 1
    sleep 0.1
  done
}

starts() { wc -l <"$FAKE_DIR/starts" | tr -d ' '; }
first_pid() { head -n 1 "$FAKE_DIR/starts"; }
last_pid() { tail -n 1 "$FAKE_DIR/starts"; }
gone() { ! kill -0 "$1" 2>/dev/null; }
keep_gone() { ! kill -0 "$KPID" 2>/dev/null; }

@test "passes initialize, tools/list and tools/call through" {
  start_keep
  handshake
  [ "$(jq -r .result.protocolVersion <<<"$INIT")" = 2025-11-25 ]
  [ "$(jq -r .result.serverInfo.name <<<"$INIT")" = fake ]
  grep -q '^initialize .*"protocolVersion": "2025-11-25"' "$FAKE_DIR/received"
  [ "$(tools 2)" = '["echo"]' ]
  call 3 echo hi
  [ "$(expect_id 3 | text_of)" = "hi start=1" ]
  [ "$(cut -d ' ' -f 1 "$FAKE_DIR/received" | head -n 2 | tr '\n' ' ')" = "initialize notifications/initialized " ]
}

@test "answers ping itself" {
  start_keep
  handshake
  send '{"jsonrpc":"2.0","id":9,"method":"ping"}'
  [ "$(expect_id 9 | jq -c .)" = '{"jsonrpc":"2.0","id":9,"result":{}}' ]
  run grep -q '^ping' "$FAKE_DIR/received"
  [ "$status" -ne 0 ]
}

@test "forwards a server request to Claude and the answer back" {
  export FAKE_ROOTS=1
  start_keep
  handshake
  [ "$(expect_method roots/list | jq -c .id)" = '"fake-1"' ]
  send '{"jsonrpc":"2.0","id":"fake-1","result":{"roots":[]}}'
  wait_for 5 grep -q '^answer .*"roots": \[\]' "$FAKE_DIR/received"
}

@test "skips a non-JSON server line" {
  export FAKE_BANNER=1
  start_keep
  handshake
  [ "$(tools 2)" = '["echo"]' ]
  run grep -q '^not json' "$ALL"
  [ "$status" -ne 0 ]
  grep -q '^mcp-keep fake-mcp-server: .*not json' "$ERR"
}

@test "stops the server and exits 0 when Claude closes stdin" {
  start_keep
  handshake
  pid=$(last_pid)
  exec {KEEP_IN}>&-
  wait_for 3 keep_gone
  wait "$KPID" && status=0 || status=$?
  [ "$status" -eq 0 ]
  wait_for 3 gone "$pid"
}

@test "exits 0 on TERM and stops the server" {
  start_keep
  handshake
  pid=$(last_pid)
  kill -TERM "$KPID"
  wait_for 3 keep_gone
  wait "$KPID" && status=0 || status=$?
  [ "$status" -eq 0 ]
  wait_for 3 gone "$pid"
}

# fast: short times for the tests of a server that is down.
fast() {
  export MCP_KEEP_DELAYS=${MCP_KEEP_DELAYS:-0.3,0.3,0.3} MCP_KEEP_INIT_TIMEOUT=1 MCP_KEEP_KILL_AFTER=0.5
  export MCP_KEEP_FIRST_WAIT=1 MCP_KEEP_AUTH_GAP=${MCP_KEEP_AUTH_GAP:-1}
}

CACHE_TOOL='{"name":"echo","description":"fake echo","inputSchema":{"type":"object"}}'
cache_file() { printf '%s\n' "$XDG_CACHE_HOME/mcp-keep/fake-mcp-server/server.json"; }

# write_cache TOOLS_JSON [SERVER_NAME]: a cache of an earlier good run.
write_cache() {
  mkdir -p "${XDG_CACHE_HOME}/mcp-keep/fake-mcp-server"
  jq -n --argjson t "$1" --arg n "${2:-cached}" \
    '{capabilities: {tools: {listChanged: true}}, serverInfo: {name: $n, version: "0"}, instructions: "cached rules", tools: $t}' \
    >"$(cache_file)"
}

starts_at_least() { [ "$(starts)" -ge "$1" ]; }
cache_tools_are() { jq -e --argjson w "$1" '[.tools[].name] == $w' "$(cache_file)" >/dev/null 2>&1; }
line_of() { grep -n "^$1 " "$FAKE_DIR/received" | head -n 1 | cut -d : -f 1; }

@test "starts the server before Claude asks" {
  fast
  start_keep --wait 2
  wait_for 2 starts_at_least 1
}

@test "answers initialize at once from the cache" {
  fast
  write_cache '[{"name":"old","inputSchema":{"type":"object"}}]'
  export FAKE_FAIL_STARTS=99
  start_keep --wait 2
  handshake 0.5
  [ "$(jq -r .result.serverInfo.name <<<"$INIT")" = cached ]
  [ "$(jq -r .result.capabilities.tools.listChanged <<<"$INIT")" = true ]
  [ "$(tools 2)" = '["old"]' ]
}

@test "waits for the first start with no cache" {
  fast
  export FAKE_INIT_DELAY=0.5
  start_keep --wait 2
  handshake 3
  [ "$(jq -r .result.serverInfo.name <<<"$INIT")" = fake ]
  [ "$(jq -r .result.instructions <<<"$INIT")" = "fake rules" ]
}

@test "answers with tools only when the first start is too slow" {
  fast
  export FAKE_FAIL_STARTS=99
  start_keep --wait 2
  t0=$(now)
  handshake 3
  awk -v a="$t0" -v b="$(now)" 'BEGIN { exit !(b - a >= 0.9) }'
  [ "$(jq -c .result.serverInfo <<<"$INIT")" = '{"name":"fake-mcp-server","version":"mcp-keep"}' ]
  [ "$(jq -c .result.capabilities <<<"$INIT")" = '{"tools":{"listChanged":true}}' ]
  [ "$(tools 2)" = '[]' ]
}

@test "gives the down text with the last stderr line" {
  fast
  export FAKE_FAIL_STARTS=99 FAKE_STDERR="bao: no route to host"
  start_keep --wait 2
  handshake 3
  want="fake-mcp-server MCP server is down: bao: no route to host. mcp-keep starts it again on its own: call again in a minute."
  call 5 echo hi
  answer=$(expect_id 5 3)
  [ "$(jq -r .result.isError <<<"$answer")" = true ]
  [ "$(text_of <<<"$answer")" = "$want" ]
  send '{"jsonrpc":"2.0","id":6,"method":"resources/list"}'
  answer=$(expect_id 6 3)
  [ "$(jq -r .error.code <<<"$answer")" = -32603 ]
  [ "$(jq -r .error.message <<<"$answer")" = "$want" ]
}

@test "tries again with the backoff and tells Claude when the tools come" {
  export MCP_KEEP_DELAYS=0.6,0.6,0.6
  fast
  export FAKE_FAIL_STARTS=3
  start_keep --wait 2
  handshake 3
  [ "$(tools 2)" = '[]' ]
  expect_method notifications/tools/list_changed 5
  [ "$(tools 3)" = '["echo"]' ]
  call 4 echo hi
  [ "$(expect_id 4 | text_of)" = "hi start=4" ]
  cache_tools_are '["echo"]'
}

@test "sends no tool change when the list is the same" {
  fast
  write_cache "[$CACHE_TOOL]"
  export FAKE_FAIL_STARTS=1
  start_keep --wait 2
  handshake 0.5
  [ "$(tools 2)" = '["echo"]' ]
  wait_for 3 starts_at_least 2
  no_method notifications/tools/list_changed 2
}

@test "a call ends the backoff delay" {
  export MCP_KEEP_DELAYS=30
  fast
  write_cache "[$CACHE_TOOL]"
  export FAKE_FAIL_STARTS=1
  start_keep --wait 2
  handshake 0.5
  wait_for 3 grep -q 'exited' "$ERR"
  call 7 echo hi
  [ "$(expect_id 7 3 | text_of)" = "hi start=2" ]
}

@test "a request that comes during a start waits for it" {
  fast
  write_cache "[$CACHE_TOOL]"
  export FAKE_INIT_DELAY=0.8
  start_keep --wait 2
  handshake 0.5
  call 3 echo hi
  [ "$(expect_id 3 3 | text_of)" = "hi start=1" ]
  [ "$(line_of tools/call)" -gt "$(line_of notifications/initialized)" ]
}

@test "a server that hangs in initialize gets stopped" {
  fast
  export FAKE_INIT_HANG=1
  start_keep --wait 2
  wait_for 4 starts_at_least 2
  wait_for 2 gone "$(first_pid)"
}

@test "a broken cache counts as no cache" {
  fast
  mkdir -p "${XDG_CACHE_HOME}/mcp-keep/fake-mcp-server"
  printf '{not json\n' >"$(cache_file)"
  start_keep --wait 2
  handshake 3
  [ "$(jq -r .result.serverInfo.name <<<"$INIT")" = fake ]
  grep -q '^mcp-keep fake-mcp-server: .*cache' "$ERR"
  wait_for 3 cache_tools_are '["echo"]'
}

received_count() { grep -c "^$1 " "$FAKE_DIR/received" || true; }

@test "answers an open call when the server exits" {
  fast
  export FAKE_EXIT_AFTER_CALLS=1
  start_keep --wait 2
  handshake 3
  call 7 echo hi
  answer=$(expect_id 7 3)
  [ "$(jq -r .result.isError <<<"$answer")" = true ]
  [[ "$(text_of <<<"$answer")" == "fake-mcp-server MCP server is down: "* ]]
  call 8 echo hi
  [ "$(expect_id 8 3 | text_of)" = "hi start=2" ]
}

@test "restarts the server after an exit with no call open" {
  export MCP_KEEP_DELAYS=30 MCP_KEEP_STABLE=0
  fast
  start_keep --wait 2
  handshake 3
  kill -9 "$(first_pid)"
  wait_for 2 starts_at_least 2
  call 4 echo hi
  [ "$(expect_id 4 3 | text_of)" = "hi start=2" ]
}

@test "restarts once on an auth error and sends the call again" {
  fast
  export FAKE_AUTH_ERRORS=1
  start_keep --wait 2
  handshake 3
  call 10 echo hi
  answer=$(expect_id 10 4)
  [ "$(jq -r '.result.isError // false' <<<"$answer")" = false ]
  [ "$(text_of <<<"$answer")" = "hi start=2" ]
  [ "$(received_count tools/call)" -eq 2 ]
}

@test "gives the second auth error to Claude" {
  fast
  export FAKE_AUTH_ERRORS=99
  start_keep --wait 2
  handshake 3
  call 11 echo hi
  answer=$(expect_id 11 4)
  [ "$(jq -r .result.isError <<<"$answer")" = true ]
  [ "$(text_of <<<"$answer")" = "401 Unauthorized" ]
  [ "$(starts)" -eq 2 ]
}

@test "does not restart for auth more than once in the gap" {
  export MCP_KEEP_AUTH_GAP=60
  fast
  export FAKE_AUTH_ERRORS=99
  start_keep --wait 2
  handshake 3
  call 12 echo hi
  [ "$(expect_id 12 4 | text_of)" = "401 Unauthorized" ]
  call 13 echo hi
  [ "$(expect_id 13 4 | text_of)" = "401 Unauthorized" ]
  [ "$(starts)" -eq 2 ]
}

@test "a normal result with 401 in it is not an auth error" {
  fast
  start_keep --wait 2
  handshake 3
  call 14 echo "401 Unauthorized"
  [ "$(expect_id 14 3 | text_of)" = "401 Unauthorized start=1" ]
  [ "$(starts)" -eq 1 ]
}

@test "matches the auth regex in a JSON-RPC error" {
  fast
  export FAKE_RPC_ERROR="bad token"
  start_keep --wait 2 --auth-error 'bad token'
  handshake 3
  call 15 echo hi
  [ "$(expect_id 15 4 | text_of)" = "hi start=2" ]
}

@test "fails the other open calls on an auth restart" {
  fast
  export FAKE_AUTH_ERRORS=1
  start_keep --wait 2
  handshake 3
  call 20 slow x
  call 21 echo hi
  [ "$(expect_id 21 4 | text_of)" = "hi start=2" ]
  answer=$(expect_id 20 3)
  [ "$(jq -r .result.isError <<<"$answer")" = true ]
  [[ "$(text_of <<<"$answer")" == "fake-mcp-server MCP server is down: "* ]]
}

# no_id ID SECS: fail when an answer with that id comes within SECS.
no_id() {
  if expect_id "$1" "$2" 2>/dev/null; then
    echo "no_id: got an answer for $1" >&2
    return 1
  fi
}

@test "answers a request before initialize with method not found at once" {
  fast
  export FAKE_FAIL_STARTS=99
  start_keep --wait 1
  send '{"jsonrpc":"2.0","id":"probe-1","method":"server/discover","params":{}}'
  [ "$(expect_id '"probe-1"' 0.5 | jq -r .error.code)" = -32601 ]
  handshake 3
  no_id '"probe-1"' 2
}

@test "drops a queued request that Claude cancels" {
  fast
  write_cache "[$CACHE_TOOL]"
  export FAKE_FAIL_STARTS=99
  start_keep --wait 1
  handshake 0.5
  call 30 echo hi
  send '{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":30}}'
  no_id 30 2
}

@test "drops the server answer of a cancelled request" {
  fast
  start_keep --wait 2
  handshake 3
  call 31 slow x
  send '{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":31}}'
  no_id 31 2
  grep -q '^notifications/cancelled ' "$FAKE_DIR/received"
}

@test "a server that exits after each start gets the backoff" {
  export MCP_KEEP_DELAYS=1
  fast
  export FAKE_EXIT_AFTER_INIT=1
  start_keep --wait 2
  handshake 3
  sleep 1.5
  [ "$(starts)" -le 3 ]
}

@test "a tools/list that the server drops gets the cache" {
  fast
  export FAKE_EXIT_ON_CLAUDE_TOOLS_LIST=1
  start_keep --wait 2
  handshake 3
  wait_for 3 cache_tools_are '["echo"]'
  [ "$(tools 2)" = '["echo"]' ]
}

@test "a server with a bad initialize answer does not stop mcp-keep" {
  fast
  export FAKE_BAD_INIT=1
  start_keep --wait 2
  handshake 3
  send '{"jsonrpc":"2.0","id":9,"method":"ping"}'
  [ "$(expect_id 9 | jq -c .result)" = '{}' ]
  grep -q '^mcp-keep fake-mcp-server: .*refused initialize' "$ERR"
}

@test "MCP_KEEP_DIRECT=1 runs the server in place of mcp-keep" {
  export MCP_KEEP_DIRECT=1
  start_keep --name fake
  handshake
  [ "$(first_pid)" = "$KPID" ]
  [ "$(tools 2)" = '["echo"]' ]
  [ ! -e "$XDG_CACHE_HOME/mcp-keep" ]
}

@test "MCP_KEEP_DIRECT=1 gives the start failure of the server to Claude" {
  export FAKE_FAIL_STARTS=1
  MCP_KEEP_DIRECT=1 run timeout 5 "$KEEP_BIN" -- "$FAKE" </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"fake: no token"* ]]
  [[ "$output" != *mcp-keep* ]]
  [ "$(starts)" = 1 ]
}

@test "MCP_KEEP_DIRECT=1 gives the server the default SIGPIPE" {
  # With SIGPIPE ignored, yes gets EPIPE and exits 1, not 141.
  MCP_KEEP_DIRECT=1 run timeout 5 "$KEEP_BIN" -- bash -c 'yes | head -n 1 >/dev/null; echo "${PIPESTATUS[0]}"' </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = 141 ]
}

@test "MCP_KEEP_DIRECT=1 tells a server that cannot run" {
  printf 'x\n' >"$BATS_TEST_TMPDIR/noexec"
  MCP_KEEP_DIRECT=1 run timeout 5 "$KEEP_BIN" -- "$BATS_TEST_TMPDIR/noexec" </dev/null
  [ "$status" -eq 126 ]
  [[ "$output" == "mcp-keep noexec: cannot start the server: "* ]]
  MCP_KEEP_DIRECT=1 run -127 timeout 5 "$KEEP_BIN" -- "$BATS_TEST_TMPDIR/none" </dev/null
  [[ "$output" == "mcp-keep none: cannot start the server: "* ]]
}

# This test guards the order: the direct run comes after the argument check.
@test "MCP_KEEP_DIRECT=1 still checks the arguments" {
  MCP_KEEP_DIRECT=1 run timeout 5 "$KEEP_BIN" --name x </dev/null
  [ "$status" -eq 2 ]
  [[ "$output" == *usage* ]]
}

@test "sees the exit of a server whose child keeps stdout open, and kills the child" {
  export MCP_KEEP_DELAYS=0.3
  fast
  export FAKE_ORPHAN=1 FAKE_EXIT_AFTER_INIT=1
  start_keep --wait 2
  handshake 3
  wait_for 4 starts_at_least 2
  wait_for 3 gone "$(head -n 1 "$FAKE_DIR/orphans")"
}

@test "a server that ignores TERM gets KILL, and mcp-keep answers during the wait" {
  fast
  export MCP_KEEP_KILL_AFTER=2 FAKE_INIT_HANG=1 FAKE_IGNORE_TERM=1
  write_cache "[$CACHE_TOOL]"
  start_keep --wait 2
  handshake 0.5
  pid=$(first_pid)
  wait_for 3 grep -q 'no initialize answer' "$ERR"
  send '{"jsonrpc":"2.0","id":9,"method":"ping"}'
  expect_id 9 0.5
  kill -0 "$pid"
  wait_for 3 gone "$pid"
}

@test "logs a JSON line that is not an object, from the server and from Claude" {
  export FAKE_ARRAY=1
  start_keep
  handshake
  send '[2]'
  [ "$(tools 2)" = '["echo"]' ]
  grep -q '^mcp-keep fake-mcp-server: skipped a server line that is not a JSON object: \[1\]' "$ERR"
  grep -q '^mcp-keep fake-mcp-server: skipped a line from Claude that is not a JSON object' "$ERR"
}

@test "drops an answer of Claude to a request of an old server start" {
  export MCP_KEEP_DELAYS=0.3
  fast
  export FAKE_ROOTS=1 FAKE_EXIT_AFTER_CALLS=1
  start_keep --wait 2
  handshake 3
  [ "$(expect_method roots/list | jq -c .id)" = '"fake-1"' ]
  call 3 echo hi
  expect_id 3 3
  [ "$(expect_method roots/list 3 | jq -c .id)" = '"fake-2"' ]
  send '{"jsonrpc":"2.0","id":"fake-1","result":{"roots":[{"uri":"file:///old"}]}}'
  send '{"jsonrpc":"2.0","id":"fake-2","result":{"roots":[{"uri":"file:///new"}]}}'
  wait_for 3 grep -q '^answer .*/new' "$FAKE_DIR/received"
  run grep -q '^answer .*/old' "$FAKE_DIR/received"
  [ "$status" -ne 0 ]
}

@test "a cancelled id does not stay after the server exits" {
  export MCP_KEEP_DELAYS=0.3
  fast
  export FAKE_EXIT_AFTER_CALLS=2
  start_keep --wait 2
  handshake 3
  call 40 slow x
  send '{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":40}}'
  call 41 echo bye
  no_id 40 0.5
  wait_for 3 starts_at_least 2
  call 40 echo again
  [ "$(expect_id 40 3 | text_of)" = "again start=2" ]
}

@test "an auth resend id does not stay after Claude cancels the call" {
  fast
  export MCP_KEEP_AUTH_GAP=0 FAKE_AUTH_ERRORS=2 FAKE_INIT_DELAY=0.6
  start_keep --wait 3
  handshake 3
  call 50 echo hi
  wait_for 2 grep -q "auth error" "$ERR"
  send '{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":50}}'
  no_id 50 1.5
  call 50 echo again
  [ "$(expect_id 50 5 | text_of)" = "again start=3" ]
}

@test "the cache and the tool change check read each page of tools/list" {
  export MCP_KEEP_DELAYS=0.3
  fast
  export FAKE_PAGES=1 FAKE_TOOLS=echo,slow FAKE_EXIT_AFTER_CALLS=1
  start_keep --wait 2
  handshake 3
  wait_for 3 cache_tools_are '["echo","slow"]'
  [ "$(tools 2)" = '["echo"]' ]
  send '{"jsonrpc":"2.0","id":3,"method":"tools/list","params":{"cursor":"1"}}'
  [ "$(expect_id 3 | jq -c '[.result.tools[].name]')" = '["slow"]' ]
  call 4 echo hi
  expect_id 4 3
  wait_for 3 starts_at_least 2
  no_method notifications/tools/list_changed 2
}

@test "answers the initialize of Claude when the server capabilities are not an object" {
  export FAKE_BAD_CAPS=1
  start_keep
  handshake 3
  [ "$(jq -c .result.capabilities <<<"$INIT")" = '{"tools":{"listChanged":true}}' ]
  [ "$(tools 2)" = '["echo"]' ]
}

@test "an old cache format counts as no cache" {
  fast
  mkdir -p "${XDG_CACHE_HOME}/mcp-keep/fake-mcp-server"
  printf '{"tools":[]}\n' >"$(cache_file)"
  start_keep --wait 2
  handshake 3
  [ "$(jq -r .result.serverInfo.name <<<"$INIT")" = fake ]
  grep -q '^mcp-keep fake-mcp-server: the cache .* has an old format, so no cache' "$ERR"
}

@test "a message that makes a handler fail does not stop mcp-keep" {
  start_keep
  handshake
  send '{"jsonrpc":"2.0","id":[1],"method":"tools/call","params":{"name":"echo","arguments":{"text":"x"}}}'
  wait_for 3 grep -q '^mcp-keep fake-mcp-server: error, skipped: TypeError' "$ERR"
  call 2 echo hi
  [ "$(expect_id 2 | text_of)" = "hi start=1" ]
}

@test "a child of the server gets the KILL_AFTER time to clean up after a TERM" {
  export MCP_KEEP_DELAYS=0.3
  fast
  export FAKE_ORPHAN=trap FAKE_EXIT_AFTER_INIT=1
  start_keep --wait 2
  handshake 3
  wait_for 3 test -e "$FAKE_DIR/cleaned"
  wait_for 3 gone "$(head -n 1 "$FAKE_DIR/orphans")"
}

@test "a server that ignores TERM gets KILL when Claude leaves during the wait" {
  fast
  export MCP_KEEP_KILL_AFTER=2 MCP_KEEP_DELAYS=30 FAKE_INIT_HANG=1 FAKE_IGNORE_TERM=1 FAKE_STAY=1
  write_cache "[$CACHE_TOOL]"
  start_keep --wait 2
  handshake 0.5
  pid=$(first_pid)
  wait_for 3 grep -q 'no initialize answer' "$ERR"
  exec {KEEP_IN}>&-
  wait_for 4 keep_gone
  gone "$pid"
}

@test "logs a tools/list with more than 100 pages and keeps the first 100" {
  export FAKE_PAGES=loop
  start_keep
  handshake
  wait_for 5 grep -q '^mcp-keep fake-mcp-server: tools/list gave more than 100 pages: the cache keeps the first 100' "$ERR"
  [ "$(jq '.tools | length' "$(cache_file)")" -eq 100 ]
}

@test "the exit waits only the rest of the KILL_AFTER time of a stopped server" {
  fast
  export MCP_KEEP_KILL_AFTER=2 MCP_KEEP_DELAYS=30 FAKE_INIT_HANG=1 FAKE_IGNORE_TERM=1 FAKE_STAY=1
  write_cache "[$CACHE_TOOL]"
  start_keep --wait 2
  handshake 0.5
  pid=$(first_pid)
  wait_for 3 grep -q 'no initialize answer' "$ERR"
  sleep 1.5
  exec {KEEP_IN}>&-
  wait_for 1.2 keep_gone
  gone "$pid"
}
