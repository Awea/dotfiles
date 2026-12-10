#!/usr/bin/env bats
# dispatch.sh timer: a board worker asks the switchboard mailbox for a timer message to
# its own name.

bats_require_minimum_version 1.5.0
load helper

ME=block:01a1ef1f-4f92-7b07-8a51-9be2d9ae0001

setup() {
  rex_setup
  local dir="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$dir"
  printf '%s\ttask\tgarden\t%s/me.md\tsess-me\t/repo/me\tme\n' "$ME" "$dir" >"$dir/workers"
  export BOARD=garden BOARD_ROLE=worker REX_BLOCK=$ME REX_SESSION=session:fake-1
  fake_block session:fake-1 "$ME" window:w-me me claude
  fake_caller "$ME"
}

@test "timer writes a timer message to the name of the caller with a due time" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" timer 1200 "read the free space"
  [ "$status" -eq 0 ]
  [ "$output" = "timer: the mailbox sends you the text in 1200 s, when you are idle." ]
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
  [ "$(jq -r .to "$OUTBOX")" = garden:me ]
  [ "$(jq -r '.due - .at' "$OUTBOX")" = 1200 ]
  [ "$(jq -j .text "$OUTBOX")" = "<rex from=\"${ME: -8} me\">timer of 1200 s ended: read the free space</rex>" ]
}

@test "timer changes < and > in the text" {
  run bash "$SKILL_DIR/dispatch.sh" timer 60 "see <x>"
  [ "$status" -eq 0 ]
  [[ "$(jq -j .text "$OUTBOX")" == *">timer of 60 s ended: see ‹x›</rex>" ]]
}

@test "timer refuses a time of 0 s" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" timer 0 "x"
  [ "$status" -eq 2 ]
  [ "$stderr" = "usage: dispatch.sh timer SECONDS TEXT, with 1 to 86400 SECONDS" ]
  [ ! -e "$OUTBOX" ]
}

@test "timer refuses a time of more than one day" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" timer 86401 "x"
  [ "$status" -eq 2 ]
  [ "$stderr" = "usage: dispatch.sh timer SECONDS TEXT, with 1 to 86400 SECONDS" ]
  [ ! -e "$OUTBOX" ]
}

@test "timer refuses a time that is not a whole number" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" timer 1e3 "x"
  [ "$status" -eq 2 ]
  [ "$stderr" = "usage: dispatch.sh timer SECONDS TEXT, with 1 to 86400 SECONDS" ]
  [ ! -e "$OUTBOX" ]
}

@test "timer with no text exits 2" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" timer 60
  [ "$status" -eq 2 ]
  [ "$stderr" = "usage: dispatch.sh timer SECONDS TEXT, with 1 to 86400 SECONDS" ]
  [ ! -e "$OUTBOX" ]
}

@test "timer outside a board worker exits 2" {
  unset BOARD_ROLE
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" timer 60 "x"
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: timer runs only in a board worker." ]
}

@test "timer on a VM exits 1 and writes nothing" {
  rm "$XDG_STATE_HOME/board-orchestrator-hc/workers"
  BOARD_VM=1 BOARD_SLUG=me run --separate-stderr bash "$SKILL_DIR/dispatch.sh" timer 60 "x"
  [ "$status" -eq 1 ]
  [ "$stderr" = "dispatch: timer does not run on a VM: the laptop takes no message of a VM worker to itself." ]
  [ ! -e "$OUTBOX" ]
}

@test "timer refuses a faked REX_BLOCK of another worker" {
  export REX_BLOCK=block:01a1ef1f-4f92-7b07-8a51-9be2d9ae0002
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" timer 60 "x"
  [ "$status" -eq 1 ]
  [ "$stderr" = "dispatch: Rex does not show this process in the block REX_BLOCK. Send nothing." ]
  [ ! -e "$OUTBOX" ]
}

@test "a started worker has the timer rule and the Timer section in its footer" {
  unset BOARD BOARD_ROLE
  REPO="$BATS_TEST_TMPDIR/repo"
  repo_with_push_policy "$REPO"
  printf 'Fix the login bug.\n' >"$BATS_TEST_TMPDIR/p.md"
  rex_orchestrator block:01a1ef15-4833-735e-9530-226d79648a16 garden
  run bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 0 ]
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-window-new-1.args"
  has_arg "Bash($HOME/.claude/skills/board-orchestrator/dispatch.sh timer *)"
  [[ "${RUN_ARGS[-1]}" == *"Timer, when you must wait for a time."* ]]
  grep -qx '## Timer' "$SKILL_DIR/worker-rules.md"
}
