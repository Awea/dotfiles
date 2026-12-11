#!/usr/bin/env bats
# The keys of init.lua: Renux reads the typed character with its US name, on Linux and on
# the Mac, so init.lua binds one key set on all hosts.
# Run: bats config/rex/test/

setup() {
  bats_require_minimum_version 1.5.0
  lua="$BATS_TEST_DIRNAME/../init.lua"
}

@test "init.lua binds one key set on all hosts" {
  run ! grep -qE '\bmac\b' "$lua"
  run ! grep -qF '[Digit' "$lua"
  run ! grep -qF '[Quote]' "$lua"
}

@test "ctrl+b % splits right and ctrl+b \" splits down, as Renux names them on AZERTY" {
  grep -qxF 'prefix["shift+5"] = { "pane.split", { direction = "right" } }' "$lua"
  grep -qxF "prefix[\"shift+'\"] = { \"pane.split\", { direction = \"down\" } }" "$lua"
}

@test "the Linux keys with no prefix are bound on all hosts" {
  grep -qF 'rex.bind("ctrl+shift+t", "client.tab.new")' "$lua"
  run ! grep -qF 'if not mac then' "$lua"
}

@test "rex config check loads init.lua" {
  command -v rex >/dev/null || skip "no rex"
  REX_CONFIG="$lua" run rex config check
  [ "$status" -eq 0 ]
}
