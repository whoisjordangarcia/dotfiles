#!/bin/bash
# npm is what codex and opencode install through. Leave any existing node alone.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
source "$SCRIPT_DIR/../../common/log.sh"
source "$SCRIPT_DIR/../../common/winget.sh"

if command -v npm >/dev/null 2>&1; then
	debug "npm already available: $(command -v npm)"
	exit 0
fi
winget_ensure OpenJS.NodeJS.LTS
info "Node installed - open a new shell if npm is not on PATH yet"
