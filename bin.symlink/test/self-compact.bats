#!/usr/bin/env bats
# Tests of self-compact, with the fake rex of the board-orchestrator tests.
# Run: bats bin.symlink/test/
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

setup() {
  SC="$BATS_TEST_DIRNAME/../self-compact"
  export REX_BIN="$BATS_TEST_DIRNAME/../../claude/skills/board-orchestrator/test/fake-rex"
  export FAKE_DIR="$BATS_TEST_TMPDIR/fake" FAKE_LOG="$BATS_TEST_TMPDIR/log"
  mkdir -p "$FAKE_DIR/rex"
  : >"$FAKE_LOG"
  export REX_BLOCK=block:fake-1 CLAUDE_CODE_SESSION_ID=0a1b2c3d-0000-4000-8000-000000000001
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state" SELF_COMPACT_DELAY=0
  DIR="$XDG_STATE_HOME/self-compact"
  REQ="$DIR/$CLAUDE_CODE_SESSION_ID.request"
  MARK="$DIR/$CLAUDE_CODE_SESSION_ID.continue"
  COMPACT="/compact Keep in full the focus of the last ~/.bin/self-compact call."
  CONTINUE="The compact ended. The end line 'I compact the context, then I continue.' is done: do not write it again and do not run self-compact again. Continue the work of the summary."
}

# hook MODE [SESSION]: run self-compact MODE with the hook JSON of SESSION on stdin.
hook() {
  local s=${2:-$CLAUDE_CODE_SESSION_ID}
  run bash -c 'printf "{\"session_id\":\"%s\",\"hook_event_name\":\"x\"}" "$2" | "$1" "$3"' _ "$SC" "$s" "$1"
}

# wait_log N: wait up to 3 s for N lines in the fake rex log (the hook sends in a detached job).
wait_log() {
  local _
  for _ in $(seq 1 30); do
    [ "$(wc -l <"$FAKE_LOG")" -lt "$1" ] || return 0
    sleep 0.1
  done
  return 1
}

# sent_text [N]: the text of the Nth rex send (default 1).
sent_text() { tr '\0' '\n' <"$FAKE_DIR/rex/rex-send-${1:-1}.args" | tail -n 1; }

@test "request writes the focus of the session" {
  run "$SC" "Plan docs/plan.md," native
  [ "$status" -eq 0 ]
  [ "$(cat "$REQ")" = "Plan docs/plan.md, native" ]
  [[ "$output" == *"End your turn now"* ]]
  [ "$(stat -c %a "$DIR" 2>/dev/null || stat -f %Lp "$DIR")" = 700 ]
  [ ! -s "$FAKE_LOG" ]
}

@test "request turns control chars into spaces" {
  run "$SC" "$(printf 'one\ntwo\033[2Jthree')"
  [ "$status" -eq 0 ]
  [ "$(cat "$REQ")" = "one two [2Jthree" ]
}

@test "request outside Rex writes nothing" {
  unset REX_BLOCK
  run "$SC" "Plan docs/plan.md"
  [ "$status" -eq 0 ]
  [ ! -e "$REQ" ]
  [[ "$output" == *"type: $COMPACT"* ]]
}

@test "request with no focus exits 2" {
  run "$SC" ""
  [ "$status" -eq 2 ]
  [ ! -e "$REQ" ]
}

@test "request with no session exits 2" {
  unset CLAUDE_CODE_SESSION_ID
  run "$SC" "Plan docs/plan.md"
  [ "$status" -eq 2 ]
}

@test "stop sends the short /compact line and enter" {
  "$SC" "Plan docs/plan.md" >/dev/null
  hook stop
  [ "$status" -eq 0 ]
  wait_log 2
  [ "$(sed -n 1p "$FAKE_LOG")" = "rex send -b block:fake-1 -- $COMPACT" ]
  [ "$(sed -n 2p "$FAKE_LOG")" = "rex send-key -b block:fake-1 enter" ]
  [ "$(sent_text)" = "$COMPACT" ]
  [ ! -e "$REQ" ]
  [ -e "$MARK" ]
}

# Claude Code takes a paste of more than about 820 chars as text, not as a command
# (measure of 2026-12-14: 819 chars ran inline, 859 became [Pasted text #1]).
@test "stop sends a short line for a long focus" {
  "$SC" "$(printf 'Decision %d of the user: keep the old step. ' $(seq 1 60))" >/dev/null
  hook stop
  wait_log 2
  [ "$(sent_text)" = "$COMPACT" ]
}

@test "stop with no request sends nothing" {
  hook stop
  [ "$status" -eq 0 ]
  sleep 0.3
  [ ! -s "$FAKE_LOG" ]
  [ ! -e "$MARK" ]
}

@test "stop of another session keeps the request" {
  "$SC" "Plan docs/plan.md" >/dev/null
  hook stop 0a1b2c3d-0000-4000-8000-000000000002
  [ "$status" -eq 0 ]
  sleep 0.3
  [ ! -s "$FAKE_LOG" ]
  [ -e "$REQ" ]
}

@test "stop outside Rex sends nothing" {
  "$SC" "Plan docs/plan.md" >/dev/null
  unset REX_BLOCK
  hook stop
  [ "$status" -eq 0 ]
  sleep 0.3
  [ ! -s "$FAKE_LOG" ]
  [ -e "$REQ" ]
}

@test "stop skips and removes a request older than 30 minutes" {
  "$SC" "Plan docs/plan.md" >/dev/null
  touch -t 202001010000 "$REQ"
  hook stop
  [ "$status" -eq 0 ]
  sleep 0.3
  [ ! -s "$FAKE_LOG" ]
  [ ! -e "$REQ" ]
  [ ! -e "$MARK" ]
}

@test "the continue mark counts its 10 minutes from the stop" {
  "$SC" "Plan docs/plan.md" >/dev/null
  touch -t "$(date -v-20M +%Y%m%d%H%M 2>/dev/null || date -d '20 minutes ago' +%Y%m%d%H%M)" "$REQ"
  hook stop
  wait_log 2
  hook resume
  wait_log 4
  [ "$(sent_text 2)" = "$CONTINUE" ]
}

@test "a second stop sends nothing" {
  "$SC" "Plan docs/plan.md" >/dev/null
  hook stop
  wait_log 2
  hook stop
  sleep 0.3
  [ "$(grep -c 'rex send ' "$FAKE_LOG")" = 1 ]
}

@test "a session id with a slash does nothing" {
  "$SC" "Plan docs/plan.md" >/dev/null
  hook stop "../self-compact/$CLAUDE_CODE_SESSION_ID"
  [ "$status" -eq 0 ]
  sleep 0.3
  [ ! -s "$FAKE_LOG" ]
}

@test "resume sends the continue line and enter" {
  "$SC" "Plan docs/plan.md" >/dev/null
  hook stop
  wait_log 2
  : >"$FAKE_LOG"
  hook resume
  [ "$status" -eq 0 ]
  wait_log 2
  [ "$(sent_text 2)" = "$CONTINUE" ]
  [[ "$(sent_text 2)" == *"'I compact the context, then I continue.' is done"* ]]
  [ "$(sed -n 2p "$FAKE_LOG")" = "rex send-key -b block:fake-1 enter" ]
  [ ! -e "$MARK" ]
}

@test "a request after a resume types no second /compact" {
  "$SC" "Plan docs/plan.md" >/dev/null
  hook stop
  wait_log 2
  hook resume
  wait_log 4
  : >"$FAKE_LOG"
  run "$SC" "Plan docs/plan.md"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Do not compact again"* ]]
  [ ! -e "$REQ" ]
  hook stop
  sleep 0.3
  [ ! -s "$FAKE_LOG" ]
}

@test "a request 30 minutes after a resume works" {
  "$SC" "Plan docs/plan.md" >/dev/null
  hook stop
  wait_log 2
  hook resume
  wait_log 4
  touch -t 202001010000 "$DIR/$CLAUDE_CODE_SESSION_ID.done"
  run "$SC" "Plan docs/plan.md"
  [ "$status" -eq 0 ]
  [[ "$output" == *"End your turn now"* ]]
  [ -e "$REQ" ]
  [ ! -e "$DIR/$CLAUDE_CODE_SESSION_ID.done" ]
}

@test "resume with no mark sends nothing" {
  hook resume
  [ "$status" -eq 0 ]
  sleep 0.3
  [ ! -s "$FAKE_LOG" ]
}

@test "resume skips a mark older than 10 minutes" {
  mkdir -p "$DIR"
  : >"$MARK"
  touch -t 202001010000 "$MARK"
  hook resume
  [ "$status" -eq 0 ]
  sleep 0.3
  [ ! -s "$FAKE_LOG" ]
  [ ! -e "$MARK" ]
}

@test "hooks print nothing on stdout" {
  "$SC" "Plan docs/plan.md" >/dev/null
  hook stop
  [ -z "$output" ]
  wait_log 2
  hook resume
  [ -z "$output" ]
}
