#!/usr/bin/env bats
# The actions of init.lua. The Rex Mac app runs them on the Mac, also for a pane of a
# remote host: os.getenv("HOME") there is the HOME of the Mac.

load helper

@test "the pane commands of init.lua find their scripts with the HOME of the pane host" {
  local lua="$BIN/../init.lua"
  run grep -nE '(bin|home) \.\. ' "$lua"
  [ "$status" -eq 1 ]
  # Only the start of board-wake.sh on the server that loads the file uses its HOME.
  [ "$(grep -c 'os.getenv("HOME")' "$lua")" -eq 1 ]
  grep -q 'os.getenv("HOME") .. "/.claude/skills/board-orchestrator/board-wake.sh"' "$lua"
}

# host_bin_sh: the sh text of host_bin in init.lua, run with sh as the pane host does.
host_bin_sh() {
  sed -n "s/^local host_sh = '\\(.*\\)'\$/\\1/p" "$BIN/../init.lua"
}

@test "host_bin runs bin/SCRIPT of the pane host with its arguments, and HOME for no folder" {
  local sh
  sh=$(host_bin_sh)
  [ -n "$sh" ]
  mkdir -p "$HOME/.config/rex/bin"
  printf '#!/bin/sh\necho "args: $*"\n' >"$HOME/.config/rex/bin/x.sh"
  chmod +x "$HOME/.config/rex/bin/x.sh"
  run sh -c "$sh" x.sh /some/dir ses blk cli
  [ "$output" = "args: /some/dir ses blk cli" ]
  run sh -c "$sh" x.sh "" ses blk ""
  [ "$output" = "args: $HOME ses blk " ]
}
