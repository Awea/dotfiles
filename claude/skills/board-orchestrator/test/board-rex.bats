#!/usr/bin/env bats
# board.sh in Renux: open, stop, running, and the guard between the two backends.

bats_require_minimum_version 1.5.0
load helper

O=block:00000000-0000-0000-0000-000000000009

setup() {
  rex_setup
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards"
  for b in home "my board"; do
    printf -- '---\nkanban-plugin: board\n---\n' >"$OBSIDIAN_VAULT_PATH/Boards/$b.md"
  done
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$STATE" "$STATE/orchestrators"
  # The caller is the popup of a Renux client.
  export REX_BLOCK=block:00000000-0000-0000-0000-000000000001 REX_SESSION=session:fake-0 REX_CLIENT=client:c1
}

board() { run bash "$SKILL_DIR/board.sh" "$@"; }

# rex_args CMD [N]: the arguments of the Nth saved call, one for each element of RUN_ARGS.
rex_args() { mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-$1-${2:-1}.args"; }

line_of() { grep -n -E -m 1 -- "$1" "$FAKE_LOG" | cut -d: -f1; }

# record_orchestrator BOARD ADDR: the orchestrator record of BOARD.
record_orchestrator() { printf '%s\t%s\n' "$2" "$1" >"$STATE/orchestrators/$(tr '[:upper:] ' '[:lower:]-' <<<"$1")"; }

# rex_orch BOARD [claude|shell]: a live Renux orchestrator block $O, with its record.
rex_orch() {
  fake_block session:fake-1 "$O" window:fake-1 orchestrator "${2:-claude}"
  rex_record_file "$O" "$(jq -cn --arg b "$1" \
    '{board:$b, role:"orchestrator", rex_session:"session:fake-1", window:"window:fake-1"}')"
  record_orchestrator "$1" "$O"
}

@test "open on Rex makes the session first, then types claude" {
  board open "my board"
  [ "$status" -eq 0 ]
  [ -n "$(calls '^rex new my board orchestrator --window orchestrator')" ]
  [ "$(line_of '^rex new ')" -lt "$(line_of '^rex send ')" ]
  [ -n "$(calls '^rex -C client:c1 do session.select')" ]
  [ "$(line_of 'do session.select')" -lt "$(line_of '^rex send ')" ]
  rex_args send
  [ "${RUN_ARGS[4]}" = 'BOARD=my\ board BOARD_ROLE=orchestrator claude --model claude-sonnet-5-5 --effort high --autocompact 200k -n my-board-orchestrator --settings '\''{"env":{"BOARD":"my board","BOARD_ROLE":"orchestrator"}}'\'' -- /board-orchestrator\ my\ board' ]
  [ "$(cut -f1 "$STATE/orchestrators/my-board")" = "block:00000000-0000-0000-0000-000000000001" ]
  [ "$(cut -f2 "$STATE/orchestrators/my-board")" = "my board" ]
}

@test "open on Rex shows a live orchestrator and types nothing" {
  rex_orch home claude
  board open home
  [ "$status" -eq 0 ]
  [ -n "$(calls '^rex -C client:c1 do session.select')" ]
  [ -z "$(calls '^rex new ')" ]
  [ -z "$(calls '^rex send ')" ]
}

@test "open on Rex types claude in a shell after a restart" {
  rex_orch home shell
  board open home
  [ "$status" -eq 0 ]
  [ -z "$(calls '^rex new ')" ]
  rex_args send
  [ "${RUN_ARGS[3]}" = "$O" ]
  [[ "${RUN_ARGS[4]}" == "BOARD=home BOARD_ROLE=orchestrator claude --model claude-sonnet-5-5 --effort high"* ]]
  [[ "$(jq -r .typed "$STATE/rex/$O.json")" =~ ^[0-9]+\ [0-9]+$ ]]
}

@test "open on Rex gives the orchestrator its board values in the settings env" {
  # A claude that Rex resumes gets the env of a new terminal, not the BOARD=... prefix.
  rex_orch home shell
  board open home
  [ "$status" -eq 0 ]
  rex_args send
  eval "words=(${RUN_ARGS[4]})"
  RUN_ARGS=("${words[@]}")
  [ "$(arg_after --settings | jq -c .env)" = '{"BOARD":"home","BOARD_ROLE":"orchestrator"}' ]
  [ "${RUN_ARGS[-1]}" = "/board-orchestrator home" ]
}

@test "open on Rex starts again when the old session is gone" {
  record_orchestrator home "$O"
  rex_record_file "$O" '{"board":"home","role":"orchestrator","rex_session":"session:fake-1","window":"window:fake-1"}'
  board open home
  [ "$status" -eq 0 ]
  [ -n "$(calls '^rex new home orchestrator')" ]
}

@test "stop on Rex kills the session and keeps the worker records" {
  rex_orch home claude
  rex_worker block:00000000-0000-0000-0000-000000000008 home s1
  board stop home
  [ "$status" -eq 0 ]
  [ -n "$(calls '^rex kill session:fake-1')" ]
  [ ! -f "$STATE/orchestrators/home" ]
  [ ! -f "$STATE/rex/$O.json" ]
  [ -s "$STATE/workers" ]
}

@test "stop on Rex with no orchestrator exits 1" {
  board stop home
  [ "$status" -eq 1 ]
  [[ "$output" == *"no orchestrator"* ]]
}

@test "stop on Rex removes the records before the kill ends the popup" {
  rex_orch home claude
  # ctrl+b X in the board session: the kill closes the popup, and board.sh gets SIGHUP.
  export FAKE_REX_KILL_HUP=1
  board stop home
  [ -n "$(calls '^rex kill session:fake-1')" ]
  [ ! -f "$STATE/orchestrators/home" ]
  [ ! -f "$STATE/rex/$O.json" ]
}

@test "stop on Rex keeps the records when the kill fails" {
  rex_orch home claude
  export FAKE_REX_KILL_FAIL=1
  board stop home
  [ "$status" -eq 1 ]
  [[ "$output" == *"Renux did not close the session"* ]]
  [ -f "$STATE/orchestrators/home" ]
  [ "$(jq -r .role "$STATE/rex/$O.json")" = orchestrator ]
  # The next open shows the same orchestrator: it starts no second one.
  : >"$FAKE_LOG"
  board open home
  [ "$status" -eq 0 ]
  [ -z "$(calls '^rex new ')" ]
}

# exit_on_send: a rex whose send of /exit turns the claude of $O into a shell.
exit_on_send() {
  cat >"$BATS_TEST_TMPDIR/rex-exit" <<EOS
#!/usr/bin/env bash
"$SKILL_DIR/test/fake-rex" "\$@" || exit
a=("\$@"); [ "\${a[0]:-}" != --autostart=false ] || a=("\${a[@]:1}")
if [ "\${a[0]:-}" = send ] && [ "\${a[-1]}" = /exit ]; then
  cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-$O.json"
fi
EOS
  chmod +x "$BATS_TEST_TMPDIR/rex-exit"
  export REX_BIN="$BATS_TEST_TMPDIR/rex-exit"
}

@test "fresh on Rex shows the orchestrator, exits its idle claude, then types a new claude" {
  rex_orch home claude
  rex_status "$O" idle
  screen "$PROMPT"
  exit_on_send
  board fresh home
  [ "$status" -eq 0 ]
  [ -z "$(calls '^rex new ')" ]
  [ -z "$(calls '^rex kill ')" ]
  [ "$(line_of 'do session.select')" -lt "$(line_of '^rex send ')" ]
  rex_args send 1
  [ "${RUN_ARGS[3]}" = "$O" ]
  [ "${RUN_ARGS[4]}" = /exit ]
  rex_args send 2
  [ "${RUN_ARGS[3]}" = "$O" ]
  [[ "${RUN_ARGS[4]}" == "BOARD=home BOARD_ROLE=orchestrator claude "*" -- /board-orchestrator\ home" ]]
}

@test "fresh on Rex types a new claude also when the old one started a short time ago" {
  rex_orch home claude
  rex_status "$O" idle
  rex_record_file "$O" "$(jq -cn --arg t "$(jq -r .child.pid "$SKILL_DIR/test/fixtures/rex/process-shell.json") $(date +%s)" \
    '{board:"home", role:"orchestrator", rex_session:"session:fake-1", window:"window:fake-1", typed:$t}')"
  screen "$PROMPT"
  exit_on_send
  board fresh home
  [ "$status" -eq 0 ]
  rex_args send 2
  [[ "${RUN_ARGS[4]}" == "BOARD=home BOARD_ROLE=orchestrator claude "* ]]
}

@test "fresh on Rex starts claude in a shell pane, as open does" {
  rex_orch home shell
  board fresh home
  [ "$status" -eq 0 ]
  rex_args send 1
  [[ "${RUN_ARGS[4]}" == "BOARD=home BOARD_ROLE=orchestrator claude "* ]]
  [ -z "$(calls '^rex send .* /exit$')" ]
}

@test "fresh on Rex refuses an orchestrator in a turn and sends nothing" {
  rex_orch home claude
  rex_status "$O" working
  board fresh home
  [ "$status" -eq 1 ]
  [[ "$output" == *"the orchestrator of home works"* ]]
  [ -z "$(calls '^rex send ')" ]
}

@test "fresh on Rex refuses an orchestrator that waits for an answer, and sends no Enter" {
  rex_orch home claude
  rex_status "$O" blocked "Allow Bash?"
  screen "$PROMPT"
  board fresh home
  [ "$status" -eq 1 ]
  [[ "$output" == *"waits for an answer"* ]]
  [ -z "$(calls '^rex send ')" ]
}

@test "fresh on Rex refuses an orchestrator that shows no input box" {
  rex_orch home claude
  rex_status "$O" idle
  board fresh home
  [ "$status" -eq 1 ]
  [[ "$output" == *"shows no input box"* ]]
  [ -z "$(calls '^rex send ')" ]
}

@test "fresh on Rex refuses an orchestrator with text in its input box" {
  rex_orch home claude
  rex_status "$O" idle
  screen "${PROMPT}half a question"
  board fresh home
  [ "$status" -eq 1 ]
  [[ "$output" == *"text in the input box"* ]]
  [ -z "$(calls '^rex send ')" ]
}

@test "fresh on Rex fails and types no claude when the old claude does not exit" {
  rex_orch home claude
  rex_status "$O" done
  screen "$PROMPT"
  export BOARD_EXIT_SECONDS=1
  board fresh home
  [ "$status" -eq 1 ]
  [[ "$output" == *"claude did not exit in $O"* ]]
  [ "$(calls '^rex send ' | wc -l)" -eq 1 ]
}

@test "fresh on Rex with no orchestrator exits 1" {
  board fresh home
  [ "$status" -eq 1 ]
  [[ "$output" == *"no orchestrator"* ]]
}

@test "open on Rex names rex when typing claude fails" {
  rex_orch home shell
  cat >"$BATS_TEST_TMPDIR/rex-no-send" <<EOS
#!/usr/bin/env bash
a=("\$@"); [ "\${a[0]:-}" != --autostart=false ] || a=("\${a[@]:1}")
[ "\${a[0]:-}" != send ] || exit 1
exec "$SKILL_DIR/test/fake-rex" "\$@"
EOS
  chmod +x "$BATS_TEST_TMPDIR/rex-no-send"
  export REX_BIN="$BATS_TEST_TMPDIR/rex-no-send"
  board open home
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex did not start claude in $O"* ]]
}

@test "open on Rex names Renux when the session does not open" {
  cat >"$BATS_TEST_TMPDIR/rex-no-new" <<EOS
#!/usr/bin/env bash
a=("\$@"); [ "\${a[0]:-}" != --autostart=false ] || a=("\${a[@]:1}")
[ "\${a[0]:-}" != new ] || exit 1
exec "$SKILL_DIR/test/fake-rex" "\$@"
EOS
  chmod +x "$BATS_TEST_TMPDIR/rex-no-new"
  export REX_BIN="$BATS_TEST_TMPDIR/rex-no-new"
  board open home
  [ "$status" -eq 1 ]
  [[ "$output" == *"Renux did not open the session"* ]]
}

@test "open and stop fail fast when Rex does not answer" {
  export FAKE_REX_FAIL=1
  for cmd in open stop; do
    : >"$FAKE_LOG"
    start=$(date +%s)
    board "$cmd" home
    [ "$status" -eq 1 ]
    [ $(($(date +%s) - start)) -le 1 ]
    [ "${#lines[@]}" -eq 1 ]
    [[ "$output" == *"rex does not answer"* ]]
    [ -z "$(grep -E '^rex (new|kill)' "$FAKE_LOG")" ]
  done
}

