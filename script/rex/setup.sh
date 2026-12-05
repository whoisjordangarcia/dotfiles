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
