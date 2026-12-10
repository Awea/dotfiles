#!/usr/bin/env bats
# --answer K: the orchestrator acts on option K of one of its questions (dispatch.sh
# question). dispatch.sh finds the pick of K in the prompts that the user typed in the
# orchestrator (its claude transcript), so the auto mode allow rule can rely on it.

bats_require_minimum_version 1.5.0
load helper

O=block:01a1ef15-4833-735e-9530-226d79648a16
ME=7c1d2e3f-1111-4222-8333-444455556666

setup() {
  rex_setup
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" GIT_CONFIG_NOSYSTEM=1
  git config --global user.name test
  git config --global user.email test@example.com
  git config --global init.defaultBranch main
  ORIGIN="$BATS_TEST_TMPDIR/origin.git"
  REPO="$BATS_TEST_TMPDIR/repo"
  git init -q --bare "$ORIGIN"
  git clone -q "$ORIGIN" "$REPO" 2>/dev/null
  git -C "$REPO" commit -q --allow-empty -m first
  git -C "$REPO" push -q origin main
  git -C "$REPO" remote set-head origin main
  repo_with_push_policy "$REPO"
  printf 'Fix the login bug.\n' >"$BATS_TEST_TMPDIR/p.md"
  rex_orchestrator "$O" garden
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  export CLAUDE_CODE_SESSION_ID=$ME
  ME_T="$HOME/.claude/projects/-vault/$ME.jsonl"
  mkdir -p "$(dirname "$ME_T")"
  : >"$ME_T"
}

# ask_q TEXT OPTION...: a question of the garden orchestrator.
ask_q() {
  local f="$BATS_TEST_TMPDIR/q.txt"
  { printf '%s\n\n' "$1"; shift; printf '%s\n' "$@"; } >"$f"
  bash "$SKILL_DIR/dispatch.sh" question garden "$f" >/dev/null
}

# typed TEXT [OFFSET]: a prompt that the user typed in the orchestrator, OFFSET seconds
# from now (default 1).
typed() {
  jq -cn --arg t "$1" --argjson o "${2:-1}" '{type: "user", isSidechain: false,
    message: {role: "user", content: $t}, origin: {kind: "human"}, promptSource: "typed",
    timestamp: ((now + $o) | strftime("%Y-%m-%dT%H:%M:%S.123Z"))}' >>"$ME_T"
}

# midturn TEXT [KIND]: a prompt that came while the orchestrator worked, with the origin
# KIND (default human), 1 second from now. Claude Code keeps it as a queued_command
# attachment, not as a user entry.
midturn() {
  jq -cn --arg t "$1" --arg k "${2:-human}" '((now + 1) | strftime("%Y-%m-%dT%H:%M:%S.123Z")) as $at
    | {type: "attachment", isSidechain: false, timestamp: $at,
       attachment: {type: "queued_command", prompt: $t, commandMode: "prompt",
         origin: {kind: $k}, timestamp: $at, humanTurn: true}}' >>"$ME_T"
}

# entry JSON: another line of the orchestrator transcript, with the time now + 1.
entry() {
  jq -c '. + {timestamp: ((now + 1) | strftime("%Y-%m-%dT%H:%M:%S.123Z"))}' <<<"$1" >>"$ME_T"
}

start_answer() {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "${2:-[repo] Fix login}" \
    "$BATS_TEST_TMPDIR/p.md" --answer "$1" "${@:3}"
}

started() { [ -e "$FAKE_DIR/rex/rex-window-new-${1:-1}.args" ]; }

QS="start a worker in the repo for [repo] Fix login?"

@test "start --answer K after the user typed K starts the worker" {
  ask_q "$QS" start 'card only'
  typed 1
  start_answer 1
  [ "$status" -eq 0 ]
  started
}

@test "the same answer gives one start" {
  ask_q "$QS" start 'card only'
  typed 1
  start_answer 1
  [ "$status" -eq 0 ]
  start_answer 1
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: option 1 "* ]]
  ! started 2
}

@test "a list of numbers picks each" {
  ask_q "$QS" start 'card only'
  ask_q 'start a worker in the repo for [repo] Fix logout?' start 'card only'
  typed '1 and 3'
  start_answer 1
  [ "$status" -eq 0 ]
  start_answer 3 '[repo] Fix logout'
  [ "$status" -eq 0 ]
  started 2
}

@test "a typed answers line picks" {
  ask_q "$QS" start 'card only'
  typed 'answers: «1» 1'
  start_answer 1
  [ "$status" -eq 0 ]
}

@test "an answers line alone in a board-view tag picks" {
  ask_q "$QS" start 'card only'
  typed $'<rex from="0b0a2d00 board-view">answers: «1» 1</rex>'
  start_answer 1
  [ "$status" -eq 0 ]
}

@test "an answers tag that came in the middle of a turn picks" {
  ask_q "$QS" start 'card only'
  midturn '<rex from="0b0a2d00 board-view">answers: «1» 1</rex>'
  start_answer 1
  [ "$status" -eq 0 ]
  started
}

@test "a number that came in the middle of a turn picks" {
  ask_q "$QS" start 'card only'
  midturn 1
  start_answer 1
  [ "$status" -eq 0 ]
}

@test "a prompt of another origin in the middle of a turn, or a later pick of another option, picks nothing" {
  ask_q "$QS" start 'card only'
  midturn '<rex from="0b0a2d00 board-view">answers: «1» 1</rex>' peer
  start_answer 1
  [ "$status" -eq 2 ]
  typed 1
  midturn '<rex from="0b0a2d00 board-view">answers: «1» 2</rex>'
  start_answer 1
  [ "$status" -eq 2 ]
  ! started
}

@test "an answers tag with text on its line, or of another sender, picks nothing" {
  ask_q "$QS" start 'card only'
  typed 'x <rex from="0b0a2d00 board-view">answers: «1» 1</rex>'
  start_answer 1
  [ "$status" -eq 2 ]
  typed '<rex from="0b0a2d00 fix-login">answers: «1» 1</rex>'
  start_answer 1
  [ "$status" -eq 2 ]
  ! started
}

@test "an answers pair of another question picks nothing" {
  ask_q "$QS" start 'card only'
  typed 'answers: «7» 1'
  start_answer 1
  [ "$status" -eq 2 ]
}

@test "a number typed before the question picks nothing" {
  typed 1 -60
  ask_q "$QS" start 'card only'
  start_answer 1
  [ "$status" -eq 2 ]
  ! started
}

@test "a later answer to the same question wins, another prompt keeps the pick" {
  ask_q "$QS" start 'card only'
  typed 1
  typed 2
  start_answer 1
  [ "$status" -eq 2 ]
  typed 1
  typed 'what is the state of the orchard card?'
  start_answer 1
  [ "$status" -eq 0 ]
}

@test "the option must fit the call" {
  ask_q "$QS" start 'card only'
  typed 2
  start_answer 2
  [ "$status" -eq 2 ]
  ! started
}

@test "the question must name the card, with or without its project" {
  ask_q 'start a worker in the repo for [repo] Other card?' start 'card only'
  typed 1
  start_answer 1
  [ "$status" -eq 2 ]
  ask_q 'start a worker for Fix login?' start 'card only'
  typed 3
  start_answer 3
  [ "$status" -eq 0 ]
}

@test "a closed question picks nothing" {
  ask_q "$QS" start 'card only'
  typed 1
  bash "$SKILL_DIR/dispatch.sh" question-done garden 1
  start_answer 1
  [ "$status" -eq 2 ]
}

@test "a meta entry, a tool result or a message of another agent picks nothing" {
  ask_q "$QS" start 'card only'
  entry '{"type":"user","isMeta":true,"message":{"role":"user","content":"1"},"origin":{"kind":"human"}}'
  entry '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"1"}]}}'
  entry '{"type":"user","message":{"role":"user","content":"1"},"origin":{"kind":"peer"}}'
  entry '{"type":"user","isSidechain":true,"message":{"role":"user","content":"1"},"origin":{"kind":"human"}}'
  start_answer 1
  [ "$status" -eq 2 ]
  ! started
}

@test "no session ID or no transcript is a refusal" {
  ask_q "$QS" start 'card only'
  typed 1
  unset CLAUDE_CODE_SESSION_ID
  start_answer 1
  [ "$status" -eq 2 ]
  [[ "$stderr" == *CLAUDE_CODE_SESSION_ID* ]]
  export CLAUDE_CODE_SESSION_ID=00000000-1111-4222-8333-444455556666
  start_answer 1
  [ "$status" -eq 2 ]
  ! started
}

@test "a start with --answer that stops before the worker gives the answer back" {
  ask_q "$QS" start 'card only'
  typed 1
  export FAKE_REX_WINDOW_FAIL=1
  start_answer 1
  [ "$status" -eq 1 ]
  unset FAKE_REX_WINDOW_FAIL
  start_answer 1
  [ "$status" -eq 0 ]
}

@test "--answer with --from, or a bad K, is a usage error" {
  ask_q "$QS" start 'card only'
  typed 1
  for k in 0 x; do
    start_answer "$k"
    [ "$status" -eq 2 ]
    [[ "$stderr" == usage:* ]]
  done
  start_answer 1 '[repo] Fix login' --from 9a1b2c3d-1111-4222-8333-444455556666
  [ "$status" -eq 2 ]
  [[ "$stderr" == usage:* ]]
  ! started
}

# A send of a card of garden to the board work, and the push policy of REPO.
CARD_TITLE='- [ ] 🟢 **[repo] Fix login**'
QSEND='send [repo] Fix login to the board work with start (a worker starts) or save (card only)?'

vault() {
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards"
  for b in garden work; do
    printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n' >"$OBSIDIAN_VAULT_PATH/Boards/$b.md"
  done
  CARD="$BATS_TEST_TMPDIR/card.md"
  printf '%s\n\t%s\n' "${1:-$CARD_TITLE}" 'The login fails.' >"$CARD"
}

send_answer() {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" send work "$1" "$CARD" --answer "$2"
}

queued() { find "$STATE/queue/work" -name '*.json' 2>/dev/null; }

@test "send --answer K sends the card with the instruction of the option" {
  vault
  ask_q "$QSEND" start save
  typed 1
  send_answer start 1
  [ "$status" -eq 0 ]
  [ "$(jq -r .instruction "$(queued)")" = start ]
}

@test "send --answer K with the other instruction is refused" {
  vault
  ask_q "$QSEND" start save
  typed 2
  send_answer start 2
  [ "$status" -eq 2 ]
  [ -z "$(queued)" ]
  send_answer save 2
  [ "$status" -eq 0 ]
}

@test "send --answer K needs the title and the board in the question" {
  vault
  ask_q 'send [repo] Fix login to the board acme with start or save?' start save
  typed 1
  send_answer start 1
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"does not name"* ]]
  [ -z "$(queued)" ]
}

@test "a failed send gives the answer back" {
  vault 'not a card'
  ask_q "$QSEND" start save
  typed 1
  send_answer start 1
  [ "$status" -eq 2 ]
  printf '%s\n' "$CARD_TITLE" >"$CARD"
  send_answer start 1
  [ "$status" -eq 0 ]
}

policy_answer() {
  rm -f "$REPO/.claude/settings.local.json"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" policy-set "$REPO" "$1" --answer "$2"
}

@test "policy-set allow --answer K sets allow" {
  ask_q "what is the push policy of workers in $REPO?" allow ask
  typed 1
  policy_answer allow 1
  [ "$status" -eq 0 ]
  [ "$(bash "$SKILL_DIR/dispatch.sh" policy "$REPO")" = allow ]
}

@test "policy-set allow --answer K for the ask option is refused, and the base name of the repo is enough" {
  ask_q 'what is the push policy of workers in repo?' allow ask
  typed 2
  policy_answer allow 2
  [ "$status" -eq 2 ]
  [ "$(bash "$SKILL_DIR/dispatch.sh" policy "$REPO")" = missing ]
  typed 1
  policy_answer allow 1
  [ "$status" -eq 0 ]
}

@test "policy-set ask needs no answer, and ask with --answer is a usage error" {
  rm -f "$REPO/.claude/settings.local.json"
  run bash "$SKILL_DIR/dispatch.sh" policy-set "$REPO" ask
  [ "$status" -eq 0 ]
  ask_q "what is the push policy of workers in $REPO?" allow ask
  typed 2
  policy_answer ask 2
  [ "$status" -eq 2 ]
  [[ "$stderr" == usage:* ]]
}

# --from SESSION: the mark of an approved: line of report, from a yes in the worker WS.
WS=9a1b2c3d-1111-4222-8333-444455556666

# worker_yes QUESTION ANSWER: the worker WS of garden asked QUESTION, the user answered
# ANSWER, and its report has the new task [repo] Fix login. Runs report.
worker_yes() {
  local t="$HOME/.claude/projects/-w/$WS.jsonl" r="$STATE/w-1.md"
  mkdir -p "$(dirname "$t")"
  jq -cn --arg t "$1" '{type: "assistant", isSidechain: false,
    message: {role: "assistant", content: [{type: "text", text: $t}]}}' >"$t"
  jq -cn --arg t "$2" '{type: "user", isSidechain: false, message: {role: "user", content: $t},
    origin: {kind: "human"}, promptSource: "typed"}' >>"$t"
  printf 'block:w\ttask\tgarden\t%s\t%s\t%s\tw\n' "$r" "$WS" "$REPO" >>"$STATE/workers"
  printf '%s\n' 'RESULT: DONE' '## Result' 'Done.' '' '## Vault changes' \
    '1. New task: [repo] Fix login, project repo, 🟢.' >"$r"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$r"
  [ "$status" -eq 0 ]
}

send_from() {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" send "${3:-work}" "$1" "$CARD" --from "${2:-$WS}"
}

@test "an approved send line names the session of the worker" {
  vault
  worker_yes 'Send [repo] Fix login to the board work with start?' yes
  [[ "$output" == *"approved: send=start from=$WS board=work title=[repo] Fix login"* ]]
}

@test "send --from SESSION sends after an approved: send line, once" {
  vault
  worker_yes 'Send [repo] Fix login to the board work with start?' yes
  send_from start
  [ "$status" -eq 0 ]
  [ "$(jq -r .instruction "$(queued)")" = start ]
  send_from start
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: no approved send"* ]]
}

@test "send --from with another board, another instruction, another title or another session is refused" {
  vault
  worker_yes 'Send [repo] Fix login to the board work with start?' yes
  send_from save
  [ "$status" -eq 2 ]
  send_from start 00000000-1111-4222-8333-444455556666
  [ "$status" -eq 2 ]
  printf '%s\n' '- [ ] 🟢 **[repo] Other card**' >"$CARD"
  send_from start
  [ "$status" -eq 2 ]
  [ -z "$(queued)" ]
  printf '%s\n' "$CARD_TITLE" >"$CARD"
  send_from start
  [ "$status" -eq 0 ]
}

@test "send --from with no approval is refused" {
  vault
  send_from start
  [ "$status" -eq 2 ]
  [ -z "$(queued)" ]
}

policy_from() {
  rm -f "$REPO/.claude/settings.local.json"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" policy-set "$REPO" allow --from "$WS"
}

@test "policy-set allow --from SESSION sets allow after an approved start with allow, and keeps the start" {
  worker_yes "Start a worker in $REPO for [repo] Fix login?" 'yes, allow'
  policy_from
  [ "$status" -eq 0 ]
  [ "$(bash "$SKILL_DIR/dispatch.sh" policy "$REPO")" = allow ]
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" '[repo] Fix login' \
    "$BATS_TEST_TMPDIR/p.md" --from "$WS"
  [ "$status" -eq 0 ]
}

@test "policy-set allow --from SESSION after an approved start with ask is refused" {
  worker_yes "Start a worker in $REPO for [repo] Fix login?" yes
  policy_from
  [ "$status" -eq 2 ]
  [ "$(bash "$SKILL_DIR/dispatch.sh" policy "$REPO")" = missing ]
}

# --queued ID: a card from another board with start, taken by queue-clear.
QID=20261203-120000-abcdef

# queue_card INSTRUCTION [TITLE] [POLICY]: a card in the queue of garden, from work.
queue_card() {
  mkdir -p "$STATE/queue/garden"
  jq -n --arg i "$1" --arg t "- [ ] 🟢 **${2:-[repo] Fix login}**" --arg p "${3:-}" \
    '{id: "x", from: "work", from_address: "block:w", to: "garden", instruction: $i,
      title_line: $t, context_line: "", sent: "2026-12-03T12:00:00Z"}
      + (if $p == "" then {} else {policy: $p} end)' >"$STATE/queue/garden/$QID.json"
  run bash "$SKILL_DIR/dispatch.sh" queue-clear "$QID"
  [ "$status" -eq 0 ]
}

start_queued() {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "${1:-[repo] Fix login}" \
    "$BATS_TEST_TMPDIR/p.md" --queued "$QID"
}

@test "queue-clear of a start card keeps a mark, and start --queued ID starts it once" {
  queue_card start
  start_queued
  [ "$status" -eq 0 ]
  started
  start_queued
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: no queued start"* ]]
}

@test "start --queued with another title or a save card is refused" {
  queue_card start
  start_queued '[repo] Other card'
  [ "$status" -eq 2 ]
  rm -r "$STATE/approved"
  queue_card save
  start_queued
  [ "$status" -eq 2 ]
  ! started
}

@test "start --queued matches a card title with quotes, backticks or \$ by the name with none" {
  queue_card start '[repo] Fix the "login" of `app` for $HOME'
  start_queued '[repo] Fix the login of app for HOME'
  [ "$status" -eq 0 ]
  started
}

@test "a start --queued that stops before the worker gives the mark back" {
  queue_card start
  export FAKE_REX_WINDOW_FAIL=1
  start_queued
  [ "$status" -eq 1 ]
  unset FAKE_REX_WINDOW_FAIL
  start_queued
  [ "$status" -eq 0 ]
}

# The push policy flows from the answer of the user to the start.
policy() { bash "$SKILL_DIR/dispatch.sh" policy "$REPO"; }
no_policy() { rm -f "$REPO/.claude/settings.local.json"; }

@test "start --answer with allow on a repo with no policy sets allow, with no allow ask" {
  no_policy
  ask_q "$QS" start 'card only'
  typed '1 allow'
  start_answer 1
  [ "$status" -eq 0 ]
  [ "$(policy)" = allow ]
  no_policy
  ask_q 'start a worker for [repo] Fix logout?' start 'card only'
  typed 3
  start_answer 3 '[repo] Fix logout'
  [ "$status" -eq 0 ]
  [ "$(policy)" = ask ]
}

@test "start --answer with an allow option sets allow over ask, and no allow keeps allow" {
  bash "$SKILL_DIR/dispatch.sh" policy-set "$REPO" ask
  ask_q "$QS" 'start (allow)' 'card only'
  typed 1
  start_answer 1
  [ "$status" -eq 0 ]
  [ "$(policy)" = allow ]
  ask_q 'start a worker for [repo] Fix logout?' start 'card only'
  typed 3
  start_answer 3 '[repo] Fix logout'
  [ "$status" -eq 0 ]
  [ "$(policy)" = allow ]
}

@test "start --from after a yes with allow sets allow on a repo with no policy" {
  worker_yes "Start a worker in $REPO for [repo] Fix login?" 'yes allow'
  no_policy
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" '[repo] Fix login' \
    "$BATS_TEST_TMPDIR/p.md" --from "$WS"
  [ "$status" -eq 0 ]
  [ "$(policy)" = allow ]
}

@test "a send with allow in the answer gives the policy to the queue, and start --queued uses it" {
  vault
  ask_q "$QSEND" start save
  typed '1 allow'
  send_answer start 1
  [ "$status" -eq 0 ]
  [ "$(jq -r .policy "$(queued)")" = allow ]
  queue_card start '[repo] Fix login' allow
  no_policy
  start_queued
  [ "$status" -eq 0 ]
  [ "$(policy)" = allow ]
}

@test "an approved send with allow in the yes gives the policy to the queue" {
  vault
  worker_yes 'Send [repo] Fix login to the board work with start?' 'yes, allow'
  send_from start
  [ "$status" -eq 0 ]
  [ "$(jq -r .policy "$(queued)")" = allow ]
}

@test "a start with no proof on a repo with no policy still stops" {
  no_policy
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" '[repo] Fix login' "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"no push policy"* ]]
}

@test "a yes to a question that asks no start, or a start option of a send question, starts nothing" {
  ask_q 'apply the vault changes of [repo] Fix login?' yes no
  typed 1
  start_answer 1
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"not a start question"* ]]
  ask_q 'send [repo] Fix login to the board work with start (a worker starts) or save (card only)?' start save
  typed 3
  start_answer 3
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"not a start question"* ]]
  ! started
  ask_q 'start a worker in the repo for [repo] Fix login?' yes 'card only'
  typed 5
  start_answer 5
  [ "$status" -eq 0 ]
}

@test "policy-set allow --answer K for a path that only shares a dot or a part of the name is refused" {
  ask_q "what is the push policy of workers in $REPO?" allow ask
  typed 1
  mkdir -p "$BATS_TEST_TMPDIR/other" "$BATS_TEST_TMPDIR/rep"
  for d in "$BATS_TEST_TMPDIR/other/." "$BATS_TEST_TMPDIR/rep"; do
    run --separate-stderr bash "$SKILL_DIR/dispatch.sh" policy-set "$d" allow --answer 1
    [ "$status" -eq 2 ]
    [[ "$stderr" == *"does not name"* ]]
  done
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" policy-set "$REPO/." allow --answer 1
  [ "$status" -eq 0 ]
}

@test "an answers line picks for a question number of 4 digits" {
  ask_q "$QS" start 'card only'
  q="$STATE/questions-garden.jsonl"
  jq -c '.n = 1234' "$q" >"$q.new" && mv "$q.new" "$q"
  typed 'answers: «1234» 1'
  start_answer 1
  [ "$status" -eq 0 ]
}
