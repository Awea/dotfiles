#!/usr/bin/env bash
# SessionStart hook (startup, resume) of a board task worker: check the MCP, database and
# TzKT logins of the board with board-ro check, and once more after a failure when the time
# allows it. On a failure of the last check, show it to the user in the pane and tell the
# worker. When all logins work, or outside a board, print nothing. Exit 0 always: a failed
# check never stops the worker. Argument auto: an automatic worker, which runs with no user.
set -uo pipefail
mode=${1:-task}
cat >/dev/null
if command -v board-ro >/dev/null 2>&1; then
  lines=$(board-ro check 2>&1)
  code=$?
  # A login can fail once at a start: only a second failure counts. The second check runs
  # only when it ends before the 30 s time-out of the hook, as the MCP part of a check can
  # take BOARD_CHECK_TIMEOUT (20 s).
  wait=${BOARD_LOGINS_RETRY_WAIT:-3}
  if [ "$code" -eq 1 ] && [ $((SECONDS + wait + ${BOARD_CHECK_TIMEOUT:-20})) -le 28 ]; then
    sleep "$wait"
    lines=$(board-ro check 2>&1)
    code=$?
  fi
else
  lines='board-ro: not on PATH. Fix: add the board-resources bin folder to PATH.'
  code=1
fi
[ "$code" -eq 1 ] || exit 0
# The user can fix a login after the start (gpg-unlock after a boot), so a failure here can
# be old when the work needs the login.
at=$(date -u +%H:%M)
text="The start check of the board logins at $at UTC found these failures:
$lines
The user sees them in the pane: do not tell them again. The user can fix a login after this check. When your work needs one of these logins, run board-ro check again (or the read itself). Tell a failure only when it still fails: then give its fix in one line, ask the user to fix it, and end your turn. Do the work that does not need these logins."
if [ "$mode" = auto ]; then
  text="The start check of the board logins at $at UTC found these failures:
$lines
You run with no user: do not wait for one. Do the work that does not need these logins. When the work needs one, run board-ro check again. When it still fails, stop and write your report with STATUS: STOP, and one line for each login that you need, with its fix."
fi
jq -n --arg m "Board logins fail at $at UTC:
$lines" --arg t "$text" \
  '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $t}}'
exit 0
