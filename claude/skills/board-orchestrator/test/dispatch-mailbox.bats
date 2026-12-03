#!/usr/bin/env bats
# The mailbox of the switchboard service: the ping, and the queue while the service is
# down.

bats_require_minimum_version 1.5.0
load helper

O=block:01a1ef15-4833-735e-9530-226d79648a16
W=block:01a1ef1f-4f92-7b07-8a51-9be2d9aef276
P=block:01a1ef2a-0000-7000-8000-000000000001

setup() {
  rex_setup
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$STATE"
  # A Unix socket path has at most about 104 bytes: use a short folder.
  SOCK_DIR=$(mktemp -d /tmp/bm.XXXX)
  export SWITCHBOARD_SOCKET="$SOCK_DIR/b.sock"
}

teardown() {
  [ -z "${SOCK_PID:-}" ] || kill "$SOCK_PID" 2>/dev/null || true
  [ -z "${OLD_PID:-}" ] || kill "$OLD_PID" 2>/dev/null || true
  rm -rf "$SOCK_DIR"
}

dispatch() { run bash "$SKILL_DIR/dispatch.sh" "$@"; }

# fake_socket REPLY: start the fake service socket in the background.
fake_socket() {
  "$SKILL_DIR/test/fake-switchboard-socket" "$SWITCHBOARD_SOCKET" "$1" &
  SOCK_PID=$!
  local i
  for i in $(seq 50); do [ -S "$SWITCHBOARD_SOCKET" ] && return 0; sleep 0.1; done
  return 1
}

mailbox() { bash -c 'source "$1/term.sh"; switchboard_mailbox "$2"' _ "$SKILL_DIR" "$1"; }

@test "switchboard_mailbox is true when the service says true" {
  fake_socket '{"v":1,"mailbox":true}'
  run mailbox session:fake-1
  [ "$status" -eq 0 ]
}

@test "switchboard_mailbox is false with mailbox false" {
  fake_socket '{"v":1,"mailbox":false}'
  run mailbox session:fake-1
  [ "$status" -eq 1 ]
}

@test "switchboard_mailbox is false with no socket" {
  run mailbox session:fake-1
  [ "$status" -eq 1 ]
}

@test "switchboard_mailbox is false when the server closes with no line" {
  fake_socket ''
  run mailbox session:fake-1
  [ "$status" -eq 1 ]
}

@test "switchboard_mailbox is false when the server does not answer" {
  fake_socket HANG
  start=$SECONDS
  run mailbox session:fake-1
  [ "$status" -eq 1 ]
  [ $((SECONDS - start)) -lt 3 ]
}

@test "switchboard_socket uses SWITCHBOARD_SOCKET, then XDG_RUNTIME_DIR, then TMPDIR" {
  run bash -c 'source "$1/term.sh"; switchboard_socket' _ "$SKILL_DIR"
  [ "$output" = "$SWITCHBOARD_SOCKET" ]
  unset SWITCHBOARD_SOCKET
  XDG_RUNTIME_DIR=/run/x/ run bash -c 'source "$1/term.sh"; switchboard_socket' _ "$SKILL_DIR"
  [ "$output" = /run/x/switchboard.sock ]
  unset XDG_RUNTIME_DIR
  TMPDIR=/tmp/t/ run bash -c 'source "$1/term.sh"; switchboard_socket' _ "$SKILL_DIR"
  [ "$output" = /tmp/t/switchboard.sock ]
}

@test "switchboard_socket uses the old board.sock only while no switchboard.sock is a socket" {
  unset SWITCHBOARD_SOCKET
  "$SKILL_DIR/test/fake-switchboard-socket" "$SOCK_DIR/board.sock" '' &
  SOCK_PID=$!
  local i
  for i in $(seq 50); do [ -S "$SOCK_DIR/board.sock" ] && break; sleep 0.1; done
  [ -S "$SOCK_DIR/board.sock" ]
  XDG_RUNTIME_DIR=$SOCK_DIR run bash -c 'source "$1/term.sh"; switchboard_socket' _ "$SKILL_DIR"
  [ "$output" = "$SOCK_DIR/board.sock" ]
  kill "$SOCK_PID"
  wait "$SOCK_PID" 2>/dev/null || true
  "$SKILL_DIR/test/fake-switchboard-socket" "$SOCK_DIR/switchboard.sock" '' &
  SOCK_PID=$!
  for i in $(seq 50); do [ -S "$SOCK_DIR/switchboard.sock" ] && break; sleep 0.1; done
  "$SKILL_DIR/test/fake-switchboard-socket" "$SOCK_DIR/board.sock" '' &
  OLD_PID=$!
  for i in $(seq 50); do [ -S "$SOCK_DIR/board.sock" ] && break; sleep 0.1; done
  [ -S "$SOCK_DIR/switchboard.sock" ]
  [ -S "$SOCK_DIR/board.sock" ]
  XDG_RUNTIME_DIR=$SOCK_DIR run bash -c 'source "$1/term.sh"; switchboard_socket' _ "$SKILL_DIR"
  kill "$OLD_PID"
  wait "$OLD_PID" 2>/dev/null || true
  [ "$output" = "$SOCK_DIR/switchboard.sock" ]
}

# garden_setup: an orchestrator P of garden and a worker W.
garden_setup() {
  fake_block session:fake-1 "$P" window:p-1 orchestrator claude
  rex_record_file "$P" '{"board":"garden","role":"orchestrator","rex_session":"session:fake-1","window":"window:p-1"}'
  printf '%s\tgarden\n' "$P" >"$STATE/orchestrator-garden"
  rex_worker "$W" garden s1
}

tell_as_worker() {
  export REX_SESSION=session:fake-1 REX_BLOCK=$W BOARD=garden BOARD_NAME=fix-login BOARD_ORCHESTRATOR=$P
  fake_caller "$W"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" tell "report fix-login /r.md"
}

@test "tell with the mailbox up queues the message and warns of nothing" {
  garden_setup
  fake_socket '{"v":1,"mailbox":true}'
  tell_as_worker
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ -z "$(calls '^rex send ')" ]
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
}

@test "tell with the service down queues the message and says that it waits" {
  garden_setup
  tell_as_worker
  [ "$status" -eq 0 ]
  [ "$stderr" = "dispatch: the switchboard service does not answer. The message waits in the queue." ]
  [ -z "$(calls '^rex send ')" ]
  jq -e '.to == "garden:orchestrator" and .from == "garden:fix-login" and has("board") == false' "$OUTBOX"
}

@test "answer to a busy worker with the service down queues the words" {
  garden_setup
  export REX_BLOCK=$P REX_SESSION=session:fake-1
  fake_caller "$P"
  rex_status "$W" working
  printf 'Use main.\n' >"$BATS_TEST_TMPDIR/a.md"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" answer "$W" "$BATS_TEST_TMPDIR/a.md"
  [ "$status" -eq 0 ]
  [ "$stderr" = "dispatch: the switchboard service does not answer. The message waits in the queue." ]
  [ -z "$(calls '^rex send ')" ]
  jq -e '.to == "garden:fix-login" and .from == "garden:orchestrator" and has("role") == false' "$OUTBOX"
}

@test "the notice and deliver commands are gone" {
  garden_setup
  jq -cn --arg p "$P" '{to:$p, board:"garden", text:"<rex>x</rex>", at:0}' >"$OUTBOX"
  before=$(cat "$OUTBOX")
  dispatch notice "$W" blocked "approve Bash"
  [ "$status" -eq 2 ]
  dispatch deliver session:fake-1
  [ "$status" -eq 2 ]
  [ -z "$(calls '^rex send ')" ]
  [ "$(cat "$OUTBOX")" = "$before" ]
  [ ! -e "$SKILL_DIR/board-watch.lua" ]
}

# term FUNC ARG...: run FUNC of term.sh, with lib.sh for state_dir and board_slug.
term() { run --separate-stderr bash -c 'source "$1/lib.sh"; "${@:2}"' _ "$SKILL_DIR" "$@"; }

@test "outbox_add writes a line to the outbox of the board of the name" {
  garden_setup
  fake_socket '{"v":1,"mailbox":true}'
  term outbox_add garden:orchestrator hi
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
  jq -e '.to == "garden:orchestrator" and .text == "hi" and (.at | type) == "number" and
    (keys | sort) == ["at", "text", "to"]' "$OUTBOX"
}

@test "outbox_add gives the name of the sender worker as from" {
  garden_setup
  fake_socket '{"v":1,"mailbox":true}'
  fake_caller "$W"
  REX_BLOCK=$W term outbox_add garden:orchestrator hi
  [ "$status" -eq 0 ]
  jq -e '.from == "garden:fix-login"' "$OUTBOX"
}

@test "outbox_add writes the receipt name" {
  garden_setup
  fake_socket '{"v":1,"mailbox":true}'
  term outbox_add garden:orchestrator "card x" perso:orchestrator
  [ "$status" -eq 0 ]
  jq -e '.text == "card x" and .receipt == "perso:orchestrator"' "$OUTBOX"
}

@test "outbox_add with the service down keeps the line and says that it waits" {
  garden_setup
  term outbox_add garden:orchestrator hi
  [ "$status" -eq 0 ]
  [ "$stderr" = "dispatch: the switchboard service does not answer. The message waits in the queue." ]
  jq -e '.to == "garden:orchestrator"' "$OUTBOX"
}

@test "outbox_add to a board with no orchestrator record keeps the line and warns of nothing" {
  fake_socket '{"v":1,"mailbox":false}'
  term outbox_add garden:orchestrator hi
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  jq -e '.to == "garden:orchestrator"' "$STATE/rex/outbox-garden.jsonl"
}

@test "switchboard_mailbox asks for the mailbox of the board" {
  export FAKE_SOCKET_LOG="$BATS_TEST_TMPDIR/socket.log"
  fake_socket '{"v":1,"mailbox":true}'
  run mailbox garden
  [ "$status" -eq 0 ]
  [ "$(cat "$FAKE_SOCKET_LOG")" = '{"v":1,"mailbox":"garden"}' ]
}

@test "name_of gives the name of a worker and of an orchestrator" {
  garden_setup
  term name_of "$W"
  [ "$output" = garden:fix-login ]
  term name_of "$P"
  [ "$output" = garden:orchestrator ]
  term name_of block:01a1ef2a-0000-7000-8000-0000000000ff
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "outbox_waiting finds a line to the name" {
  garden_setup
  term outbox_waiting garden:fix-login
  [ "$status" -eq 1 ]
  jq -cn '{to:"garden:fix-login", text:"x", at:0}' >"$OUTBOX"
  term outbox_waiting garden:fix-login
  [ "$status" -eq 0 ]
  term outbox_waiting garden:orchestrator
  [ "$status" -eq 1 ]
}
