local colors = require("colors")
local settings = require("settings")
local popup_manager = require("items.widgets.popup_manager")
local style = require("items.widgets.popup_style")

-- The writable APFS Data volume; `/` is the sealed system snapshot. df's
-- Capacity is used / (used + available), which is the honest figure on APFS
-- where every volume in the container shares one free pool.
local DF = "df -k /System/Volumes/Data | awk 'NR==2 {print $3, $4, $5}'"

local disk = sbar.add("item", "widgets.disk", {
	position = "right",
	icon = {
		string = "󰋊",
		font = {
			family = settings.font.text,
			style = settings.font.style_map["Regular"],
			size = 13.0,
		},
		color = colors.chrome.icon,
		padding_right = 4,
	},
	label = {
		font = {
			family = settings.font.numbers,
			size = 11.0,
		},
		color = colors.chrome.label,
		string = "—%",
	},
	background = { drawing = false },
	update_freq = 60,
	padding_left = 4,
	padding_right = 4,
})

local disk_bracket = sbar.add("bracket", "widgets.disk.bracket", { disk.name }, {
	background = { color = colors.bg1 },
	popup = { align = "center", height = style.height },
})

style.header(disk_bracket.name, "󰋊", "Disk")
local popup_used = style.row(disk_bracket.name, "󰆼", "Used")
local popup_free = style.row(disk_bracket.name, "󰄬", "Free")

sbar.add("item", "widgets.disk.spacer", { position = "right", width = 4 })

local function gb(kb)
	return string.format("%.0f GB", kb / 1048576)
end

local function refresh()
	sbar.exec(DF, function(out)
		local used, avail, pct = tostring(out or ""):match("^(%d+) (%d+) (%d+)%%")
		if not used then return end
		pct = tonumber(pct)
		disk:set({ label = { string = string.format("%02d", pct) .. "%" } })
		popup_used:set({ label = { string = gb(tonumber(used)) } })
		popup_free:set({ label = { string = gb(tonumber(avail)), color = style.severity(pct) } })
	end)
end

disk:subscribe({ "routine", "forced", "system_woke" }, refresh)

local function hide_details()
	disk_bracket:set({ popup = { drawing = false } })
end
local hide = popup_manager.register(hide_details)

disk:subscribe("mouse.clicked", function()
	if disk_bracket:query().popup.drawing == "off" then
		popup_manager.close_others(hide)
		refresh()
		disk_bracket:set({ popup = { drawing = true } })
	else
		hide_details()
	end
end)
disk:subscribe("mouse.exited.global", hide_details)
