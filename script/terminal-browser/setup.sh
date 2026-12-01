#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$SCRIPT_DIR/../common/log.sh"

# terminal-browser (https://terminal-browser.com): a real Chromium/Electron
# browser drawn inside the terminal (Rex, Ghostty, kitty, tmux …). The installer
# puts a checksum-verified bundle in ~/.local/share/terminal-browser and a
# launcher in ~/.local/bin, which isn't necessarily on this child's PATH — so
# check the path too, or a re-run reinstalls every time. Upgrades go through
# `terminal-browser upgrade`, not a re-run of this module.
TB="$HOME/.local/bin/terminal-browser"

if command -v terminal-browser &>/dev/null || [[ -x "$TB" ]]; then
	debug "terminal-browser is already installed, skipping installation..."
else
	info "Installing terminal-browser..."
	# Skip the installer's trailing `setup`: it installs agent skills, which
	# script/skills/setup.sh owns here.
	curl -fsSL https://terminal-browser.sh/install | TERMINAL_BROWSER_SKIP_SETUP=1 bash
	success "terminal-browser installation completed!"
fi

# Same telemetry opt-out as the rest of the repo.
if [[ -x "$TB" ]]; then
	"$TB" config set telemetry.usage off >/dev/null || warning "Could not turn off terminal-browser telemetry"
fi
