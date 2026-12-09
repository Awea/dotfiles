#!/usr/bin/env bats
# ctrl+z in init.lua: the key does nothing when Claude Code is the program in front of
# the pane, and goes to any other program. The tests run init.lua in the Lua of Rex (rex
# config check runs a file), with the fake session of fake-rex.lua.

setup() {
  command -v rex >/dev/null || skip "no rex"
}

# lua CODE: run CODE after F.load(init.lua) of the fake, with the pane a.
lua() {
  local f="$BATS_TEST_TMPDIR/t.lua"
  cat >"$f" <<LUA
local F = dofile("$BATS_TEST_DIRNAME/fake-rex.lua")
F.load("$BATS_TEST_DIRNAME/../init.lua", { { "alpha", "a" } })
$1
os.exit(0)
LUA
  run rex config check "$f"
  if [ "$status" -ne 0 ]; then printf '%s\n' "$output" >&2; fi
  [ "$status" -eq 0 ]
}

@test "ctrl+z does nothing when Claude Code is in front of the pane" {
  lua '
  F.process.a = { foreground = { name = "2.1.335", path = "/home/u/.local/share/claude/versions/2.1.335",
    invoked_path = "/home/u/.local/bin/claude", argv0 = "/home/u/.local/bin/claude" } }
  F.eq(F.press("ctrl+z", "a"), true, "taken")'
}

@test "ctrl+z goes to the shell and to Fresh" {
  lua '
  F.process.a = { foreground = { name = "zsh", path = "/usr/bin/zsh", invoked_path = "/usr/bin/zsh", argv0 = "-zsh" } }
  F.eq(F.press("ctrl+z", "a"), false, "shell")
  F.process.a = { foreground = { name = "fresh", invoked_path = "/home/u/.local/bin/fresh", argv0 = "fresh" } }
  F.eq(F.press("ctrl+z", "a"), false, "fresh")'
}

@test "ctrl+z goes to the pane when Rex does not know its program" {
  lua '
  F.eq(F.press("ctrl+z", "a"), false, "no process")
  F.fail["block.method"] = "not found"
  F.eq(F.press("ctrl+z", "a"), false, "error")'
}
