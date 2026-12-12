-- todo-float.lua — keeps each window's rexpad Todo pane floating at the bottom-right, its height
-- fitted to its list, with the Claude usage panel (bin/rex-claude-panel) floating directly above it.
-- Timers can't live in init.lua, so this runs as a long-lived script:
--   rex do --all ~/dev/dotfiles/configs/rex/todo-float.lua
-- script/rex/setup.sh keeps it running under launchd.

local terminal = "com.superlogical.terminal"
local home = os.getenv("HOME") or ""
local REXPAD = home .. "/.local/bin/rexpad"
local PANEL = home .. "/dev/dotfiles/configs/rex/bin/rex-claude-panel"
local STATE = home .. "/.local/state/rexpad"
local LABEL = "claude-float"
local WIDTH = 0.35
local PANEL_ROWS = 40

-- One watcher per machine: launchd may start it in both the user and gui domains.
do
  local r = rex.exec({ "pgrep", "-f", "configs/rex/todo-float.lua" }, { timeout = 3 })
  if r and r.ok then
    local n = select(2, r.stdout:gsub("%d+", ""))
    if n > 1 then rex.stop(0) end
  end
end

-- rex.call returns nil, err rather than raising; log it so a rejected call shows in the launchd log.
local function call(method, args)
  local r, err = rex.call(method, args)
  if err ~= nil then io.stderr:write("todo-float: ", method, ": ", tostring(err), "\n") end
  return r
end

local function png_height(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local head = f:read(24)
  f:close()
  if not head or #head < 24 then return nil end
  local a, b, c, d = head:byte(21, 24)
  return ((a * 256 + b) * 256 + c) * 256 + d
end

-- rexpad writes <list>.viewer holding the id of the block that shows the list.
local function list_of(viewer_id)
  local r = rex.exec({ "grep", "-rlxF", "--include=*.viewer", viewer_id, STATE }, { timeout = 3 })
  local path = r and r.ok and r.stdout:match("[^\n]+")
  return path and path:match("([^/]+)%.viewer$")
end

-- Rows the list needs at this width: render it in points and convert at 2 device px per point (Retina).
local rows_cache = {}
local function list_rows(list, width_pt, cell_h)
  local f = io.open(STATE .. "/" .. list .. ".json", "r")
  local body = f and f:read("*a") or ""
  if f then f:close() end
  local key = list .. "|" .. width_pt .. "|" .. cell_h
  local c = rows_cache[key]
  if c and c.body == body then return c.rows end
  local out = os.tmpname() .. ".png"
  rex.exec({ REXPAD, "--list", list, "render", "-o", out, "--scale", "1", "--width", tostring(width_pt) }, { timeout = 10 })
  local h = png_height(out)
  os.remove(out)
  if not h then return nil end
  local rows = math.ceil(h * 2 / cell_h)
  rows_cache[key] = { body = body, rows = rows }
  return rows
end

local function rect_in(node, block_id)
  if not node then return nil end
  if node.block_id == block_id then return node.rect end
  local s = node.split
  if s then return rect_in(s.before, block_id) or rect_in(s.after, block_id) end
end

local function differs(a, b)
  for i = 1, 4 do
    if math.abs((a and a[i] or -1) - b[i]) > 0.004 then return true end
  end
  return false
end

local function place(sid, w)
  local todo, todo_layer, panel_layer
  for _, l in ipairs(w.layers or {}) do
    for _, b in ipairs(l.blocks or {}) do
      if b.label == "Todo" and not todo then todo, todo_layer = b.block_id, l end
      if b.label == LABEL and l.kind == "floating" then panel_layer = l end
    end
  end

  if not todo then
    if panel_layer then call("session.close_layer", { session_id = sid, layer_id = panel_layer.layer_id }) end
    return
  end

  -- Measure the window through a tiled block: the floats are what this resizes, and a minimized
  -- block reports almost no rows.
  local size, rect
  for _, l in ipairs(w.layers or {}) do
    if l.kind == "tiled" then
      for _, b in ipairs(l.blocks or {}) do
        local r = rect_in(l.layout, b.block_id)
        if r and r[3] > 0 and r[4] > 0 then
          -- rex.block.call takes its session from REX_SESSION, which launchd doesn't set; name it.
          size, rect = rex.call(terminal .. ".size", { session_id = sid, block_id = b.block_id }), r
          break
        end
      end
    end
  end
  if not size or not size.rows or size.rows < 2 then return end
  local total_rows = size.rows / rect[4]
  local total_cols = size.columns / rect[3]
  local minimized = todo_layer.state == "minimized"

  local list = list_of(todo)
  local width_pt = math.floor(WIDTH * total_cols * size.cell_width_px / 2) - 8
  local need = (list and list_rows(list, width_pt, size.cell_height_px)) or 6
  local th = math.min(math.max((need + 1) / total_rows, 3 / total_rows), 0.6)
  local todo_bounds = { 1 - WIDTH, 1 - th, WIDTH, th }

  if todo_layer.kind ~= "floating" then
    call("session.float_block", { session_id = sid, block_id = todo, bounds = todo_bounds })
    return -- the next tick sees the new layer
  elseif not minimized and differs(todo_layer.bounds, todo_bounds) then
    call("session.resize_layer", { session_id = sid, layer_id = todo_layer.layer_id, bounds = todo_bounds })
  end

  local ph = math.min(PANEL_ROWS / total_rows, 1 - th)
  local panel_bounds = { 1 - WIDTH, 1 - th - ph, WIDTH, ph }
  if not panel_layer then
    call("session.new_layer", {
      session_id = sid, window_id = w.window_id, bounds = panel_bounds, focus = false,
      layout = rex.layout.block{ flavor = terminal .. ".shell", label = LABEL, options = { command = { PANEL } } },
    })
    return
  end
  if not minimized and differs(panel_layer.bounds, panel_bounds) then
    call("session.resize_layer", { session_id = sid, layer_id = panel_layer.layer_id, bounds = panel_bounds })
  end
  local want = minimized and "minimized" or "normal"
  if (panel_layer.state or "normal") ~= want then
    call("session.set_layer_state", { session_id = sid, layer_id = panel_layer.layer_id, state = want })
  end
end

local function tick()
  local list = rex.call("session.list", {})
  for _, s in ipairs((list and list.sessions) or {}) do
    local v = rex.call("session.view", { session_id = s.session_id })
    for _, w in ipairs((v and v.windows) or {}) do
      local ok, err = pcall(place, s.session_id, w)
      if not ok then io.stderr:write("todo-float: ", tostring(err), "\n") end
    end
  end
end

-- rex do --all only attaches to sessions when the script has a rex.on handler; without one,
-- session.view fails with "stream is not attached" under launchd, where no REX_SESSION is set.
rex.on("window_closed", function() tick() end)
tick()
rex.every(2, tick)
