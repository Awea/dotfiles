#!/usr/bin/env bats
# Tests for the Makefile rule of ~/.claude/settings.json: a plain file moves to a backup,
# then the link to claude/settings.json takes its place.
# Run: bats claude/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
MAKEFILE="${SETTINGS_LINK_MAKEFILE:-$REPO/Makefile}"

setup() {
  H="$BATS_TEST_TMPDIR/home"
  mkdir -p "$H/.claude"
}

# link: run the settings rule with HOME=$H. The Makefile links to $(PWD).
link() { run bash -c 'cd "$1" && make -s -f "$2" HOME="$3" "$3/.claude/settings.json"' _ "$REPO" "$MAKEFILE" "$H"; }

@test "make moves a plain settings file to a backup and links the dotfiles file" {
  printf '{"old":true}\n' >"$H/.claude/settings.json"
  link
  [ "$status" -eq 0 ]
  [ -L "$H/.claude/settings.json" ]
  [ "$(readlink "$H/.claude/settings.json")" = "$REPO/claude/settings.json" ]
  backups=("$H"/.claude/settings.json.before-dotfiles-*)
  [ "${#backups[@]}" -eq 1 ]
  [ "$(cat "${backups[0]}")" = '{"old":true}' ]
}

@test "make keeps the link and makes no backup on a second run" {
  link
  [ "$status" -eq 0 ]
  link
  [ "$status" -eq 0 ]
  [ -L "$H/.claude/settings.json" ]
  [ "$(readlink "$H/.claude/settings.json")" = "$REPO/claude/settings.json" ]
  run bash -c 'ls "$1"/.claude/settings.json.before-dotfiles-* 2>/dev/null'
  [ -z "$output" ]
}

@test "make keeps a working link to another checkout" {
  mkdir -p "$BATS_TEST_TMPDIR/main/claude"
  printf '{}\n' >"$BATS_TEST_TMPDIR/main/claude/settings.json"
  ln -s "$BATS_TEST_TMPDIR/main/claude/settings.json" "$H/.claude/settings.json"
  link
  [ "$status" -eq 0 ]
  [ "$(readlink "$H/.claude/settings.json")" = "$BATS_TEST_TMPDIR/main/claude/settings.json" ]
}

@test "make replaces a dangling link" {
  ln -s "$BATS_TEST_TMPDIR/gone/claude/settings.json" "$H/.claude/settings.json"
  link
  [ "$status" -eq 0 ]
  [ "$(readlink "$H/.claude/settings.json")" = "$REPO/claude/settings.json" ]
}
