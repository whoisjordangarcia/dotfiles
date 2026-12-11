#!/bin/bash
# Point PowerShell's $PROFILE at configs/powershell/profile.ps1 through a one-line stub that dot-sources it.
#
# A stub, not a symlink: it works without Developer Mode or an elevated shell, and one repo file serves both
# Windows PowerShell 5.1 (Documents\WindowsPowerShell) and PowerShell 7 (Documents\PowerShell). Documents is asked
# from Windows, because OneDrive folder backup moves it.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
source "$SCRIPT_DIR/../common/log.sh"
# Not symlink.sh's _resolve_to_main_worktree: on Git Bash it mixes git's C:/ paths with /c/ ones and doubles the path.
profile_src=$(realpath "$SCRIPT_DIR/../../configs/powershell/profile.ps1")
[ -f "$profile_src" ] || fail "Missing $profile_src"
profile_win=$(cygpath -w "$profile_src")

documents=${DOT_PS_DOCUMENTS:-$(powershell.exe -NoProfile -Command "[Environment]::GetFolderPath('MyDocuments')" | tr -d '\r')}
[ -n "$documents" ] || fail "Could not find the Documents folder"
documents=$(cygpath -u "$documents")

marker='# Managed by dotfiles (script/powershell/setup.sh)'
stub="$marker - edit configs/powershell/profile.ps1, not this file.
. '$profile_win'"

for edition in WindowsPowerShell PowerShell; do
	target="$documents/$edition/Microsoft.PowerShell_profile.ps1"
	mkdir -p "$(dirname "$target")"
	if [ -f "$target" ] && [ "$(tr -d '\r' <"$target")" == "$stub" ]; then
		debug "PowerShell profile already in place: $target"
		continue
	fi
	if [ -e "$target" ] && ! head -1 "$target" | grep -qF "$marker"; then
		backup="${target}_$(date +%Y%m%d-%H%M%S).bak"
		mv "$target" "$backup"
		info "Backed up the existing profile to $backup"
	fi
	printf '%s\n' "$stub" >"$target"
	success "PowerShell profile stub written: $target"
done
