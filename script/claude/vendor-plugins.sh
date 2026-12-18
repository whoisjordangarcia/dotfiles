#!/bin/bash
# Vendor third-party Claude Code plugins listed in configs/claude/plugins/vendor.txt.
#   vendor-plugins.sh                 re-copy every plugin at its pinned commit
#   vendor-plugins.sh --update [name] move to upstream's default branch: prints the new commits
#                                     (read them: a mod runs inside Claude Code), re-copies, moves the pin
# Upstream clones are cached in ~/.cache/dotfiles-vendor. Only the plugin itself is copied: docs, media,
# tests and CI stay upstream. A copy is replaced whole, so a local edit to a vendored plugin is
# refused (commit or drop it first) rather than silently lost.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT=$(cd -- "$SCRIPT_DIR/../.." && pwd)
LIST="$ROOT/configs/claude/plugins/vendor.txt"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles-vendor"

update=0
[[ "${1:-}" == --update ]] && { update=1; shift; }
only="${1:-}"

while read -r name repo pin sub drop; do
	[[ -z "$name" || "$name" == \#* ]] && continue
	[[ -n "$only" && "$only" != "$name" ]] && continue
	dest="$ROOT/configs/claude/plugins/$name"
	# Only a committed copy can carry local edits worth protecting; a never-committed one is just a fresh vendor.
	if [[ -n "$(git -C "$ROOT" ls-files -- "$dest")" && -n "$(git -C "$ROOT" status --porcelain -- "$dest")" ]]; then
		echo "$name: uncommitted changes in configs/claude/plugins/$name — commit or drop them first" >&2
		exit 1
	fi
	src="$CACHE/$name"
	[[ -d "$src/.git" ]] || git clone -q --filter=blob:none "https://github.com/$repo" "$src"
	git -C "$src" fetch -q origin
	commit=$pin
	if ((update)); then
		commit=$(git -C "$src" rev-parse origin/HEAD)
		if [[ "$commit" == "$pin" ]]; then
			echo "$name: up to date (${pin:0:7})"
			continue
		fi
		echo "$name: ${pin:0:7} -> ${commit:0:7}"
		git -C "$src" log --oneline "$pin..$commit" -- "$sub" | sed 's/^/  /'
	fi
	tmp=$(mktemp -d)
	git -C "$src" archive "$commit" "$sub" | tar -x -C "$tmp"
	rm -rf "$dest"
	mkdir -p "$dest"
	# rsync's excludes keep the copy to what Claude Code loads, plus the licence and readme.
	rsync -a --exclude=.github --exclude=docs --exclude=media --exclude=assets --exclude=tests \
		--exclude='*.gif' --exclude='*.mp4' --exclude='*.png' --exclude=.githooks \
		"$tmp/$sub/" "$dest/"
	# A subdir plugin's licence often lives at the repo root: bring it (and NOTICE) along.
	if ! compgen -G "$dest/LICENSE*" >/dev/null; then
		for f in $(git -C "$src" ls-tree --name-only "$commit" | grep -E '^(LICENSE|NOTICE)'); do
			git -C "$src" show "$commit:$f" >"$dest/$f"
		done
	fi
	# Column 5: comma-separated paths to leave out (e.g. hooks we don't want running).
	if [[ -n "${drop:-}" ]]; then
		IFS=, read -ra drops <<<"$drop"
		for p in "${drops[@]}"; do rm -rf "${dest:?}/$p"; done
	fi
	rm -rf "$tmp"
	if [[ "$commit" != "$pin" ]]; then
		sed -i.bak "s|^\($name[[:space:]].*\)$pin|\1$commit|" "$LIST" && rm -f "$LIST.bak"
	fi
	echo "$name: vendored at ${commit:0:7}"
done <"$LIST"
