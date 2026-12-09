#!/usr/bin/env bash
# ctrl+b shift+f in Renux: a new claude session for a board orchestrator, in its pane
# (board.sh fresh). The workers keep running. With one board running, restart it at once.
# With more, pick it with one key (1 to 9, in order).
#
#   board-fresh.sh DIR SESSION BLOCK CLIENT
set -euo pipefail
# shellcheck source=SCRIPTDIR/board-popup.sh
source "$(dirname "$(readlink -f "$0")")/board-popup.sh"

board_popup "Start a fresh board orchestrator" fresh running \
  'to_entries[] | "\(.key + 1)\t\(.value)"' "No board orchestrator runs." yes "${4:-}"
