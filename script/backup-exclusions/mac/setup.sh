#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$SCRIPT_DIR/../../common/log.sh"
source "$SCRIPT_DIR/../../../configs/backup-exclusions/paths.sh"

todo=()
already=0
for rel in "${NO_BACKUP[@]}"; do
	path="$HOME/$rel"
	[[ -e "$path" ]] || continue
	if tmutil isexcluded "$path" | grep -q '^\[Excluded\]'; then
		already=$((already + 1))
	else
		todo+=("$path")
	fi
done
if ((${#todo[@]})); then
	# One call: each addexclusion costs ~11 s with no backup destination configured.
	# Sticky form (xattr, follows the item if moved); the -p fixed-path form would need sudo.
	tmutil addexclusion "${todo[@]}"
fi
success "Time Machine: ${#todo[@]} newly excluded, $already already excluded"

# Spotlight has no supported CLI for the Privacy list, and .metadata_never_index is ignored
# on current macOS. It does skip anything under a dot-directory, so only visible paths need
# the manual step.
manual=()
for rel in "${NO_INDEX[@]}"; do
	[[ "/$rel" == */.* ]] && continue
	if [[ -e "$HOME/$rel" ]]; then manual+=("$rel"); fi
done
if ((${#manual[@]})); then
	info "Spotlight: add these in System Settings > Spotlight > Search Privacy (+, Cmd+Shift+G to type a path):"
	for rel in "${manual[@]}"; do
		info "  ~/$rel"
	done
fi
