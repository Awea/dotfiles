-- The Rex config for Renux on Linux and for the Rex Mac app: the keys, with ctrl+b as a
-- prefix as in tmux, the popups and the actions. A session holds the tabs (session
-- windows), a tab holds the panes.
--
-- Renux matches the typed character and names it as a US keyboard does: on AZERTY, the "
-- key is shift+' and % is shift+5. Renux does not read physical names such as [Digit1].
-- The Mac app knows only the characters of a US keyboard. So for the other keys it reads
-- the US name of the physical key in brackets: on AZERTY, % is shift+[Quote] (the ù key)
-- and " is [Digit3].
--
-- The Mac app has its own cmd keys for the panes, tabs, sessions and the app (cmd+t,
-- cmd+1..9, cmd+d, cmd+w, cmd+/). So on macOS this file binds only the ctrl+b keys, f2,
-- the popups and the actions, and the ctrl keys of Linux go to the program in the pane.
-- An app takes the keys and the actions from its home server (rex home), not from the
-- server of the session. The Mac app follows the Mac server, so it gets the Mac keys also
-- on a Linux host, and its actions run on the Mac: rex.exec, os.getenv and the paths of
-- this file are of the Mac. A command for a pane must find its script on the host of the
-- pane (see the reviewr action).
--
-- Not here: alt-1..9 (Renux has no action to go to a session by number), agent
-- next/previous, help, the go-to picker, layout switch and paste image.

local uname = rex.exec({ "uname", "-s" }, { timeout = 2 })
local mac = uname ~= nil and uname.stdout:match("^Darwin") ~= nil

local function bind_all(keys, action, args)
  for _, key in ipairs(keys) do rex.bind(key, action, args) end
end

rex.bind("f2", "client.tab.rename")
rex.bind("shift+f2", "session.rename")

if not mac then
  -- Panes
  for _, d in ipairs({ "left", "down", "up", "right" }) do
    local vim = ({ left = "h", down = "j", up = "k", right = "l" })[d]
    rex.bind("alt+" .. vim, "pane.focus", { direction = d })
    rex.bind("alt+shift+" .. vim, "pane.move", { direction = d })
  end
  rex.bind("alt+left", "pane.focus", { direction = "left" })
  rex.bind("alt+right", "pane.focus", { direction = "right" })
  rex.bind("ctrl+shift+o", "pane.split", { direction = "right" })
  rex.bind("ctrl+shift+e", "pane.split", { direction = "down" })
  rex.bind("ctrl+shift+x", "pane.close")
  rex.bind("ctrl+shift+z", "pane.zoom")

  -- Tabs
  for i = 1, 9 do
    rex.bind("ctrl+" .. i, "client.tab.goto", { index = i })
  end
  bind_all({ "ctrl+pagedown", "ctrl+tab" }, "client.tab.next")
  bind_all({ "ctrl+pageup", "ctrl+shift+tab" }, "client.tab.previous")
  rex.bind("ctrl+shift+t", "client.tab.new")
  rex.bind("ctrl+shift+w", "client.tab.close")

  -- Sessions
  rex.bind("ctrl+shift+pagedown", "session.next")
  rex.bind("ctrl+shift+pageup", "session.previous")
  rex.bind("ctrl+shift+n", "session.new")

  -- App
  rex.bind("ctrl+shift+b", "client.sidebar.toggle")
  rex.bind("ctrl+shift+p", "client.palette.toggle")
  rex.bind("ctrl+,", "client.settings")
  bind_all({ "ctrl+=", "ctrl+shift+=" }, "client.font.increase")
  rex.bind("ctrl+-", "client.font.decrease")
  rex.bind("ctrl+0", "client.font.reset")

  -- Terminal
  rex.bind("ctrl+backspace", "pane.send_key", { key = "ctrl+w" })
  rex.bind("ctrl+left", "pane.send_key", { key = "alt+b" })
  rex.bind("ctrl+right", "pane.send_key", { key = "alt+f" })
  bind_all({ "ctrl+shift+c", "ctrl+insert" }, "pane.copy")
  bind_all({ "ctrl+shift+v", "shift+insert" }, "pane.paste")
  rex.bind("ctrl+shift+f", "client.find.open")
end

-- ctrl+b: the prefix keys that need no popup
local prefix = {
  c = { "client.tab.new" },
  v = { "pane.split", { direction = "right" } },
  ["-"] = { "pane.split", { direction = "down" } },
  x = { "pane.close" },
  z = { "pane.zoom" },
  h = { "pane.focus", { direction = "left" } },
  j = { "pane.focus", { direction = "down" } },
  k = { "pane.focus", { direction = "up" } },
  l = { "pane.focus", { direction = "right" } },
  tab = { "pane.focus", { direction = "right" } },
  ["shift+tab"] = { "pane.focus", { direction = "left" } },
  n = { "client.tab.next" },
  p = { "client.tab.previous" },
  b = { "client.sidebar.toggle" },
  s = { "client.settings" },
  ["shift+t"] = { "client.tab.rename" },
  ["shift+w"] = { "session.rename" },
  ["shift+d"] = { "session.close" },
}
-- % splits right and " splits down, as in tmux.
if mac then
  prefix["shift+[Quote]"] = { "pane.split", { direction = "right" } }
  prefix["[Digit3]"] = { "pane.split", { direction = "down" } }
else
  prefix["shift+5"] = { "pane.split", { direction = "right" } }
  prefix["shift+'"] = { "pane.split", { direction = "down" } }
end
for key, a in pairs(prefix) do rex.bind("ctrl+b>" .. key, a[1], a[2]) end
-- After ctrl+b, a digit is shift+digit on AZERTY. Renux names % shift+5 too, so % (split
-- right) takes shift+5 and ctrl+b has no tab 5 on Linux. The Mac app reads the physical
-- digit key, so it has all 9 tabs.
for i = 1, 9 do
  if mac then
    rex.bind("ctrl+b>shift+[Digit" .. i .. "]", "client.tab.goto", { index = i })
  elseif i ~= 5 then
    rex.bind("ctrl+b>shift+" .. i, "client.tab.goto", { index = i })
  end
end
-- host_bin(script, arg1, ...): the command of a pane that runs bin/SCRIPT on the host of
-- the pane, with the arguments. An empty arg1 (no folder) becomes the HOME of that host.
-- The other arguments pass as they are: an empty folder there is for the script to handle.
-- The Mac app runs the actions on the Mac, also for a pane of a remote host, so a path
-- made in Lua is a path of the Mac. sh finds HOME on the host of the pane.
local host_sh = 'd=${1:-$HOME}; shift; exec "$HOME/.config/rex/bin/$0" "$d" "$@"'
local function host_bin(script, ...)
  return { "sh", "-c", host_sh, script, ... }
end

-- pane(ctx): the focused block of ctx as session.describe_block gives it, and its folder
-- on the host of the pane, or "" when Rex does not know it.
local function pane(ctx)
  local session = ctx.session_id
  local block, err = rex.call("session.describe_block", { session_id = session, block_id = ctx.block_id })
  if err ~= nil then error(err, 0) end
  local p = rex.call("block.method", { session_id = session, block_id = ctx.block_id, method = "process" }) or {}
  return block.block, (p.foreground or p.child or {}).cwd or ""
end

-- Popups: a script of bin/ in a floating pane at the top of the window. The script gets
-- the folder of the focused pane, the session, the focused block and the client. height
-- is a fraction of the window height (default 0.3). The pane closes when the script ends.

local function popup(ctx, script, height)
  local session = ctx.session_id
  local block, cwd = pane(ctx)
  local _, lerr = rex.session.new_layer{
    session_id = session,
    window_id = block.window_id,
    bounds = { x = 0.2, y = 0.05, w = 0.6, h = height or 0.3 },
    focus = true,
    layout = rex.layout.block{
      flavor = "com.superlogical.terminal.shell",
      options = {
        command = host_bin(script, cwd, session, ctx.block_id, ctx.client_id or ""),
        cwd = cwd ~= "" and cwd or nil,
      },
    },
  }
  if lerr ~= nil then error(lerr, 0) end
end

rex.action{
  name = "new_agent_tab",
  title = "New Claude Tab",
  run = function(ctx) popup(ctx, "new-agent-tab.sh") end,
}
rex.bind("ctrl+b>a", "new_agent_tab")

rex.action{
  name = "handoff",
  title = "Handoff to a New Claude Tab",
  run = function(ctx) popup(ctx, "handoff.sh") end,
}
rex.bind("ctrl+b>shift+a", "handoff")

rex.action{
  name = "new_space",
  title = "New Space",
  run = function(ctx) popup(ctx, "new-space.sh", 0.5) end,
}
rex.bind("ctrl+b>shift+n", "new_space")

-- ctrl+b shift+b and shift+x: open and stop a board orchestrator (bin/board-open.sh and
-- bin/board-stop.sh). Both call board.sh.
rex.action{
  name = "board_open",
  title = "Open a Board Orchestrator",
  run = function(ctx) popup(ctx, "board-open.sh") end,
}
rex.bind("ctrl+b>shift+b", "board_open")

rex.action{
  name = "board_stop",
  title = "Stop a Board Orchestrator",
  run = function(ctx) popup(ctx, "board-stop.sh") end,
}
rex.bind("ctrl+b>shift+x", "board_stop")

-- ctrl+b shift+l: the branch view of a picked repo (bin/branches-pick.sh): serie, a graph
-- of the branches and their commits. It opens a pane on the right of the focused pane,
-- with serie on the repo of the focused pane. q in serie shows a list of repos in that
-- pane, and Esc in the list closes the pane. Not ctrl+b g: it stays free for the go-to
-- picker.
rex.action{
  name = "branches",
  title = "Git Branch View (serie)",
  run = function(ctx)
    local session = ctx.session_id
    local block, cwd = pane(ctx)
    local _, err = rex.call("session.new_split", {
      session_id = session,
      anchor_id = block.block_id,
      direction = "horizontal",
      side = "after",
      focus = true,
      layout = rex.layout.block{
        flavor = "com.superlogical.terminal.shell",
        options = {
          command = host_bin("branches-pick.sh", cwd, session, ctx.block_id, ctx.client_id or ""),
          cwd = cwd ~= "" and cwd or nil,
        },
      },
    })
    if err ~= nil then error(err, 0) end
  end,
}
rex.bind("ctrl+b>shift+l", "branches")

-- ctrl+b w: the board view of the switchboard app (~/.workspace/board) in a pane above the
-- orchestrator: one column for each status of the workers of its board. When the tab
-- already has a board view pane, the key focuses it. Else it opens the pane, which runs
-- bin/board-view-open --run on the host of the pane (host_bin): the board record is on
-- that host. The view works only in the orchestrator pane of a board: in another pane,
-- the new pane closes at once. q in the board view closes the pane.
rex.action{
  name = "board_view",
  title = "Board View",
  run = function(ctx)
    local session = ctx.session_id
    local block = pane(ctx)
    local label = "board view"
    local list = rex.call("session.list_blocks", { session_id = session }) or { blocks = {} }
    for _, b in ipairs(list.blocks) do
      if b.window_id == block.window_id and b.label == label then
        local _, ferr = rex.call("session.focus_block", { session_id = session, block_id = b.block_id })
        if ferr ~= nil then error(ferr, 0) end
        return
      end
    end
    local split, err = rex.call("session.new_split", {
      session_id = session,
      anchor_id = ctx.block_id,
      direction = "vertical",
      side = "before",
      ratio = 0.55,
      focus = true,
      layout = rex.layout.block{
        flavor = "com.superlogical.terminal.shell",
        options = { command = host_bin("board-view-open", "--run", ctx.block_id) },
      },
    })
    if err ~= nil then error(err, 0) end
    rex.call("session.set_block_label", { session_id = session, block_id = split.block_ids[1], label = label })
  end,
}
rex.bind("ctrl+b>w", "board_view")

-- ctrl+b d: herdr-reviewr in the branch scope on the git root to review (bin/reviewr-pick),
-- zoomed. That is the worktree that an agent set with bin/reviewr-target, or the worktree
-- of the last file edit of the agent (claude/hooks/reviewr-follow.sh), else the git root
-- of the focused folder. The base is always the commit where its branch left the default
-- branch (the upstream on the default branch): reviewr shows all changes of the branch.
-- On a reviewr pane, ctrl+b d zooms it. Else it opens a split on the right that runs
-- bin/reviewr.sh --pick. A reviewr pane has the label "reviewr ROOT", or "reviewr ROOT
-- BASE" with a base. The new pane zooms itself, or, when the window has a reviewr pane
-- with that label, zooms that pane and closes. So the action does not zoom a new pane.
-- Known limit: after a rebase moves the fork, ctrl+b d opens a second reviewr pane, and
-- the old pane keeps the old base: close the old pane.
--
-- The Rex Mac app runs this action on the Mac, also for a pane of a remote host: rex.exec
-- and os.getenv run on the Mac, and rex.call goes to the host of the session. So the pick
-- runs in the new pane, on the host of the pane (host_bin).
rex.action{
  name = "reviewr",
  title = "Review the Branch",
  run = function(ctx)
    local session = ctx.session_id
    local block, cwd = pane(ctx)
    if (block.label or ""):match("^reviewr ") then
      local _, zerr = rex.call("session.zoom_block", { session_id = session, block_id = block.block_id, zoom = true })
      if zerr ~= nil then error(zerr, 0) end
      return
    end
    local _, err = rex.call("session.new_split", {
      session_id = session,
      anchor_id = block.block_id,
      direction = "horizontal",
      side = "after",
      focus = true,
      layout = rex.layout.block{
        flavor = "com.superlogical.terminal.shell",
        options = { command = host_bin("reviewr.sh", "--pick", block.block_id, cwd) },
      },
    })
    if err ~= nil then error(err, 0) end
  end,
}
rex.bind("ctrl+b>d", "reviewr")

-- After a server restart, Rex resumes Claude in its panes itself (Program Resume: the hook of
-- rex skill setup and the built-in trust rule claude). board-wake.sh then tells the board
-- panes whose turn the restart cut to continue. Rex brings back a board view pane (ctrl+b w)
-- as a shell, with no switchboard command: board-wake.sh starts the board view in it again.
-- Each config load starts it: it acts once for each server start, and only as a child of
-- the server.
rex.exec.start({ os.getenv("HOME") .. "/.claude/skills/board-orchestrator/board-wake.sh" }, { detach = true })

-- ctrl+b i: the activity view of the sidebar, a list of the agents. It shows which program works, is blocked or needs you. ctrl+b I groups it by
-- session. Renux runs these actions only from a key: rex do -C does nothing.
rex.bind("ctrl+b>i", "client.sidebar.activity.toggle")
rex.bind("ctrl+b>shift+i", "client.sidebar.activity.by_session")

-- A second ctrl+b sends ctrl+b to the program, as tmux send-prefix does: in a tmux of the
-- pane, ctrl+b ctrl+b c opens a tmux window. Use pane.send_key, not a Lua function: Renux
-- drops a key bound to a Lua function (client.key.forward), so the program gets nothing.
rex.bind("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })
