#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$SCRIPT_DIR/../common/log.sh"
source "$SCRIPT_DIR/../common/symlink.sh"

# rexinbox: a Rust TUI over configs/rexinbox/rexinbox-data (python3). The binary is built in place and
# finds the helper next to its Cargo.toml, so the repo copy stays the live one.
SRC="$SCRIPT_DIR/../../configs/rexinbox"

if ! command -v cargo &>/dev/null; then
	warn "rexinbox: cargo not found, skipping (install Rust, then re-run: dot run rexinbox)"
	exit 0
fi
command -v python3 &>/dev/null || warn "rexinbox: python3 not found; the TUI needs it for its data"

info "Building rexinbox..."
cargo build --release --quiet --manifest-path "$SRC/Cargo.toml"
mkdir -p "$HOME/.local/bin"
link_file "$SRC/target/release/rexinbox" "$HOME/.local/bin/rexinbox"
success "rexinbox installed"
