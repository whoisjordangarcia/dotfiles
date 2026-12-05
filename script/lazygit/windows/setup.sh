#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
source "$SCRIPT_DIR/../../common/log.sh"
source "$SCRIPT_DIR/../../common/symlink.sh"
source "$SCRIPT_DIR/../../common/winget.sh"

require_native_symlinks
winget_ensure JesseDuffield.lazygit

# lazygit reads %LOCALAPPDATA%\lazygit on Windows.
target="$(cygpath -u "$LOCALAPPDATA")/lazygit/config.yml"
mkdir -p "$(dirname "$target")"
link_file "$SCRIPT_DIR/../../../configs/lazygit/config.yml" "$target"
