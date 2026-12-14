#!/usr/bin/env bats
# Tests for claude/hooks/budget-warn.sh: a session gets one warning at $30 and one at 150k
# context tokens (not a worker), from the state file of the status line.
# Run: bats claude/hooks/test/

SCRIPT="$BATS_TEST_DIRNAME/../budget-warn.sh"
SETTINGS="$BATS_TEST_DIRNAME/../../settings.json"
REPO="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"

setup() {
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  unset BOARD_ROLE
  DIR="$XDG_STATE_HOME/claude-budget"
  mkdir -p "$DIR"
}

# budget LINE: write LINE to the state file of the session s-1.
budget() { printf '%s\n' "$1" >"$DIR/s-1"; }

# hook [JQ]: run the hook on a PostToolUse input of the session s-1, changed by JQ.
hook() {
  run bash "$SCRIPT" < <(jq -nc \
    "{hook_event_name: \"PostToolUse\", session_id: \"s-1\", tool_name: \"Bash\"} | ${1:-.}")
}

# text: the additionalContext of the last output.
text() { jq -r '.hookSpecificOutput.additionalContext' <<<"$output"; }

@test "no state file gives no output" {
  hook
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "below both thresholds gives no output" {
  budget "29.99 149999"
  hook
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$DIR/s-1.cost" ]
  [ ! -e "$DIR/s-1.ctx" ]
}

@test "cost 30 warns once" {
  budget "30 1000"
  hook
  [ "$status" -eq 0 ]
  [ "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$output")" = PostToolUse ]
  [[ "$(text)" == "This session reached \$30.00 of cost. "* ]]
  [ -e "$DIR/s-1.cost" ]
  [ ! -e "$DIR/s-1.ctx" ]
  hook
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "150k tokens warns once" {
  budget "1 150000"
  hook
  [[ "$(text)" == "This session reached 150k tokens of context. "* ]]
  [ -e "$DIR/s-1.ctx" ]
  hook
  [ -z "$output" ]
}

@test "the cost warning comes after a context warning" {
  budget "1 160000"
  hook
  [[ "$(text)" == *"160k tokens of context"* ]]
  [[ "$(text)" != *"of cost"* ]]
  budget "31 160000"
  hook
  [[ "$(text)" == "This session reached \$31.00 of cost. "* ]]
  hook
  [ -z "$output" ]
}

@test "both at once give one text with both measures" {
  budget "31.2 152400"
  hook
  [ "$(jq -s length <<<"$output")" -eq 1 ]
  [[ "$(text)" == "This session reached \$31.20 of cost and 152k tokens of context. Long sessions are half of the Claude cost. Finish the current step, then stop and ask the user to pick one:"* ]]
  [ -e "$DIR/s-1.cost" ]
  [ -e "$DIR/s-1.ctx" ]
}

@test "a worker gets the split option" {
  budget "30 1000"
  BOARD_ROLE=worker hook
  [[ "$(text)" == *"1. Split the card: finish the current part, and write the rest as new tasks in your report. 2. A new session: write a handoff note in the form of ~/.claude/skills/handoff/SKILL.md, and write one new task \"Continue <card title>\" with the note path on its context line. 3. Continue in this session. For 1 and 2, then write your report with the start question of your first prompt." ]]
}

@test "a worker gets no context warning and keeps the cost warning" {
  budget "1 160000"
  BOARD_ROLE=worker hook
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$DIR/s-1.ctx" ]
  budget "31 160000"
  BOARD_ROLE=worker hook
  [[ "$(text)" == "This session reached \$31.00 of cost. "* ]]
  [ ! -e "$DIR/s-1.ctx" ]
}

@test "a session with no board gets the handoff option and no split" {
  budget "30 1000"
  hook
  [[ "$(text)" == *"pick one: 1. A new session: write a handoff note in the form of ~/.claude/skills/handoff/SKILL.md, and give its path. 2. Continue in this session." ]]
  [[ "$(text)" != *Split* ]]
}

@test "the orchestrator gets no warning" {
  budget "99 999999"
  BOARD_ROLE=orchestrator hook
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$DIR/s-1.cost" ]
}

@test "a subagent call gets no warning and writes no mark" {
  budget "99 999999"
  hook '. + {agent_id: "a1"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$DIR/s-1.cost" ]
  [ ! -e "$DIR/s-1.ctx" ]
}

@test "a bad session ID or a garbage file gives no output" {
  printf '99 999999\n' >"$XDG_STATE_HOME/x"
  hook '.session_id = "../x"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$XDG_STATE_HOME/x.cost" ]
  for line in abc "" "abc def" "31"; do
    budget "$line"
    hook
    [ "$status" -eq 0 ] || { echo "status for '$line': $status"; return 1; }
    [ -z "$output" ] || { echo "output for '$line': $output"; return 1; }
  done
  run bash "$SCRIPT" <<<'not json'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the settings run the hook after each tool and skip it when it is missing" {
  entry=$(jq -c '.hooks.PostToolUse[] | select(any(.hooks[]; .command | contains("budget-warn.sh")))' "$SETTINGS")
  [ -n "$entry" ]
  [ "$(jq -r '.matcher // ""' <<<"$entry")" = "" ]
  cmd=$(jq -r '.hooks[0].command' <<<"$entry")
  [[ "$cmd" == *'$HOME/.claude/hooks/budget-warn.sh'* ]]
  run env HOME="$BATS_TEST_TMPDIR" sh -c "$cmd" <<<'{}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "make links the hook" {
  cd "$REPO"
  run make -n HOME="$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR/.claude/hooks/budget-warn.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ln -s $REPO/claude/hooks/budget-warn.sh $BATS_TEST_TMPDIR/.claude/hooks/budget-warn.sh"* ]]
  grep -q '^links:.*\$(HOME)/\.claude/hooks/budget-warn\.sh' "$REPO/Makefile"
}

@test "parallel tool calls give one warning" {
  budget "31 1000"
  in=$(jq -nc '{hook_event_name: "PostToolUse", session_id: "s-1", tool_name: "Read"}')
  for i in $(seq 1 20); do
    bash "$SCRIPT" <<<"$in" >"$BATS_TEST_TMPDIR/out.$i" &
  done
  wait
  [ "$(cat "$BATS_TEST_TMPDIR"/out.* | grep -c additionalContext)" -eq 1 ]
}

@test "a warning removes the files older than 7 days and keeps the new ones" {
  for f in old old.cost old.ctx old.123; do
    : >"$DIR/$f"
    touch -t 202001010000 "$DIR/$f"
  done
  printf '1 1000\n' >"$DIR/new"
  : >"$DIR/new.ctx"
  touch -t "$(date -d '-6 days' +%Y%m%d%H%M 2>/dev/null || date -v-6d +%Y%m%d%H%M)" "$DIR/new.ctx"
  budget "31 1000"
  hook
  [[ "$(text)" == "This session reached \$31.00 of cost. "* ]]
  [ "$(ls -A "$DIR" | sort | tr '\n' ' ')" = "new new.ctx s-1 s-1.cost " ]
}

@test "no warning removes no file" {
  : >"$DIR/old"
  touch -t 202001010000 "$DIR/old"
  budget "1 1000"
  hook
  [ -z "$output" ]
  [ -e "$DIR/old" ]
}
