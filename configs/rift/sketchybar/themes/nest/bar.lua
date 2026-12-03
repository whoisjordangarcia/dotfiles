local colors = require("colors")

sbar.bar({
	position = "top",
	height = 30,
	color = colors.bar.bg,
	blur_radius = 30,
	shadow = false,
	-- Flush, full-width, square: sits where the macOS menu bar would.
	y_offset = 0,
	margin = 0,
	padding_right = 4,
	padding_left = 4,
	corner_radius = 0,
	border_width = 0,
	topmost = "window_level",
})

-- Top edge swaps in the auto-hidden macOS menu bar (helpers/menubar_swap):
-- SketchyBar hides while the pointer is up there, returns once it leaves.
-- It slides the bar between y_offsets, passed in already scaled (the helper
-- calls the sketchybar CLI directly, outside scale.lua's wrapper).
local scale = require("scale")
local bar_h = math.floor(30 * scale.scale + 0.5)
-- Not killall: matching by name also kills an overlapping reload's --notch/
-- --height query. Anchored so it can't match the sh -c wrapping this line.
sbar.exec("pkill -f '^[^ ]*/menubar_swap [0-9]' >/dev/null 2>&1; $CONFIG_DIR/helpers/menubar_swap/bin/menubar_swap "
	.. "0 " .. -(bar_h + 6) .. " &")

-- rift can't see the bar, so hand it the top gap: bar height + the usual 10px.
-- rift already leaves the notch strip out of a notched display, so those get a
-- per-display gap less that strip; a single gap left windows under the bar on
-- the external monitor or floating low on the laptop. per_display is replaced
-- whole, so an unplugged display's override goes with it on the next reload.
local top_gap = bar_h + 10
local per_display = {}
for uuid, inset in pairs(scale.insets) do
	table.insert(per_display, string.format('"%s":{"outer":{"top":%d,"left":10,"bottom":10,"right":10}}',
		uuid, math.max(10, top_gap - inset)))
end
sbar.exec("/opt/homebrew/bin/rift-cli execute config set-outer-gaps " .. top_gap .. " 10 10 10; "
	.. "/opt/homebrew/bin/rift-cli execute config set settings.layout.gaps.per_display '{"
	.. table.concat(per_display, ",") .. "}'")
