#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
source "$SCRIPT_DIR/../../common/log.sh"
source "$SCRIPT_DIR/../../common/winget.sh"

if ! command -v gh >/dev/null 2>&1; then
	winget_ensure GitHub.cli
	export PATH="/c/Program Files/GitHub CLI:$PATH"
fi

if gh auth status >/dev/null 2>&1; then
	debug "gh CLI already authenticated, skipping"
else
	step "Logging into GitHub CLI..."
	gh auth login --web --git-protocol ssh
	success "GitHub CLI authenticated"
fi
