// Hands the top of the screen to the macOS menu bar on demand: with the menu bar
// on auto-hide, dwelling at the top edge reveals it, so this hides SketchyBar
// while the menu bar is on screen (they overlap) and shows it again once macOS
// has hidden the menu bar. SketchyBar can't see either, so this polls them.
//
// Hiding slides the bar up off-screen (an animated y_offset) rather than
// toggling `hidden`, which SketchyBar can't animate.
//
// Usage: menubar_swap <shown-y_offset> <hidden-y_offset>
//        menubar_swap --height   prints the main display's menu bar height and exits
//        menubar_swap --notch    prints 1 if any active display has a notch, else 0
//        menubar_swap --insets   prints "<display-uuid> <inset>" for each display with a top safe-area inset (the notch strip)

import AppKit

// The menu bar's real height, from its Window Server window. With auto-hide on,
// NSScreen.visibleFrame reserves nothing and NSStatusBar.thickness is a legacy
// constant (22), so neither reports it.
if CommandLine.arguments.dropFirst().first == "--height" {
	let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
	let height = windows.lazy
		.filter { $0[kCGWindowName as String] as? String == "Menubar" }
		.compactMap { $0[kCGWindowBounds as String] as? [String: Any] }
		.first { ($0["X"] as? Int) == 0 }?["Height"] as? Int
	print(height ?? 24)
	exit(0)
}
if CommandLine.arguments.dropFirst().first == "--notch" {
	print(NSScreen.screens.contains { $0.safeAreaInsets.top > 0 } ? 1 : 0)
	exit(0)
}
if CommandLine.arguments.dropFirst().first == "--insets" {
	for s in NSScreen.screens where s.safeAreaInsets.top > 0 {
		guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
			let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { continue }
		print(CFUUIDCreateString(nil, uuid) as String, Int(s.safeAreaInsets.top))
	}
	exit(0)
}

let args = CommandLine.arguments.dropFirst().compactMap { Double($0) }
let shownY = args.count > 0 ? Int(args[0]) : 8
let hiddenY = args.count > 1 ? Int(args[1]) : -60
var hidden: Bool?

func setHidden(_ h: Bool) {
	guard h != hidden else { return }
	hidden = h
	let p = Process()
	p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/sketchybar")
	// 15 frames ≈ 250ms at 60fps
	p.arguments = ["--animate", "tanh", "15", "--bar", "y_offset=\(h ? hiddenY : shownY)"]
	try? p.run()
}

// Its Window Server window is on screen only while the auto-hidden menu bar is revealed or sliding.
func menuBarShown() -> Bool {
	let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
	return windows.contains { $0[kCGWindowName as String] as? String == "Menubar" }
}

// Hiding on edge contact made overshooting toward a SketchyBar item hide the bar. macOS starts revealing
// ~0.3s after even a brush, often once the pointer has dropped back onto the bar, so hide only when the
// menu bar is out *and* the pointer is still on the edge: a deliberate dwell. SketchyBar is topmost, so
// a peek it doesn't hide for stays covered. Once hidden, stay hidden until macOS retracts the menu bar,
// or an open menu would end up under SketchyBar.
setHidden(false)
// ponytail: 100ms poll (~0% CPU); swap for a CGEventTap if it ever shows up in Activity Monitor
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
	if hidden == true {
		if !menuBarShown() { setHidden(false) }
		return
	}
	let m = NSEvent.mouseLocation
	guard let s = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }) else { return }
	if s.frame.maxY - m.y <= 1 && menuBarShown() { setHidden(true) }
}
RunLoop.main.run()
