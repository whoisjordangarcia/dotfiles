-- Loads what layout.lua lists, on the side it lists it. Modules declare their own `position`; while
-- one loads, sbar.add rewrites any left/right/center to the layout's side, so a widget's spacers and
-- gaps move with it. Popup items (`popup.*`) and notch anchors (`q`/`e`) are left alone.
local layout = require("layout")
local notch = require("scale").notch

local SIDES = { left = true, right = true, center = true }

local function module_for(name)
	for _, mod in ipairs({ "items." .. name, "items.widgets." .. name }) do
		if package.searchpath(mod, package.path) then
			return mod
		end
	end
end

-- Right packs outward from the screen edge in creation order; left and center pack inward. A module
-- moved across that divide would draw mirrored (icon after label), so its items are reversed once the
-- bar is up: SbarLua has no reorder, and the CLI's --reorder needs the batched config already applied.
local reorders = {}

-- pcall per module: SbarLua can catch a file mid-save and throw during load, and a bare require()
-- would abort the chain, leaving event providers firing into a bar with no handlers (a wedged bar).
local function load(name, side)
	local mod = module_for(name)
	if not mod then
		io.stderr:write("sketchybar: layout.lua names unknown item '" .. name .. "'\n")
		return
	end
	local native, names = nil, {}
	local add = sbar.add
	sbar.add = function(...)
		local args = table.pack(...)
		local placed = false
		for i = 1, args.n do
			local t = args[i]
			if type(t) == "table" and SIDES[t.position] then
				native = native or t.position
				local copy = {}
				for k, v in pairs(t) do
					copy[k] = v
				end
				copy.position = side
				args[i] = copy
				placed = true
			end
		end
		local item = add(table.unpack(args, 1, args.n))
		if placed and item then
			table.insert(names, 1, item.name)
		end
		return item
	end
	local ok, err = pcall(require, mod)
	sbar.add = add
	if not ok then
		io.stderr:write("sketchybar: item '" .. mod .. "' failed to load: " .. tostring(err) .. "\n")
	elseif native and (native == "right") ~= (side == "right") and #names > 1 then
		table.insert(reorders, "sketchybar --reorder " .. table.concat(names, " "))
	end
end

local center = notch and "left" or "center"

for _, name in ipairs(layout.left or {}) do
	load(name, "left")
end
for _, name in ipairs(layout.center or {}) do
	load(name, center)
end
-- Right items pack outward from the screen edge in load order, so the on-screen list loads reversed.
local right = layout.right or {}
for i = #right, 1, -1 do
	load(right[i], "right")
end

if #reorders > 0 then
	sbar.delay(0, function()
		sbar.exec(table.concat(reorders, "; "))
	end)
end

-- On the notch, since this looks like it wants "fixing":
--
-- `position` has no notch awareness -- it packs leftward from the screen edge
-- regardless -- so on the built-in panel a wide enough right cluster slides its
-- leftmost widgets under the notch. That is a function of *logical resolution*,
-- not of the widget set: widths are in points and don't scale, but the screen
-- does. At 1512pt the cluster clears the notch by ~80pt; at 1147pt ("Larger
-- Text") it loses ~365pt of bar and cpu/memory/temp disappear underneath it.
--
-- If that comes back, resist the two obvious fixes. sketchybar's notch-relative
-- anchors ("q"/"e") do dodge it, but they collapse to the screen *centre* on
-- displays without a notch, stranding these widgets mid-bar with a gap before
-- the rest of the cluster. And a global "is the built-in active" switch can't
-- help either, since position is per-item, not per-display -- with the lid open
-- it dodges on every screen at once. Genuinely fixing it per-display means two
-- copies of each widget behind `display=` filters (which does accept a list),
-- popups and subscriptions included. Raising the resolution is cheaper.
