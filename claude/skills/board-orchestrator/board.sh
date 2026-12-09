#!/usr/bin/env bash
# The board orchestrator in Renux. The Renux popups call this script.
#
#   board.sh boards        JSON [{key, board}] of the vault boards, by name
#   board.sh running       JSON [board] of the boards whose orchestrator runs
#   board.sh open BOARD    show the orchestrator of BOARD, start it when it does not run
#   board.sh stop BOARD    close the session of the orchestrator of BOARD
#   board.sh fresh BOARD   exit the idle orchestrator of BOARD and start a new claude
#                          session in its pane: the workers keep running
#
# A board is a file Boards/*.md in the vault with the line "kanban-plugin: board", and
# not a Syncthing conflict copy (sync_conflict). The orchestrator is a claude in the session "BOARD orchestrator", and a record file of
# term.sh keeps the labels board=BOARD and board.role=orchestrator. Its workers are its children (dispatch.sh start), so they end with it. After a Rex
# server restart, Rex resumes the orchestrator in the same session (board-wake.sh tells it
# what the restart cut). An open of a shell starts a new claude session: rule 1 of the
# skill offers to resume the stopped workers.
set -euo pipefail
here="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
# shellcheck source=lib.sh source-path=SCRIPTDIR
source "$here/lib.sh"

ORCHESTRATOR_AUTOCOMPACT=200k
ORCHESTRATOR_MODEL=claude-sonnet-5-5

fail() {
  printf 'board.sh: %s\n' "$1" >&2
  exit 1
}

# claude_command BOARD ADDR: the command line that the orchestrator shell ADDR runs. A Renux
# block has no labels in its env, so the line sets BOARD and BOARD_ROLE. The --settings env
# sets them too: a claude that Rex resumes gets the env of a new terminal, not the prefix.
claude_command() {
  local args prefix="" settings
  printf -v args '%q' "/board-orchestrator $1"
  printf -v prefix 'BOARD=%q BOARD_ROLE=orchestrator ' "$1"
  # One shell word in single quotes: easier to read in the pane than the %q form.
  settings=$(jq -cn --arg b "$1" '{env: {BOARD: $b, BOARD_ROLE: "orchestrator"}}')
  settings="'${settings//\'/\'\\\'\'}'"
  printf '%sclaude --model %s --effort high --autocompact %s -n %s-orchestrator --settings %s -- %s\n' \
    "$prefix" "$ORCHESTRATOR_MODEL" "$ORCHESTRATOR_AUTOCOMPACT" "$(board_slug "$1")" "$settings" "$args"
}

# space_text WHAT: the error text for a session. WHAT is open, none or close.
space_text() {
  case "$1" in
    open) printf 'Renux did not open the session\n' ;;
    none) printf 'Renux gave no terminal for the session\n' ;;
    close) printf 'Renux did not close the session\n' ;;
  esac
}

# boards: the board names, one for each line, sorted.
boards() {
  local vault file
  vault=$(vault_path) || fail "no vault: set OBSIDIAN_VAULT_PATH"
  for file in "$vault"/Boards/*.md; do
    if [ -f "$file" ] && ! sync_conflict "$file" && grep -qx 'kanban-plugin: board' "$file"; then
      basename "$file" .md
    fi
  done
}

# with_lock BOARD COMMAND...: run COMMAND while no other open, stop or fresh of BOARD runs.
# A lock folder, not flock: a Mac has no flock without Homebrew.
with_lock() {
  local lock tries=50
  lock="$(state_dir)/board-$(board_slug "$1").lock"
  shift
  until mkdir "$lock" 2>/dev/null; do
    tries=$((tries - 1))
    [ "$tries" -gt 0 ] || fail "another start, stop or fresh of this board runs ($lock)"
    sleep 0.1
  done
  # The path goes into the trap text: the local variable is gone when the trap runs.
  # shellcheck disable=SC2064
  trap "rmdir $(printf '%q' "$lock") 2>/dev/null || true" EXIT
  "$@"
}

# TYPED_SECONDS: for this time after a start command went into a shell, claude can still
# be starting there (a shell reads its .zshrc first). A second start command in that time
# would become the first prompt of the orchestrator.
TYPED_SECONDS=60

# start_in ADDR BOARD JSON: type the start command of the orchestrator of BOARD in the
# shell ADDR, whose term_get is JSON. Skip it when that shell got it less than
# TYPED_SECONDS ago: the label board.typed holds "PID EPOCH" of the last one.
start_in() {
  local addr=$1 board=$2 json=$3 pid typed now
  pid=$(jq -r '.pid // empty' <<<"$json")
  typed=$(jq -r '.labels["board.typed"] // empty' <<<"$json")
  now=$(date +%s)
  if [ -n "$pid" ] && [ "${typed%% *}" = "$pid" ] && [[ "${typed#* }" =~ ^[0-9]+$ ]] &&
    [ $((now - ${typed#* })) -lt "$TYPED_SECONDS" ]; then
    return 0
  fi
  type_start "$addr" "$board" "$pid"
}

# type_start ADDR BOARD PID: type the start command of the orchestrator of BOARD in the
# shell PID of ADDR, and keep "PID EPOCH" in the label board.typed.
type_start() {
  term_label "$1" "board.typed=$3 $(date +%s)" || fail "rex did not label $1"
  # The new claude reads the skill and CLAUDE.md: a later change gives it a notice.
  skill_seen "$2" || true
  term_send "$1" "$(claude_command "$2" "$1")" || fail "rex did not start claude in $1"
}

# fresh_ready ADDR BOARD: fail unless the claude of ADDR is idle or done and shows an empty
# input box: the rule of the mailbox for a worker. An Enter in a permission prompt or a
# question can pick an option.
fresh_ready() {
  local json state prompt
  json=$(term_get "$1") || fail "rex gives no terminal $1"
  state=$(jq -r '.status.state // empty' <<<"$json")
  case "$state" in
    idle | done) ;;
    working) fail "the orchestrator of $2 works: try again at the end of its turn" ;;
    blocked) fail "the orchestrator of $2 waits for an answer in its pane: answer it first" ;;
    *) fail "the orchestrator of $2 has no agent status: see its pane" ;;
  esac
  prompt=$(term_prompt_state "$1")
  case "$prompt" in
    empty) ;;
    typed) fail "the orchestrator of $2 has text in the input box: send or clear it first" ;;
    *) fail "the orchestrator of $2 shows no input box: see its pane" ;;
  esac
}

# EXIT_SECONDS: the time that fresh gives the old claude to exit after /exit.
EXIT_SECONDS=${BOARD_EXIT_SECONDS:-15}

# fresh_board BOARD: a new claude session for the orchestrator of BOARD, in the same pane.
# The workers are windows of the session of that pane, so they keep running, and rule 1
# of the new session adopts them. Only an idle claude with an empty input box exits: a
# turn or a text of the user is not cut.
fresh_board() {
  local board=$1 addr json start
  addr=$(orchestrator_of "$board") || fail "no orchestrator of the board $board runs"
  json=$(term_get "$addr") || fail "rex gives no terminal $addr"
  if [ "$(jq -r '.foreground.name // empty' <<<"$json")" != claude ]; then
    term_focus_pane "$addr" || fail "Renux did not show $addr"
    start_in "$addr" "$board" "$json"
    return 0
  fi
  # The pane first: the key shows a result at once. The checks come after it, just before
  # the send, as the mailbox can type a message in the meantime.
  term_focus_pane "$addr" || fail "Renux did not show $addr"
  fresh_ready "$addr" "$board"
  term_send "$addr" /exit || fail "rex did not send /exit to $addr"
  start=$SECONDS
  while json=$(term_get "$addr") && [ "$(jq -r '.foreground.name // empty' <<<"$json")" = claude ]; do
    [ $((SECONDS - start)) -lt "$EXIT_SECONDS" ] || fail "claude did not exit in $addr: see its pane"
    sleep "${BOARD_REX_POLL:-0.5}"
  done
  [ -n "$json" ] || fail "rex gives no terminal $addr"
  # No TYPED_SECONDS check: claude ran in this shell, so no start command waits in it.
  type_start "$addr" "$board" "$(jq -r '.pid // empty' <<<"$json")"
}

open_board() {
  local board=$1 addr json vault
  addr=$(orchestrator_of "$board") || addr=""
  if [ -n "$addr" ]; then
    json=$(term_get "$addr") || json="{}"
    if [ "$(jq -r '.foreground.name // empty' <<<"$json")" = claude ]; then
      term_focus_agent "$addr" || fail "Renux did not show $addr"
      return 0
    fi
    # After a reboot the terminal is a shell in the same place, with no agent status:
    # show its pane, then start claude in it.
    term_focus_pane "$addr" || fail "Renux did not show $addr"
    start_in "$addr" "$board" "$json"
    return 0
  fi
  vault=$(vault_path) || fail "no vault: set OBSIDIAN_VAULT_PATH"
  # The space first: the key shows a result at once. Claude starts after that.
  addr=$(term_space_new "$board" "$vault") || fail "$(space_text open)"
  [ -n "$addr" ] || fail "$(space_text none)"
  term_label "$addr" "board=$board" board.role=orchestrator || fail "rex did not label $addr"
  printf '%s\t%s\n' "$addr" "$board" >"$(record_file "$board")"
  # The new claude reads the skill and CLAUDE.md: a later change gives it a notice.
  skill_seen "$board" || true
  term_send "$addr" "$(claude_command "$board" "$addr")" || fail "rex did not start claude in $addr"
}

stop_board() {
  local board=$1 addr rc=0 record=""
  addr=$(orchestrator_of "$board") || fail "no orchestrator of the board $board runs"
  # ctrl+b X in Renux can run in the session that the stop kills: the kill ends this script
  # with SIGHUP. So the records go first (rex_space_close deletes the block record), and
  # come back when the kill fails. With no record, the next open would start a second
  # orchestrator.
  record=$(cat "$(record_file "$board")")
  rm -f "$(record_file "$board")"
  # term_space_close: exit 2 when the terminal has no space of its own.
  term_space_close "$addr" || rc=$?
  case "$rc" in
    0) ;;
    2) term_kill "$addr" || true ;;
    *)
      [ -z "$record" ] || printf '%s\n' "$record" >"$(record_file "$board")"
      fail "$(space_text close)"
      ;;
  esac
  # The block record has no use now.
  term_rm "$addr" || true
  # The worker records stay: the next orchestrator offers to resume them.
  rm -f "$(record_file "$board")"
}

case "${1:-}" in
  boards)
    boards | jq -Rn '[inputs] | to_entries | map({key: (.key + 1 | tostring), board: .value})'
    ;;
  running)
    for f in "$(state_dir)"/orchestrator-*; do
      [ -f "$f" ] || continue
      board=$(cut -f2 "$f")
      ! orchestrator_of "$board" >/dev/null || printf '%s\n' "$board"
    done | jq -Rn '[inputs]'
    ;;
  open | stop | fresh)
    board="${2:-}"
    [ -n "$board" ] || { printf 'usage: board.sh %s BOARD\n' "$1" >&2; exit 2; }
    err=$(term_ping 2>&1) || fail "${err%%$'\n'*}"
    if [ "$1" = open ]; then
      # No grep -q in a pipe: it stops early, boards gets SIGPIPE, and pipefail fails.
      grep -qxF -- "$board" <<<"$(boards)" || fail "no board $board in the vault"
      with_lock "$board" open_board "$board"
    elif [ "$1" = fresh ]; then
      with_lock "$board" fresh_board "$board"
    else
      with_lock "$board" stop_board "$board"
    fi
    ;;
  *)
    printf 'usage: board.sh boards|running|open BOARD|stop BOARD|fresh BOARD\n' >&2
    exit 2
    ;;
esac
