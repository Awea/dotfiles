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
# background tasks (a shell, a monitor, a teammate) or a session cron, the last line of
# the turn must start with "I wait for" or "I still wait for" and end on no question: a
# dev server in a background shell never wakes the agent. With no such work, nothing
# wakes the agent: it shows done. A StopFailure always shows done.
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
# background shell or cron, with no "I wait for" or "I still wait for" line, or with an
# "I wait for you" line), shows done until it ends. A "claude -p" that the agent runs in its
# Bash tool inherits REX_BLOCK, and its Stop marks the pane of the agent done until the next
# tool call of the agent.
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

# clear_turn: clear the turn record and the mark.
clear_turn() {
  local tty
  tty=${REX_TURN_TTY:-$(cat "$mark" 2>/dev/null)}
  rm -f "$mark"
  [ -n "$tty" ] || return 0
  printf '\033]7501;state=clear:id=turn\033\\%s' "$(summary_report working)" >>"$tty" 2>/dev/null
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

# waits_for_own_work JSON: a Stop (not a StopFailure) while a background subagent or
# workflow runs, whatever the last line says. Or a Stop whose last line starts with
# "I wait for" or "I still wait for", not followed by "you" or "your", and asks no question, while a
# background task or a session cron can wake the agent.
waits_for_own_work() {
  case "$1" in *'"subagent"'* | *'"workflow"'* | *'wait for'*) ;; *) return 1 ;; esac
  command -v jq >/dev/null 2>&1 || return 1
  jq -e '
    .hook_event_name == "Stop"
    and ((.background_tasks // []) as $tasks
      | any($tasks[]; .type == "subagent" or .type == "workflow")
        or (($tasks + (.session_crons // []) | length > 0)
          and ((.last_assistant_message // "") | split("\n")
               | map(select(test("\\S"))) | (last // "")
               | test("^[\\s*_>]*I (still )?wait for\\b")
                 and (test("^[\\s*_>]*I (still )?wait for[\\s*_]+your?\\b") | not)
                 and (test("\\?[\\s*_`]*$") | not))))
  ' <<<"$1" >/dev/null 2>&1
}

case "${1:-}" in
  end)
    input=$(cat)
    if waits_for_own_work "$input"; then
      [ -f "$mark" ] && clear_turn
      exit 0
    fi
    tty=$(find_tty) || exit 0
    # The mark first: with no mark, no "start" would clear the record.
    { mkdir -p "$(dirname "$mark")" && printf '%s\n' "$tty" >"$mark"; } 2>/dev/null || exit 0
    # One write, so the report does not mix with the output of the agent.
    printf '\033]7501;id=turn:state=done:app=claude-code\033\\%s' "$(summary_report "done")" >>"$tty" 2>/dev/null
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
