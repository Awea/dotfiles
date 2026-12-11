#!/usr/bin/env bash
# ctrl+b d in Renux and in the Rex Mac app: run herdr-reviewr on DIR in this Rex pane. Its
# herdr calls go to herdr-shim, with the session, window and block of this pane as the
# Herdr ids.
#
#   reviewr.sh DIR [BASE]
#   reviewr.sh --pick BLOCK CWD
#
# reviewr opens in the branch scope (config/rex/reviewr). With BASE: on BASE (--base).
#
# --pick: the ctrl+b d action of init.lua. The Mac Renux runs the action on the Mac, also
# for a pane of a remote host, so the pick runs here, on the host of the pane. reviewr-pick
# gives DIR and BASE for the pane BLOCK in the folder CWD (the HOME when CWD is empty or
# not a folder here). This pane gets the label "reviewr DIR [BASE]" and zooms itself. When
# another pane of this window has that label, the script focuses and zooms that pane, and
# closes this pane. Only this script zooms the new pane: a zoom of the action could race
# the close.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"
here=$(dirname "$(readlink -f "$0")")

# reviewr_bin: herdr-reviewr from PATH (scripts/programs/herdr-reviewr installs it).
reviewr_bin() {
  if [ -n "${REVIEWR_BIN:-}" ]; then printf '%s\n' "$REVIEWR_BIN"; return; fi
  command -v herdr-reviewr
}

# blocks: the blocks of the session of this pane, as session.list_blocks gives them.
blocks() {
  rex api call session.list_blocks "$(jq -cn --arg s "${REX_SESSION:-}" '{session_id: $s}')"
}

# call METHOD ARGS...: rex api call METHOD in the session of this pane, with the jq -n
# ARGS as its JSON. $s in the jq filter is the session.
call() {
  local method=$1
  shift
  rex api call "$method" "$(jq -cn --arg s "${REX_SESSION:-}" "$@")"
}

# shellcheck disable=SC2016 # The $ names in the jq filters are jq names.
if [ "${1:-}" = --pick ]; then
  cwd=${3-}
  { [ -n "$cwd" ] && [ -d "$cwd" ]; } || cwd=$HOME
  picked=$("$here/reviewr-pick" "${2:?usage: reviewr.sh --pick BLOCK CWD}" "$cwd")
  dir=$(printf '%s\n' "$picked" | sed -n 1p)
  base=$(printf '%s\n' "$picked" | sed -n 2p)
  label="reviewr $dir${base:+ $base}"
  if [ -n "${REX_SESSION:-}" ] && [ -n "${REX_BLOCK:-}" ]; then
    list=$(blocks) || list='{"blocks":[]}'
    old=$(printf '%s\n' "$list" | jq -r --arg me "$REX_BLOCK" --arg l "$label" '
      (.blocks[] | select(.block_id == $me) | .window_id) as $w
      | first(.blocks[] | select(.window_id == $w and .label == $l and .block_id != $me)
        | .block_id) // empty') || old=
    if [ -n "$old" ]; then
      call session.focus_block --arg b "$old" '{session_id: $s, block_id: $b}' >/dev/null || true
      call session.zoom_block --arg b "$old" '{session_id: $s, block_id: $b, zoom: true}' >/dev/null || true
      exec rex api call block.close "$(jq -cn --arg s "$REX_SESSION" --arg b "$REX_BLOCK" '{session_id: $s, block_id: $b}')"
    fi
    call session.set_block_label --arg b "$REX_BLOCK" --arg l "$label" \
      '{session_id: $s, block_id: $b, label: $l}' >/dev/null || true
    call session.zoom_block --arg b "$REX_BLOCK" '{session_id: $s, block_id: $b, zoom: true}' >/dev/null || true
  fi
  cd "$dir"
  set -- "$dir" ${base:+"$base"}
fi

if ! bin=$(reviewr_bin); then
  printf 'reviewr.sh: herdr-reviewr is not installed.\n' >&2
  exec "${SHELL:-sh}"
fi
flags=()
if [ -n "${2:-}" ]; then flags=(--base "$2"); fi
window=$(blocks | jq -r --arg b "${REX_BLOCK:-}" '.blocks[] | select(.block_id == $b) | .window_id') || window=
HERDR_BIN_PATH="$here/herdr-shim" \
  HERDR_WORKSPACE_ID=${REX_SESSION:-} \
  HERDR_TAB_ID=$window \
  HERDR_PANE_ID=${REX_BLOCK:-} \
  HERDR_PLUGIN_CONFIG_DIR="$(cd "$here/../reviewr" && pwd)" \
  exec "$bin" ${flags[@]+"${flags[@]}"} "${1:?usage: reviewr.sh DIR [BASE]}"
