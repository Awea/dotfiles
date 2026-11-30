#!/usr/bin/env bash
# board-wake.sh: after a Rex server start, run dispatch.sh wake for each board with an
# orchestrator. Rex resumes the claude of each board pane (Program Resume, the hook of
# rex skill setup), idle: wake tells the panes whose turn the restart cut to continue, and
# tells the orchestrator which workers Rex did not resume. Rex brings back a board view
# pane as a shell: wake starts the board view in it again.
#
# init.lua starts it at each config load. rex config check runs init.lua too: a run whose
# parent is not the server exits at once. A config reload of the same server does nothing:
# the stamp file keeps the pid and the start time of the server that had its wake, and a
# server that started more than 10 minutes ago gets no wake. Each rex
# call has --autostart=false: it never starts a server. The output of each wake goes to
# $(state_dir)/rex/wake.log.
set -uo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"
here="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
# shellcheck source=lib.sh source-path=SCRIPTDIR
source "$here/lib.sh"
dispatch=${DISPATCH_SH:-$here/dispatch.sh}

status=$("${REX[@]}" server status 2>/dev/null) || exit 0
pid=$(awk '$1 == "pid:" { print $2 }' <<<"$status")
started=$(awk '$1 == "started:" { print $2 }' <<<"$status")
[ -n "$pid" ] || exit 0
[ "${BOARD_WAKE_ANY_PARENT:-}" = 1 ] || [ "$PPID" = "$pid" ] || exit 0
# Only a server that started a short time ago (BOARD_WAKE_RECENT seconds, 600) restored
# its panes: a config reload of an older server, with no stamp yet, cut no turn.
jq -en --arg s "$started" --argjson r "${BOARD_WAKE_RECENT:-600}" \
  '($s | sub("\\.[0-9]+"; "") | fromdateiso8601) as $t | now - $t < $r' >/dev/null 2>&1 || exit 0

dir="$(state_dir)/rex"
mkdir -p "$dir"
stamp="$pid $started"
[ "$(cat "$dir/wake-stamp" 2>/dev/null)" != "$stamp" ] || exit 0
printf '%s\n' "$stamp" >"$dir/wake-stamp"

for f in "$(state_dir)"/orchestrator-*; do
  [ -f "$f" ] || continue
  board=$(cut -f2 "$f")
  [ -n "$board" ] || continue
  {
    printf '%s wake %s\n' "$(date '+%Y-%m-%dT%H:%M:%S')" "$board"
    "$dispatch" wake "$board" 2>&1
  } >>"$dir/wake.log" &
done
wait
