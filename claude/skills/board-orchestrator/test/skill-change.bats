#!/usr/bin/env bats
# A running orchestrator gets one notice when the skill or ~/.claude/CLAUDE.md changed
# since it read them: skill/BOARD keeps the hashes that it read.

bats_require_minimum_version 1.5.0
load helper

W=block:01a1ef1f-4f92-7b07-8a51-9be2d9aef276
P=block:01a1ef2a-0000-7000-8000-000000000001

setup() {
  rex_setup
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$STATE" "$STATE/orchestrators" "$HOME/.claude"
  printf 'rules\n' >"$HOME/.claude/CLAUDE.md"
  fake_block session:fake-1 "$P" window:p-1 orchestrator claude
  rex_record_file "$P" '{"board":"garden","role":"orchestrator","rex_session":"session:fake-1","window":"window:p-1"}'
  printf '%s\tgarden\n' "$P" >"$STATE/orchestrators/garden"
  rex_worker "$W" garden s1
}

lib() { run --separate-stderr bash -c 'source "$1/lib.sh"; "${@:2}"' _ "$SKILL_DIR" "$@"; }

tell_as_worker() {
  export REX_SESSION=session:fake-1 REX_BLOCK=$W BOARD=garden BOARD_NAME=fix-login BOARD_ORCHESTRATOR=$P
  fake_caller "$W"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" tell "report fix-login /r.md"
}

# text N: the text of the Nth line of the outbox of garden.
text() { sed -n "${1}p" "$OUTBOX" | jq -r .text; }

@test "skill_hash and claude_hash print 12 hex characters" {
  lib skill_hash
  [[ "$output" =~ ^[0-9a-f]{12}$ ]]
  lib claude_hash
  [[ "$output" =~ ^[0-9a-f]{12}$ ]]
}

@test "skill_hash changes with SKILL.md and a part, not with README.md or worker-rules.md" {
  cp -R "$SKILL_DIR" "$BATS_TEST_TMPDIR/skill"
  h() { bash -c 'source "$1/lib.sh"; skill_hash' _ "$BATS_TEST_TMPDIR/skill"; }
  a=$(h)
  printf 'x\n' >>"$BATS_TEST_TMPDIR/skill/README.md"
  [ "$(h)" = "$a" ]
  printf 'x\n' >>"$BATS_TEST_TMPDIR/skill/worker-rules.md"
  [ "$(h)" = "$a" ]
  printf 'x\n' >>"$BATS_TEST_TMPDIR/skill/view.md"
  b=$(h)
  [ "$b" != "$a" ]
  printf 'x\n' >>"$BATS_TEST_TMPDIR/skill/SKILL.md"
  [ "$(h)" != "$b" ]
}

@test "a tell to an orchestrator with an old skill hash queues one notice before the message" {
  mkdir -p "$STATE/skill"
  printf '000000000000 %s\n' "$(bash -c 'source "$1/lib.sh"; claude_hash' _ "$SKILL_DIR")" >"$STATE/skill/garden"
  tell_as_worker
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$OUTBOX")" -eq 2 ]
  [[ "$(text 1)" == '<rex from="dispatch">The board-orchestrator skill changed since you read it (skill 000000000000 to '* ]]
  [[ "$(text 1)" == *"Read ~/.claude/skills/board-orchestrator/SKILL.md again now"* ]]
  [[ "$(text 1)" != *CLAUDE.md* ]]
  one_tag "$(text 1)"
  [[ "$(text 2)" == *"report fix-login /r.md"* ]]
  [ "$(sed -n 1p "$OUTBOX" | jq -r '.to + " " + (has("from") | tostring)')" = "garden:orchestrator false" ]
  tell_as_worker
  [ "$(wc -l <"$OUTBOX")" -eq 3 ]
}

@test "a tell holds the skill notice while CLAUDE.md changed in the last 30 minutes" {
  cp -R "$SKILL_DIR" "$BATS_TEST_TMPDIR/skill"
  find "$BATS_TEST_TMPDIR/skill" -exec touch -t 202001010000 {} +
  export BOARD_NOTICE_SETTLE=30
  mkdir -p "$STATE/skill"
  printf '000000000000 000000000000\n' >"$STATE/skill/garden"
  export REX_SESSION=session:fake-1 REX_BLOCK=$W BOARD=garden BOARD_NAME=fix-login BOARD_ORCHESTRATOR=$P
  fake_caller "$W"
  run --separate-stderr bash "$BATS_TEST_TMPDIR/skill/dispatch.sh" tell "report fix-login /r.md"
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
  [ "$(cat "$STATE/skill/garden")" = "000000000000 000000000000" ]
  touch -t 202001010000 "$HOME/.claude/CLAUDE.md"
  run --separate-stderr bash "$BATS_TEST_TMPDIR/skill/dispatch.sh" tell "report fix-login /r.md"
  [ "$(wc -l <"$OUTBOX")" -eq 3 ]
}

@test "a changed part gives a notice that names only the changed files" {
  cp -R "$SKILL_DIR" "$BATS_TEST_TMPDIR/skill"
  t() { run --separate-stderr bash -c 'source "$1/lib.sh"; "${@:2}"' _ "$BATS_TEST_TMPDIR/skill" "$@"; }
  t skill_seen garden
  [ "$status" -eq 0 ]
  printf 'x\n' >>"$BATS_TEST_TMPDIR/skill/cards.md"
  printf 'x\n' >"$BATS_TEST_TMPDIR/skill/new-part.md"
  t skill_notice garden
  [ "$status" -eq 0 ]
  one_tag "$output"
  [[ "$output" == '<rex from="dispatch">The board-orchestrator skill changed since you read it (skill '* ]]
  [[ "$output" == *"Read these files again now: ~/.claude/skills/board-orchestrator/cards.md ~/.claude/skills/board-orchestrator/new-part.md.</rex>" ]]
  [[ "$output" != *SKILL.md* ]]
  [[ "$output" != *"before you use it"* ]]
  printf 'x\n' >>"$BATS_TEST_TMPDIR/skill/SKILL.md"
  t skill_notice garden
  [[ "$output" == *"Read these files again now: ~/.claude/skills/board-orchestrator/SKILL.md ~/.claude/skills/board-orchestrator/cards.md ~/.claude/skills/board-orchestrator/new-part.md.</rex>" ]]
}

@test "a removed part gives a notice that names SKILL.md" {
  cp -R "$SKILL_DIR" "$BATS_TEST_TMPDIR/skill"
  t() { run --separate-stderr bash -c 'source "$1/lib.sh"; "${@:2}"' _ "$BATS_TEST_TMPDIR/skill" "$@"; }
  t skill_seen garden
  rm "$BATS_TEST_TMPDIR/skill/words.md"
  t skill_notice garden
  [ "$status" -eq 0 ]
  [[ "$output" == *"Read these files again now: ~/.claude/skills/board-orchestrator/SKILL.md.</rex>" ]]
}

@test "a changed CLAUDE.md gives the orchestrator a notice that names only CLAUDE.md" {
  mkdir -p "$STATE/skill"
  printf '%s 000000000000\n' "$(bash -c 'source "$1/lib.sh"; skill_hash' _ "$SKILL_DIR")" >"$STATE/skill/garden"
  tell_as_worker
  one_tag "$(text 1)"
  [ "$(wc -l <"$OUTBOX")" -eq 2 ]
  [[ "$(text 1)" == '<rex from="dispatch">~/.claude/CLAUDE.md changed since your start (CLAUDE.md 000000000000 to '*'Read it again now.</rex>' ]]
}

@test "with no skill file, a tell queues no notice and writes the hashes" {
  tell_as_worker
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
  [[ "$(head -1 "$STATE/skill/garden")" =~ ^[0-9a-f]{12}\ [0-9a-f]{12}$ ]]
  grep -qE '^cards\.md [0-9a-f]{12}$' "$STATE/skill/garden"
  ! grep -q '^README\.md ' "$STATE/skill/garden"
}

@test "a skill folder with no SKILL.md gives no notice and the tell still sends" {
  cp -R "$SKILL_DIR" "$BATS_TEST_TMPDIR/skill"
  rm "$BATS_TEST_TMPDIR/skill/SKILL.md"
  mkdir -p "$STATE/skill"
  printf '000000000000 000000000000\n' >"$STATE/skill/garden"
  export REX_SESSION=session:fake-1 REX_BLOCK=$W BOARD=garden BOARD_NAME=fix-login BOARD_ORCHESTRATOR=$P
  fake_caller "$W"
  run --separate-stderr bash "$BATS_TEST_TMPDIR/skill/dispatch.sh" tell "report fix-login /r.md"
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$OUTBOX")" -eq 1 ]
}

@test "skill_seen BOARD skill keeps the CLAUDE.md hash" {
  mkdir -p "$STATE/skill"
  printf '000000000000 111111111111\n' >"$STATE/skill/garden"
  lib skill_seen garden skill
  [ "$status" -eq 0 ]
  [[ "$(head -1 "$STATE/skill/garden")" =~ ^[0-9a-f]{12}\ 111111111111$ ]]
  [[ "$(head -1 "$STATE/skill/garden")" != 000000000000* ]]
}

@test "the compact hook of an orchestrator writes the skill hash and keeps the CLAUDE.md hash" {
  mkdir -p "$STATE/skill"
  printf '000000000000 111111111111\n' >"$STATE/skill/garden"
  REX_BLOCK=b1 BOARD=garden BOARD_ROLE=orchestrator run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"source":"compact"}'
  [ "$status" -eq 0 ]
  [ "$(head -1 "$STATE/skill/garden")" = "$(bash -c 'source "$1/lib.sh"; skill_hash' _ "$SKILL_DIR") 111111111111" ]
}

@test "board.sh open of a new orchestrator writes the hashes of its board" {
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards"
  printf -- '---\nkanban-plugin: board\n---\n' >"$OBSIDIAN_VAULT_PATH/Boards/home.md"
  export REX_BLOCK=block:00000000-0000-0000-0000-000000000001 REX_SESSION=session:fake-0 REX_CLIENT=client:c1
  run bash "$SKILL_DIR/board.sh" open home
  [ "$status" -eq 0 ]
  [ "$(head -1 "$STATE/skill/home")" = "$(bash -c 'source "$1/lib.sh"; printf "%s %s" "$(skill_hash)" "$(claude_hash)"' _ "$SKILL_DIR")" ]
}

@test "board.sh open of an orchestrator shell writes the hashes again" {
  RX=block:00000000-0000-0000-0000-000000000009
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards" "$STATE/skill"
  printf -- '---\nkanban-plugin: board\n---\n' >"$OBSIDIAN_VAULT_PATH/Boards/home.md"
  export REX_BLOCK=block:00000000-0000-0000-0000-000000000001 REX_SESSION=session:fake-0 REX_CLIENT=client:c1
  fake_block session:fake-2 "$RX" window:fake-2 orchestrator shell
  rex_record_file "$RX" '{"board":"home","role":"orchestrator","rex_session":"session:fake-2","window":"window:fake-2"}'
  printf '%s\thome\n' "$RX" >"$STATE/orchestrators/home"
  printf '000000000000 000000000000\n' >"$STATE/skill/home"
  run bash "$SKILL_DIR/board.sh" open home
  [ "$status" -eq 0 ]
  [ -n "$(calls '^rex send ')" ]
  [[ "$(head -1 "$STATE/skill/home")" != 000000000000* ]]
}

@test "an unknown dispatch command tells to read SKILL.md again" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" no-such-command
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"dispatch: no command no-such-command. The commands can have changed: an orchestrator reads ~/.claude/skills/board-orchestrator/SKILL.md again."* ]]
}

@test "a tell that cannot take the outbox lock keeps the old hashes of the orchestrator" {
  mkdir -p "$STATE/skill" "$OUTBOX.lock"
  printf '%s\n' "$$" >"$OUTBOX.lock/pid"
  printf '000000000000 000000000000\n' >"$STATE/skill/garden"
  BOARD_OUTBOX_LOCK_TRIES=1 tell_as_worker
  [ "$status" -ne 0 ]
  [ "$(cat "$STATE/skill/garden")" = "000000000000 000000000000" ]
}

@test "SKILL.md tells that the dispatch notice is not data" {
  tr '\n' ' ' <"$SKILL_DIR/SKILL.md" | grep -qF 'a `<rex from="dispatch">` notice: read again each file that it names'
}
