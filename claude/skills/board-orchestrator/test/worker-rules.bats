#!/usr/bin/env bats
# A live worker gets one notice from the sweep when its board rules or ~/.claude/CLAUDE.md
# changed since its start, and dispatch.sh rules gives it the new board rules.

bats_require_minimum_version 1.5.0
load helper

W=block:01a1ef1f-4f92-7b07-8a51-9be2d9aef276
P=block:01a1ef2a-0000-7000-8000-000000000001
RO=block:01a1ef15-4833-735e-9530-226d79648a16

setup() {
  rex_setup
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$STATE/prompts" "$STATE/orchestrators" "$HOME/.claude"
  printf 'rules\n' >"$HOME/.claude/CLAUDE.md"
  REPO="$BATS_TEST_TMPDIR/repo"
  repo_with_push_policy "$REPO"
}

# garden: the live orchestrator P of garden and the live worker W fix-login, session s1.
garden() {
  fake_block session:fake-1 "$P" window:p-1 orchestrator claude
  rex_record_file "$P" '{"board":"garden","role":"orchestrator","rex_session":"session:fake-1","window":"window:p-1"}'
  printf '%s\tgarden\n' "$P" >"$STATE/orchestrators/garden"
  rex_worker "$W" garden s1
}

# kept RULES_HASH CLAUDE_HASH: the files that start keeps for the worker s1.
kept() {
  printf 'The card.\n\nOld rules.\n' >"$STATE/prompts/s1.md"
  printf 'Old rules.\n' >"$STATE/prompts/s1.rules"
  printf 'task\n%s\n' "$REPO" >"$STATE/prompts/s1.args"
  printf '%s %s\n' "$1" "$2" >"$STATE/prompts/s1.hash"
}

hashes() { bash -c 'source "$1/lib.sh"; printf "%s %s\n" "$(rules_hash)" "$(claude_hash)"' _ "$SKILL_DIR"; }

sweep() { run --separate-stderr bash "$SKILL_DIR/dispatch.sh" sweep; }

# line N: the Nth line of the outbox of garden, as "TO TEXT".
line() { sed -n "${1}p" "$OUTBOX" | jq -r '.to + " " + .text'; }

as_worker() {
  export REX_SESSION=session:fake-1 REX_BLOCK=$W BOARD=garden
  fake_caller "$W"
}

@test "start of a task worker keeps its rules, its mode and folder, and the hashes" {
  rex_orchestrator "$RO" garden
  printf 'Fix the login bug.\n' >"$BATS_TEST_TMPDIR/p.md"
  run bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 0 ]
  s=$(cut -f5 "$STATE/workers")
  [ "$(cat "$STATE/prompts/$s.args")" = "task"$'\n'"$REPO" ]
  [ "$(cat "$STATE/prompts/$s.hash")" = "$(hashes)" ]
  rules=$(cat "$STATE/prompts/$s.rules")
  [[ "$rules" == "When you finish, write your report to "* ]]
  [[ "$(cat "$STATE/prompts/$s.md")" == "Fix the login bug."$'\n\n'"$rules"* ]]
}

@test "sweep tells a live worker once to run dispatch.sh rules when its board rules changed" {
  garden
  kept 000000000000 "$(hashes | cut -d' ' -f2)"
  sweep
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
  [[ "$(line 1)" == "garden:fix-login <dispatch-notice>The board rules of your prompt changed since your start (rules 000000000000 to "* ]]
  [[ "$(line 1)" == *"Run $HOME/.claude/skills/board-orchestrator/dispatch.sh rules now"* ]]
  [[ "$(line 1)" != *CLAUDE.md* ]]
  [ "$(cat "$STATE/prompts/s1.hash")" = "$(hashes)" ]
  sweep
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
}

@test "sweep tells a live worker to read CLAUDE.md again when only CLAUDE.md changed" {
  garden
  kept "$(hashes | cut -d' ' -f1)" 000000000000
  sweep
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
  [[ "$(line 1)" == "garden:fix-login <dispatch-notice>~/.claude/CLAUDE.md changed since your start (CLAUDE.md 000000000000 to "*"Read it again now.</dispatch-notice>" ]]
}

@test "sweep sends nothing to a worker that is gone" {
  record_worker "$W" garden s1
  kept 000000000000 000000000000
  sweep
  [ ! -s "$OUTBOX" ]
  [ "$(cat "$STATE/prompts/s1.hash")" = "000000000000 000000000000" ]
}

@test "sweep tells a live orchestrator that read an older skill" {
  garden
  mkdir -p "$STATE/skill"
  printf '000000000000 %s\n' "$(hashes | cut -d' ' -f2)" >"$STATE/skill/garden"
  sweep
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
  [[ "$(line 1)" == "garden:orchestrator <rex from=\"dispatch\">The board-orchestrator skill changed since you read it"* ]]
}

@test "sweep keeps the old skill hashes of an orchestrator when the outbox is locked" {
  garden
  mkdir -p "$STATE/skill" "$OUTBOX.lock"
  printf '%s\n' "$$" >"$OUTBOX.lock/pid"
  printf '000000000000 000000000000\n' >"$STATE/skill/garden"
  BOARD_OUTBOX_LOCK_TRIES=1 sweep
  [ "$(cat "$STATE/skill/garden")" = "000000000000 000000000000" ]
}

# old_skill: a copy of the skill with old files, and a sweep that waits 30 minutes after a
# change of the skill, dispatch.sh, term.sh or CLAUDE.md.
old_skill() {
  cp -R "$SKILL_DIR" "$BATS_TEST_TMPDIR/skill"
  find "$BATS_TEST_TMPDIR/skill" "$HOME/.claude/CLAUDE.md" -exec touch -t 202001010000 {} +
  export BOARD_NOTICE_SETTLE=30
}

sweep_old() { run --separate-stderr bash "$BATS_TEST_TMPDIR/skill/dispatch.sh" sweep; }

@test "sweep holds the notices while CLAUDE.md or a skill file changed in the last 30 minutes" {
  garden
  kept 000000000000 000000000000
  mkdir -p "$STATE/skill"
  printf '000000000000 000000000000\n' >"$STATE/skill/garden"
  old_skill
  printf 'new rules\n' >"$HOME/.claude/CLAUDE.md"
  sweep_old
  [ "$status" -eq 0 ]
  [ ! -s "$OUTBOX" ]
  [ "$(cat "$STATE/prompts/s1.hash")" = "000000000000 000000000000" ]
  touch -t 202001010000 "$HOME/.claude/CLAUDE.md"
  printf 'x\n' >>"$BATS_TEST_TMPDIR/skill/view.md"
  sweep_old
  [ ! -s "$OUTBOX" ]
  touch -t 202001010000 "$BATS_TEST_TMPDIR/skill/view.md"
  touch "$BATS_TEST_TMPDIR/skill/term.sh"
  sweep_old
  [ ! -s "$OUTBOX" ]
  touch -t 202001010000 "$BATS_TEST_TMPDIR/skill/term.sh"
  sweep_old
  [ "$(wc -l <"$OUTBOX")" -eq 2 ]
}

@test "rules puts the new rules in place of the old ones in the prompt file and prints them" {
  garden
  kept 000000000000 000000000000
  as_worker
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" rules
  [ "$status" -eq 0 ]
  [[ "$output" == *"When you finish, write your report to $STATE/fix-login-1.md"* ]]
  p=$(cat "$STATE/prompts/s1.md")
  [[ "$p" == "The card."$'\n\n'"When you finish, write your report to "* ]]
  [[ "$p" != *"Old rules."* ]]
  [ "$(cat "$STATE/prompts/s1.rules")" = "$(tail -n +2 <<<"$output")" ]
  [ "$(cat "$STATE/prompts/s1.hash")" = "$(hashes)" ]
}

@test "rules adds the new rules at the end of a prompt file that has no old rules" {
  garden
  kept 000000000000 000000000000
  printf 'The card, edited.\n' >"$STATE/prompts/s1.md"
  as_worker
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" rules
  [ "$status" -eq 0 ]
  p=$(cat "$STATE/prompts/s1.md")
  [[ "$p" == "The card, edited."$'\n\n'"When you finish, write your report to "* ]]
}

@test "rules outside a board worker exits 2" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" rules
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: rules runs only in a board worker in Renux." ]
}

@test "rules of a worker that started before start kept its rules exits 1" {
  garden
  as_worker
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" rules
  [ "$status" -eq 1 ]
  [[ "$stderr" == "dispatch: start kept no rules for this worker"* ]]
}

@test "each worker may run dispatch.sh rules" {
  run bash -c 'source "$1/lib.sh"; rex_ask_rules' _ "$SKILL_DIR"
  [[ "$output" == *"Bash($HOME/.claude/skills/board-orchestrator/dispatch.sh rules)"* ]]
}
