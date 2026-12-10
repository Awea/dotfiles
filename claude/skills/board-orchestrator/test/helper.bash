# shellcheck shell=bash
# Common setup for the board-orchestrator tests.

# shellcheck disable=SC2034 # Used by the test files.
SKILL_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
# The real jq, found before a test sets a fake HOME: there an asdf jq shim finds no tool
# version (exit 126), and a login zsh, as in a Rex tab, puts the shims before /usr/bin.
REAL_JQ=$(asdf which jq 2>/dev/null || command -v jq)

base_setup() {
  # On macOS, TMPDIR is under /var, a link to /private/var, and pwd -P in the scripts
  # gives /private/var. Use the real path, so that the paths in the log match.
  BATS_TEST_TMPDIR="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  mkdir -p "$BATS_TEST_TMPDIR/real-bin"
  ln -sf "$REAL_JQ" "$BATS_TEST_TMPDIR/real-bin/jq"
  export PATH="$BATS_TEST_TMPDIR/real-bin:$PATH"
  export TMPDIR="$BATS_TEST_TMPDIR"
  export HOME="$BATS_TEST_TMPDIR/home"
  # inbox_host reads the no-inbox file in XDG_CONFIG_HOME: keep the tests off the real one.
  export XDG_CONFIG_HOME="$HOME/.config"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  # The outbox of the board garden of the tests.
  OUTBOX="$XDG_STATE_HOME/board-orchestrator-hc/rex/outbox-garden.jsonl"
  # switchboard_socket reads SWITCHBOARD_SOCKET, then XDG_RUNTIME_DIR: keep the tests off
  # the socket of the live switchboard service.
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  unset SWITCHBOARD_SOCKET
  export FAKE_DIR="$BATS_TEST_TMPDIR/fake"
  export FAKE_LOG="$BATS_TEST_TMPDIR/calls.log"
  mkdir -p "$HOME" "$FAKE_DIR"
  : >"$FAKE_LOG"
  unset OBSIDIAN_VAULT_PATH REX_BLOCK REX_SESSION REX_CLIENT BOARD_TERM BOARD BOARD_ROLE BOARD_NAME BOARD_ORCHESTRATOR \
    BOARD_TRUSTED_HOSTS BOARD_VM BOARD_VM_TRUSTED BOARD_SLUG
  # The checkout of the tests is new: a sweep notice waits for no recent change of it.
  export BOARD_NOTICE_SETTLE=0
}

setup() { base_setup; }

# fake_socket REPLY: start the fake switchboard service on SWITCHBOARD_SOCKET in the
# background. It answers REPLY to each client. The caller kills SOCK_PID.
fake_socket() {
  "$SKILL_DIR/test/fake-switchboard-socket" "$SWITCHBOARD_SOCKET" "$1" &
  SOCK_PID=$!
  local i
  for i in $(seq 50); do [ -S "$SWITCHBOARD_SOCKET" ] && return 0; sleep 0.1; done
  return 1
}

# fake_scan: start the fake scan socket of the switchboard service (fake-switchboard.pl) in
# the background, on SWITCHBOARD_SOCKET in a short folder: a Unix socket path has at most
# about 104 bytes. The test writes the answers in FAKE_SCAN_DIR. stop_scan stops it.
fake_scan() {
  SCAN_SOCK_DIR=$(mktemp -d /tmp/bs.XXXX)
  export SWITCHBOARD_SOCKET="$SCAN_SOCK_DIR/s.sock" FAKE_SCAN_DIR="$BATS_TEST_TMPDIR/scan"
  mkdir -p "$FAKE_SCAN_DIR"
  "$SKILL_DIR/test/fake-switchboard.pl" 3>&- &
  SCAN_PID=$!
  local i
  for i in $(seq 50); do [ -S "$SWITCHBOARD_SOCKET" ] && return 0; sleep 0.1; done
  return 1
}

stop_scan() {
  [ -z "${SCAN_PID:-}" ] || kill "$SCAN_PID" 2>/dev/null || true
  [ -z "${SCAN_SOCK_DIR:-}" ] || rm -rf "$SCAN_SOCK_DIR"
}

# fake_card COLUMN TITLE CONTEXT: add a card line to the card answer of the fake scan
# socket, with the fields that merged, ci and label read.
fake_card() {
  jq -cn --arg col "$1" --arg t "$2" --arg c "$3" \
    '{column: $col, title: $t, title_line: "- [ ] **\($t)**", context_line: "\t\($c)"}' >>"$FAKE_SCAN_DIR/card.out"
}

# scan_requests: the requests of the fake scan socket, one JSON line each.
scan_requests() { cat "$FAKE_SCAN_DIR/requests.log" 2>/dev/null || true; }

# calls PATTERN: the logged calls that match PATTERN (grep -E).
calls() { grep -E -- "$1" "$FAKE_LOG" || true; }

# has_arg VALUE: exit 0 when RUN_ARGS has VALUE.
has_arg() {
  local a
  for a in "${RUN_ARGS[@]}"; do [ "$a" != "$1" ] || return 0; done
  return 1
}

# worker_rules SECTION: the text of SECTION of worker-rules.md on one line, from its
# heading to the next heading.
worker_rules() {
  awk -v h="## $1" '/^## / { on = ($0 == h) } on' "$SKILL_DIR/worker-rules.md" | tr '\n' ' ' | tr -s ' '
}

# arg_after FLAG: the element after the first FLAG in RUN_ARGS.
arg_after() {
  local i
  for i in "${!RUN_ARGS[@]}"; do
    [ "${RUN_ARGS[$i]}" != "$1" ] || { printf '%s\n' "${RUN_ARGS[$((i + 1))]}"; return 0; }
  done
  return 1
}

# worker_settings: the settings of the worker in RUN_ARGS. A laptop worker gets them as a
# file (settings_file), a VM worker as the JSON text.
worker_settings() {
  local v
  v=$(arg_after --settings) || return 1
  if [ -f "$v" ]; then cat "$v"; else printf '%s\n' "$v"; fi
}

# repo_with_push_policy DIR: a repo folder with an allow push policy.
repo_with_push_policy() {
  mkdir -p "$1/.claude"
  printf '{"permissions":{"allow":["Bash(git push*)"]}}\n' >"$1/.claude/settings.local.json"
}

# record_worker ADDR BOARD SESSION [REPORT]: a line in the workers record.
record_worker() {
  local dir="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$dir" "$BATS_TEST_TMPDIR/repo"
  printf '%s\ttask\t%s\t%s\t%s\t%s\tfix-login\n' "$1" "$2" "${4:-$dir/fix-login-1.md}" "$3" \
    "$BATS_TEST_TMPDIR/repo" >>"$dir/workers"
}

# prompt_file SESSION TEXT: the first prompt of the worker SESSION, kept by start. Prints
# the path of the file.
prompt_file() {
  local dir="$XDG_STATE_HOME/board-orchestrator-hc/prompts"
  mkdir -p "$dir"
  printf '%s\n' "$2" >"$dir/$1.md"
  printf '%s\n' "$dir/$1.md"
}

# rex_setup: the setup for the tests of the Rex backend. The caller is not in a pane.
rex_setup() {
  base_setup
  export REX_BIN="${FAKES:-$BATS_TEST_DIRNAME}/fake-rex"
  export BOARD_REX_POLL=0
  unset REX_BLOCK REX_SESSION REX_CLIENT BOARD BOARD_ROLE BOARD_NAME BOARD_ORCHESTRATOR FAKE_REX_FAIL FAKE_REX_SEND_FAIL FAKE_REX_KILL_FAIL FAKE_REX_KILL_HUP FAKE_REX_KEY_FAIL
  mkdir -p "$FAKE_DIR/rex"
}

# end_workers: claude no longer runs in the worker blocks that start made: a shell is in
# its place. start then gives the same card a new worker.
end_workers() {
  local rec b
  for rec in "$XDG_STATE_HOME/board-orchestrator-hc/rex/"*.json; do
    [ "$(jq -r .role "$rec" 2>/dev/null)" = worker ] || continue
    b=${rec##*/}
    cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-${b%.json}.json"
  done
}

# fake_block SESSION BLOCK WINDOW LABEL [claude|shell]: a live Rex block.
fake_block() {
  local fix="$SKILL_DIR/test/fixtures/rex"
  jq -cn --arg s "$1" --arg b "$2" --arg w "$3" --arg l "$4" \
    '{session_id:$s, window_id:$w, window_label:$l, block_id:$b}' >>"$FAKE_DIR/rex/blocks.jsonl"
  cp "$fix/process-${5:-claude}.json" "$FAKE_DIR/rex/process-$2.json"
}

# fake_caller BLOCK: Rex shows the test shell ($BASHPID), an ancestor of each run, as the
# process of BLOCK.
fake_caller() {
  # Rex answers only for a block it knows: add the block when no test made it.
  grep -qF "\"block_id\":\"$1\"" "$FAKE_DIR/rex/blocks.jsonl" 2>/dev/null ||
    jq -cn --arg b "$1" '{session_id:"session:fake-1", window_id:"window:caller", window_label:"caller", block_id:$b}' \
      >>"$FAKE_DIR/rex/blocks.jsonl"
  local src="$FAKE_DIR/rex/process-$1.json"
  [ -f "$src" ] || src="$SKILL_DIR/test/fixtures/rex/process-claude.json"
  jq -c --argjson p "$BASHPID" '.child.pid = $p' "$src" >"$FAKE_DIR/rex/process-$1.json.new"
  mv "$FAKE_DIR/rex/process-$1.json.new" "$FAKE_DIR/rex/process-$1.json"
}

# one_tag TEXT: exit 0 when TEXT is one rex tag (the one-tag regex of the board service)
# with no control char other than newline and tab (the mailbox refuses it).
one_tag() {
  jq -en --arg t "$1" '$t | test("\\A<rex( from=\"[^\"<>]*\")?>[^<>]*</rex>\\z")
    and (test("[\u0001-\u0008\u000b-\u001f\u007f-\u009f]") | not)' >/dev/null
}

# rex_status BLOCK working|blocked|idle [MSG]: the program status of a block.
rex_status() {
  jq -cn --arg s "$2" --arg m "${3:-}" \
    '{records: [{state:$s, app:"claude-code"} + (if $m != "" then {kind:"permission", msg:$m} else {} end)]}' \
    >"$FAKE_DIR/rex/status-$1.json"
}

# rex_record_file BLOCK JSON: the record of the block in the state folder.
rex_record_file() {
  local dir="$XDG_STATE_HOME/board-orchestrator-hc/rex"
  mkdir -p "$dir"
  printf '%s\n' "$2" >"$dir/$1.json"
}

# rex_orchestrator BLOCK BOARD: the caller is the orchestrator block BLOCK of BOARD.
rex_orchestrator() {
  fake_block session:fake-1 "$1" window:fake-1 orchestrator claude
  rex_record_file "$1" "$(jq -cn --arg b "$2" \
    '{board:$b, role:"orchestrator", rex_session:"session:fake-1", window:"window:fake-1"}')"
  export REX_BLOCK=$1 REX_SESSION=session:fake-1
  fake_caller "$1"
}

# rex_worker BLOCK BOARD SESSION: a live worker block, with its record and workers line.
rex_worker() {
  fake_block session:fake-1 "$1" "window:w-${1: -4}" "worker-${1: -4}" claude
  rex_record_file "$1" "$(jq -cn --arg b "$2" --arg s "$3" --arg w "window:w-${1: -4}" \
    '{board:$b, role:"worker", session:$s, typed:"task", rex_session:"session:fake-1", window:$w, name:"worker"}')"
  record_worker "$1" "$2" "$3"
}

# screen LINE...: the VT screen of a Claude Code block, in capture.txt. The LINEs make the
# input box, between two rule lines. The top one has a label. Above it is an old prompt
# of the user.
screen() {
  local rule=$'\e[0m\e[38;2;136;136;136m────────────────────────────────\e[0m' l
  {
    printf '%s\r\n' $'\e[0m\e[48;2;55;55;55m❯\xc2\xa0old prompt\e[0m' '' 'an answer' ''
    # Claude Code can put a label at the end of the top rule.
    printf '%s\r\n' "${rule%$'\e[0m'} my-session ─"$'\e[0m'
    for l in "$@"; do printf '%s\r\n' "$l"; done
    printf '%s\r\n' "$rule" $'\e[2C\e[0m\e[38;2;153;153;153mctx 91k/1M\e[0m'
  } >"$FAKE_DIR/rex/capture.txt"
}

# The input-box lines for screen. PROMPT is the gray prompt sign and a no-break space.
PROMPT=$'\e[0m\e[38;2;153;153;153m❯\xc2\xa0\e[0m'

# fake_spawners: setsid and nohup that log their arguments and start nothing. lib.sh puts
# $HOME/.local/bin first in PATH, so they go there.
fake_spawners() {
  mkdir -p "$HOME/.local/bin"
  for p in setsid nohup; do
    printf '#!/bin/sh\nprintf "%s %%s\\n" "$*" >>"$FAKE_DIR/spawn.log"\n' "$p" >"$HOME/.local/bin/$p"
    chmod +x "$HOME/.local/bin/$p"
  done
}
