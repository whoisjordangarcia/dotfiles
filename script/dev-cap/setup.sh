#!/bin/bash
# Memory caps for dev servers that agents start, and a higher open-file limit (Linux with a systemd user manager only).
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$SCRIPT_DIR/../common/log.sh"
source "$SCRIPT_DIR/../common/symlink.sh"

if ! systemctl --user show-environment >/dev/null 2>&1; then
	info "dev-cap: no systemd user manager here, skipped"
	exit 0
fi

CONFIG="$SCRIPT_DIR/../../configs/dev-cap"
UNITS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
mkdir -p "$HOME/.local/bin" "$UNITS" "$UNITS/../user.conf.d"
link_file "$CONFIG/dev-cap" "$HOME/.local/bin/dev-cap"
link_file "$CONFIG/dev-cap.service" "$UNITS/dev-cap.service"
link_file "$CONFIG/devservers.slice" "$UNITS/devservers.slice"
link_file "$CONFIG/open-files.conf" "$UNITS/../user.conf.d/90-open-files.conf"
systemctl --user daemon-reload
systemctl --user enable dev-cap.service
systemctl --user restart dev-cap.service
success "dev-cap is running (dev-cap list shows the capped servers)"
