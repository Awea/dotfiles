#!/usr/bin/env bash
# The board orchestrator in Renux. The Renux popups call this script.
#
#   board.sh boards        JSON [{key, board}] of the vault boards, by name
#   board.sh running       JSON [board] of the boards whose orchestrator runs
#   board.sh open BOARD    show the orchestrator of BOARD, start it when it does not run
#   board.sh stop BOARD    close the session of the orchestrator of BOARD
#
# A board is a file Boards/*.md in the vault with the line "kanban-plugin: board". The
# orchestrator is a claude in the session "BOARD orchestrator", and a record file of
# term.sh keeps the labels board=BOARD and board.role=orchestrator. Its workers are its children (dispatch.sh start), so they end with it. After a Rex
# server restart, Rex resumes the orchestrator in the same session (board-wake.sh tells it
# what the restart cut). An open of a shell starts a new claude session: rule 1 of the
# skill offers to resume the stopped workers.
set -euo pipefail
here="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
# shellcheck source=lib.sh source-path=SCRIPTDIR
source "$here/lib.sh"

ORCHESTRATOR_AUTOCOMPACT=200k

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
  printf '%sclaude --effort high --autocompact %s -n %s-orchestrator --settings %s -- %s\n' \
    "$prefix" "$ORCHESTRATOR_AUTOCOMPACT" "$(board_slug "$1")" "$settings" "$args"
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
    if [ -f "$file" ] && grep -qx 'kanban-plugin: board' "$file"; then
      basename "$file" .md
    fi
  done
}

# with_lock BOARD COMMAND...: run COMMAND while no other open or stop of BOARD runs. A
# lock folder, not flock: a Mac has no flock without Homebrew.
with_lock() {
  local lock tries=50
  lock="$(state_dir)/board-$(board_slug "$1").lock"
  shift
  until mkdir "$lock" 2>/dev/null; do
    tries=$((tries - 1))
    [ "$tries" -gt 0 ] || fail "another start or stop of this board runs ($lock)"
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
  term_label "$addr" "board.typed=$pid $now" || fail "rex did not label $addr"
  term_send "$addr" "$(claude_command "$board" "$addr")" || fail "rex did not start claude in $addr"
}

open_board() {
  local board=$1 addr json vault gate tmp
  # The gate of the inbox read workers: the switchboard service asks for a worker only
  # for a note that is newer than this time. Write it once, by a temp file and a rename.
  # A computer that does not read the inbox has no gate: its switchboard asks for nothing.
  gate="$(state_dir)/inbox-read/since"
  if ! inbox_host; then
    rm -f -- "$gate"
  elif [ "$(board_slug "$board")" = perso ] && [ ! -e "$gate" ]; then
    tmp="$(dirname "$gate")/.since.tmp"
    mkdir -p "$(dirname "$gate")" && date +%s >"$tmp" && mv -f -- "$tmp" "$gate" ||
      printf 'board: could not write %s.\n' "$gate" >&2
  fi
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
  open | stop)
    board="${2:-}"
    [ -n "$board" ] || { printf 'usage: board.sh %s BOARD\n' "$1" >&2; exit 2; }
    err=$(term_ping 2>&1) || fail "${err%%$'\n'*}"
    if [ "$1" = open ]; then
      # No grep -q in a pipe: it stops early, boards gets SIGPIPE, and pipefail fails.
      grep -qxF -- "$board" <<<"$(boards)" || fail "no board $board in the vault"
      with_lock "$board" open_board "$board"
    else
      with_lock "$board" stop_board "$board"
    fi
    ;;
  *)
    printf 'usage: board.sh boards|running|open BOARD|stop BOARD\n' >&2
    exit 2
    ;;
esac
