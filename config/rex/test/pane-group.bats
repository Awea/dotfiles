#!/usr/bin/env bats
# The group actions of init.lua: ctrl+b m marks a pane, ctrl+b shift+m moves the marked
# panes into a new group tab, ctrl+b shift+u moves them back. The tests run the actions in
# the Lua of Rex (rex config check runs a file), with the fake session of fake-rex.lua.

setup() {
  command -v rex >/dev/null || skip "no rex"
}

# lua CODE: run CODE after F.load(init.lua, TABS) of the fake. The tabs:
# - orchestrator: the board view bv above the orchestrator o
# - alpha: the worker a above its shell a2, beta: b above b2, gamma: c left of cf
# - delta: d alone, epsilon: e left of e2.
lua() {
  local f="$BATS_TEST_TMPDIR/t.lua"
  cat >"$f" <<LUA
local F = dofile("$BATS_TEST_DIRNAME/fake-rex.lua")
F.load("$BATS_TEST_DIRNAME/../init.lua", {
  { "orchestrator", { "v", 0.5, "bv", "o" } },
  { "alpha", { "v", 0.7, "a", "a2" } },
  { "beta", { "v", 0.6, "b", "b2" } },
  { "gamma", { "h", 0.5, "c", "cf" } },
  { "delta", "d" },
  { "epsilon", { "h", 0.5, "e", "e2" } },
}, { bv = "board view", cf = "fresh" })
$1
os.exit(0)
LUA
  run rex config check "$f"
  if [ "$status" -ne 0 ]; then printf '%s\n' "$output" >&2; fi
  [ "$status" -eq 0 ]
}

# Renux shows the title of the program in the pane title, not the block label: the tab
# label in the sidebar shows the mark.
@test "ctrl+b m marks the pane: its label and its tab name get a dot" {
  lua '
  F.eq(F.run("pane_mark", "a"), true, "run")
  F.eq(F.label("a"), "● alpha", "label")
  F.eq(F.tabs(), "orchestrator,● alpha,beta,gamma,delta,epsilon", "tabs")'
}

@test "ctrl+b m on a marked pane removes the mark" {
  lua '
  F.run("pane_mark", "a")
  F.eq(F.run("pane_mark", "a"), true, "run")
  F.eq(F.label("a"), "shell", "label")
  F.eq(F.tabs(), "orchestrator,alpha,beta,gamma,delta,epsilon", "tabs")'
}

@test "ctrl+b m on 2 panes of a tab gives the tab one dot, and it stays while one is marked" {
  lua '
  F.run("pane_mark", "a")
  F.run("pane_mark", "a2")
  F.eq(F.label("a2"), "● alpha", "label a2")
  F.eq(F.tabs(), "orchestrator,● alpha,beta,gamma,delta,epsilon", "tabs")
  F.run("pane_mark", "a")
  F.eq(F.tabs(), "orchestrator,● alpha,beta,gamma,delta,epsilon", "tabs after one unmark")
  F.run("pane_mark", "a2")
  F.eq(F.tabs(), "orchestrator,alpha,beta,gamma,delta,epsilon", "tabs after both")'
}

@test "ctrl+b m refuses the orchestrator pane" {
  lua '
  local ok, err = F.run("pane_mark", "o")
  F.eq(ok, false, "run")
  F.eq(err:find("orchestrator") ~= nil, true, "error " .. tostring(err))
  F.eq(F.label("o"), "shell", "label")
  F.eq(F.changes(), "", "changes")'
}

@test "ctrl+b m refuses a pane with its own label, such as the board view" {
  lua '
  local ok, err = F.run("pane_mark", "cf")
  F.eq(ok, false, "run")
  F.eq(err:find("fresh") ~= nil, true, "error " .. tostring(err))
  F.eq(F.label("cf"), "fresh", "label")'
}

@test "ctrl+b shift+m with no marked pane changes nothing" {
  lua '
  local ok, err = F.run("pane_group", "a")
  F.eq(ok, false, "run")
  F.eq(err:find("ctrl%+b m") ~= nil, true, "error " .. tostring(err))
  F.eq(F.changes(), "", "changes")'
}

@test "ctrl+b shift+m moves each marked pane and its pane below into a column of a new tab" {
  lua '
  F.run("pane_mark", "a")
  F.run("pane_mark", "b")
  F.calls = {}
  F.eq(F.run("pane_group", "a"), true, "run")
  F.eq(F.tabs(), "orchestrator,gamma,delta,epsilon,group: alpha, beta", "tabs")
  F.eq(F.tree("group: alpha, beta"), "h0.50(v0.70(a,a2),v0.60(b,b2))", "tree")
  F.eq(F.label("a"), "group: alpha", "label a")
  F.eq(F.label("b"), "group: beta", "label b")
  F.eq(F.label("a2"), "shell", "label a2")
  F.eq(F.active(), "group: alpha, beta", "active")
  F.eq(F.focused(), "a", "focused")
  F.eq(F.changes():match("^[^,]*"), "session.new_window", "first change")'
}

@test "ctrl+b shift+m gives each of 3 columns the same width" {
  lua '
  F.run("pane_mark", "a")
  F.run("pane_mark", "b")
  F.run("pane_mark", "d")
  F.eq(F.run("pane_group", "d"), true, "run")
  F.eq(F.tree("group: alpha, beta, delta"), "h0.33(v0.70(a,a2),h0.50(v0.60(b,b2),d))", "tree")
  F.eq(F.focused(), "d", "focused")'
}

@test "ctrl+b shift+m leaves a pane on the right in its tab" {
  lua '
  F.run("pane_mark", "c")
  F.run("pane_mark", "d")
  F.eq(F.run("pane_group", "c"), true, "run")
  F.eq(F.tree("group: gamma, delta"), "h0.50(c,d)", "tree")
  F.eq(F.tree("gamma"), "cf", "gamma")'
}

@test "ctrl+b shift+m does not take a marked pane below as the pane below" {
  lua '
  F.run("pane_mark", "a")
  F.run("pane_mark", "a2")
  F.eq(F.run("pane_group", "a"), true, "run")
  F.eq(F.tree("group: alpha, alpha"), "h0.50(a,a2)", "tree")'
}

@test "ctrl+b shift+m takes as the pane below only a pane with the label shell" {
  lua '
  F.setlabel("a2", "picture")
  F.run("pane_mark", "a")
  F.eq(F.run("pane_group", "a"), true, "run")
  F.eq(F.tree("group: alpha"), "a", "tree")
  F.eq(F.tree("alpha"), "a2", "alpha")'
}

@test "ctrl+b shift+m opens no tab when the first move fails" {
  lua '
  F.run("pane_mark", "a")
  F.fail["session.move_block"] = "conflict: the window is full"
  local ok, err = F.run("pane_group", "a")
  F.eq(ok, false, "run")
  F.eq(err, "conflict: the window is full", "error")
  F.eq(F.tabs(), "orchestrator,● alpha,beta,gamma,delta,epsilon", "tabs")'
}

@test "ctrl+b m refuses a pane of a group tab" {
  lua '
  F.run("pane_mark", "a")
  F.run("pane_group", "a")
  local ok, err = F.run("pane_mark", "a2")
  F.eq(ok, false, "run")
  F.eq(err:find("group") ~= nil, true, "error " .. tostring(err))
  F.eq(F.label("a2"), "shell", "label")
  F.eq(F.tabs(), "orchestrator,beta,gamma,delta,epsilon,group: alpha", "tabs")'
}

@test "ctrl+b shift+u moves each column to a new tab with its name" {
  lua '
  F.run("pane_mark", "a")
  F.run("pane_mark", "b")
  F.run("pane_group", "a")
  F.eq(F.run("pane_ungroup", "a"), true, "run")
  F.eq(F.tabs(), "orchestrator,gamma,delta,epsilon,alpha,beta", "tabs")
  F.eq(F.tree("alpha"), "v0.70(a,a2)", "alpha")
  F.eq(F.tree("beta"), "v0.60(b,b2)", "beta")
  F.eq(F.label("a"), "shell", "label a")
  F.eq(F.label("b"), "shell", "label b")
  F.eq(F.active(), "alpha", "active")
  F.eq(F.focused(), "a", "focused")'
}

@test "ctrl+b shift+u moves back all columns of a group tab whose name is cut" {
  lua '
  local long = string.rep("x", 37)
  F.retab("alpha", long .. "-one")
  F.retab("beta", long .. "-two")
  F.retab("delta", long .. "-six")
  F.run("pane_mark", "a")
  F.run("pane_mark", "b")
  F.run("pane_mark", "d")
  F.run("pane_group", "a")
  F.eq(F.run("pane_ungroup", "a"), true, "run")
  F.eq(F.tabs(), "orchestrator,gamma,epsilon," .. long .. "-one," .. long .. "-two," .. long .. "-six", "tabs")'
}

@test "ctrl+b shift+u puts 2 columns with one name in one tab" {
  lua '
  F.run("pane_mark", "a")
  F.run("pane_mark", "a2")
  F.run("pane_group", "a")
  F.eq(F.run("pane_ungroup", "a"), true, "run")
  F.eq(F.tabs(), "orchestrator,beta,gamma,delta,epsilon,alpha", "tabs")
  F.eq(F.tree("alpha"), "h0.50(a2,a)", "alpha")'
}

@test "ctrl+b shift+u on a pane that is no column keeps the focus on it" {
  lua '
  F.run("pane_mark", "a")
  F.run("pane_mark", "b")
  F.run("pane_group", "a")
  F.add("b2", "r", "reviewr x")
  F.eq(F.run("pane_ungroup", "r"), true, "run")
  F.eq(F.focused(), "r", "focused")
  F.eq(F.active(), "group: alpha, beta", "active")'
}

@test "ctrl+b shift+u moves a column back into its tab when the tab is still open" {
  lua '
  F.run("pane_mark", "c")
  F.run("pane_mark", "d")
  F.run("pane_group", "c")
  F.eq(F.run("pane_ungroup", "d"), true, "run")
  F.eq(F.tabs(), "orchestrator,alpha,beta,gamma,epsilon,delta", "tabs")
  F.eq(F.tree("gamma"), "h0.50(c,cf)", "gamma")
  F.eq(F.tree("delta"), "d", "delta")
  F.eq(F.label("c"), "shell", "label c")'
}

@test "ctrl+b shift+u finds the tab of a column also when that tab has a mark" {
  lua '
  F.run("pane_mark", "e")
  F.run("pane_group", "e")
  F.run("pane_mark", "e2")
  F.eq(F.run("pane_ungroup", "e"), true, "run")
  F.eq(F.tree("● epsilon"), "h0.50(e,e2)", "epsilon")'
}

@test "ctrl+b shift+u outside a group tab changes nothing" {
  lua '
  local ok, err = F.run("pane_ungroup", "a")
  F.eq(ok, false, "run")
  F.eq(err:find("group") ~= nil, true, "error " .. tostring(err))
  F.eq(F.changes(), "", "changes")'
}

@test "init.lua binds the group actions to ctrl+b m, shift+m and shift+u" {
  local lua="$BATS_TEST_DIRNAME/../init.lua"
  grep -qF 'rex.bind("ctrl+b>m", "pane_mark")' "$lua"
  grep -qF 'rex.bind("ctrl+b>shift+m", "pane_group")' "$lua"
  grep -qF 'rex.bind("ctrl+b>shift+u", "pane_ungroup")' "$lua"
}
