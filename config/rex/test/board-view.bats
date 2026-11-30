#!/usr/bin/env bats
# board-view-open: ctrl+b w opens the board view only in the tab of a board orchestrator.

load helper

setup() {
  base_setup
  REC="$XDG_STATE_HOME/board-orchestrator-hc/rex"
  mkdir -p "$REC"
}

@test "an orchestrator block gives its board" {
  printf '{"board":"perso","role":"orchestrator","rex_session":"session:p"}' >"$REC/block:o.json"
  run "$BIN/board-view-open" block:o
  [ "$status" -eq 0 ]
  [ "$output" = perso ]
}

@test "a worker block exits 1" {
  printf '{"board":"perso","role":"worker"}' >"$REC/block:w.json"
  run "$BIN/board-view-open" block:w
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "a block with no record exits 1" {
  run "$BIN/board-view-open" block:none
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "a board name with other characters exits 1" {
  printf '{"board":"a\\"b","role":"orchestrator"}' >"$REC/block:o.json"
  run "$BIN/board-view-open" block:o
  [ "$status" -eq 1 ]
}

@test "a record with bad JSON exits 1" {
  printf '{bad' >"$REC/block:o.json"
  run "$BIN/board-view-open" block:o
  [ "$status" -eq 1 ]
}

# The Rex Mac app runs the ctrl+b w action on the Mac, also for a pane of a remote host.
# So the board check runs in the new pane, on the host of the pane: board-view-open --run.
fake_switchboard() {
  mkdir -p "$HOME/.local/bin"
  # shellcheck disable=SC2016 # The fake expands them.
  printf '#!/usr/bin/env bash\necho "switchboard $* in $PWD"\n' >"$HOME/.local/bin/switchboard"
  chmod +x "$HOME/.local/bin/switchboard"
}

@test "--run in the pane of an orchestrator runs the switchboard view of its board" {
  fake_rex '{"blocks":[]}'
  fake_switchboard
  printf '{"board":"perso","role":"orchestrator"}' >"$REC/block:o.json"
  REX_SESSION=ses1 REX_BLOCK=block:view run "$BIN/board-view-open" --run block:o
  [ "$status" -eq 0 ]
  [ "$output" = "switchboard view perso in $HOME" ]
  [ -z "$(calls 'block.close')" ]
}

@test "--run for a pane that is not an orchestrator closes its own pane" {
  fake_rex '{"blocks":[]}'
  fake_switchboard
  printf '{"board":"perso","role":"worker"}' >"$REC/block:w.json"
  REX_SESSION=ses1 REX_BLOCK=block:view run "$BIN/board-view-open" --run block:w
  [[ $output != *switchboard* ]]
  calls 'block.close' | grep -qF '{"session_id":"ses1","block_id":"block:view"}'
}
