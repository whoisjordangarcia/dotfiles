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
# directly. Omarchy's own two skills (omarchy, diagnose-crash) stay symlinked to
# /usr/share/omarchy/default/agents/skills so an Omarchy update lands on its own.
# Third-party skills are fetched with script/skills/install.sh — never vendored in the dotfiles.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DOTFILES=$(cd -- "$SCRIPT_DIR/../.." && pwd)
LOCAL="$DOTFILES/configs/skills"
OMARCHY=/usr/share/omarchy/default/agents/skills
GLOBAL="$HOME/.agents/skills"
FARMS=("$HOME/.claude/skills" "$HOME/.codex/skills" "$HOME/.cursor/skills")

source "$DOTFILES/script/common/dot_env.sh"
dot_export_env
# Windows: native links (elevated shell or Developer Mode), or stop before step 3 removes any (script/common/symlink.sh).
source "$DOTFILES/script/common/symlink.sh"
require_native_symlinks
mkdir -p "$GLOBAL"

# Never sync into the repo. If ~/.agents (or ~/.agents/skills) is a symlink into the dotfiles, the copies below
# and every `npx skills add` land in the working tree. script/agents/setup.sh converts the old symlink.
case "$(cd -- "$GLOBAL" && pwd -P)/" in
"$(cd -- "$DOTFILES" && pwd -P)"/*)
    echo "skills: $GLOBAL resolves inside the dotfiles repo — run ./bin/dot run agents to convert ~/.agents to a real directory" >&2
    exit 1
    ;;
esac

# Windows (Git Bash): skills that cannot run there. show-image (sips) and show-html
# (termios raw mode, macOS Chrome paths) need macOS/a POSIX tty; win11-vm and ida-vm drive the Omarchy laptop's VM.
# DOT_SKILLS_OSTYPE lets setup_test.sh exercise this branch on any OS.
case "${DOT_SKILLS_OSTYPE:-$OSTYPE}" in
msys* | cygwin*) os_unsupported=" show-image show-html win11-vm ida-vm " ;;
*) os_unsupported="" ;;
esac

# Skills deleted from configs/skills: drop the copy an earlier run left in the global root (the prune below drops
# the farm links). Third-party skills are never named here.
# diagnose-crash: Omarchy ships its own, linked in step 2 (removing a link here never touches its target).
for retired in ghostmux diagnose-crash; do
	rm -rf "${GLOBAL:?}/$retired"
done

# 1. local skills → managed copies in the global root (the CLI owns that directory, so copies, not symlinks)
synced=0
for src in "$LOCAL"/*/; do
	[ -f "$src/SKILL.md" ] || continue # skips THIRD-PARTY.md and anything without a SKILL.md
	name=$(basename "$src")
	dst="$GLOBAL/$name"
	# Removing the copy leaves the farm links dangling; the prune below clears them.
	case "$DOT_ENV:$name" in
	personal:nest-* | personal:rex-main-thread | work:win11-vm | work:ida-vm | work:meal-planning)
		rm -rf "$dst"
		continue
		;;
	esac
	if [[ "$os_unsupported" == *" $name "* ]]; then
		rm -rf "$dst"
		continue
	fi
	if [ -L "$dst" ] || ! [ -f "$dst/SKILL.md" ] || ! diff -rq "$src" "$dst" >/dev/null 2>&1; then
		rm -rf "$dst"
		cp -a "$src" "$dst"
		synced=$((synced + 1))
	fi
done

# 2. Omarchy's skills into the global root as links to its tree
for src in "$OMARCHY"/*/; do
	[ -f "$src/SKILL.md" ] || continue
	ln -sfn "$src" "$GLOBAL/$(basename "$src")"
done

# 3. every skill in the global root, linked into the other three farms
linked=0
for skill in "$GLOBAL"/*/; do
	[ -f "$skill/SKILL.md" ] || continue
	name=$(basename "$skill")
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