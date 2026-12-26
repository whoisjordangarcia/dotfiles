#!/bin/bash
# Private screens for agent sessions: a daemon, a noVNC viewer on :6081 and the `desktop` MCP server for Claude Code.
# Debian/Ubuntu with a systemd user manager only.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$SCRIPT_DIR/../common/log.sh"
source "$SCRIPT_DIR/../common/symlink.sh"

if ! command -v apt-get >/dev/null || ! systemctl --user show-environment >/dev/null 2>&1; then
	info "agent-screens: needs apt and a systemd user manager, skipped"
	exit 0
fi

# The screens and their viewer are reachable on the network, so there is no default password.
if [ ! -s "$HOME/.config/tigervnc/passwd" ]; then
	info "agent-screens: set a VNC password first (vncpasswd ~/.config/tigervnc/passwd), then: dot run agent-screens"
	exit 0
fi

missing=()
for package in tigervnc-standalone-server tigervnc-tools openbox xdotool x11-utils imagemagick novnc websockify; do
	dpkg-query -W -f '${Status}' "$package" 2>/dev/null | grep -q 'ok installed' || missing+=("$package")
done
if ((${#missing[@]})); then
	sudo apt-get install -y --no-install-recommends "${missing[@]}"
fi

CONFIG="$SCRIPT_DIR/../../configs/agent-screens"
BASE="${XDG_CONFIG_HOME:-$HOME/.config}"
mkdir -p "$HOME/.local/bin" "$BASE/agent-screens" "$BASE/systemd/user/agent-screen-.slice.d"
link_file "$CONFIG/agent-screens" "$HOME/.local/bin/agent-screens"
link_file "$CONFIG/desktop_mcp.py" "$BASE/agent-screens/desktop_mcp.py"
link_file "$CONFIG/openbox.xml" "$BASE/agent-screens/openbox.xml"
link_file "$CONFIG/tokens.cfg" "$BASE/agent-screens/tokens.cfg"
for unit in agent-screens.service agent-screens-view.service agent-screen.slice; do
	link_file "$CONFIG/$unit" "$BASE/systemd/user/$unit"
done
link_file "$CONFIG/screen-limit.conf" "$BASE/systemd/user/agent-screen-.slice.d/limit.conf"
systemctl --user daemon-reload
systemctl --user enable agent-screens.service agent-screens-view.service
systemctl --user restart agent-screens.service agent-screens-view.service

# OpenCode is left out on purpose: its one server process would give every OpenCode session the same screen.
if command -v claude >/dev/null && ! claude mcp get desktop >/dev/null 2>&1; then
	claude mcp add --scope user desktop -- /usr/bin/python3 "$BASE/agent-screens/desktop_mcp.py"
fi
success "agent-screens is running (agent-screens list shows the screens in use)"
