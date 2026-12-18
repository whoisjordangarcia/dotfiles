#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$SCRIPT_DIR/../common/log.sh"
source "$SCRIPT_DIR/../common/symlink.sh"

# The Rex server reads init.lua from its own machine, and Rex for Mac/Windows run
# key actions from their bundled server's file even for remote sessions — so every
# machine you type from needs this link, not just the hosts you connect to.
case "$OSTYPE" in
msys* | cygwin*) REX_DIR="$(cygpath -u "$APPDATA")/rex" ;;
*) REX_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rex" ;;
esac

mkdir -p "$REX_DIR"
link_file "$SCRIPT_DIR/../../configs/rex/init.lua" "$REX_DIR/init.lua"

# Helpers the main-thread skill's agents call by name (rexrun: run bookkeeping; show-report: HTML beside rexinbox).
mkdir -p "$HOME/.local/bin"
for helper in rexrun show-report; do
	link_file "$SCRIPT_DIR/../../configs/rex/bin/$helper" "$HOME/.local/bin/$helper"
done

# Rex plugins (loaded by init.lua): one `owner/repo commit` per line in configs/rex/plugins.txt.
# Each is checked out detached at its pinned commit, so nothing upstream runs before you have read it;
# script/rex/update-plugins.sh shows what changed upstream and moves the pins.
PLUGINS="$HOME/.local/share/rex/plugins"
while read -r repo commit; do
	[[ -z "$repo" || "$repo" == \#* ]] && continue
	dir="$PLUGINS/$repo"
	[[ -d "$dir/.git" ]] || git clone -q "https://github.com/$repo" "$dir"
	if [[ "$(git -C "$dir" rev-parse HEAD)" != "$commit" ]]; then
		git -C "$dir" cat-file -e "$commit^{commit}" 2>/dev/null || git -C "$dir" fetch -q origin
		git -C "$dir" checkout -q --detach "$commit" && info "rex plugin $repo at ${commit:0:7}"
	fi
done <"$SCRIPT_DIR/../../configs/rex/plugins.txt"

# Automatic tab names (configs/rex/autoname.lua) and the floating Todo + Claude panes
# (configs/rex/todo-float.lua) need a long-running `rex do`; event handlers and timers
# can't live in init.lua. macOS keeps each alive with launchd.
if [[ "$OSTYPE" == darwin* ]] && command -v rex >/dev/null; then
	mkdir -p "$HOME/Library/LaunchAgents"
	# gui/ needs a logged-in desktop; a headless Mac at the login window only has user/.
	DOMAIN="gui/$(id -u)"
	launchctl print "$DOMAIN" >/dev/null 2>&1 || DOMAIN="user/$(id -u)"
	for watcher in autoname todo-float; do
		PLIST_NAME="com.jordangarcia.rex-$watcher"
		PLIST_TARGET="$HOME/Library/LaunchAgents/$PLIST_NAME.plist"
		launchctl bootout "gui/$(id -u)/$PLIST_NAME" 2>/dev/null || true
		launchctl bootout "user/$(id -u)/$PLIST_NAME" 2>/dev/null || true
		sed -e "s|__REX__|$(command -v rex)|" -e "s|__HOME__|$HOME|" \
			"$SCRIPT_DIR/../../configs/rex/$PLIST_NAME.plist" >"$PLIST_TARGET"
		if launchctl bootstrap "$DOMAIN" "$PLIST_TARGET" 2>/dev/null; then
			info "rex $watcher watcher loaded ($PLIST_NAME)"
		else
			# Headless at the login window: launchd won't load agents until a desktop login,
			# when ~/Library/LaunchAgents loads on its own. Run it in a Rex tab meanwhile.
			info "rex $watcher: launchd can't load until a desktop login; meanwhile: rex window new $watcher --focus=false -- rex do --all $SCRIPT_DIR/../../configs/rex/$watcher.lua"
		fi
	done
fi
