#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$SCRIPT_DIR/../common/log.sh"
source "$SCRIPT_DIR/../common/symlink.sh"
source "$SCRIPT_DIR/../common/dot_env.sh"

# Make nvm-installed node available — this script runs as its own process,
# so it doesn't inherit nvm from the node component's shell.
# (nvm.sh is incompatible with `set -eu`, so relax around the source)
if ! command -v npm &>/dev/null && [ -s "$HOME/.nvm/nvm.sh" ]; then
	set +eu
	export NVM_DIR="$HOME/.nvm"
	\. "$NVM_DIR/nvm.sh"
	set -eu
fi

if ! command -v npm &>/dev/null; then
	fail "npm not found — skipping opencode install. Run the node setup script first, then re-run this script."
fi

# The v2 installer, not opencode.ai/install: that one and npm's `opencode-ai` still ship v1, and
# GitHub's "latest" release is the v1 line. Unconditional so each run moves to the newest v2; the
# installer skips the download when it is already current. --no-modify-path: .zshrc.paths already
# puts ~/.opencode/bin on PATH.
info "Installing OpenCode (latest v2)..."
curl -fsSL https://opencode.ai/v2/install | bash -s -- --no-modify-path
success "OpenCode installed: $("$HOME/.opencode/bin/opencode" --version 2>/dev/null || echo unknown)"

# `browse` MCP CLI, referenced by mcp.servers.browse in opencode.json. Only the CLI is installed here;
# the browser extension is added by hand from the Chrome Web Store, then paired with `browse install`.
if ! command -v browse &>/dev/null; then
	npm install -g @opencode/browse
	success "Installed browse CLI (add the extension from the Chrome Web Store, then run: browse install)"
else
	debug "browse CLI already installed"
fi

dot_export_env
OPENCODE_CONFIG_SRC="$SCRIPT_DIR/../../configs/opencode/opencode.json"
if [[ "$DOT_ENV" == "work" ]]; then
	OPENCODE_CONFIG_SRC="$SCRIPT_DIR/../../configs/opencode/opencode.work.json"
fi

mkdir -p "$HOME/.config/opencode"
link_file "$OPENCODE_CONFIG_SRC" "$HOME/.config/opencode/opencode.json"
# TUI settings (theme, tabs, keybinds). Tabs are off: Rex already gives every session its own tab/pane.
link_file "$SCRIPT_DIR/../../configs/opencode/cli.json" "$HOME/.config/opencode/cli.json"
mkdir -p "$HOME/.config/opencode/plugins"
link_file "$SCRIPT_DIR/../../configs/opencode/plugins/statusline-mod" "$HOME/.config/opencode/plugins/statusline-mod"

# The background service doesn't inherit the shell's env, so .zshrc's export never reaches it: hide the
# free opencode/opencode-go models on the service itself.
opencode service set env OPENCODE_DISABLE_FREE_MODELS 1 || warn "couldn't set OPENCODE_DISABLE_FREE_MODELS on the opencode service"

if [ -d "/Applications/Rex.app" ] || [ -d "/Applications/Rex Beta.app" ]; then
	python3 "$SCRIPT_DIR/../../configs/opencode/rex-themes.py"

	# Keep the "rex" theme in step with Rex: a launch agent re-runs rex-themes.py on every Rex settings save.
	PLIST_NAME="com.jordangarcia.opencode-rex-theme"
	PLIST_TARGET="$HOME/Library/LaunchAgents/$PLIST_NAME.plist"
	mkdir -p "$HOME/Library/LaunchAgents"
	DOMAIN="gui/$(id -u)"
	launchctl print "$DOMAIN" >/dev/null 2>&1 || DOMAIN="user/$(id -u)"
	launchctl bootout "$DOMAIN/$PLIST_NAME" 2>/dev/null || true
	sed -e "s|__HOME__|$HOME|g" "$SCRIPT_DIR/../../configs/opencode/$PLIST_NAME.plist" >"$PLIST_TARGET"
	if launchctl bootstrap "$DOMAIN" "$PLIST_TARGET" 2>/dev/null; then
		info "OpenCode rex theme watcher loaded ($PLIST_NAME)"
	else
		info "OpenCode rex theme watcher: launchd loads it at the next desktop login"
	fi
fi
