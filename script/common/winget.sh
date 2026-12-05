#!/usr/bin/env bash
# winget helpers for the Windows profile. Sourced by script/*/windows/setup.sh;
# sourcing only defines functions.
_WINGET_LIB_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
source "$_WINGET_LIB_DIR/log.sh"

# winget_installed <id> -> 0 if the exact package id is installed.
winget_installed() {
	winget list --id "$1" --exact --accept-source-agreements --disable-interactivity 2>/dev/null | grep -qF "$1"
}

# winget_ensure <id> [extra winget args...] - install unless already present.
# Never upgrades: a tool the user already runs keeps its version.
winget_ensure() {
	local id="$1"
	shift
	command -v winget >/dev/null 2>&1 || fail "winget not found - install App Installer from the Microsoft Store"
	if winget_installed "$id"; then
		debug "$id already installed"
		return 0
	fi
	step "Installing $id"
	winget install --id "$id" --exact --silent --disable-interactivity \
		--accept-package-agreements --accept-source-agreements "$@" ||
		fail "winget could not install $id"
	success "Installed $id"
}
