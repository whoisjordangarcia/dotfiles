#!/usr/bin/env bash
# setup.sh — make every harness's skill directory agree, and keep the local skills in sync with the dotfiles.
#
# Layout that works with the skills.sh CLI (which owns ~/.agents/skills and rewrites it on every install):
#
#   ~/dev/dotfiles/configs/skills/*        source of truth for skills written for this machine
#        │ copied by this script
#        ▼
#   ~/.agents/skills/                     the global root: local copies + third-party installs (skills.sh)
#        │ symlinked by this script
#        ├── ~/.claude/skills             Claude Code
#        ├── ~/.codex/skills              Codex
#        └── ~/.cursor/skills             Cursor
#
# ~/.agents is a real directory, never a link into this repo (checked below). OpenCode reads ~/.agents/skills
# directly. Omarchy's own skills stay symlinked to /usr/share/omarchy/default/agents/skills so an Omarchy update
# lands on its own — except where a local skill of the same name was synced (diagnose-crash): the local copy wins,
# so there is one skill per name, never both.
# Third-party skills are fetched with script/skills/install.sh — never vendored in the dotfiles.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DOTFILES=$(cd -- "$SCRIPT_DIR/../.." && pwd)
LOCAL="$DOTFILES/configs/skills"
OMARCHY=${DOT_OMARCHY_SKILLS:-/usr/share/omarchy/default/agents/skills}
GLOBAL="$HOME/.agents/skills"
FARMS=("$HOME/.claude/skills" "$HOME/.codex/skills" "$HOME/.cursor/skills")

source "$DOTFILES/script/common/dot_env.sh"
dot_export_env
mkdir -p "$GLOBAL"

# Never sync into the repo. If ~/.agents (or ~/.agents/skills) is a symlink into the dotfiles, the copies below
# and every `npx skills add` land in the working tree. script/agents/setup.sh converts the old symlink.
case "$(cd -- "$GLOBAL" && pwd -P)/" in
"$(cd -- "$DOTFILES" && pwd -P)"/*)
    echo "skills: $GLOBAL resolves inside the dotfiles repo — run ./bin/dot run agents to convert ~/.agents to a real directory" >&2
    exit 1
    ;;
esac

# 1. local skills → managed copies in the global root (the CLI owns that directory, so copies, not symlinks)
synced=0
for src in "$LOCAL"/*/; do
	[ -f "$src/SKILL.md" ] || continue # skips THIRD-PARTY.md and anything without a SKILL.md
	name=$(basename "$src")
	dst="$GLOBAL/$name"
	# Removing the copy leaves the farm links dangling; the prune below clears them.
	case "$DOT_ENV:$name" in
	work:omarchy-ida-vm | work:omarchy-win11-vm | work:diagnose-crash | work:meal-planning)
		rm -rf "$dst"
		continue
		;;
	esac
	if [ -L "$dst" ] || ! [ -f "$dst/SKILL.md" ] || ! diff -rq "$src" "$dst" >/dev/null 2>&1; then
		rm -rf "$dst"
		cp -a "$src" "$dst"
		synced=$((synced + 1))
	fi
done

# 2. Omarchy's skills into the global root as links to its tree, unless step 1 kept a local skill of that name.
# (ln -sfn onto the local copy's real directory would not replace it: it drops a stray link inside it instead.)
for src in "$OMARCHY"/*/; do
	[ -f "$src/SKILL.md" ] || continue
	name=$(basename "$src")
	if [ -d "$GLOBAL/$name" ] && [ ! -L "$GLOBAL/$name" ] && [ -f "$LOCAL/$name/SKILL.md" ]; then
		continue
	fi
	ln -sfn "${src%/}" "$GLOBAL/$name"
done

# Third-party skills off on work. skills.sh installs them into the global root, so step 1's skip can't reach them;
# removing them here leaves their farm links dangling for the prune below.
if [ "$DOT_ENV" = work ]; then
	rm -rf "${GLOBAL:?}/agent-browser"
fi

# 3. every skill in the global root, linked into the other three farms — except nest-*: the global root holds those
# for OpenCode only, and Claude Code gets them as plugins from the nest-genomics-skills marketplace
linked=0
for skill in "$GLOBAL"/*/; do
	[ -f "$skill/SKILL.md" ] || continue
	name=$(basename "$skill")
	case "$name" in
	nest-*)
		for farm in "${FARMS[@]}"; do [ -L "$farm/$name" ] && rm "$farm/$name"; done
		continue
		;;
	esac
	for farm in "${FARMS[@]}"; do
		mkdir -p "$farm"
		target="$farm/$name"
		if [ -d "$target" ] && [ ! -L "$target" ]; then
			rm -rf "$target" # a copy left by an earlier install; the global root is the source now
		fi
		rm -f "$target"
		ln -s "$skill" "$target"
	done
	linked=$((linked + 1))
done
# prune dangling links only: a real dir the global root lacks is a skill installed some other way, not ours to delete
for farm in "${FARMS[@]}"; do
	for entry in "$farm"/*; do
		if [ -L "$entry" ] && [ ! -e "$entry" ]; then
			rm "$entry"
		fi
	done
done

# -exec test, not -xtype: BSD find (macOS) has no -xtype
# tr: BSD wc pads its count with spaces
broken=$(for farm in "$GLOBAL" "${FARMS[@]}"; do find "$farm" -maxdepth 1 -type l ! -exec test -e {} \; -print; done | wc -l | tr -d ' ')
printf 'local skills synced: %s (of %s)\n' "$synced" "$(find "$LOCAL" -maxdepth 2 -name SKILL.md | wc -l | tr -d ' ')"
printf 'skills in ~/.agents/skills: %s, linked into %s farms, %s broken links\n' "$linked" "${#FARMS[@]}" "$broken"
ls "$GLOBAL" | tr '\n' ' '
echo