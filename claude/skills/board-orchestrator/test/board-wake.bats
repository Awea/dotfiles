#!/usr/bin/env bats
# board-wake.sh: init.lua starts it at each config load. It runs dispatch.sh wake for each
# board with an orchestrator, once for each Rex server start.

bats_require_minimum_version 1.5.0
load helper

setup() {
  rex_setup
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$STATE"
  export BOARD_WAKE_ANY_PARENT=1
  export DISPATCH_SH="$BATS_TEST_TMPDIR/dispatch.sh"
  cat >"$DISPATCH_SH" <<'SH'
#!/usr/bin/env bash
printf 'dispatch.sh %s\n' "$*" >>"$FAKE_LOG"
SH
  chmod +x "$DISPATCH_SH"
  mkdir -p "$STATE/orchestrators"
  printf 'block:o1\tgarden\n' >"$STATE/orchestrators/garden"
  printf 'block:o2\tmy lab\n' >"$STATE/orchestrators/my-lab"
}

wake() { run bash "$SKILL_DIR/board-wake.sh"; }

@test "runs dispatch.sh wake for each board with an orchestrator record" {
  wake
  [ "$status" -eq 0 ]
  [ -n "$(calls '^dispatch.sh wake garden$')" ]
  [ -n "$(calls '^dispatch.sh wake my lab$')" ]
}

@test "runs no wake for the report of a worker whose slug starts with orchestrator-" {
  printf 'RESULT: DONE\tmy report\n' >"$STATE/orchestrator-fix-20261210-172035-1-2.md"
  wake
  [ "$status" -eq 0 ]
  [ -z "$(calls '^dispatch.sh wake my report$')" ]
  [ "$(calls '^dispatch.sh ' | wc -l)" -eq 2 ]
}

@test "runs once for a server start, and again for a new start" {
  # One fixed start for the two first wakes: with no FAKE_REX_STARTED, the fake rex gives
  # the current second, and a new second between the two wakes looks like a new start.
  export FAKE_REX_STARTED
  FAKE_REX_STARTED=$(jq -rn 'now - 60 | todate')
  wake
  : >"$FAKE_LOG"
  wake
  [ "$status" -eq 0 ]
  [ -z "$(calls '^dispatch.sh ')" ]
  FAKE_REX_STARTED=$(jq -rn 'now - 5 | todate') wake
  [ -n "$(calls '^dispatch.sh wake garden$')" ]
}

@test "exits at once when its parent is not the server" {
  # rex config check runs init.lua too: only the server must wake the panes.
  unset BOARD_WAKE_ANY_PARENT
  wake
  [ "$status" -eq 0 ]
  [ -z "$(calls '^dispatch.sh ')" ]
}

@test "a server that does not answer: no wake" {
  export FAKE_REX_FAIL=1
  wake
  [ "$status" -eq 0 ]
  [ -z "$(calls '^dispatch.sh ')" ]
}

@test "a server that started long ago: no wake" {
  # A config reload of a server that runs for days, with no stamp yet (the first reload
  # after this script goes live): its busy panes were cut by nothing.
  FAKE_REX_STARTED=2026-11-20T08:00:00Z wake
  [ "$status" -eq 0 ]
  [ -z "$(calls '^dispatch.sh ')" ]
}
