-- autoname.lua — tmux-style automatic tab names for Rex (port of
-- configs/tmux/scripts/smart_window_name.sh).
--
--   shell prompt (new tab, or after a cd) → the repo name inside a dev root,
--                                           else the folder's basename
--   a program running                      → label cleared, so Rex's own name shows
--
-- Only tabs still wearing Rex's default label ("Window 1a2b3c4d") or a label this
-- script set are renamed, so a manual rename sticks — like tmux's allow-rename off.
-- Event handlers can't live in init.lua, so this runs as a long-lived script:
--   rex do --all ~/dev/dotfiles/configs/rex/autoname.lua
-- script/rex/mac/setup.sh keeps it running under launchd.

local terminal = "com.superlogical.terminal"

-- One watcher per machine: launchd may start it in both the user and gui domains.
do
  local r = rex.exec({ "pgrep", "-f", "configs/rex/autoname.lua" }, { timeout = 3 })
  if r and r.ok then
    local n = select(2, r.stdout:gsub("%d+", ""))
    if n > 1 then rex.stop(0) end
  end
end
local home = os.getenv("HOME") or os.getenv("USERPROFILE") or ""
local sep = package.config:sub(1, 1)
local roots = { home .. "/dev", home .. "/projects", home .. "/work", home .. "/src" }
local MAX = 25
local shells = { zsh = true, bash = true, fish = true, sh = true, dash = true, nu = true,
  pwsh = true, powershell = true, cmd = true, login = true }

-- Labels we set, persisted so a restart can tell ours from manual ones.
local state_dir = home .. "/.local/state/rex"
local state_path = state_dir .. "/autoname.json"
local auto = {}
do
  local f = io.open(state_path, "r")
  if f then
    local ok, t = pcall(rex.json.decode, f:read("*a"))
    f:close()
    if ok and type(t) == "table" then auto = t end
  end
end
local function save()
  local f = io.open(state_path, "w")
  if not f then
    rex.exec(sep == "\\" and { "cmd", "/c", "mkdir", state_dir } or { "mkdir", "-p", state_dir })
    f = io.open(state_path, "w")
  end
  if f then f:write(rex.json.encode(auto)); f:close() end
end

local function base(p) return ((p or ""):gsub("[/\\]+$", ""):match("([^/\\]+)$") or p or "") end

local function truncate(s)
  if #s > MAX then return s:sub(1, MAX - 1) .. "…" end
  return s
end

local function in_dev_root(path)
  local p = path:gsub("\\", "/")
  for _, r in ipairs(roots) do
    if p:sub(1, #r + 1) == r .. "/" then return true end
  end
  return false
end

local repo_cache = {}
local function repo_name(path)
  if not in_dev_root(path) then return nil end
  local c = repo_cache[path]
  if c and os.time() - c.at < 10 then return c.name end
  local r = rex.exec({ "git", "-C", path, "rev-parse", "--show-toplevel" }, { timeout = 3 })
  local name
  if r and r.ok then
    name = base((r.stdout:gsub("%s+$", ""))):gsub("^jordan%-", "")
  end
  repo_cache[path] = { name = name, at = os.time() }
  return name
end

-- Name for a directory: the repo inside a dev root, else the folder's basename.
local function label_for_dir(dir)
  return truncate(repo_name(dir) or base(dir))
end

local function is_shell(fg)
  local n = base(((fg or {}).argv0 or (fg or {}).name or ""):match("^(%S*)") or "")
  n = n:gsub("^%-", ""):gsub("%.[eE][xX][eE]$", ""):lower()
  return n == "" or shells[n] == true
end

local function find_window(session_id, pred)
  local v = rex.call("session.view", { session_id = session_id })
  for _, w in ipairs((v and v.windows) or {}) do
    if pred(w) then return w end
  end
end

local function window_of_block(session_id, block_id)
  return find_window(session_id, function(w)
    for _, l in ipairs(w.layers or {}) do
      for _, b in ipairs(l.blocks or {}) do
        if b.block_id == block_id then return true end
      end
    end
  end)
end

-- Ours = Rex's default label, or a name this script set. Anything else was set by hand.
local function ours(w)
  local cur = w.label or ""
  return cur == "" or cur:match("^Window %x+$") ~= nil or auto[w.window_id] == cur
end

local function set_label(session_id, w, label)
  if (w.label or "") ~= label then
    rex.call("session.set_window_label", { session_id = session_id, window_id = w.window_id, label = label })
  end
  local mark = label ~= "" and label or nil
  if auto[w.window_id] ~= mark then auto[w.window_id] = mark; save() end
end

-- Shell prompt in the tab's focused pane → folder name. A program running →
-- clear the label so Rex's own generated name shows and keeps updating.
local function sync(session_id, w, block_id, dir, fg)
  if not w or w.focused_block_id ~= block_id then return end
  if not ours(w) then
    if auto[w.window_id] then auto[w.window_id] = nil; save() end
    return
  end
  if is_shell(fg) then
    if dir then set_label(session_id, w, label_for_dir(dir)) end
  else
    set_label(session_id, w, "")
  end
end

local function process_of(block_id)
  local p = rex.block.call(terminal, "process", { block_id = block_id })
  if not p then return nil end
  local cwd = (p.foreground or {}).cwd
  for _, a in ipairs(p.ancestors or {}) do cwd = cwd or a.cwd end
  return p.foreground, cwd
end

-- cd
rex.on("terminal.pwd_changed", function(ctx, ev)
  local fg = process_of(ctx.block_id)
  sync(ctx.session_id, window_of_block(ctx.session_id, ctx.block_id), ctx.block_id, ev.pwd, fg)
end)

-- a program starts or returns to the prompt
rex.on("terminal.process_changed", function(ctx, ev)
  local fg, cwd = process_of(ctx.block_id)
  sync(ctx.session_id, window_of_block(ctx.session_id, ctx.block_id), ctx.block_id, cwd, fg or ev.foreground)
end)

-- a new tab: the shell needs a moment before its directory can be read
rex.on("window_created", function(ctx, ev)
  local sid, wid = ctx.session_id, ev.window_id
  rex.after(0.5, function()
    local w = find_window(sid, function(x) return x.window_id == wid end)
    if w and w.focused_block_id then
      local fg, cwd = process_of(w.focused_block_id)
      sync(sid, w, w.focused_block_id, cwd, fg)
    end
  end)
end)

rex.on("window_closed", function(ctx, ev)
  if auto[ev.window_id] then auto[ev.window_id] = nil; save() end
end)

-- Put the tabs that are already open in the same state at start.
local list = rex.call("session.list", {})
for _, s in ipairs((list and list.sessions) or {}) do
  local v = rex.call("session.view", { session_id = s.session_id })
  for _, w in ipairs((v and v.windows) or {}) do
    if w.focused_block_id then
      local fg, cwd = process_of(w.focused_block_id)
      sync(s.session_id, w, w.focused_block_id, cwd, fg)
    end
  end
end
