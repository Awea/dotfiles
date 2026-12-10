#!/usr/bin/env bash
# Stop, StopFailure, UserPromptSubmit and PreToolUse hook: tell Rex when the turn of the
# main agent ended, so that an agent that waits for the user shows as waiting.
#
#   turn-status.sh end     Stop and StopFailure: the turn ended.
#   turn-status.sh start   UserPromptSubmit and PreToolUse: the agent works again.
#
# Claude Code reports its state on its root OSC 7501 record. It keeps that record on
# "working" while a background shell or a background subagent runs, also after the turn
# ended with a question to the user. So "end" writes the record "turn"
# (id=turn:state=done) to the terminal of Claude Code, and "start" clears it. The readers
# of the state (dispatch.sh, herdr-shim, handoff.sh, the Renux sidebar-status patch) take
# "done" when the record "turn" exists and the root record says "working".
# See https://www.superlogical.com/rex/docs/build/program-status.
#
# When rex-summary ran in this pane, "end" also sends its record "summary" again as done,
# and "start" (with a turn record up) as working, with the msg that rex-summary kept. The
# Activity view of the Rex Mac app shows the msg of a working record, and the state of the
# entry follows the record: so it shows the sentence while the agent works, and done when
# it waits. A SessionEnd, and a SessionStart of a new session or a /clear, remove the kept
# msg: a new claude in the same pane must not show the sentence of the old one.
#
# "end" keeps a mark with the terminal path, so that "start" does nothing (no ps, no write)
# when no turn record is up: PreToolUse runs for each tool call. A tool call of a subagent
# (agent_id in the input) does not clear the record: a background subagent works while the
# main agent waits for the user.
#
# An agent that ends its turn to wait for its own background work still works: the
# background task wakes it. So "end" writes no turn record, and clears an old one, when
# the Stop input lists a running background subagent or workflow (for example a
# reviewer): it always ends and wakes the agent, so the last line does not count, also
# when it asks the user a question. So a question of that turn stays hidden until the
# subagent or workflow ends: then the agent wakes, and its next end shows done. With other
# background tasks (a shell, a monitor, a teammate) or a session cron, the last sentence
# of the turn must start with "I wait for" or "I'm waiting for" (see wait_line), and its
# line must ask no question: a dev server in a background shell never wakes the agent.
# With no such work, nothing wakes the agent: it shows done. A StopFailure always shows
# done.
#
# A board worker (BOARD_ROLE=worker) that waits for CI or for another worker ends its turn
# with such a wait line: the switchboard service wakes it with a message. So "end" writes
# the record "wait" (id=wait:state=working, no app) in place of the turn record, and
# "start" clears it. The Renux sidebar takes the most urgent record, so it shows the agent
# as working. The other readers read only the records with an app, so the switchboard
# still sees the agent as done and sends it the message. A background shell (a dev server),
# a monitor or a session cron keeps the root record on working: then, when the words after
# "wait for" name what the switchboard sends (the CI, a check, a label, an answer, a reply
# or a message), "end" also writes the turn record with the state working. Another wait line,
# for example "I wait for <job>." of a shared job, is a wait for that background work: it
# writes no record. The switchboard and the other readers take done when a turn record is
# up, whatever its state, and the sidebar shows the state of the turn record. A background
# subagent or workflow wakes the agent: then "end" writes no record, as for an agent that
# is not a board worker. A crash fires no SessionEnd, but Rex drops each working record
# when Claude Code exits, also the wait record and a working turn record: a crashed worker
# shows no ⏳.
#
# "I wait for you" (or "your") is a wait for the user, not for own work: when no background
# subagent or workflow runs, it shows done. An agent that types a command in the pane below
# runs "rex-pane type ... && rex-pane wait ..." as a background shell, and ends its turn
# with "I wait for you to run it in the pane below." The shell ends only when the user runs
# the command, so the user must see the agent as waiting. The end of that shell wakes the
# agent, and its first tool call clears the record.
#
# SessionStart, SessionEnd and PreCompact also run "start": a new or ended session, and a
# /compact (no UserPromptSubmit), do not wait for the user.
#
# Known limits: an Esc interrupt fires no Stop, so the agent stays working while a
# background shell runs. A turn that only writes text, after a Stop hook that blocks the
# stop or after a background-task notification that wakes a turn that showed done (a
# background shell or cron, with no wait line, or with an "I wait for you" line), shows
# done until it ends.
# A "claude -p" that the agent runs in its Bash tool inherits REX_BLOCK, and its Stop
# marks the pane of the agent done until the next tool call of the agent.
#
# A hook command has no terminal, so the script writes to the terminal of the nearest
# parent process that has one: Claude Code. Outside Renux (REX_BLOCK not set), the script
# does nothing. It always exits 0 and prints nothing: the stdout of UserPromptSubmit goes
# into the context of the model.
# REX_TURN_TTY is the file to write to (for the tests). REX_TURN_PID is the process where
# the search for a terminal starts (default: the parent of this script).
# Runs on Linux and macOS (bash 3.2).
# shellcheck disable=SC1003 # The \\ in the reports ends the OSC sequence (ST), it escapes no quote.
set -u

[ -n "${REX_BLOCK:-}" ] || exit 0
mark="${XDG_STATE_HOME:-$HOME/.local/state}/claude-turn/${REX_BLOCK#block:}"
# The mark holds the terminal on line 1 and the ids of the records of "end" (turn, wait or
# "wait turn") on line 2. A mark with no line 2 is of the record turn.
# The msg that rex-summary keeps for this pane (base64, one line).
summary="$mark.summary"

# summary_report STATE: the report that sends the summary record of rex-summary again with
# STATE, so that the Activity view of the Rex Mac app follows the turn. Nothing when
# rex-summary never ran in this pane, or when the kept msg is not base64.
summary_report() {
  local msg
  msg=$(head -n 1 "$summary" 2>/dev/null) || return 0
  case "$msg" in "" | *[!A-Za-z0-9+/=]*) return 0 ;; esac
  printf '\033]7501;id=summary:state=%s:msg=%s\033\\' "$1" "$msg"
}

# find_tty: the terminal of the nearest parent process that has one.
find_tty() {
  local pid t
  if [ -n "${REX_TURN_TTY:-}" ]; then
    printf '%s\n' "$REX_TURN_TTY"
    return 0
  fi
  pid=${REX_TURN_PID:-$PPID}
  # ps shows "?" on Linux and "??" on macOS for a process with no terminal.
  while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
    t=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ') || t=""
    case "$t" in
      "" | "?" | "??") ;;
      *) printf '/dev/%s\n' "$t"; return 0 ;;
    esac
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ') || pid=""
  done
  return 1
}

# mark_record: the ids of the records that the mark tells, or nothing with no mark.
mark_record() {
  local id
  [ -f "$mark" ] || return 0
  id=$(sed -n 2p "$mark" 2>/dev/null)
  printf '%s\n' "${id:-turn}"
}

# clear_report IDS: the report that clears each record of IDS.
clear_report() {
  local id
  for id in $1; do printf '\033]7501;state=clear:id=%s\033\\' "$id"; done
}

# clear_turn: clear the records of the mark (turn, wait or both) and the mark.
clear_turn() {
  local tty ids
  tty=${REX_TURN_TTY:-$(head -n 1 "$mark" 2>/dev/null)}
  ids=$(mark_record)
  rm -f "$mark"
  [ -n "$tty" ] || return 0
  printf '%s%s' "$(clear_report "${ids:-turn}")" "$(summary_report working)" >>"$tty" 2>/dev/null
}

# forget_old_summary JSON: remove the kept sentence at a SessionEnd, and at a SessionStart
# of a new session (startup) or a /clear (clear). The match on the text first keeps jq off
# the PreToolUse path.
forget_old_summary() {
  case "$1" in *SessionEnd* | *SessionStart*) ;; *) return 0 ;; esac
  command -v jq >/dev/null 2>&1 || return 0
  jq -e '.hook_event_name == "SessionEnd"
    or (.hook_event_name == "SessionStart" and (.source == "startup" or .source == "clear"))' \
    <<<"$1" >/dev/null 2>&1 && rm -f "$summary"
  return 0
}

# The jq defs last_line: the last line of the turn that is not empty, last_sentence: the
# last sentence of that line, and wait_line: true when that sentence starts with "I wait
# for", "I still wait for", "I'm waiting for" or "I am still waiting for", and the line asks
# no question. Agents write a short state before the wait on the same line, and do not
# always keep the words "I wait for". A wait for you, your answer, the user, a review, an
# approval, a merge, a go-ahead or a PR "to be merged" is a wait for the user: it shows
# done. A "?" in a link is no question.
wait_line='def last_line: (.last_assistant_message // "") | split("\n")
  | map(select(test("\\S"))) | (last // "");
def last_sentence: [last_line | splits("(?<=[.!])\\s+")] | map(select(test("\\S")))
  | (last // "");
def wait_words: "^[\\s*_>]*I(( still)? wait|(\u0027m|\u2019m| am)( still)? waiting) for[\\s*_]+";
def user_words: "((you|your|the user|(an? |the )?(reviews?|approvals?|merges?|confirmations?|go-ahead))\\b|.*\\bto (be )?merged?\\b)";
def wait_line: (last_line | test("\\?(?![A-Za-z0-9%=&/#-])") | not) and (last_sentence
  | test(wait_words; "i") and (test(wait_words + user_words; "i") | not));'

# waits_for_own_work JSON [SWITCHBOARD]: a Stop (not a StopFailure) while a background
# subagent or workflow runs, whatever the last line says. Or, with no SWITCHBOARD, a Stop
# with a wait line, while a background task or a session cron can wake the agent.
waits_for_own_work() {
  case "$1" in *'"subagent"'* | *'"workflow"'* | *'wait for'* | *'aiting for'*) ;; *) return 1 ;; esac
  command -v jq >/dev/null 2>&1 || return 1
  jq -e --arg sb "${2:-}" "$wait_line"'
    .hook_event_name == "Stop"
    and ((.background_tasks // []) as $tasks
      | any($tasks[]; .type == "subagent" or .type == "workflow")
        or ($sb == "" and ($tasks + (.session_crons // []) | length > 0) and wait_line))
  ' <<<"$1" >/dev/null 2>&1
}

# waits_for_switchboard JSON: for a Stop with a wait line of a board worker that does not
# name the user, print the ids of the records to write: "wait", or "wait turn" while a
# background task or a session cron keeps the root record on working and the wait line
# names what the switchboard sends. Nothing for another wait line then. The switchboard
# service wakes the worker with a message, for example the end of the CI or the answer of
# another worker. A wait for the user, for example for a merge, shows done.
waits_for_switchboard() {
  [ "${BOARD_ROLE:-}" = worker ] || return 1
  case "$1" in *'wait for'* | *'aiting for'*) ;; *) return 1 ;; esac
  command -v jq >/dev/null 2>&1 || return 1
  jq -er "$wait_line"'select(.hook_event_name == "Stop" and wait_line
    and (last_line | test("\\bthe user\\b"; "i") | not))
    | if ((.background_tasks // []) + (.session_crons // []) | length > 0)
      then (last_sentence | select(test(wait_words
          + "(the |an? )?([\\w-]+ )?(CI|checks?|labels?|answers?|repl(y|ies)|messages?)\\b"; "i"))
        | "wait turn")
      else "wait" end' <<<"$1" 2>/dev/null
}

case "${1:-}" in
  end)
    input=$(cat)
    ids=$(waits_for_switchboard "$input") || ids=""
    if waits_for_own_work "$input" "$ids"; then
      [ -f "$mark" ] && clear_turn
      exit 0
    fi
    tty=$(find_tty) || exit 0
    case "$ids" in
      "wait turn") state=working report=$'\033]7501;id=wait:state=working\033\\\033]7501;id=turn:state=working:app=claude-code\033\\' ;;
      wait) state=working report=$'\033]7501;id=wait:state=working\033\\' ;;
      *) ids=turn state="done" report=$'\033]7501;id=turn:state=done:app=claude-code\033\\' ;;
    esac
    # Clear the records of the last end that this end does not write.
    old=""
    for o in $(mark_record); do
      case " $ids " in *" $o "*) ;; *) old="$old $o" ;; esac
    done
    report="$(clear_report "$old")$report"
    # The mark first: with no mark, no "start" would clear the record.
    { mkdir -p "$(dirname "$mark")" && printf '%s\n%s\n' "$tty" "$ids" >"$mark"; } 2>/dev/null || exit 0
    # One write, so the report does not mix with the output of the agent.
    printf '%s%s' "$report" "$(summary_report "$state")" >>"$tty" 2>/dev/null
    ;;
  start)
    # The block ID stays when a new claude starts in the pane: forget the sentence of the
    # old session, so that no turn sends it again. A resume keeps it: same session.
    if [ -f "$summary" ]; then
      input=$(cat)
      forget_old_summary "$input"
    fi
    [ -f "$mark" ] || exit 0
    [ -n "${input+set}" ] || input=$(cat)
    case "$input" in
      *'"agent_id"'*)
        command -v jq >/dev/null 2>&1 || exit 0
        [ -z "$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null)" ] || exit 0
        ;;
    esac
    clear_turn
    ;;
esac
exit 0
