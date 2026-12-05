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

-- ═══ tmux muscle memory ═════════════════════════════════════════════════════
-- Ported from configs/tmux/.tmux.conf. Prefix is ctrl+a, as a key sequence
-- ("ctrl+a>c"); ctrl+a twice sends one to the shell (beginning-of-line).
-- Rex for Mac/Windows run these from the LOCAL init.lua even for sessions on
-- remote hosts, so script/rex/setup.sh must run on every machine you type from.

local P = "ctrl+a>"
rex.bind(P .. "ctrl+a", "pane.send_key", { key = "ctrl+a" })
rex.bind(P .. "r", "client.config.reload")

-- Splits and new tab (tmux: % ' " c) — splits open in this tab's worktree/cwd
rex.bind(P .. "shift+5", "split_worktree", { direction = "right" })
rex.bind(P .. "'", "split_worktree", { direction = "down" })
rex.bind(P .. "shift+'", "split_worktree", { direction = "down" })
rex.bind(P .. "c", "client.tab.new")
rex.bind(P .. "z", "pane.zoom")
rex.bind(P .. "x", "pane.close")
rex.bind(P .. ",", "client.tab.rename")

-- Vim-like tab navigation (tmux: h l H L)
rex.bind(P .. "h", "client.tab.previous")
rex.bind(P .. "l", "client.tab.next")
rex.bind(P .. "shift+h", "client.tab.move.backward")
rex.bind(P .. "shift+l", "client.tab.move.forward")

-- Resize (tmux: prefix + C-h/j/k/l, 5 per press)
for key, dir in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  rex.bind(P .. "ctrl+" .. key, "pane.resize", { direction = dir, amount = 5 })
end

-- vim-tmux-navigator: ctrl+h/j/k/l move between panes, except when vim/fzf owns
-- the pane, which gets the key itself. ctrl+\ is deliberately left free (zmx).
local function in_vim(ctx)
  local p = rex.block.call(terminal, "process", { block_id = ctx.block_id })
  local fg = p and p.foreground
  if not fg then return false end
  local name = (fg.argv0 or fg.name or ""):gsub("^.*[/\\]", ""):gsub("%.[eE][xX][eE]$", ""):lower()
  return name:match("^g?n?vim?x?$") ~= nil or name == "view" or name == "fzf"
    or name:match("^l?n?vimdiff$") ~= nil
end

rex.action{
  name  = "navigate",
  title = "Focus Pane (vim-aware)",
  args  = { direction = "string" },
  run   = function(ctx, args)
    local keys = { left = "h", down = "j", up = "k", right = "l" }
    if in_vim(ctx) then
      rex.client.queue("pane.send_key", { key = "ctrl+" .. keys[args.direction] })
    else
      rex.client.queue("pane.focus", { direction = args.direction, wrap = false })
    end
  end,
}
for key, dir in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  rex.bind("ctrl+" .. key, "navigate", { direction = dir })
end

-- Layouts (tmux: D and g)
local function split(ctx, anchor, dir, side, ratio, command, cwd)
  local r, err = rex.session.new_split{
    anchor_id = anchor, direction = dir, side = side, ratio = ratio, focus = false,
    layout = rex.layout.block{
      flavor = terminal .. ".shell",
      options = { command = command, cwd = cwd },
    },
  }
  if err ~= nil then error(err, 0) end
  return r
end

rex.action{
  name  = "dev_layout",
  title = "Dev Layout: lazygit / shell | claude",
  run   = function(ctx)
    local cwd = focused_dir(ctx)
    split(ctx, ctx.block_id, "horizontal", "after", 0.6, { "claude" }, cwd)
    split(ctx, ctx.block_id, "vertical", "before", 0.6, { "lazygit" }, cwd)
  end,
}
rex.action{
  name  = "quick_layout",
  title = "Quick Layout: claude | lazygit",
  run   = function(ctx)
    split(ctx, ctx.block_id, "horizontal", "after", 0.5, { "lazygit" }, focused_dir(ctx))
    rex.block.call(terminal, "write", { block_id = ctx.block_id, data = "claude\r" })
  end,
}
rex.bind(P .. "shift+d", "dev_layout")
rex.bind(P .. "g", "quick_layout")

-- Browser openers (tmux: P T). Pure Lua + git/gh + the client's own URL opener,
-- so they work on macOS, Linux and Windows. git/gh run on the machine of this
-- init.lua, so the pane's directory must exist there (true for local sessions).
local home = os.getenv("HOME") or os.getenv("USERPROFILE")

local function git(dir, ...)
  local r = rex.exec({ "git", "-C", dir, ... }, { timeout = 10 })
  if r and r.ok then return (r.stdout:gsub("%s+$", "")) end
end

rex.action{
  name = "open_pr", title = "Open GitHub PR for Branch",
  run = function(ctx)
    local dir = focused_dir(ctx)
    if not git(dir, "rev-parse", "--show-toplevel") then error("not a git repository: " .. dir, 0) end
    local r = rex.exec({ "gh", "pr", "view", "--json", "url", "-q", ".url" }, { cwd = dir, timeout = 20 })
    if not r or not r.ok or r.stdout == "" then
      error("no PR for this branch" .. ((r and r.stderr ~= "") and (": " .. r.stderr) or ""), 0)
    end
    rex.client.queue("client.url.open", { url = (r.stdout:gsub("%s+$", "")) })
  end,
}

rex.action{
  name = "open_linear", title = "Open Linear Ticket for Branch",
  run = function(ctx)
    local branch = git(focused_dir(ctx), "branch", "--show-current")
    if not branch or branch == "" then error("not on a git branch", 0) end
    local ticket = branch:match("%a+%-%d+")
    if not ticket then error("no ticket ID in branch: " .. branch, 0) end
    rex.client.queue("client.url.open", { url = "https://linear.app/nest/issue/" .. ticket:upper() })
  end,
}
rex.bind(P .. "shift+p", "open_pr")
rex.bind(P .. "shift+t", "open_linear")

local function popup(ctx, command, w, h)
  local _, err = rex.session.new_layer{
    session_id = ctx.session_id, focus = true,
    bounds = { (1 - w) / 2, (1 - h) / 2, w, h },
    layout = rex.layout.block{
      flavor = terminal .. ".shell",
      options = { command = command, cwd = process_dir(ctx) },
    },
  }
  if err ~= nil then error(err, 0) end
end
-- W is still the tmux bash script (macOS/Linux only).
rex.action{
  name = "dev_dashboard", title = "Worktree Dev Server Dashboard",
  run = function(ctx)
    popup(ctx, { home .. "/.tmux/scripts/dev_dashboard.sh", process_dir(ctx) }, 0.6, 0.6)
  end,
}

-- J: today's daily note in a floating nvim, created from the template if missing.
-- Pure Lua so it works on Windows too; the vault is ~/dev/notes on this machine.
rex.action{
  name = "daily_note", title = "Open Today's Daily Note",
  run = function(ctx)
    local dir = (os.getenv("OBSIDIAN_VAULT") or (home .. "/dev/notes")) .. "/03 - Daily Notes"
    local today = os.date("%Y-%m-%d")
    local found
    local r = rex.exec({ "git", "-C", dir, "ls-files", "--others", "--cached", "--", today .. "*.md" }, { timeout = 10 })
    if r and r.ok then found = r.stdout:match("[^\r\n]+") end
    local path = found and (dir .. "/" .. found) or (dir .. "/" .. today .. ".md")
    if not found then
      local f = io.open(path, "r")
      if f then f:close() else
        f = assert(io.open(path, "w"))
        f:write("## Notes\n\n---\n\n## Tasks\n\n- [ ] Initial\n")
        f:close()
      end
    end
    popup(ctx, { os.getenv("EDITOR") or "nvim", path }, 0.7, 0.8)
  end,
}
rex.bind(P .. "shift+w", "dev_dashboard")
rex.bind(P .. "shift+j", "daily_note")
