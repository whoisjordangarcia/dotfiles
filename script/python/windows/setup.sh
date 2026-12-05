#!/bin/bash
# Real Python for the Windows profile. Claude/Codex hooks and several setup scripts call `python3`, which fails here twice:
#   1. Windows ships Store stubs (WindowsApps/python{,3}.exe) that only print "Python was not found".
#   2. python.org's Windows build has python.exe and py.exe but no python3.exe.
# WindowsApps also sits ahead of ~/.local/bin on PATH, so a shim there would stay shadowed by the stub.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
source "$SCRIPT_DIR/../../common/log.sh"
source "$SCRIPT_DIR/../../common/winget.sh"

winget_ensure Python.Python.3.13 --scope user

local_appdata=$(cygpath -u "$LOCALAPPDATA")
py_dir=""
for candidate in "$local_appdata"/Programs/Python/Python3* "/c/Program Files/Python3"*; do
	if [ -x "$candidate/python.exe" ]; then
		py_dir="$candidate"
	fi
done
[ -n "$py_dir" ] || fail "Python is installed but python.exe was not found under Programs/Python"

# A sibling copy, not a shim: it finds python3xx.dll beside it and works from bash, PowerShell, cmd and hooks alike.
if [ ! -x "$py_dir/python3.exe" ] || [ "$py_dir/python.exe" -nt "$py_dir/python3.exe" ]; then
	cp "$py_dir/python.exe" "$py_dir/python3.exe"
	success "Created $(basename "$py_dir")/python3.exe"
fi

# Same effect as switching the aliases off in Settings > Apps > Advanced app settings > App execution aliases.
for stub in python.exe python3.exe; do
	if [ -e "$local_appdata/Microsoft/WindowsApps/$stub" ] || [ -L "$local_appdata/Microsoft/WindowsApps/$stub" ]; then
		rm -f "$local_appdata/Microsoft/WindowsApps/$stub"
		info "Removed the Store stub $stub (re-enable under App execution aliases if ever wanted)"
	fi
done

# Persist for new shells, then prove it from this one.
PY_DIR_WIN=$(cygpath -w "$py_dir") powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$SCRIPT_DIR/add-user-path.ps1")"
export PATH="$py_dir:$PATH"
python3 -c 'import sys; print("python3 ->", sys.executable, sys.version.split()[0])' ||
	fail "python3 still does not run after setup"
