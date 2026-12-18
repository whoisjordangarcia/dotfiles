-- What the bar shows, and where. Each list reads left to right as it appears on screen.
-- Move a name to another list to change its side; move it to `hidden` to turn it off.
-- Then run `sketchybar --reload`.
--
-- On a notched laptop display `center` sits under the notch, so those items join the end of `left`.
return {
	left = { "workspaces" },
	center = { "claude", "reviews" },
	right = { "cpu", "memory", "disk", "temp", "volume", "wifi", "battery", "calendar" },
	hidden = { "brightness", "front_app", "media" },
}
