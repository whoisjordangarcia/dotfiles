#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$SCRIPT_DIR/../common/log.sh"
source "$SCRIPT_DIR/../common/symlink.sh"
source "$SCRIPT_DIR/../common/dot_env.sh"
dot_export_env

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
# Work only, like the rex-main-thread skill (script/skills/setup.sh); a personal run drops links an earlier run left.
mkdir -p "$HOME/.local/bin"
for helper in rexrun show-report; do
	if [[ "$DOT_ENV" == "work" ]]; then
		link_file "$SCRIPT_DIR/../../configs/rex/bin/$helper" "$HOME/.local/bin/$helper"
	elif [[ -L "$HOME/.local/bin/$helper" ]]; then
		rm "$HOME/.local/bin/$helper"
	fi
done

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
