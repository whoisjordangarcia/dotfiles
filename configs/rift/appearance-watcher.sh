#!/bin/bash
# Triggered by launchd when macOS appearance changes.
# Reloads SketchyBar and restarts borders to pick up new colors.

# launchd uses a minimal PATH — add Homebrew so sketchybar/borders are found
export PATH="/opt/homebrew/bin:$PATH"

# .GlobalPreferences.plist is rewritten by any global setting (System Settings,
# keyboard, locale…), several times per appearance switch too. Act only when the
# effective appearance differs from the last one seen; the pause lets AppKit
# catch up with the write that woke us.
STATE="/tmp/appearance-watcher.mode"
sleep 1
MODE=$("$HOME/.config/sketchybar/helpers/appearance_mode/bin/appearance-mode" 2>/dev/null)
if [ -n "$MODE" ] && [ "$MODE" = "$(cat "$STATE" 2>/dev/null)" ]; then
    exit 0
fi
printf '%s' "$MODE" > "$STATE"

# Reload SketchyBar (re-runs init.lua, which re-requires colors.lua)
sketchybar --reload

# Restart borders to pick up new colors. borders runs under brew services
# with KeepAlive, so launchd relaunches it automatically and the fresh
# instance re-sources bordersrc, which re-detects the appearance.
pkill -x borders
