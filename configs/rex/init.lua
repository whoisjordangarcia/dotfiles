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
  name  = "claude_side",
  title = "Toggle Claude Usage Side Pane",
  run   = function(ctx)
    toggle_side(ctx, "claude-panel", { os.getenv("HOME") .. "/dev/dotfiles/configs/rex/bin/rex-claude-panel" },
      { direction = "horizontal", side = "after", ratio = 0.7 })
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

-- client.tab.new takes no directory, so new tabs go through this to open where you are.
rex.action{
  name  = "new_tab_here",
  title = "New Tab in This Tab's Directory",
  run   = function(ctx)
    local _, err = rex.session.new_window{
      session_id = ctx.session_id,
      focus      = true,
      layout     = rex.layout.block{
        flavor  = terminal .. ".shell",
        options = { cwd = focused_dir(ctx) },
      },
    }
    if err ~= nil then error(err, 0) end
  end,
}

rex.bind("cmd+t", "new_tab_here")
rex.bind("cmd+d", "split_worktree", { direction = "right" })
rex.bind("cmd+shift+d", "split_worktree", { direction = "down" })
rex.bind("cmd+shift+g", "diff_side")
rex.bind("cmd+shift+j", "pr_side")
rex.bind("cmd+shift+u", "claude_side")

-- ═══ tmux muscle memory ═════════════════════════════════════════════════════
-- Ported from configs/tmux/.tmux.conf. Prefix is ctrl+a, as a key sequence
-- ("ctrl+a>c"); ctrl+a twice sends one to the shell (beginning-of-line).
-- Rex for Mac/Windows run these from the LOCAL init.lua even for sessions on
-- remote hosts, so script/rex/setup.sh must run on every machine you type from.

local P = "ctrl+a>"
rex.bind(P .. "ctrl+a", "pane.send_key", { key = "ctrl+a" })
rex.bind(P .. "r", "client.config.reload")

-- Splits and new tab (tmux: % ' " c) — all open in this tab's worktree/cwd
rex.bind(P .. "shift+5", "split_worktree", { direction = "right" })
rex.bind(P .. "'", "split_worktree", { direction = "down" })
rex.bind(P .. "shift+'", "split_worktree", { direction = "down" })
rex.bind(P .. "c", "new_tab_here")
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

-- Popups (tmux: J).
local home = os.getenv("HOME") or os.getenv("USERPROFILE")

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
rex.bind(P .. "shift+j", "daily_note")

-- ═══ Resume rules ═══════════════════════════════════════════════════════════
-- Neither reports a resume command, so Rex detects them in the foreground and
-- relaunches the same command line in the same directory after a restart.
rex.set("resume.trust.lazygit", { command = { "lazygit" }, detect = true })

-- Bare nvim, and nvim with files/dirs under home (e.g. "nvim .", "nvim a.lua").
-- -c is kept so the diff side pane (nvim . -c DiffviewBranchOpen) comes back;
-- -S is refused: it runs a session file as a script.
rex.set("resume.trust.nvim", {
  command = { "nvim" },
  flags   = { ["-c"] = { "keep", values = 1 } },
  detect  = true,
})
rex.set("resume.trust.nvim_files", {
  command = { "nvim", rex.match.under("~") },
  flags   = { ["-c"] = { "keep", values = 1 }, ["-S"] = "refuse" },
  detect  = true,
})
-- Plugins. Each is optional: a machine without it still loads this file.
-- rexdiff (go install github.com/rednafi/rexdiff/cmd/rexdiff@latest && rexdiff install):
-- agent diff review, toggled with cmd+shift+e (set in ~/.config/rex/rexdiff.lua).
pcall(require, "rexdiff")

-- Rex plugins: plain Git checkouts pinned in configs/rex/plugins.txt, cloned by script/rex/setup.sh
-- into ~/.local/share/rex/plugins/<owner>/<repo>; script/rex/update-plugins.sh moves the pins.
local plugins = (os.getenv("HOME") or "") .. "/.local/share/rex/plugins/"
local function plugin(repo, main, opts)
  package.path = plugins .. repo .. "/?.lua;" .. package.path
  local ok, mod = pcall(require, main)
  if ok then mod.setup(opts) end
end
-- rex-annotate: answer agent output line by line (cmd+shift+m annotate mode, cmd+shift+enter paste).
-- Review is moved off cmd+shift+r (tab rename) and stays in the palette.
plugin("alecharmon/rex-annotate", "annotate", { keys = { review = false } })
