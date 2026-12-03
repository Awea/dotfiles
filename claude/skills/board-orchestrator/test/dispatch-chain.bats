#!/usr/bin/env bats
# chain: the orchestrator runs an ordered list of approved cards, one worker at a time.
# The next card starts when the worker of the current card closes.

bats_require_minimum_version 1.5.0
load helper

O=block:01a1ef15-4833-735e-9530-226d79648a16
W=block:01a1ef2a-0000-7000-8000-000000000001
ME=7c1d2e3f-1111-4222-8333-444455556666

setup() {
  rex_setup
  rex_orchestrator "$O" garden
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$STATE"
  export CLAUDE_CODE_SESSION_ID=$ME
  ME_T="$HOME/.claude/projects/-vault/$ME.jsonl"
  mkdir -p "$(dirname "$ME_T")"
  : >"$ME_T"
  LIST="$BATS_TEST_TMPDIR/list.txt"
  printf '[repo] Fix login\n[repo] Add search\n' >"$LIST"
  DRAFT="$STATE/chain/garden.draft.tsv"
  QUESTION="$STATE/chain/garden.draft.question"
  CHAIN="$STATE/chain/garden.tsv"
}

# ask_q TEXT OPTION...: a question of the garden orchestrator.
ask_q() {
  local f="$BATS_TEST_TMPDIR/q.txt"
  { printf '%s\n\n' "$1"; shift; printf '%s\n' "$@"; } >"$f"
  bash "$SKILL_DIR/dispatch.sh" question garden "$f" >/dev/null
}

# typed TEXT: a prompt that the user typed in the orchestrator, 1 second from now.
typed() {
  jq -cn --arg t "$1" '{type: "user", isSidechain: false,
    message: {role: "user", content: $t}, origin: {kind: "human"}, promptSource: "typed",
    timestamp: ((now + 1) | strftime("%Y-%m-%dT%H:%M:%S.123Z"))}' >>"$ME_T"
}

chain() { run --separate-stderr bash "$SKILL_DIR/dispatch.sh" chain "$@"; }

# midturn TEXT: a prompt that came while the orchestrator worked, 1 second from now. Claude
# Code keeps it as a queued_command attachment, not as a user entry.
midturn() {
  jq -cn --arg t "$1" '((now + 1) | strftime("%Y-%m-%dT%H:%M:%S.123Z")) as $at
    | {type: "attachment", isSidechain: false, timestamp: $at,
       attachment: {type: "queued_command", prompt: $t, commandMode: "prompt",
         origin: {kind: "human"}, timestamp: $at, humanTurn: true}}' >>"$ME_T"
}

# draft_id: the id of the draft of garden, as draft prints it.
draft_id() { cksum <"$DRAFT" | cut -d ' ' -f1; }

# approved_chain [WORDS]: a draft of LIST, the start question of draft, and a pick of the
# user.
approved_chain() {
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" >/dev/null
  bash "$SKILL_DIR/dispatch.sh" question garden "$QUESTION" >/dev/null
  typed "${1:-1}"
}

# chain_lines LINE...: write the chain file of garden by hand.
chain_lines() {
  mkdir -p "$STATE/chain"
  printf '%s\n' "$@" >"$CHAIN"
  printf 'ask\n' >"$STATE/chain/garden.policy"
}

@test "draft copies the list into the state folder and writes the start question" {
  chain draft garden "$LIST"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "draft: $DRAFT — 2 cards, id $(draft_id)." ]
  [ "${lines[1]}" = "question file: $QUESTION" ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(cut -f1 "$DRAFT" | sort -u)" = wait ]
  [ "$(wc -l <"$DRAFT")" -eq 2 ]
  [ "$(cat "$QUESTION")" = "Start the chain of 2 cards, id $(draft_id), one worker at a time?
- [repo] Fix login
- [repo] Add search

start
no" ]
}

@test "the question of draft names each card, and not the draft path" {
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" >/dev/null
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" question garden "$QUESTION"
  [ "$status" -eq 0 ]
  [ "$output" = "I ask: Start the chain of 2 cards, id $(draft_id), one worker at a time?
- [repo] Fix login
- [repo] Add search

1. start
2. no" ]
}

@test "draft refuses a title that is twice" {
  printf '[repo] Fix login\n\n[repo] Fix login\n' >"$LIST"
  chain draft garden "$LIST"
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the title «[repo] Fix login» is twice in $LIST." ]
  [ ! -e "$DRAFT" ]
}

@test "draft refuses when a chain runs" {
  chain_lines $'wait\t[repo] Other\t'
  chain draft garden "$LIST"
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: a chain runs on the board garden. Stop it first." ]
}

@test "draft --wait ADDRESS marks the first card started with the session of that worker" {
  record_worker "$W" garden s-1
  chain draft garden "$LIST" --wait "$W"
  [ "$status" -eq 0 ]
  [ "$(head -n 1 "$DRAFT")" = $'started\t[repo] Fix login\ts-1' ]
  [ "$(sed -n 2p "$DRAFT")" = $'wait\t[repo] Add search\t' ]
  [ "$(sed -n 2p "$QUESTION")" = "- [repo] Fix login (runs now)" ]
  chain draft garden "$LIST" --wait block:01a1ef2a-0000-7000-8000-00000000ffff
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: no worker block:01a1ef2a-0000-7000-8000-00000000ffff on the board garden." ]]
}

@test "set after the user picked start makes the draft the chain" {
  approved_chain
  chain set garden --answer 1
  [ "$status" -eq 0 ]
  [ -f "$CHAIN" ]
  [ ! -e "$DRAFT" ]
  [ "$(cat "$STATE/chain/garden.policy")" = ask ]
  [ "$output" = "Chain: 0 started, 0 skipped, 2 left." ]
}

@test "set takes an answers request that came in the middle of a turn" {
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" >/dev/null
  bash "$SKILL_DIR/dispatch.sh" question garden "$QUESTION" >/dev/null
  midturn '<rex from="0b0a2d00 board-view">answers: «1» 1</rex>'
  chain set garden --answer 1
  [ "$status" -eq 0 ]
  [ -f "$CHAIN" ]
  [ ! -e "$QUESTION" ]
}

@test "set with a pick that has allow keeps the allow policy" {
  approved_chain '1 allow'
  chain set garden --answer 1
  [ "$status" -eq 0 ]
  [ "$(cat "$STATE/chain/garden.policy")" = allow ]
}

@test "set refuses a pick of no, a question that does not name each card or the count, and a second use of the pick" {
  approved_chain 2
  chain set garden --answer 2
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: "* ]]
  [ ! -e "$CHAIN" ]
  ask_q "Start the chain of 2 cards, id $(draft_id), one worker at a time?" start no
  typed 3
  chain set garden --answer 3
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: "* ]]
  ask_q "Start the chain of 2 cards, id $(draft_id), one worker at a time?
- [repo] Fix login" start no
  typed 5
  chain set garden --answer 5
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: question 3 does not name each card of the chain draft"* ]]
  ask_q "Start the chain of 5 cards, id $(draft_id), one worker at a time?
- [repo] Fix login
- [repo] Add search" start no
  typed 7
  chain set garden --answer 7
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: "* ]]
  ask_q "Start the chain of 2 cards, id $(draft_id), now, one worker at a time?
- [repo] Fix login
- [repo] Add search" start no
  typed 9
  chain set garden --answer 9
  [ "$status" -eq 0 ]
  bash "$SKILL_DIR/dispatch.sh" chain stop garden >/dev/null
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" >/dev/null
  chain set garden --answer 9
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: "* ]]
}

@test "set refuses a pick for a draft that changed after the question" {
  approved_chain
  printf '[repo] Drop the tables\n[repo] Wipe the disk\n' >"$LIST"
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" >/dev/null
  chain set garden --answer 1
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: question 1 does not name"* ]]
  [ ! -e "$CHAIN" ]
}

@test "set with no draft is refused" {
  chain set garden --answer 1
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: no chain draft for garden: run chain draft first." ]
}

@test "show prints the status line, and No chain. with no chain" {
  chain show garden
  [ "$status" -eq 0 ]
  [ "$output" = "No chain." ]
  record_worker "$W" garden s-1
  chain_lines $'skipped\t[repo] Gone\t' $'started\t[repo] Fix login\ts-1' $'next\t[repo] Add search\t' $'wait\t[repo] Third\t'
  chain show garden
  [ "$status" -eq 0 ]
  [ "$output" = "Chain: «[repo] Fix login» (00000001) · next «[repo] Add search» · 1 started, 1 skipped, 2 left." ]
}

@test "stop moves the chain away and tells the cards left" {
  chain_lines $'started\t[repo] Fix login\ts-1' $'next\t[repo] Add search\t' $'wait\t[repo] Third\t'
  chain stop garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: stopped: 2 cards left." ]
  [ ! -e "$CHAIN" ]
  [ ! -e "$STATE/chain/garden.policy" ]
  ls "$STATE/chain/" | grep -Eq '^garden\.[0-9]{8}-[0-9]{6}\.stopped\.tsv$'
  chain stop garden
  [ "$status" -eq 0 ]
  [ "$output" = "No chain." ]
}

@test "skip makes the next card skipped" {
  chain_lines $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  chain skip garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: skipped «[repo] Fix login»." ]
  [ "$(head -n 1 "$CHAIN")" = $'skipped\t[repo] Fix login\t' ]
  chain skip garden
  [ "$status" -eq 1 ]
  [ "$stderr" = "dispatch: the chain of garden has no next card." ]
}

# due_stub LINE...: a board-scan.sh whose due prints the Due board tasks section with the
# lines. It keeps its args and the env BOARD_SCAN_CHAIN.
due_stub() {
  local s="$BATS_TEST_TMPDIR/board-scan.sh"
  { printf '== Due board tasks ==\n'; printf '%s\n' "$@"; } >"$BATS_TEST_TMPDIR/due.txt"
  cat >"$s" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$BATS_TEST_TMPDIR/due.args"
printf '%s\n' "${BOARD_SCAN_CHAIN:-}" >"$BATS_TEST_TMPDIR/due.env"
if [ -n "${DUE_FAIL:-}" ]; then echo 'board-scan: no vault' >&2; exit 2; fi
cat "$BATS_TEST_TMPDIR/due.txt"
STUB
  chmod +x "$s"
  export BOARD_SCAN=$s
}

# repo_setup: a repo with a push policy for start, and the prompt file p.md.
repo_setup() {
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
}

start_chain() {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "$1" "$BATS_TEST_TMPDIR/p.md" --chain "${@:2}"
}

@test "next marks the first due card and prints its start line" {
  chain_lines $'wait\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  due_stub '1. 🟡 [repo] Add search — [/r](file:///r)' '2. 🟡 [repo] Fix login — [/r](file:///r)'
  chain next garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: start «[repo] Fix login» — [/r](file:///r)." ]
  [ "$(head -n 1 "$CHAIN")" = $'next\t[repo] Fix login\t' ]
  [ "$(sed -n 2p "$CHAIN")" = $'wait\t[repo] Add search\t' ]
  [ "$(cat "$BATS_TEST_TMPDIR/due.args")" = $'due\ngarden\n[repo] Fix login\n[repo] Add search' ]
}

@test "next skips a card that is not due, with a line for it" {
  chain_lines $'wait\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  due_stub '1. 🟡 [repo] Fix login page — [/r](file:///r)' '2. [repo] Add search — [/r](file:///r) — read'
  chain next garden
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chain: skipped «[repo] Fix login»: not due, done, gone, waits or has a worker." ]
  [ "${lines[1]}" = "chain: start «[repo] Add search» — [/r](file:///r) — read." ]
  [ "$(cut -f1 "$CHAIN" | tr '\n' ' ')" = "skipped next " ]
}

@test "next keeps a backslash, quotes, «» and — of a title" {
  t='[repo] Escape \d in "regex" «x» — y'
  chain_lines "wait"$'\t'"$t"$'\t'
  due_stub "1. $t — [/r](file:///r)"
  chain next garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: start «${t}» — [/r](file:///r)." ]
}

@test "next gives a due line to the longest title it starts with, not to a prefix title" {
  chain_lines $'wait\tDeploy\t' $'wait\tDeploy — staging\t'
  due_stub '1. Deploy — staging — [/r](file:///r)'
  chain next garden
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chain: skipped «Deploy»: not due, done, gone, waits or has a worker." ]
  [ "${lines[1]}" = "chain: start «Deploy — staging» — [/r](file:///r)." ]
}

@test "next twice prints the same start line and marks one card" {
  chain_lines $'wait\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  due_stub '1. 🟡 [repo] Fix login — [/r](file:///r)' '2. 🟡 [repo] Add search — [/r](file:///r)'
  chain next garden
  first=$output
  chain next garden
  [ "$status" -eq 0 ]
  [ "$output" = "$first" ]
  [ "$(cut -f1 "$CHAIN" | tr '\n' ' ')" = "next wait " ]
}

@test "next waits while the started worker has a record, also a resumable one, and after a resume with a new address" {
  record_worker "$W" garden s-1
  chain_lines $'started\t[repo] Fix login\ts-1' $'wait\t[repo] Add search\t'
  due_stub '1. 🟡 [repo] Add search — [/r](file:///r)'
  chain next garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: waits for «[repo] Fix login» (00000001)." ]
  # A resume gives the same session a new address.
  : >"$STATE/workers"
  record_worker block:01a1ef2a-0000-7000-8000-0000000000aa garden s-1
  chain next garden
  [ "$output" = "chain: waits for «[repo] Fix login» (000000aa)." ]
  [ ! -e "$BATS_TEST_TMPDIR/due.args" ]
  [ "$(sed -n 2p "$CHAIN")" = $'wait\t[repo] Add search\t' ]
}

@test "next re-checks a next card and skips it when it is no longer due" {
  chain_lines $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  due_stub '1. 🟡 [repo] Add search — [/r](file:///r)'
  chain next garden
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chain: skipped «[repo] Fix login»: not due, done, gone, waits or has a worker." ]
  [ "${lines[1]}" = "chain: start «[repo] Add search» — [/r](file:///r)." ]
}

@test "next ends the chain when no card is left, and show then prints No chain." {
  chain_lines $'started\t[repo] Fix login\ts-9' $'wait\t[repo] Add search\t'
  due_stub
  chain next garden
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "chain: done: 1 started, 1 skipped." ]
  [ ! -e "$CHAIN" ]
  [ ! -e "$STATE/chain/garden.policy" ]
  ls "$STATE/chain/" | grep -Eq '^garden\.[0-9]{8}-[0-9]{6}\.done\.tsv$'
  chain show garden
  [ "$output" = "No chain." ]
  chain next garden
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "next with a failing due changes nothing and exits 1" {
  chain_lines $'wait\t[repo] Fix login\t'
  due_stub
  export DUE_FAIL=1
  chain next garden
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"board-scan: no vault"* ]]
  [ "$(cat "$CHAIN")" = $'wait\t[repo] Fix login\t' ]
}

@test "next runs due with BOARD_SCAN_CHAIN=off" {
  chain_lines $'wait\t[repo] Fix login\t'
  due_stub '1. [repo] Fix login — [/r](file:///r)'
  chain next garden
  [ "$(cat "$BATS_TEST_TMPDIR/due.env")" = off ]
}

@test "start --chain starts the next card and marks it started with the session" {
  repo_setup
  chain_lines $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  start_chain '[repo] Fix login'
  [ "$status" -eq 0 ]
  session=$(awk -F '\t' 'END { print $5 }' "$STATE/workers")
  [ -n "$session" ]
  [ "$(head -n 1 "$CHAIN")" = "started"$'\t'"[repo] Fix login"$'\t'"$session" ]
}

@test "start --chain for another title is refused" {
  repo_setup
  chain_lines $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  start_chain '[repo] Add search'
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: [repo] Add search is not the next card of the chain of garden." ]
  [ ! -e "$FAKE_DIR/rex/rex-window-new-1.args" ]
  start_chain 'Fix'
  [ "$status" -eq 2 ]
}

@test "start --chain takes the name of rule 5, with no quotes, backticks or \$" {
  repo_setup
  chain_lines "next"$'\t''[repo] Fix "login" `page` for $5 «now» — fast'$'\t'
  start_chain '[repo] Fix login page for 5 «now» — fast'
  [ "$status" -eq 0 ]
  [ "$(cut -f1 "$CHAIN")" = started ]
}

@test "start --chain for a title with no ASCII letter or digit needs the same title" {
  repo_setup
  chain_lines $'next\t日本語のメモ\t'
  start_chain 'Ελληνικά'
  [ "$status" -eq 2 ]
  start_chain '日本語のメモ'
  [ "$status" -eq 0 ]
}

@test "start --chain with --answer is a usage error" {
  repo_setup
  chain_lines $'next\t[repo] Fix login\t'
  start_chain '[repo] Fix login' --answer 1
  [ "$status" -eq 2 ]
  [[ "$stderr" == usage:* ]]
}

@test "a start --chain that fails before the worker keeps the next line" {
  repo_setup
  chain_lines $'next\t[repo] Fix login\t'
  export FAKE_REX_WINDOW_FAIL=1
  start_chain '[repo] Fix login'
  [ "$status" -eq 1 ]
  [ "$(cat "$CHAIN")" = $'next\t[repo] Fix login\t' ]
}

@test "start --chain sets the push policy of the chain approval" {
  repo_setup
  rm -f "$REPO/.claude/settings.local.json"
  chain_lines $'next\t[repo] Fix login\t'
  printf 'allow\n' >"$STATE/chain/garden.policy"
  start_chain '[repo] Fix login'
  [ "$status" -eq 0 ]
  [ "$(bash "$SKILL_DIR/dispatch.sh" policy "$REPO")" = allow ]
}

@test "close of the current chain worker prints the chain line on stderr; close of another worker does not" {
  repo_setup
  chain_lines $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  start_chain '[repo] Fix login'
  w1=${lines[0]}
  run bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Other card" "$BATS_TEST_TMPDIR/p.md"
  w2=${lines[0]}
  rex_status "$w1" idle
  rex_status "$w2" idle
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$w2"
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"chain:"* ]]
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$w1"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"chain: run dispatch.sh chain next garden"* ]]
}

@test "quiet adds the chain status line" {
  chain_lines $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" quiet garden
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Nothing for you." ]
  [ "${lines[1]}" = "Chain: next «[repo] Fix login» · 0 started, 0 skipped, 2 left." ]
}
