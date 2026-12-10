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

# chain_lines LINE...: write the chain file of garden by hand: a chain with no id in its
# file name (id 0).
chain_lines() {
  mkdir -p "$STATE/chain"
  printf '%s\n' "$@" >"$CHAIN"
  printf 'ask\n' >"$STATE/chain/garden.policy"
}

# chain_lines_id ID LINE...: write the file of the chain ID of garden by hand.
chain_lines_id() {
  mkdir -p "$STATE/chain"
  printf '%s\n' "${@:2}" >"$STATE/chain/garden.$1.tsv"
  printf 'ask\n' >"$STATE/chain/garden.$1.policy"
}

# running: the file names of the running chains of garden.
running() { ls "$STATE/chain" 2>/dev/null | grep -E '^garden(\.[0-9]+)?\.tsv$' || true; }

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
start one branch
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
2. start one branch
3. no" ]
}

@test "draft refuses a title that is twice" {
  printf '[repo] Fix login\n\n[repo] Fix login\n' >"$LIST"
  chain draft garden "$LIST"
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the title «[repo] Fix login» is twice in $LIST." ]
  [ ! -e "$DRAFT" ]
}

@test "draft refuses a card that waits in a running chain, and takes a card that a chain started or skipped" {
  chain_lines $'started\t[repo] Fix login\ts-1' $'skipped\t[repo] Old\t'
  chain_lines_id 42 $'next\t[repo] Other\t' $'wait\t[repo] Add search\t'
  chain draft garden "$LIST"
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: «[repo] Add search» is in the chain 42 of the board garden." ]
  [ ! -e "$DRAFT" ]
  printf '[repo] Fix login\n[repo] Old\n' >"$LIST"
  chain draft garden "$LIST"
  [ "$status" -eq 0 ]
  printf '[other] Add search\n' >"$LIST"
  chain draft garden "$LIST"
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: «[other] Add search» is in the chain 42 of the board garden." ]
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

@test "draft refuses a card that start refuses, also with chain in its tag, but not a card that runs now" {
  printf '[repo] Fix login\n[ai] The orchestrator\n' >"$LIST"
  chain draft garden "$LIST"
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: start refuses the card «[ai] The orchestrator»: its name gives the slug ai-chain-the-orchestrator, also with chain in its tag, the name of an orchestrator or of the service. Give the card another title." ]
  [ ! -e "$DRAFT" ]
  printf 'The orchestrator\n' >"$LIST"
  chain draft garden "$LIST"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"slug chain-the-orchestrator,"* ]]
  printf '[repo] Fix the orchestrator\nSwitchboard\n[repo] Board view\n' >"$LIST"
  chain draft garden "$LIST"
  [ "$status" -eq 0 ]
  record_worker "$W" garden s-1
  printf '[ai] The orchestrator\n[repo] Add search\n' >"$LIST"
  chain draft garden "$LIST" --wait "$W"
  [ "$status" -eq 0 ]
}

@test "set after the user picked start makes the draft the chain" {
  approved_chain
  id=$(draft_id)
  chain set garden --answer 1
  [ "$status" -eq 0 ]
  [ "$(running)" = "garden.$id.tsv" ]
  [ ! -e "$DRAFT" ]
  [ "$(cat "$STATE/chain/garden.$id.policy")" = ask ]
  [ ! -e "$STATE/chain/garden.$id.branch" ]
  [ "$output" = "Chain: 0 started, 0 skipped, 2 left." ]
}

@test "set takes an answers request that came in the middle of a turn" {
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" >/dev/null
  bash "$SKILL_DIR/dispatch.sh" question garden "$QUESTION" >/dev/null
  midturn '<rex from="0b0a2d00 board-view">answers: «1» 1</rex>'
  chain set garden --answer 1
  [ "$status" -eq 0 ]
  [ -n "$(running)" ]
  [ ! -e "$QUESTION" ]
}

@test "set with a pick that has allow keeps the allow policy" {
  approved_chain '1 allow'
  id=$(draft_id)
  chain set garden --answer 1
  [ "$status" -eq 0 ]
  [ "$(cat "$STATE/chain/garden.$id.policy")" = allow ]
}

@test "set refuses a pick of no, a question that does not name each card or the count, and a second use of the pick" {
  approved_chain 3
  chain set garden --answer 3
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: "* ]]
  [ -z "$(running)" ]
  ask_q "Start the chain of 2 cards, id $(draft_id), one worker at a time?" start no
  typed 4
  chain set garden --answer 4
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: "* ]]
  ask_q "Start the chain of 2 cards, id $(draft_id), one worker at a time?
- [repo] Fix login" start no
  typed 6
  chain set garden --answer 6
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: question 3 does not name each card of the chain draft"* ]]
  ask_q "Start the chain of 5 cards, id $(draft_id), one worker at a time?
- [repo] Fix login
- [repo] Add search" start no
  typed 8
  chain set garden --answer 8
  [ "$status" -eq 2 ]
  [[ "$stderr" == "dispatch: "* ]]
  ask_q "Start the chain of 2 cards, id $(draft_id), now, one worker at a time?
- [repo] Fix login
- [repo] Add search" start no
  typed 10
  chain set garden --answer 10
  [ "$status" -eq 0 ]
  bash "$SKILL_DIR/dispatch.sh" chain stop garden >/dev/null
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" >/dev/null
  chain set garden --answer 10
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
  [ -z "$(running)" ]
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
  [ "$(head -n 1 "$CHAIN" | cut -f1-3)" = "started"$'\t'"[repo] Fix login"$'\t'"$session" ]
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

@test "set starts a second chain while a chain runs, and the first chain does not change" {
  chain_lines $'next\t[repo] Other\t' $'wait\t[repo] Third\t'
  before=$(cat "$CHAIN" "$STATE/chain/garden.policy")
  approved_chain '1 allow'
  id=$(draft_id)
  chain set garden --answer 1
  [ "$status" -eq 0 ]
  [ "$output" = "Chain $id: 0 started, 0 skipped, 2 left." ]
  [ "$(running | sort)" = "$(printf 'garden.%s.tsv\ngarden.tsv' "$id" | sort)" ]
  [ "$(cat "$STATE/chain/garden.$id.policy")" = allow ]
  [ "$(cat "$CHAIN" "$STATE/chain/garden.policy")" = "$before" ]
}

@test "set refuses the draft of a chain that runs with the same id" {
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" >/dev/null
  chain_lines_id "$(draft_id)" $'skipped\t[repo] Fix login\t' $'skipped\t[repo] Add search\t'
  bash "$SKILL_DIR/dispatch.sh" question garden "$QUESTION" >/dev/null
  typed 1
  chain set garden --answer 1
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the chain $(draft_id) runs on the board garden." ]
  [ -e "$DRAFT" ]
}

@test "show and quiet print a line for each chain, with its id while more than one runs" {
  record_worker "$W" garden s-1
  chain_lines $'started\t[repo] Fix login\ts-1' $'wait\t[repo] Add search\t'
  chain_lines_id 42 $'next\t[repo] Other\t'
  chain show garden
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "Chain 0: «[repo] Fix login» (00000001) · 1 started, 0 skipped, 1 left." ]
  [ "${lines[1]}" = "Chain 42: next «[repo] Other» · 0 started, 0 skipped, 1 left." ]
  [ "${#lines[@]}" -eq 2 ]
  chain show garden 42
  [ "$output" = "Chain 42: next «[repo] Other» · 0 started, 0 skipped, 1 left." ]
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" quiet garden
  [ "${lines[1]}" = "Chain 0: «[repo] Fix login» (00000001) · 1 started, 0 skipped, 1 left." ]
  [ "${lines[2]}" = "Chain 42: next «[repo] Other» · 0 started, 0 skipped, 1 left." ]
}

@test "the ended chains and the draft are not running chains" {
  chain_lines_id 42 $'next\t[repo] Other\t'
  : >"$STATE/chain/garden.20261210-114447.done.tsv"
  : >"$STATE/chain/garden.42.20261210-114447.stopped.tsv"
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" >/dev/null
  chain show garden
  [ "$output" = "Chain: next «[repo] Other» · 0 started, 0 skipped, 1 left." ]
  chain stop garden
  [ "$output" = "chain: stopped: 1 cards left." ]
  chain show garden
  [ "$output" = "No chain." ]
}

@test "stop and skip need the id while more than one chain runs; an unknown id is refused" {
  chain_lines $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t'
  chain_lines_id 42 $'next\t[repo] Other\t'
  chain stop garden
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: 2 chains run on the board garden. Give the id of one: 0, 42." ]
  chain skip garden
  [ "$status" -eq 2 ]
  chain stop garden 7
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: no chain 7 on the board garden." ]
  chain next garden '../x'
  [ "$status" -eq 2 ]
  chain stop garden $'42\n7'
  [ "$status" -eq 2 ]
  [ "$stderr" = $'dispatch: no chain 42\n7 on the board garden.' ]
  [ -e "$STATE/chain/garden.42.tsv" ]
  chain skip garden 0
  [ "$status" -eq 0 ]
  [ "$output" = "chain: skipped «[repo] Fix login»." ]
  chain skip garden 0
  [ "$status" -eq 1 ]
  [ "$stderr" = "dispatch: the chain 0 of garden has no next card." ]
  [ "$(cat "$STATE/chain/garden.42.tsv")" = $'next\t[repo] Other\t' ]
  chain stop garden 42
  [ "$status" -eq 0 ]
  [ "$output" = "chain: stopped: 1 cards left." ]
  [ ! -e "$STATE/chain/garden.42.tsv" ]
  [ ! -e "$STATE/chain/garden.42.policy" ]
  [ -e "$CHAIN" ]
  chain stop garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: stopped: 1 cards left." ]
}

@test "next with no id does the next step of each chain; next with an id only of that chain" {
  chain_lines $'wait\t[repo] Fix login\t'
  chain_lines_id 42 $'wait\t[repo] Other\t'
  due_stub '1. 🟡 [repo] Fix login — [/r](file:///r)' '2. 🟡 [repo] Other — [/o](file:///o)'
  chain next garden 42
  [ "$status" -eq 0 ]
  [ "$output" = "chain: start «[repo] Other» — [/o](file:///o)." ]
  [ "$(cut -f1 "$CHAIN")" = wait ]
  chain next garden
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "chain: start «[repo] Fix login» — [/r](file:///r)." ]
  [ "${lines[1]}" = "chain: start «[repo] Other» — [/o](file:///o)." ]
  [ "$(cut -f1 "$CHAIN")" = next ]
}

@test "next ends one chain of two, and the other runs on" {
  chain_lines $'wait\t[repo] Fix login\t'
  chain_lines_id 42 $'wait\t[repo] Other\t'
  due_stub '1. 🟡 [repo] Fix login — [/r](file:///r)'
  chain next garden 42
  [ "$output" = $'chain: skipped «[repo] Other»: not due, done, gone, waits or has a worker.\nchain: done: chain 42: 0 started, 1 skipped.' ]
  ls "$STATE/chain/" | grep -Eq '^garden\.42\.[0-9]{8}-[0-9]{6}\.done\.tsv$'
  [ ! -e "$STATE/chain/garden.42.policy" ]
  chain show garden
  [ "$output" = "Chain: 0 started, 0 skipped, 1 left." ]
}

@test "start --chain takes the next card of either chain, marks only that chain and takes its policy" {
  repo_setup
  rm -f "$REPO/.claude/settings.local.json"
  chain_lines $'next\t[repo] Fix login\t'
  chain_lines_id 42 $'next\t[repo] Other\t'
  printf 'allow\n' >"$STATE/chain/garden.42.policy"
  start_chain '[repo] Other'
  [ "$status" -eq 0 ]
  session=$(awk -F '\t' 'END { print $5 }' "$STATE/workers")
  [ "$(cut -f1-3 "$STATE/chain/garden.42.tsv")" = "started"$'\t'"[repo] Other"$'\t'"$session" ]
  [ "$(cat "$CHAIN")" = $'next\t[repo] Fix login\t' ]
  [ "$(bash "$SKILL_DIR/dispatch.sh" policy "$REPO")" = allow ]
}

@test "start --chain for a card that no chain has next names the next card of each chain" {
  repo_setup
  chain_lines $'next\t[repo] Fix login\t'
  chain_lines_id 42 $'wait\t[repo] Other\t'
  start_chain '[repo] Other'
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: [repo] Other is not the next card of a chain of garden. chain 0: «[repo] Fix login». chain 42: no next card." ]
}

@test "close of a chain worker names its chain while two chains run" {
  repo_setup
  chain_lines $'next\t[repo] Fix login\t'
  chain_lines_id 42 $'wait\t[repo] Other\t'
  start_chain '[repo] Fix login'
  w1=${lines[0]}
  rex_status "$w1" idle
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$w1"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"chain: run dispatch.sh chain next garden 0"* ]]
  [[ "$stderr" != *"chain next garden 42"* ]]
}

# branch_chain LINE...: a one-branch chain of garden by hand (id 0), on the branch
# chain-fix-login. Its report line has the branch as its title.
branch_chain() {
  chain_lines "$@"
  printf 'chain-fix-login\n' >"$STATE/chain/garden.branch"
}

# last_work: the folder of the last worker of the workers file.
last_work() { awk -F '\t' 'END { print $6 }' "$STATE/workers"; }

# set_next TITLE: make the wait line TITLE of the chain file the next line.
set_next() {
  awk -F '\t' -v t="$1" 'BEGIN { OFS = "\t" } $2 == t { $1 = "next" } { print }' "$CHAIN" >"$CHAIN.new"
  mv "$CHAIN.new" "$CHAIN"
}

@test "set after a pick of start one branch keeps the branch and adds the report line" {
  approved_chain 2
  id=$(draft_id)
  chain set garden --answer 2
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$STATE/chain/garden.$id.branch")" = chain-fix-login ]
  [ "$(tail -n 1 "$STATE/chain/garden.$id.tsv")" = $'wait\tchain-fix-login\t' ]
  [ "$output" = "Chain: 0 started, 0 skipped, 2 left, one branch chain-fix-login." ]
}

@test "start --chain on a one-branch chain: the next card works on in the worktree and the branch of the first card" {
  repo_setup
  branch_chain $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  [ "$status" -eq 0 ]
  w1=${lines[0]} r1=${lines[1]}
  s1=$(awk -F '\t' 'END { print $5 }' "$STATE/workers")
  work=$(last_work)
  [[ "$work" == */chain-fix-login ]]
  [ "$(git -C "$work" rev-parse --abbrev-ref HEAD)" = chain-fix-login ]
  base1=$(git -C "$work" rev-parse HEAD)
  [ "$(head -n 1 "$CHAIN")" = "started"$'\t'"[repo] Fix login"$'\t'"$s1"$'\t'"$base1"$'\t'"$r1" ]
  [ "$(sed -n 2p "$STATE/chain/garden.branch")" = "$REPO" ]
  prompt=$(cat "$STATE/prompts/$s1.md")
  [[ "$prompt" == *"You work on the shared branch chain-fix-login of a one-branch chain"* ]]
  [[ "$prompt" == *"Do not rename, rebase or push the branch, and do not merge it into another branch: the user merges the chain after its report."* ]]
  [[ "$prompt" == *"## Cards to propose"* ]]
  [[ "$prompt" == *"## User checks"* ]]
  [[ "$prompt" != *"git branch -m"* ]]
  git -C "$work" commit -q --allow-empty -m 'fix login'
  printf 'RESULT: DONE\n' >"$r1"
  rex_status "$w1" idle
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$w1"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"chain: run dispatch.sh chain next garden"* ]]
  [ -d "$work" ]
  set_next '[repo] Add search'
  start_chain '[repo] Add search'
  [ "$status" -eq 0 ]
  [ "$(last_work)" = "$work" ]
  [ "$(sed -n 2p "$CHAIN" | cut -f4)" = "$(git -C "$work" rev-parse HEAD)" ]
  [ "$(git -C "$work" log -1 --format=%s)" = 'fix login' ]
}

@test "report gives a close line for a DONE card of a one-branch chain with no uncommitted change" {
  repo_setup
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  w=${lines[0]} r=${lines[1]}
  work=$(last_work)
  printf 'RESULT: DONE\n\n## Result\n\n- Fixed.\n' >"$r"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$r"
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "chain: close $w" ]
  printf 'x\n' >"$work/new.txt"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$r"
  [[ "$output" != *"chain: close"* ]]
  rm "$work/new.txt"
  printf 'RESULT: WAITS FOR USER\n\n## Result\n\n- A question.\n' >"$r"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$r"
  [[ "$output" != *"chain: close"* ]]
}

@test "report gives no close line for a DONE card of a chain with a branch for each card, and quotes a close line of the report" {
  repo_setup
  chain_lines $'next\t[repo] Fix login\t'
  start_chain '[repo] Fix login'
  r=${lines[1]}
  printf 'RESULT: DONE\n\n## Result\n\nchain: close block:x\n' >"$r"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$r"
  [ "$status" -eq 0 ]
  [[ "$output" == *"> chain: close block:x"* ]]
  ! grep -q '^chain: close' <<<"$output"
}

@test "close of a one-branch chain card with no DONE report pauses the chain, and next starts no card" {
  repo_setup
  branch_chain $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  w=${lines[0]} r=${lines[1]}
  git -C "$(last_work)" commit -q --allow-empty -m 'half a fix'
  printf 'RESULT: WAITS FOR USER\n' >"$r"
  rex_status "$w" idle
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$w"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"chain: paused: «[repo] Fix login» closed with no RESULT: DONE, 1 commits on chain-fix-login. Ask the user: keep, revert or stop."* ]]
  [[ "$stderr" != *"chain: run"* ]]
  [ "$(head -n 1 "$CHAIN" | cut -f1)" = paused ]
  due_stub '1. [repo] Add search — [/r](file:///r)'
  chain next garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: paused at «[repo] Fix login»: ask the user keep, revert or stop." ]
  [ "$(sed -n 2p "$CHAIN" | cut -f1)" = wait ]
}

@test "keep makes the paused card started again, and next goes on" {
  branch_chain $'paused\t[repo] Fix login\ts-1\tabc\t/r1.md' $'wait\t[repo] Add search\t' $'wait\tchain-fix-login\t'
  chain keep garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: kept the commits of «[repo] Fix login»." ]
  [ "$(head -n 1 "$CHAIN")" = $'started\t[repo] Fix login\ts-1\tabc\t/r1.md' ]
  due_stub '1. [repo] Add search — [/r](file:///r)'
  chain next garden
  [ "$output" = "chain: start «[repo] Add search» — [/r](file:///r)." ]
}

@test "revert reverts the commits of the paused card on the chain branch" {
  repo_setup
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  w=${lines[0]}
  work=$(last_work)
  printf 'a\n' >"$work/a.txt"
  git -C "$work" add a.txt
  git -C "$work" commit -q -m 'add a'
  rex_status "$w" idle
  bash "$SKILL_DIR/dispatch.sh" close "$w" >/dev/null 2>&1
  chain revert garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: reverted 1 commits of «[repo] Fix login»." ]
  [ ! -e "$work/a.txt" ]
  [ "$(head -n 1 "$CHAIN" | cut -f1)" = reverted ]
  chain keep garden
  [ "$status" -eq 1 ]
  [ "$stderr" = "dispatch: the chain of garden has no paused card." ]
}

@test "close moves the base of a card whose worker reset the chain branch to the local default branch" {
  repo_setup
  printf 'l\n' >"$REPO/local.txt"
  git -C "$REPO" add local.txt
  git -C "$REPO" commit -q -m 'local only'
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  w=${lines[0]}
  work=$(last_work)
  git -C "$work" reset -q --hard main
  base=$(git -C "$REPO" rev-parse main)
  printf 'a\n' >"$work/a.txt"
  git -C "$work" add a.txt
  git -C "$work" commit -q -m 'add a'
  git -C "$REPO" commit -q --allow-empty -m 'later on main'
  rex_status "$w" idle
  bash "$SKILL_DIR/dispatch.sh" close "$w" >/dev/null 2>&1
  [ "$(head -n 1 "$CHAIN" | cut -f4)" = "$base" ]
  chain revert garden
  [ "$status" -eq 0 ]
  [ "$output" = "chain: reverted 1 commits of «[repo] Fix login»." ]
  [ ! -e "$work/a.txt" ]
  [ -e "$work/local.txt" ]
}

@test "next starts the report line when no card is left, and not while a card is left" {
  branch_chain $'started\t[repo] Fix login\ts-9\tabc\t/r1.md' $'wait\t[repo] Add search\t' $'wait\tchain-fix-login\t'
  printf 'chain-fix-login\n/repo\n' >"$STATE/chain/garden.branch"
  due_stub
  chain next garden
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chain: skipped «[repo] Add search»: not due, done, gone, waits or has a worker." ]
  [ "${lines[1]}" = "chain: report «chain-fix-login» — /repo." ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(cat "$BATS_TEST_TMPDIR/due.args")" = $'due\ngarden\n[repo] Add search' ]
  [ "$(tail -n 1 "$CHAIN")" = $'next\tchain-fix-login\t' ]
  chain next garden
  [ "$output" = "chain: report «chain-fix-login» — /repo." ]
  [ -n "$(running)" ]
}

@test "next skips the report line when no card started, and ends the chain" {
  branch_chain $'wait\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  due_stub
  chain next garden
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "chain: done: 0 started, 1 skipped." ]
  [ -z "$(running)" ]
  [ ! -e "$STATE/chain/garden.branch" ]
}

@test "the report worker gets the cards of the chain, and its close removes the chain worktree and keeps the branch" {
  repo_setup
  branch_chain $'started\t[repo] Fix login\ts-0\tabc123\t/state/r1.md' $'skipped\t[repo] Add search\t' $'next\tchain-fix-login\t'
  start_chain chain-fix-login
  [ "$status" -eq 0 ]
  w=${lines[0]} r=${lines[1]}
  s=$(awk -F '\t' 'END { print $5 }' "$STATE/workers")
  work=$(last_work)
  [[ "$work" == */chain-fix-login ]]
  prompt=$(cat "$STATE/prompts/$s.md")
  [[ "$prompt" == *"You are the report worker of the one-branch chain chain-fix-login."* ]]
  [[ "$prompt" == *"You read only: change no file of the repo"* ]]
  [[ "$prompt" == *"«[repo] Fix login» started, base abc123, report /state/r1.md"* ]]
  [[ "$prompt" == *"«[repo] Add search» skipped"* ]]
  [[ "$prompt" == *"git log --reverse --stat abc123..chain-fix-login"* ]]
  printf 'RESULT: WAITS FOR USER\n\n## Result\n\n- The chain.\n' >"$r"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$r"
  [ "$status" -eq 0 ]
  [[ "$output" == *"chain: report of chain-fix-login: no card on the board."* ]]
  [[ "$output" != *"chain: close"* ]]
  git -C "$work" commit -q --allow-empty -m 'a card'
  rex_status "$w" idle
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$w"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"chain: run dispatch.sh chain next garden"* ]]
  [[ "$stderr" != *"paused"* ]]
  [ ! -d "$work" ]
  git -C "$REPO" show-ref -q --verify refs/heads/chain-fix-login
  due_stub
  chain next garden
  [ "$output" = "chain: done: 1 started, 1 skipped." ]
}

@test "set refuses start one branch for a draft whose first card runs now" {
  record_worker "$W" garden s-w
  bash "$SKILL_DIR/dispatch.sh" chain draft garden "$LIST" --wait "$W" >/dev/null
  bash "$SKILL_DIR/dispatch.sh" question garden "$QUESTION" >/dev/null
  typed 2
  chain set garden --answer 2
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: a one-branch chain cannot start with a card that runs now, on its own branch. Pick start." ]
  [ -z "$(running)" ]
}

@test "set refuses a one-branch chain whose branch a running chain has" {
  chain_lines_id 42 $'started\t[repo] Fix login\ts-1'
  printf 'chain-fix-login\n' >"$STATE/chain/garden.42.branch"
  approved_chain 2
  chain set garden --answer 2
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the chain 42 of garden has the branch chain-fix-login." ]
}

@test "the first start of a one-branch chain refuses a branch that exists, a card of another repo and a host" {
  repo_setup
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login' --host vm1
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: a card of a one-branch chain runs on this host: start it with no --host." ]
  git -C "$REPO" checkout -q -b chain-fix-login
  git -C "$REPO" commit -q --allow-empty -m 'old chain'
  git -C "$REPO" checkout -q main
  start_chain '[repo] Fix login'
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the branch chain-fix-login is in $REPO already, and not at the default branch: a one-branch chain starts a new branch. Delete or rename it first." ]
  git -C "$REPO" branch -D chain-fix-login >/dev/null
  other="$BATS_TEST_TMPDIR/other"
  git clone -q "$ORIGIN" "$other" 2>/dev/null
  repo_with_push_policy "$other"
  printf 'chain-fix-login\n%s\n' "$REPO" >"$STATE/chain/garden.branch"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$other" '[repo] Fix login' "$BATS_TEST_TMPDIR/p.md" --chain
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the one-branch chain chain-fix-login works in $REPO only: start no card of another repo in it." ]
}

@test "close of a DONE card of a one-branch chain with uncommitted changes pauses the chain" {
  repo_setup
  branch_chain $'next\t[repo] Fix login\t' $'wait\t[repo] Add search\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  w=${lines[0]} r=${lines[1]}
  printf 'x\n' >"$(last_work)/left.txt"
  printf 'RESULT: DONE\n' >"$r"
  rex_status "$w" idle
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$w"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"chain: paused: «[repo] Fix login» closed with uncommitted changes, 0 commits on chain-fix-login. Ask the user: keep, revert or stop."* ]]
  [ "$(head -n 1 "$CHAIN" | cut -f1)" = paused ]
}

@test "the paused lines name the chain while more than one chain runs" {
  chain_lines $'next\t[repo] Other\t'
  chain_lines_id 42 $'paused\t[repo] Fix login\ts-1\tabc\t/r1.md' $'wait\tchain-fix-login\t'
  printf 'chain-fix-login\n' >"$STATE/chain/garden.42.branch"
  chain next garden 42
  [ "$output" = "chain: paused at «[repo] Fix login» (chain 42): ask the user keep, revert or stop." ]
  chain keep garden 42
  [ "$status" -eq 0 ]
}

@test "next starts the report line after a reverted card" {
  branch_chain $'reverted\t[repo] Fix login\ts-1\tabc\t/r1.md' $'wait\tchain-fix-login\t'
  printf 'chain-fix-login\n/repo\n' >"$STATE/chain/garden.branch"
  due_stub
  chain next garden
  [ "$output" = "chain: report «chain-fix-login» — /repo." ]
}

@test "a one-branch chain card gets the chain branch for the other repos of its board, and keeps it for a rules refresh" {
  repo_setup
  local v="$BATS_TEST_TMPDIR/vault"
  export OBSIDIAN_VAULT_PATH="$v"
  other="$BATS_TEST_TMPDIR/api"
  git clone -q "$ORIGIN" "$other" 2>/dev/null
  mkdir -p "$other/.claude" "$v/Boards" "$v/Projects"
  printf '{"permissions":{"ask":["Bash(git push*)"]}}\n' >"$other/.claude/settings.local.json"
  printf -- '---\nrepo: %s\n---\n' "$REPO" >"$v/Projects/repo.md"
  printf -- '---\nrepo: %s\n---\n' "$other" >"$v/Projects/api.md"
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟢 **[repo] Fix login**\n\t[[Projects/repo]]\n- [ ] 🟢 **[api] One**\n\t[[Projects/api]]\n' >"$v/Boards/garden.md"
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  [ "$status" -eq 0 ]
  s=$(awk -F '\t' 'END { print $5 }' "$STATE/workers")
  prompt=$(cat "$STATE/prompts/$s.md")
  [[ "$prompt" == *"/api/chain-fix-login, base origin/HEAD)"* ]]
  [[ "$prompt" == *"worktree add -b chain-fix-login <worktree> <base>"* ]]
  [[ "$prompt" != *"the orchestrator removes them when it closes you"* ]]
  [[ "$prompt" == *"The orchestrator keeps the worktree of the chain for the next card."* ]]
  [ "$(sed -n 3p "$STATE/prompts/$s.args")" = chain-fix-login ]
}

@test "a first start of a one-branch chain takes a branch that a failed start left at the default branch" {
  repo_setup
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  git -C "$REPO" branch chain-fix-login
  start_chain '[repo] Fix login'
  [ "$status" -eq 0 ]
  [ "$(git -C "$(last_work)" rev-parse --abbrev-ref HEAD)" = chain-fix-login ]
}

@test "a first start of a one-branch chain starts the branch at the local default branch when origin lacks its commits" {
  repo_setup
  git -C "$REPO" commit -q --allow-empty -m 'local only'
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  [ "$status" -eq 0 ]
  [ "$(git -C "$(last_work)" rev-parse HEAD)" = "$(git -C "$REPO" rev-parse main)" ]
  [ "$(head -n 1 "$CHAIN" | cut -f4)" = "$(git -C "$REPO" rev-parse main)" ]
}

@test "a first start of a one-branch chain starts the branch at origin/HEAD after a fetch when the local default branch is behind" {
  repo_setup
  other="$BATS_TEST_TMPDIR/other"
  git clone -q "$ORIGIN" "$other" 2>/dev/null
  git -C "$other" commit -q --allow-empty -m 'on origin'
  git -C "$other" push -q origin main
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  [ "$status" -eq 0 ]
  [ "$(git -C "$(last_work)" rev-parse HEAD)" = "$(git -C "$ORIGIN" rev-parse main)" ]
}

@test "a first start of a one-branch chain refuses an old branch behind the default branch" {
  repo_setup
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  git -C "$REPO" branch chain-fix-login
  git -C "$REPO" commit -q --allow-empty -m newer
  git -C "$REPO" push -q origin main
  start_chain '[repo] Fix login'
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the branch chain-fix-login is in $REPO already, and not at the default branch: a one-branch chain starts a new branch. Delete or rename it first." ]
}

@test "revert refuses a worktree with uncommitted changes" {
  repo_setup
  branch_chain $'next\t[repo] Fix login\t' $'wait\tchain-fix-login\t'
  start_chain '[repo] Fix login'
  w=${lines[0]} r=${lines[1]}
  work=$(last_work)
  printf 'x\n' >"$work/left.txt"
  printf 'RESULT: DONE\n' >"$r"
  rex_status "$w" idle
  bash "$SKILL_DIR/dispatch.sh" close "$w" >/dev/null 2>&1
  chain revert garden
  [ "$status" -eq 1 ]
  [ "$stderr" = "dispatch: the worktree $work has uncommitted changes: the user commits or removes them first, then answer keep or revert again." ]
  [ "$(head -n 1 "$CHAIN" | cut -f1)" = paused ]
  [ -e "$work/left.txt" ]
}
