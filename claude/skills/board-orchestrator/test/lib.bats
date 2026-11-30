#!/usr/bin/env bats
load helper

source_lib() { source "$SKILL_DIR/lib.sh"; }

@test "has_labels is false when the terminal is unknown" {
  source_lib
  run has_labels t7 garden worker
  [ "$status" -ne 0 ]
}

@test "board_slug makes a short lowercase slug" {
  source_lib
  run board_slug "Fix the Login!"
  [ "$output" = fix-the-login ]
}

@test "new_uuid prints a lowercase UUID" {
  source_lib
  run new_uuid
  [[ "$output" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]
}

@test "new_uuid lowercases an uppercase uuidgen (macOS)" {
  source_lib
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho 0A1B2C3D-0000-4000-8000-ABCDEF012345\n' >"$BATS_TEST_TMPDIR/bin/uuidgen"
  chmod +x "$BATS_TEST_TMPDIR/bin/uuidgen"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run new_uuid
  [ "$output" = 0a1b2c3d-0000-4000-8000-abcdef012345 ]
}

@test "state_dir makes the state folder" {
  source_lib
  run state_dir
  [ "$output" = "$XDG_STATE_HOME/board-orchestrator-hc" ]
  [ -d "$output" ]
}

# --- Rex versions ---

# rex_block BOARD ROLE [claude|shell]: a live Rex block with a record.
rex_lib_block() {
  export REX_BIN="$BATS_TEST_DIRNAME/fake-rex" BOARD_REX_POLL=0
  export REX_BLOCK=block:00000000-0000-0000-0000-000000000001 REX_SESSION=session:fake-1
  mkdir -p "$FAKE_DIR/rex"
  RB=block:00000000-0000-0000-0000-000000000005
  fake_block session:fake-1 "$RB" window:fake-1 w "${3:-claude}"
  rex_record_file "$RB" "$(jq -cn --arg b "$1" --arg r "$2" \
    '{board:$b, role:$r, rex_session:"session:fake-1", window:"window:fake-1"}')"
  source_lib
}

@test "has_labels is true for a live terminal of that board and role (Rex)" {
  source_lib
  rex_lib_block garden worker
  run has_labels "$RB" garden worker
  [ "$status" -eq 0 ]
}

@test "has_labels is false for another board (Rex)" {
  source_lib
  rex_lib_block lab worker
  run has_labels "$RB" garden worker
  [ "$status" -ne 0 ]
}

@test "has_labels is false for another role (Rex)" {
  source_lib
  rex_lib_block garden orchestrator
  run has_labels "$RB" garden worker
  [ "$status" -ne 0 ]
}

@test "has_labels is false when rex get fails (Rex)" {
  source_lib
  rex_lib_block garden worker
  run has_labels block:00000000-0000-0000-0000-000000000006 garden worker
  [ "$status" -ne 0 ]
}

@test "has_labels is false for a closed block (Rex)" {
  source_lib
  rex_lib_block garden worker
  : >"$FAKE_DIR/rex/blocks.jsonl"
  run has_labels "$RB" garden worker
  [ "$status" -ne 0 ]
}

@test "term_labels prints the labels of a live block (Rex)" {
  source_lib
  rex_lib_block garden worker
  run term_labels "$RB"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.board' <<<"$output")" = garden ]
}

# The live switchboard service listens on $XDG_RUNTIME_DIR/switchboard.sock. A test must
# never reach it.
@test "the tests never use the socket of the live switchboard service" {
  source_lib
  run switchboard_socket
  [[ "$output" == "$BATS_TEST_TMPDIR"/* ]]
}

# --- Home board of a project ---

@test "project_board reads the board: field of a project note in each form" {
  source_lib
  local n="$BATS_TEST_TMPDIR/p.md"
  for v in '[[Boards/perso]]' '"[[Boards/perso|the perso board]]"' 'Boards/perso.md' 'perso' "'[[perso]]'"; do
    printf -- '---\ntype: project\nboard: %s\n---\n# P\n' "$v" >"$n"
    run project_board "$n"
    [ "$status" -eq 0 ]
    [ "$output" = perso ]
  done
}

@test "project_board prints nothing for a note with no board field or no note" {
  source_lib
  printf -- '---\ntype: project\n---\nboard: [[Boards/body]]\n' >"$BATS_TEST_TMPDIR/p.md"
  run project_board "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run project_board "$BATS_TEST_TMPDIR/missing.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "project_homes lists each project note with a board, and only those" {
  source_lib
  local v="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$v/Projects"
  printf -- '---\nboard: [[Boards/perso]]\n---\n' >"$v/Projects/dotfiles.md"
  printf -- '---\nboard: acme\n---\n' >"$v/Projects/web app.md"
  printf -- '---\ntype: project\n---\nboard: trade\n' >"$v/Projects/free.md"
  run project_homes "$v"
  [ "$status" -eq 0 ]
  [ "$(sort <<<"$output")" = $'Projects/dotfiles\tperso\nProjects/web app\tacme' ]
}

@test "project_homes prints nothing for a vault with no Projects folder" {
  source_lib
  run project_homes "$BATS_TEST_TMPDIR/none"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
