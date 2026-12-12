#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$SCRIPT_DIR/../common/log.sh"
source "$SCRIPT_DIR/../common/symlink.sh"

command -v python3 &>/dev/null || warn "rex-question: python3 not found; the picker needs it"
mkdir -p "$HOME/.local/bin"
link_file "$SCRIPT_DIR/../../configs/rex-question/rex-question" "$HOME/.local/bin/rex-question"
success "rex-question installed"
