rex.bind("cmd+shift+r", "client.tab.rename")

local terminal = "com.superlogical.terminal"

local function window_label(ctx)
  local v = rex.call("session.view", { session_id = ctx.session_id })
  for _, w in ipairs((v and v.windows) or {}) do
    for _, l in ipairs(w.layers or {}) do
      for _, b in ipairs(l.blocks or {}) do
        if b.block_id == ctx.block_id then return w.label or "" end
      end
    end
  end
  return ""
end

local function process_dir(ctx)
  local p = rex.block.call(terminal, "process", { block_id = ctx.block_id })
  if p then
    if p.foreground and p.foreground.cwd then return p.foreground.cwd end
    for _, a in ipairs(p.ancestors or {}) do
      if a.cwd then return a.cwd end
    end
  end
  local w = rex.block.call(terminal, "pwd", { block_id = ctx.block_id })
  return (w and w.pwd) or os.getenv("HOME")
end

-- Agents started in the main checkout cd into their worktree, so the process cwd
-- is the main checkout; the tab's ticket (nes-1234) names the worktree instead.
local function focused_dir(ctx)
  local dir = process_dir(ctx)
  local ticket = window_label(ctx):lower():match("nes%-%d+")
  if not ticket then return dir end
  local r = rex.exec({ "git", "worktree", "list", "--porcelain" }, { cwd = dir, timeout = 5 })
  if not r or not r.ok then return dir end
  for path in (r.stdout or ""):gmatch("worktree ([^\n]+)") do
    local p = path:lower()
    if p:find(ticket .. "-", 1, true) or p:sub(-#ticket) == ticket then return path end
  end
  return dir
end

-- Labels mark side panes, so a second press finds and closes the one in this window.
local function find_side(ctx, label)
  local r = rex.call("session.list_blocks", { session_id = ctx.session_id })
  local here
  for _, b in ipairs((r and r.blocks) or {}) do
    if b.block_id == ctx.block_id then here = b.window_id end
  end
  for _, b in ipairs((r and r.blocks) or {}) do
    if b.label == label and b.window_id == here and b.placement == "placed" then return b.block_id end
  end
end

local function toggle_side(ctx, label, command, place)
  place = place or { direction = "horizontal", side = "after", ratio = 0.55 }
  local open = find_side(ctx, label)
  if open then
    rex.call("block.close", { session_id = ctx.session_id, block_id = open })
    return
  end
  local cwd = focused_dir(ctx)
  local r, err = rex.session.new_split{
    anchor_id = ctx.block_id,
    direction = place.direction,
    side      = place.side,
    ratio     = place.ratio,
    focus     = true,
    layout    = rex.layout.block{
      flavor  = terminal .. ".shell",
      label   = label,
      options = { command = command, cwd = cwd },
    },
  }
  if err ~= nil then error(err, 0) end
  return { cwd = cwd, block_id = ctx.block_id }
end

rex.action{
  name  = "diff_side",
  title = "Toggle Branch Diff (nvim Diffview) Side Pane",
  run   = function(ctx)
    toggle_side(ctx, "git-diff", { "nvim", ".", "-c", "DiffviewBranchOpen" },
      { direction = "vertical", side = "before", ratio = 0.6 })
  end,
}

rex.action{
  name  = "pr_side",
  title = "Toggle PR Comments and CI Side Pane",
  run   = function(ctx)
    toggle_side(ctx, "pr-panel", { os.getenv("HOME") .. "/dev/dotfiles/configs/rex/bin/rex-pr-panel" })
  end,
}

rex.action{
  name  = "split_worktree",
  title = "Split Pane in This Tab's Worktree",
  args  = { direction = "string" },
  run   = function(ctx, args)
    local down = args.direction == "down"
    local _, err = rex.session.new_split{
      anchor_id = ctx.block_id,
      direction = down and "vertical" or "horizontal",
      side      = "after",
      focus     = true,
      layout    = rex.layout.block{
        flavor  = terminal .. ".shell",
        options = { cwd = focused_dir(ctx) },
      },
    }
    if err ~= nil then error(err, 0) end
  end,
}

rex.bind("cmd+d", "split_worktree", { direction = "right" })
rex.bind("cmd+shift+d", "split_worktree", { direction = "down" })
rex.bind("cmd+shift+g", "diff_side")
rex.bind("cmd+shift+j", "pr_side")
