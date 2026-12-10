#!/usr/bin/env bats
# dispatch.sh wake BOARD: after a Rex server restart, Rex resumes the claude of each board
# pane, idle. wake queues "continue" for each pane whose turn the restart cut, and tells the
# orchestrator about the worker panes that Rex brought back as a shell.

bats_require_minimum_version 1.5.0
load helper

O=block:01a1ef15-4833-735e-9530-226d79648a16
W=block:01a1ef1f-4f92-7b07-8a51-9be2d9aef276
W2=block:01a1ef2a-0000-7000-8000-000000000002

setup() {
  rex_setup
  export BOARD_WAKE_WAIT=0 BOARD_WAKE_EVERY=0
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$STATE" "$STATE/orchestrators" "$HOME/.claude/sessions" "$HOME/.claude/projects/p"
  rex_orchestrator "$O" garden
  printf '%s\tgarden\n' "$O" >"$STATE/orchestrators/garden"
  unset REX_BLOCK
  # The orchestrator claude has another pid than the worker claude (917026).
  jq '.foreground.pid = 917027 | .child.pid = 917027' \
    "$SKILL_DIR/test/fixtures/rex/process-claude.json" >"$FAKE_DIR/rex/process-$O.json"
}

dispatch() { run --separate-stderr bash "$SKILL_DIR/dispatch.sh" "$@"; }
outbox() { cat "$OUTBOX" 2>/dev/null || true; }

# session PID SESSION: the file of Claude Code for the claude process PID.
session() {
  jq -cn --argjson p "$1" --arg s "$2" '{pid: $p, sessionId: $s, kind: "interactive"}' \
    >"$HOME/.claude/sessions/$1.json"
}

# ends SESSION KIND: the transcript of SESSION ends in KIND: done (end_turn, then system
# lines), tool (a tool call with no result), result (a tool result), esc (an Esc of the
# user), or local (the output of a local command).
ends() {
  local f="$HOME/.claude/projects/p/$1.jsonl"
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"Fix it."}}' >"$f"
  case $2 in
    done)
      printf '%s\n' '{"type":"assistant","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Done."}]}}' \
        '{"type":"system","subtype":"turn_duration"}' >>"$f" ;;
    tool)
      printf '%s\n' '{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use"}]}}' >>"$f" ;;
    result)
      printf '%s\n' '{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use"}]}}' \
        '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}' >>"$f" ;;
    esc)
      printf '%s\n' '{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use"}]}}' \
        '{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}' >>"$f" ;;
    local)
      printf '%s\n' '{"type":"assistant","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Done."}]}}' \
        '{"type":"user","message":{"role":"user","content":"<local-command-stdout>Signed in</local-command-stdout>"}}' >>"$f" ;;
  esac
}

@test "turn_cut is true for a tool call or a tool result with no answer" {
  for k in tool result; do
    ends s1 "$k"
    run bash -c "source '$SKILL_DIR/lib.sh'; turn_cut '$HOME/.claude/projects/p/s1.jsonl'"
    [ "$status" -eq 0 ] || { echo "not cut: $k"; return 1; }
  done
}

@test "turn_cut is false for an ended turn, an Esc of the user and a local command" {
  for k in done esc local; do
    ends s1 "$k"
    run bash -c "source '$SKILL_DIR/lib.sh'; turn_cut '$HOME/.claude/projects/p/s1.jsonl'"
    [ "$status" -eq 1 ] || { echo "cut: $k"; return 1; }
  done
}

@test "wake queues the continue text for a worker whose turn was cut" {
  rex_worker "$W" garden s-w
  session 917026 s-w
  ends s-w tool
  session 917027 s-o
  ends s-o done
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ "$output" = "continue $W" ]
  line=$(outbox)
  [ "$(jq -r .to <<<"$line")" = garden:fix-login ]
  [ "$(jq -r 'has("role")' <<<"$line")" = false ]
  [[ "$(jq -r .text <<<"$line")" == "The Rex restart cut your turn. Continue the task."* ]]
}

@test "wake sends nothing to a worker that ended its turn" {
  rex_worker "$W" garden s-w
  session 917026 s-w
  ends s-w done
  session 917027 s-o
  ends s-o done
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$(outbox)" ]
}

@test "wake tells the orchestrator about a worker pane that Rex brought back as a shell" {
  rex_worker "$W" garden s-w
  cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-$W.json"
  session 917027 s-o
  ends s-o done
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ "$output" = "notice $O" ]
  text=$(outbox | jq -r 'select(.to == "garden:orchestrator") | .text')
  [[ "$text" == *"Rex did not resume 1 worker"* ]]
  [[ "$text" == *"step 1c of rule 1"* ]]
  [[ "$text" != *"cut your turn"* ]]
  [ -z "$(outbox | jq -r 'select(.to == "garden:fix-login") | .to')" ]
}

@test "wake tells the orchestrator to continue its own cut turn" {
  session 917027 s-o
  ends s-o result
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ "$output" = "notice $O" ]
  text=$(outbox | jq -r .text)
  [[ "$text" == "<rex>The Rex restart cut your turn: continue it."* ]]
  [[ "$text" != *"did not resume"* ]]
  one_tag "$text"
}

@test "wake sends no notice when the orchestrator ended its turn and each worker runs" {
  rex_worker "$W2" garden s-w2
  jq '.foreground.pid = 917028 | .child.pid = 917028' \
    "$SKILL_DIR/test/fixtures/rex/process-claude.json" >"$FAKE_DIR/rex/process-$W2.json"
  session 917028 s-w2
  ends s-w2 esc
  session 917027 s-o
  ends s-o done
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$(outbox)" ]
}

@test "wake with no orchestrator of the board does nothing" {
  dispatch wake lab
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "wake sends no notice to an orchestrator pane that Rex brought back as a shell" {
  # The mailbox would type the notice into the shell.
  cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-$O.json"
  rex_worker "$W" garden s-w
  cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-$W.json"
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$(outbox)" ]
}

@test "turn_cut is true for an ended turn that waits for a background task" {
  # The restart killed the task: no notification comes, and the agent waits for ever.
  f="$HOME/.claude/projects/p/s1.jsonl"
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"Fix it."}}' \
    '{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use"}]}}' \
    '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"Command running in background with ID: b1hz14upd. Output is being written to: /x."}]}}' \
    '{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use"}]}}' \
    '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":[{"type":"text","text":"Async agent launched successfully.\nagentId: a6f60ca19fc03814d (internal ID)"}]}]}}' \
    '{"type":"assistant","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"I wait."}]}}' >"$f"
  run bash -c "source '$SKILL_DIR/lib.sh'; turn_cut '$f'"
  [ "$status" -eq 0 ]
  # One of the two tasks ended: the other one still holds the turn.
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"<task-notification>\n<task-id>b1hz14upd</task-id>\n</task-notification>"}}' \
    '{"type":"assistant","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"I wait for the review."}]}}' >>"$f"
  run bash -c "source '$SKILL_DIR/lib.sh'; turn_cut '$f'"
  [ "$status" -eq 0 ]
  printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"text","text":"<task-notification>\n<task-id>a6f60ca19fc03814d</task-id>\n</task-notification>"}]}}' \
    '{"type":"assistant","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Done."}]}}' >>"$f"
  run bash -c "source '$SKILL_DIR/lib.sh'; turn_cut '$f'"
  [ "$status" -eq 1 ]
}

@test "wake waits for the panes that Rex has not brought back yet" {
  # Rex can list the blocks of the restored session after the config load starts the wake.
  rex_worker "$W" garden s-w
  session 917026 s-w
  ends s-w tool
  session 917027 s-o
  ends s-o result
  mv "$FAKE_DIR/rex/blocks.jsonl" "$BATS_TEST_TMPDIR/blocks.jsonl"
  (sleep 1; mv "$BATS_TEST_TMPDIR/blocks.jsonl" "$FAKE_DIR/rex/blocks.jsonl") &
  BOARD_WAKE_WAIT=6 BOARD_WAKE_EVERY=1 dispatch wake garden
  [ "$status" -eq 0 ]
  [ "$output" = "continue $W"$'\n'"notice $O" ]
}

V=block:01a1ef2a-0000-7000-8000-0000b0a2d001

# view_block WINDOW PROCESS: the live block V with the label "board view" in WINDOW of the
# session of the orchestrator. PROCESS is the file of its Rex process answer.
view_block() {
  jq -cn --arg b "$V" --arg w "$1" \
    '{session_id:"session:fake-1", window_id:$w, window_label:"orchestrator", label:"board view", block_id:$b}' \
    >>"$FAKE_DIR/rex/blocks.jsonl"
  cp "$2" "$FAKE_DIR/rex/process-$V.json"
}

# orchestrator_done: the orchestrator claude ended its turn: wake sends it no notice.
orchestrator_done() {
  session 917027 s-o
  ends s-o done
}

@test "wake starts the board view again in the board view pane that Rex brought back as a shell" {
  # Rex keeps the label of the pane, but it starts a shell in it, not the command of ctrl+b w.
  orchestrator_done
  view_block window:fake-1 "$SKILL_DIR/test/fixtures/rex/process-shell.json"
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ "$output" = "view $V" ]
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-send-1.args"
  [ "${RUN_ARGS[-1]}" = "exec $HOME/.local/bin/switchboard view garden" ]
  [ "$(arg_after -b)" = "$V" ]
  [ "$(arg_after -s)" = session:fake-1 ]
  [ ! -f "$FAKE_DIR/rex/rex-send-2.args" ]
  [ -n "$(calls "^rex send-key -s session:fake-1 -b $V enter$")" ]
  [ -z "$(outbox)" ]
}

@test "wake starts the board view again in a macOS shell that Rex started under login" {
  orchestrator_done
  view_block window:fake-1 "$SKILL_DIR/test/fixtures/rex/process-shell-macos.json"
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ "$output" = "view $V" ]
  [ -n "$(calls "^rex send-key -s session:fake-1 -b $V enter$")" ]
}

# It passes also without top: it guards the choice of ancestors[1], the shell under login,
# in place of the foreground.
@test "wake types nothing into a macOS board view pane whose shell runs a program" {
  orchestrator_done
  jq '.foreground = {pid: 21700, name: "htop", path: "/opt/homebrew/bin/htop"}
    | .ancestors += [{pid: 21696, name: "zsh", path: "/bin/zsh"}]' \
    "$SKILL_DIR/test/fixtures/rex/process-shell-macos.json" >"$BATS_TEST_TMPDIR/process-busy.json"
  view_block window:fake-1 "$BATS_TEST_TMPDIR/process-busy.json"
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$(calls '^rex send ')" ]
}

@test "wake types nothing into a board view pane that runs the board view" {
  orchestrator_done
  view_block window:fake-1 "$SKILL_DIR/test/fixtures/rex/process-board-view.json"
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$(calls '^rex send ')" ]
}

@test "wake types nothing into a board view pane whose shell runs a program" {
  orchestrator_done
  jq '.foreground.pid = 929021 | .foreground.name = "htop"' \
    "$SKILL_DIR/test/fixtures/rex/process-shell.json" >"$BATS_TEST_TMPDIR/process-busy.json"
  view_block window:fake-1 "$BATS_TEST_TMPDIR/process-busy.json"
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$(calls '^rex send ')" ]
}

@test "wake waits for the shell of the board view pane" {
  # Rex lists a restored pane before its shell runs: the process answer has no child yet.
  orchestrator_done
  view_block window:fake-1 "$SKILL_DIR/test/fixtures/rex/process-exited.json"
  (sleep 1; cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-$V.json") &
  BOARD_WAKE_WAIT=6 BOARD_WAKE_EVERY=1 dispatch wake garden
  [ "$status" -eq 0 ]
  [ "$output" = "view $V" ]
}

@test "wake types nothing into a pane with the label board view in another window" {
  # Only the ctrl+b w action opens a pane in the window of the orchestrator.
  orchestrator_done
  view_block window:other "$SKILL_DIR/test/fixtures/rex/process-shell.json"
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$(calls '^rex send ')" ]
}

@test "wake types nothing for a board name that is not a plain name" {
  # The board name goes into a shell line: bin/board-view-open accepts only a plain name.
  rex_record_file "$O" '{"board":"my lab","role":"orchestrator","rex_session":"session:fake-1","window":"window:fake-1"}'
  printf '%s\tmy lab\n' "$O" >"$STATE/orchestrators/my-lab"
  orchestrator_done
  view_block window:fake-1 "$SKILL_DIR/test/fixtures/rex/process-shell.json"
  dispatch wake "my lab"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$(calls '^rex send ')" ]
}

@test "wake starts the board view again when Rex brought the orchestrator pane back as a shell" {
  cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-$O.json"
  view_block window:fake-1 "$SKILL_DIR/test/fixtures/rex/process-shell.json"
  dispatch wake garden
  [ "$status" -eq 0 ]
  [ "$output" = "view $V" ]
  [ -z "$(outbox)" ]
}

@test "wake types the board view line once while it waits for other panes" {
  # A worker shell keeps the loop of wake going: the board view pane is done after one send.
  orchestrator_done
  view_block window:fake-1 "$SKILL_DIR/test/fixtures/rex/process-shell.json"
  rex_worker "$W" garden s-w
  cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-$W.json"
  BOARD_WAKE_WAIT=3 BOARD_WAKE_EVERY=1 dispatch wake garden
  [ "$status" -eq 0 ]
  [ -f "$FAKE_DIR/rex/rex-send-1.args" ]
  [ ! -f "$FAKE_DIR/rex/rex-send-2.args" ]
}

@test "wake does not type the board view line again when the Enter failed" {
  orchestrator_done
  view_block window:fake-1 "$SKILL_DIR/test/fixtures/rex/process-shell.json"
  FAKE_REX_KEY_FAIL=1 BOARD_WAKE_WAIT=3 BOARD_WAKE_EVERY=1 dispatch wake garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -f "$FAKE_DIR/rex/rex-send-1.args" ]
  [ ! -f "$FAKE_DIR/rex/rex-send-2.args" ]
}

@test "wake tries the send again when the text did not go" {
  orchestrator_done
  view_block window:fake-1 "$SKILL_DIR/test/fixtures/rex/process-shell.json"
  printf '#!/usr/bin/env bash\n[ "$2" != send ] || [ -f "$FAKE_DIR/rex/sent-once" ] || { touch "$FAKE_DIR/rex/sent-once"; exit 1; }\nexec "%s" "$@"\n' \
    "$REX_BIN" >"$BATS_TEST_TMPDIR/rex"
  chmod +x "$BATS_TEST_TMPDIR/rex"
  REX_BIN="$BATS_TEST_TMPDIR/rex" BOARD_WAKE_WAIT=6 BOARD_WAKE_EVERY=1 dispatch wake garden
  [ "$status" -eq 0 ]
  [ "$output" = "view $V" ]
  [ -f "$FAKE_DIR/rex/sent-once" ]
}
