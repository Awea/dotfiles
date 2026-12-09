-- A fake rex for the tests of the actions of init.lua. It keeps one session in memory and
-- answers the calls of the Rex API that the actions use, as the Rex server 1.0.0 does. It
-- refuses an argument that is not in the schema of the method: the server ignores it.
-- pane-group.bats runs it with rex config check: the Lua 5.1 of Rex, and no server.
--
-- A tab is { label, tree }. A tree is a block name or { "h"|"v", ratio, before, after }.
-- The block of name a has the ID block:a and the label "shell", unless labels names it.
local F = { actions = {}, binds = {}, calls = {}, fail = {}, process = {} }
local S = "session:s"
-- Each window has its focused block (w.focus). The focused block of the session is the
-- one of the active window.
local windows, active, made = {}, nil, 0
local labels = {}

local function node(t)
  if type(t) == "string" then return { block = "block:" .. t } end
  return { dir = t[1] == "h" and "horizontal" or "vertical", ratio = t[2], before = node(t[3]), after = node(t[4]) }
end

local function leaves(n, out)
  if n.block then out[#out + 1] = n.block else leaves(n.before, out); leaves(n.after, out) end
  return out
end

-- find(id): the window and the leaf of the block id.
local function find(id)
  local function walk(n)
    if n.block then return n.block == id and n or nil end
    return walk(n.before) or walk(n.after)
  end
  for _, w in ipairs(windows) do
    local n = walk(w.tree)
    if n then return w, n end
  end
end

local function short(id) return (id:gsub("^block:", "")) end

-- remove(id): take the block out of its window. A window with no block closes.
local function remove(id)
  local w = find(id)
  local function walk(n)
    for _, side in ipairs({ "before", "after" }) do
      local c = n[side]
      if c.block == id then
        local other = n[side == "before" and "after" or "before"]
        for k in pairs(n) do n[k] = nil end
        for k, v in pairs(other) do n[k] = v end
        return true
      elseif not c.block and walk(c) then
        return true
      end
    end
  end
  if w.tree.block == id then
    for i, x in ipairs(windows) do if x == w then table.remove(windows, i) end end
    if active == w then active = windows[1] end
  else
    walk(w.tree)
    if w.focus == id then w.focus = leaves(w.tree, {})[1] end
  end
end

local function new_block()
  made = made + 1
  local id = "block:new" .. made
  labels[id] = "shell"
  return id
end

local function view_node(n, x, y, w, h)
  if n.block then return { rect = { x, y, w, h }, block_id = n.block } end
  local a, b
  if n.dir == "horizontal" then
    a = view_node(n.before, x, y, w * n.ratio, h)
    b = view_node(n.after, x + w * n.ratio, y, w * (1 - n.ratio), h)
  else
    a = view_node(n.before, x, y, w, h * n.ratio)
    b = view_node(n.after, x, y + h * n.ratio, w, h * (1 - n.ratio))
  end
  return { rect = { x, y, w, h }, split = { direction = n.dir, ratio = n.ratio, before = a, after = b } }
end

local api = {}

function api.view()
  local ws = {}
  for _, w in ipairs(windows) do
    local bs = {}
    for _, id in ipairs(leaves(w.tree, {})) do bs[#bs + 1] = { block_id = id, label = labels[id] } end
    ws[#ws + 1] = {
      window_id = w.id,
      label = w.label,
      focused_block_id = w.focus,
      layers = { { kind = "tiled", bounds = { 0, 0, 1, 1 }, layout = view_node(w.tree, 0, 0, 1, 1), blocks = bs } },
    }
  end
  return { session_id = S, active_window_id = active and active.id, windows = ws }
end

local function describe(id)
  local w = find(id)
  if not w then return nil end
  return { block_id = id, label = labels[id], placement = "placed", window_id = w.id }
end

function api.list_blocks()
  local bs = {}
  for _, w in ipairs(windows) do
    for _, id in ipairs(leaves(w.tree, {})) do bs[#bs + 1] = describe(id) end
  end
  return { blocks = bs }
end

function api.describe_block(a)
  local b = describe(a.block_id)
  if not b then return nil, "not found: " .. a.block_id end
  return { block = b }
end

function api.set_block_label(a)
  if not find(a.block_id) then return nil, "not found: " .. a.block_id end
  labels[a.block_id] = a.label
  return {}
end

function api.set_window_label(a)
  for _, w in ipairs(windows) do
    if w.id == a.window_id then
      w.label = a.label
      return {}
    end
  end
  return nil, "not found: " .. tostring(a.window_id)
end

function api.new_window(a)
  if not a.layout then return nil, "invalid params: layout is required" end
  made = made + 1
  local w = { id = "window:new" .. made, label = a.window_label or ("Window new" .. made) }
  w.tree = { block = new_block() }
  w.focus = w.tree.block
  windows[#windows + 1] = w
  if a.focus ~= false then active = w end
  return { window_id = w.id, block_ids = { w.tree.block } }
end

function api.move_block(a)
  local aw, anchor = find(a.anchor_block_id)
  if not aw then return nil, "not found: " .. tostring(a.anchor_block_id) end
  if not find(a.block_id) then return nil, "not found: " .. tostring(a.block_id) end
  if a.block_id == a.anchor_block_id then return nil, "conflict: a block cannot move beside itself" end
  local had = find(a.block_id).focus == a.block_id
  remove(a.block_id)
  aw, anchor = find(a.anchor_block_id)
  local moved, old = { block = a.block_id }, { block = anchor.block }
  anchor.block = nil
  anchor.dir = a.direction or "horizontal"
  anchor.ratio = a.ratio or 0.5
  if (a.side or "after") == "before" then
    anchor.before, anchor.after = moved, old
  else
    anchor.before, anchor.after = old, moved
  end
  -- "If the block had focus in its window, focus moves with it and its new window becomes
  -- active."
  if had then aw.focus, active = a.block_id, aw end
  return {}
end

function api.close(a)
  if not find(a.block_id) then return nil, "not found: " .. a.block_id end
  remove(a.block_id)
  labels[a.block_id] = nil
  return {}
end

function api.focus_block(a)
  local w = find(a.block_id)
  if not w then return nil, "not found: " .. a.block_id end
  active, w.focus = w, a.block_id
  return {}
end

-- F.process[name]: the answer of the method process of the block of that name.
function api.method(a)
  if a.method == "process" then return F.process[short(a.block_id)] or {} end
  return {}
end

-- The input keys of each method, from rex api describe.
local keys = {
  view = "session_id",
  list_blocks = "session_id",
  describe_block = "session_id block_id",
  set_block_label = "session_id block_id label",
  set_window_label = "session_id window_id label",
  new_window = "session_id window_label layout focus",
  move_block = "session_id block_id anchor_block_id direction side ratio",
  close = "session_id block_id window_id keep_last undoable",
  focus_block = "session_id block_id",
  method = "session_id block_id method args",
}

local function call(method, args)
  F.calls[#F.calls + 1] = method
  local name = method:gsub("^session%.", ""):gsub("^block%.", "")
  local f = api[name]
  if not f then return nil, "fake rex: no method " .. method end
  for k in pairs(args or {}) do
    if not (" " .. keys[name] .. " "):find(" " .. k .. " ", 1, true) then
      return nil, "fake rex: " .. method .. " has no argument " .. k
    end
  end
  if F.fail[method] then return nil, F.fail[method] end
  return f(args or {})
end

-- F.load(init, tabs, names): the session of tabs, the labels of names (block name to
-- label), and the actions of the file init. The first tab is active.
function F.load(init, tabs, names)
  for _, t in ipairs(tabs) do
    local w = { id = "window:" .. t[1], label = t[1], tree = node(t[2]) }
    w.focus = leaves(w.tree, {})[1]
    windows[#windows + 1] = w
    for _, id in ipairs(leaves(w.tree, {})) do labels[id] = "shell" end
  end
  for name, label in pairs(names or {}) do labels["block:" .. name] = label end
  active = windows[1]
  local exec = setmetatable({ start = function() end }, { __call = function() return { stdout = "Linux\n" } end })
  rex = {
    exec = exec,
    bind = function(key, target) if type(target) == "function" then F.binds[key] = target end end,
    unbind = function() end,
    log = function() end,
    action = function(a) F.actions[a.name] = a end,
    call = call,
    layout = { block = function(t) return t end },
    session = setmetatable({}, { __index = function(_, k) return function(a) return call("session." .. k, a) end end }),
  }
  dofile(init)
  F.calls = {}
end

-- F.run(action, block): run the action with the focus on the block. Return ok and the
-- error.
function F.run(action, block)
  local id = "block:" .. block
  active = find(id)
  active.focus = id
  return pcall(F.actions[action].run, { session_id = S, block_id = id, client_id = "client:c", origin = "key" }, {})
end

-- F.press(key, block): press the key of a function binding with the focus on the block.
-- Return what the function returns: true when it takes the key.
function F.press(key, block)
  return F.binds[key]({ session_id = S, block_id = "block:" .. block, client_id = "client:c", origin = "key" }, { keybinding = key })
end

-- F.add(anchor, name, label): a new block on the right of the block anchor.
function F.add(anchor, name, label)
  local _, n = find("block:" .. anchor)
  n.dir, n.ratio = "horizontal", 0.5
  n.before, n.after, n.block = { block = n.block }, { block = "block:" .. name }, nil
  labels["block:" .. name] = label or "shell"
end

function F.setlabel(name, label) labels["block:" .. name] = label end

function F.retab(old, new)
  for _, w in ipairs(windows) do if w.label == old then w.label = new end end
end

-- F.tree(label): the tree of the tab, as h0.50(a,v0.70(b,c)), or "none".
function F.tree(label)
  local function str(n)
    if n.block then return short(n.block) end
    return string.format("%s%.2f(%s,%s)", n.dir:sub(1, 1), n.ratio, str(n.before), str(n.after))
  end
  for _, w in ipairs(windows) do if w.label == label then return str(w.tree) end end
  return "none"
end

-- F.tabs(): the tab labels in order, with a comma.
function F.tabs()
  local t = {}
  for _, w in ipairs(windows) do t[#t + 1] = w.label end
  return table.concat(t, ",")
end

function F.label(name) return labels["block:" .. name] end
function F.active() return active and active.label end
function F.focused() return active and active.focus and short(active.focus) end

-- F.changes(): the methods called that change the session, in order, with a comma.
function F.changes()
  local t = {}
  for _, m in ipairs(F.calls) do
    if not (m:match("view$") or m:match("list_blocks$") or m:match("describe_block$") or m == "block.method") then
      t[#t + 1] = m
    end
  end
  return table.concat(t, ",")
end

function F.eq(got, want, what)
  if got ~= want then
    print(string.format("FAIL %s: got [%s], want [%s]", what, tostring(got), tostring(want)))
    os.exit(1)
  end
end

return F
