#!/bin/bash
# Move each Rex plugin in configs/rex/plugins.txt to its upstream default branch.
# Prints the commits each one gains (read them: this is code the Rex server runs as you),
# rewrites the pin and checks the plugin out. Commit plugins.txt afterwards.
# Usage: script/rex/update-plugins.sh [owner/repo]   (no argument: every plugin)
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
LIST="$SCRIPT_DIR/../../configs/rex/plugins.txt"
PLUGINS="$HOME/.local/share/rex/plugins"

while read -r repo commit; do
	[[ -z "$repo" || "$repo" == \#* ]] && continue
	[[ -n "${1:-}" && "$1" != "$repo" ]] && continue
	dir="$PLUGINS/$repo"
	[[ -d "$dir/.git" ]] || git clone -q "https://github.com/$repo" "$dir"
	git -C "$dir" fetch -q origin
	latest=$(git -C "$dir" rev-parse origin/HEAD)
	if [[ "$latest" == "$commit" ]]; then
		echo "$repo: up to date"
		continue
	fi
	echo "$repo: ${commit:0:7} -> ${latest:0:7}"
	git -C "$dir" log --oneline "$commit..$latest" | sed 's/^/  /'
	git -C "$dir" checkout -q --detach "$latest"
	sed -i.bak "s|^$repo $commit\$|$repo $latest|" "$LIST" && rm -f "$LIST.bak"
done <"$LIST"
command -v rex >/dev/null && rex config reload >/dev/null 2>&1 || true
