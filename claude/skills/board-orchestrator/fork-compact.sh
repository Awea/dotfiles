#!/usr/bin/env bash
# fork-compact.sh OLD NEW LOG TITLE -- CMD...: make the session NEW as a compacted fork of
# the session OLD, with the next task TITLE as the focus, then run CMD in place of this
# shell. dispatch.sh start --from puts it before the worker claude: the terminal opens at
# once and shows the compact, and the worker starts with the knowledge of the old worker in
# a short summary. When the compact works, each "--session-id NEW" of CMD becomes
# "--resume NEW". When it fails, takes more than FORK_COMPACT_LIMIT seconds (600) or gets
# a Ctrl-C, CMD runs as given: a fresh worker. The last line of LOG gives the exit status.
set -uo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
if [ $# -lt 5 ] || [ "$5" != -- ]; then
  printf 'usage: fork-compact.sh OLD NEW LOG TITLE -- CMD...\n' >&2
  exit 2
fi
old=$1 new=$2 log=$3 title=$4
shift 5
limit=${FORK_COMPACT_LIMIT:-600}
focus="Keep what you need for the next task: $title. Keep the files, the decisions, the commands and the facts of the user that bear on it. Drop the work of the old card that is done, unless the next task needs it."
printf 'fork-compact: compact of the session %s for: %s\n' "$old" "$title" | tee "$log"
# A background job of a script ignores SIGINT: a Ctrl-C in the terminal stops the compact
# through this trap, and the worker starts fresh.
pid=""
trap '[ -z "$pid" ] || kill "$pid" 2>/dev/null' INT
# FORK_COMPACT=1: hooks/compact.sh gives no text to this headless run. Its text is for a
# worker that continues its own card.
FORK_COMPACT=1 claude -p --resume "$old" --fork-session --session-id "$new" "/compact $focus" \
  </dev/null > >(tee -a "$log") 2>&1 &
pid=$!
# The watchdog has no open terminal or pipe: a test run does not wait for it.
(
  n=0
  while kill -0 "$pid" 2>/dev/null; do
    [ "$n" -lt "$limit" ] || { kill "$pid" 2>/dev/null; exit 0; }
    sleep 1
    n=$((n + 1))
  done
) </dev/null >/dev/null 2>&1 &
wait "$pid"
status=$?
# After a Ctrl-C, wait returns before the killed claude ends: it can still write NEW.
while kill -0 "$pid" 2>/dev/null; do wait "$pid"; done
trap - INT
transcript=$(find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" -mindepth 2 -maxdepth 2 -name "$new.jsonl" 2>/dev/null | head -n 1)
if [ "$status" -eq 0 ] && [ -z "$transcript" ]; then
  printf 'fork-compact: no transcript of the session %s\n' "$new" | tee -a "$log"
  status=1
fi
if [ "$status" -eq 0 ]; then
  # The guard and start_approvals skip these lines: they are a copy of OLD.
  lines=$(fork_lines_path "$new") && mkdir -p "$(dirname "$lines")" &&
    wc -l <"$transcript" | tr -d ' ' >"$lines"
elif [ -n "$transcript" ]; then
  # claude refuses --session-id NEW while NEW has a transcript: the fresh worker needs it gone.
  mv "$transcript" "$transcript.failed-fork"
fi
# dispatch.sh reads this last line: the compact ended (setup_runs).
printf 'fork-compact: exit %s\n' "$status" >>"$log"
printf 'fork-compact: exit %s\n' "$status"
cmd=("$@")
if [ "$status" -eq 0 ]; then
  cmd=()
  while [ $# -gt 0 ]; do
    if [ "$1" = --session-id ] && [ "${2:-}" = "$new" ]; then
      cmd+=(--resume "$new")
      shift 2
    else
      cmd+=("$1")
      shift
    fi
  done
else
  printf 'fork-compact: the worker starts fresh\n'
fi
exec "${cmd[@]}"
