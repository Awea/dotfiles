#!/usr/bin/env bash
# direnv-wait.sh DIR LOG -- CMD...: run CMD with direnv exec DIR once direnv allows the
# .envrc of DIR. dispatch.sh start puts it in place of direnv exec when that .envrc is
# blocked: direnv exec would exit at once and close the worker tab with no word. The tab
# shows the command to run and waits. The user runs direnv allow: this script never allows
# an .envrc, so no text typed into the tab can allow one. While LOG has no exit line,
# dispatch.sh does not take the tab for a lost worker (setup_runs).
set -uo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
if [ $# -lt 4 ] || [ "$3" != -- ]; then
  printf 'usage: direnv-wait.sh DIR LOG -- CMD...\n' >&2
  exit 2
fi
dir=$1 log=$2
shift 3
printf 'direnv-wait: pid %s wait for direnv allow %s\n' "$$" "$dir" >"$log"
if envrc_blocked "$dir"; then
  printf 'direnv-wait: direnv blocks %s/.envrc, so the worker cannot start.\n' "$dir"
  printf 'direnv-wait: read that file, then run this command in another terminal:\n'
  printf '  direnv allow %q\n' "$dir"
  printf 'direnv-wait: the worker starts here when direnv allows the file.\n'
  while envrc_blocked "$dir"; do sleep "${DIRENV_WAIT_EVERY:-2}"; done
fi
printf 'direnv-wait: exit 0\n' >>"$log"
exec direnv exec "$dir" "$@"
