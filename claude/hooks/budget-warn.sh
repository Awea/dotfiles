#!/usr/bin/env bash
# PostToolUse hook (each tool): warns the session once at $30 of cost and once at 150k
# context tokens, and tells it to ask the user for a card split, a new session from a
# handoff note, or to continue. Long sessions are half of the Claude cost.
#
# The model does not see the status line, so claude/statusline.sh writes "<cost> <tokens>"
# to claude-budget/<session_id> in the state folder, and this hook reads it. A mark file
# <session_id>.cost or <session_id>.ctx keeps each warning to one time. Each warning also
# removes the files older than 7 days: nothing else removes the files of an old session.
#
# Trust: the hook trusts the state file. Each process of the user can write it: a fake
# can add one warning to a session or hide one. It cannot run a command.
#
# No warning for the orchestrator (it has its own compact rules) and for a subagent call.
# A worker gets no context warning: it compacts by itself near 150k (dispatch.sh).
# Known limits: a session with no status line (claude -p) gets no warning. A resume or a
# /clear starts the cost of Claude Code at 0 again.
set -u
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"

[ "${BOARD_ROLE:-}" = orchestrator ] && exit 0

id=$(jq -r 'select(.agent_id == null) | .session_id // empty' 2>/dev/null) || exit 0
[[ $id =~ ^[A-Za-z0-9-]+$ ]] || exit 0
dir="${XDG_STATE_HOME:-$HOME/.local/state}/claude-budget"
[ -f "$dir/$id" ] || exit 0

read -r cost tokens _ <"$dir/$id" 2>/dev/null || exit 0
[[ ${cost:-} =~ ^[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?$ ]] || exit 0
[[ ${tokens:-} =~ ^[0-9]+$ ]] || exit 0

# mark NAME: make the mark file NAME, and fail when it exists or cannot be made. The
# noclobber make is atomic: of the parallel tool calls of one turn, only one warns.
mark() { (set -C && : >"$dir/$id.$1") 2>/dev/null; }

measures=
if [ ! -e "$dir/$id.cost" ] && awk -v c="$cost" 'BEGIN { exit !(c + 0 >= 30) }' && mark cost; then
  measures=$(awk -v c="$cost" 'BEGIN { printf "$%.2f of cost", c }')
fi
if [ "${BOARD_ROLE:-}" != worker ] && [ ! -e "$dir/$id.ctx" ] && [ "$tokens" -ge 150000 ] && mark ctx; then
  ctx=$(awk -v t="$tokens" 'BEGIN { printf "%dk tokens of context", int(t / 1000 + 0.5) }')
  measures="${measures:+$measures and }$ctx"
fi
[ -n "$measures" ] || exit 0

find "$dir" -maxdepth 1 -type f -mtime +6 -delete 2>/dev/null

text="This session reached $measures. Long sessions are half of the Claude cost. Finish the current step, then stop and ask the user to pick one:"
handoff='write a handoff note in the form of ~/.claude/skills/handoff/SKILL.md'
if [ "${BOARD_ROLE:-}" = worker ]; then
  text="$text 1. Split the card: finish the current part, and write the rest as new tasks in your report. 2. A new session: $handoff, and write one new task \"Continue <card title>\" with the note path on its context line. 3. Continue in this session. For 1 and 2, then write your report with the start question of your first prompt."
else
  text="$text 1. A new session: $handoff, and give its path. 2. Continue in this session."
fi
jq -nc --arg t "$text" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $t}}'
exit 0
