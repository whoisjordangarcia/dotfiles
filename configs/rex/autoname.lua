-- autoname.lua — tmux-style automatic tab names for Rex (port of
-- configs/tmux/scripts/smart_window_name.sh).
--
--   shell prompt      → repo name (inside a dev root) or the directory's basename
--   running program   → cmd:repo, e.g. claude:dotfiles, nvim:notes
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

local function program(fg)
  local argv0 = (fg.argv0 or fg.name or ""):match("^(%S+)") or ""
  local n = base(argv0):gsub("^%-", ""):gsub("%.[eE][xX][eE]$", "")
  if n:find("claude", 1, true) or (fg.name or ""):match("^%d+%.%d+%.%d+$") then return "claude" end
  return n
end

local function label_for(block_id)
  local p = rex.block.call(terminal, "process", { block_id = block_id })
  if not p then return nil end
  local fg = p.foreground or {}
  local cwd = fg.cwd
  for _, a in ipairs(p.ancestors or {}) do cwd = cwd or a.cwd end
  if not cwd then return nil end
  local cmd = program(fg)
  local repo = repo_name(cwd)
  if cmd ~= "" and not shells[cmd:lower()] then
    return truncate(repo and (cmd .. ":" .. repo) or cmd)
  end
  return truncate(repo or base(cwd))
end

local function refresh(session_id)
  local v = rex.call("session.view", { session_id = session_id })
  if not v then return end
  local dirty = false
  for _, w in ipairs(v.windows or {}) do
    local cur = w.label or ""
    local ours = cur:match("^Window %x+$") or cur == "" or auto[w.window_id] == cur
    if ours and w.focused_block_id then
      local want = label_for(w.focused_block_id)
      if want and want ~= cur then
        rex.call("session.set_window_label", { session_id = session_id, window_id = w.window_id, label = want })
        auto[w.window_id] = want
        dirty = true
      end
    elseif not ours and auto[w.window_id] then
      auto[w.window_id] = nil -- renamed by hand: hands off from now on
      dirty = true
    end
  end
  if dirty then save() end
end

-- Debounce per session: pwd/process/view events arrive in bursts.
local pending = {}
local function schedule(session_id)
  if not session_id then return end
  if pending[session_id] then pending[session_id]:cancel() end
  pending[session_id] = rex.after(0.4, function()
    pending[session_id] = nil
    refresh(session_id)
  end)
end

for _, e in ipairs({ "terminal.pwd_changed", "terminal.process_changed", "window_created", "active_window_changed", "session_view_changed" }) do
  rex.on(e, function(ctx) schedule(ctx.session_id) end)
end
rex.on("window_closed", function(ctx, ev)
  if auto[ev.window_id] then auto[ev.window_id] = nil; save() end
end)

-- Name what's already open, in every session, at start.
local list = rex.call("session.list", {})
for _, s in ipairs((list and list.sessions) or {}) do refresh(s.session_id) end
