#!/usr/bin/env bats
# Tests that a zsh in a Rex pane gets the display of the desktop session.
# With linger, the Rex server can start at boot, before the desktop login.
# Its panes then have no DISPLAY, and `pass -c` fails. ~/.zshenv reads the
# display from the systemd user manager.
# Run: ASDF_BATS_VERSION=1.8.2 bats system/test/rex-display.bats

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
ZSHENV="$REPO/zsh/zshenv.symlink"
ZSH_BIN="$(command -v zsh)"

setup() {
  T="$BATS_TEST_TMPDIR/home"
  BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$T/zdotdir" "$BIN"
  ln -s "$ZSHENV" "$T/zdotdir/.zshenv"
  fake_systemctl 'HOME=/home/x\nDISPLAY=:1\nXAUTHORITY=/run/user/1000/gdm/Xauthority\nLANG=C\n'
}

# A fake systemctl that prints $1 as the environment of the user manager.
# printf %b turns each \n of $1 into a line.
fake_systemctl() {
  printf '%b' "$1" >"$BIN/user-env"
  printf '#!/bin/sh\n[ "$1 $2" = "--user show-environment" ] || exit 1\ncat "%s"\n' "$BIN/user-env" >"$BIN/systemctl"
  chmod +x "$BIN/systemctl"
}

# Run a `zsh -c` with the linked ~/.zshenv and print the display variables.
show() {
  env -i HOME="$T" PATH="$BIN:/usr/bin:/bin" ZDOTDIR="$T/zdotdir" "$@" \
    "$ZSH_BIN" -c 'print -r -- "${DISPLAY-}|${WAYLAND_DISPLAY-}|${XAUTHORITY-}|${LANG-}"'
}

@test "a Rex pane with no display gets the X11 display of the user manager" {
  run show REX_BLOCK=block:1
  [ "$status" -eq 0 ]
  [ "$output" = ":1||/run/user/1000/gdm/Xauthority|" ]
}

@test "a Rex pane gets the Wayland display and skips an empty value" {
  fake_systemctl 'DISPLAY=\nWAYLAND_DISPLAY=wayland-0\n'
  run show REX_BLOCK=block:1
  [ "$status" -eq 0 ]
  [ "$output" = "|wayland-0||" ]
}

@test "a value that systemd quotes is unquoted" {
  fake_systemctl "DISPLAY=:1\nXAUTHORITY=\$'/run/a b'\n"
  run show REX_BLOCK=block:1
  [ "$status" -eq 0 ]
  [ "$output" = ":1||/run/a b|" ]
}

@test "a Rex pane with a display keeps it" {
  run show REX_BLOCK=block:1 DISPLAY=:0
  [ "$status" -eq 0 ]
  [ "$output" = ":0|||" ]
}

@test "a Rex pane on Wayland keeps its display" {
  run show REX_BLOCK=block:1 WAYLAND_DISPLAY=wayland-0
  [ "$status" -eq 0 ]
  [ "$output" = "|wayland-0||" ]
}

@test "a shell out of Rex, for example over ssh, gets no display" {
  run show
  [ "$status" -eq 0 ]
  [ "$output" = "|||" ]
}

@test "a host with no systemctl, for example macOS, starts with no error and no display" {
  rm "$BIN/systemctl"
  # A PATH with no systemctl: /usr/bin has the real one on Linux.
  run show REX_BLOCK=block:1 PATH="$BIN"
  [ "$status" -eq 0 ]
  [ "$output" = "|||" ]
}
