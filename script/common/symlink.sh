#!/usr/bin/env bash
# Use a private var — this file is sourced by setup scripts, and reusing
# SCRIPT_DIR here would clobber the caller's SCRIPT_DIR.
_SYMLINK_LIB_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$_SYMLINK_LIB_DIR/log.sh"

# Git Bash / Cygwin: make `ln -s` create real NTFS symlinks or fail loudly, never silently copy the file
# (which would break "edit the repo and the live config changes"). Needs Windows Developer Mode.
# Done here, not in the installer, so `dot run`, `dot -m` and a directly-run setup.sh get it too.
case "$OSTYPE" in
msys* | cygwin*) export MSYS=winsymlinks:nativestrict CYGWIN=winsymlinks:nativestrict ;;
esac

# Windows only: stop before anything is moved or deleted if `ln -s` cannot work. Without this, link_file's
# Backup/Override branches and the setup scripts' `rm` would remove the existing config and only then fail to link.
require_native_symlinks() {
	case "$OSTYPE" in
	msys* | cygwin*) ;;
	*) return 0 ;;
	esac
	[[ "${_DOT_NATIVE_SYMLINKS_OK:-}" == "1" ]] && return 0
	local probe
	probe=$(mktemp -d)
	touch "$probe/target"
	if ! ln -s "$probe/target" "$probe/link" 2>/dev/null; then
		rm -rf "$probe"
		fail "Cannot create symlinks: turn on Developer Mode in Settings > System > For developers, then run this again"
	fi
	rm -rf "$probe"
	_DOT_NATIVE_SYMLINKS_OK=1
}

# Resolve a path from a git worktree to the equivalent path in the main repo.
# Prevents symlinks from pointing into worktrees that may be deleted later.
_resolve_to_main_worktree() {
	local abs_path
	abs_path=$(realpath "$1" 2>/dev/null || echo "$1")

	local dir="$(dirname "$abs_path")"
	local git_toplevel git_common_dir main_root

	git_toplevel=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || { echo "$abs_path"; return; }
	git_common_dir=$(git -C "$dir" rev-parse --git-common-dir 2>/dev/null) || { echo "$abs_path"; return; }

	# Make git-common-dir absolute
	if [[ "$git_common_dir" != /* ]]; then
		git_common_dir=$(cd "$git_toplevel" && realpath "$git_common_dir")
	fi
	main_root=$(dirname "$git_common_dir")

	# If toplevel differs from main root, we're in a worktree — rewrite the path
	if [ "$git_toplevel" != "$main_root" ]; then
		local relative="${abs_path#"$git_toplevel"}"
		debug "Remapped worktree path to main repo: ${main_root}${relative}"
		echo "${main_root}${relative}"
	else
		echo "$abs_path"
	fi
}

link_file() {
	local source="$1"
	local target="$2"
	local type="file" # Default to file
	if [ -d "$source" ]; then
		type="directory"
	fi

	require_native_symlinks

	# Check if target is a symlink first (including broken symlinks)
	if [ -L "$target" ]; then
		local link_dest
		link_dest=$(readlink "$target")

		# Resolve to absolute paths for comparison
		local resolved_source="$source"
		local resolved_link="$link_dest"

		# Resolve source path
		if command -v realpath >/dev/null 2>&1; then
			resolved_source=$(realpath "$source" 2>/dev/null || echo "$source")
		fi

		# Resolve symlink destination path
		if [[ "$link_dest" = /* ]]; then
			# Absolute path - try to resolve it
			if command -v realpath >/dev/null 2>&1; then
				# Try realpath first (works if file exists)
				resolved_link=$(realpath "$link_dest" 2>/dev/null || true)
				if [ -z "$resolved_link" ]; then
					# If realpath fails, use Python to resolve the path
					resolved_link=$(python3 -c "import os.path; print(os.path.abspath('$link_dest'))" 2>/dev/null || echo "$link_dest")
				fi
			else
				resolved_link="$link_dest"
			fi
		else
			# Relative path - make it absolute relative to target directory
			local full_path="$(dirname "$target")/$link_dest"
			if command -v realpath >/dev/null 2>&1; then
				# `|| true` matters: realpath exits non-zero on a DANGLING link,
				# and under `set -e` a failing substitution in an assignment
				# aborts the caller mid-run (a stale relative symlink in
				# ~/.codex/skills silently killed skills/setup.sh this way).
				# The python fallback below is what handles the empty result.
				resolved_link=$(realpath "$full_path" 2>/dev/null || true)
				if [ -z "$resolved_link" ]; then
					resolved_link=$(python3 -c "import os.path; print(os.path.abspath('$full_path'))" 2>/dev/null || echo "$full_path")
				fi
			else
				resolved_link="$full_path"
			fi
		fi

		if [ "$resolved_link" = "$resolved_source" ]; then
			debug "Symlink already in place: $target → $link_dest"
			return
		fi

		# Symlink points elsewhere - prompt or auto-resolve
		if [ "${DOT_SYMLINK_MODE:-interactive}" != "interactive" ]; then
			choice="${DOT_SYMLINK_MODE:0:1}"
		else
			user "Symlink '$target' points to '$link_dest'. [O]verride/[B]ackup/[S]kip?"
			read -r choice
		fi
		case "$choice" in
		[Oo])
			rm -f "$target" && ln -s "$source" "$target"
			info "Overridden."
			;;
		[Bb])
			DATE_SUFFIX=$(date +%Y%m%d-%H%M%S) # to the second: a same-day rerun must not land on the earlier backup
			mv "$target" "${target}_${DATE_SUFFIX}.bak" && ln -s "$source" "$target"
			info "Backed up and linked."
			;;
		*)
			info "Skipped."
			;;
		esac
		return
	fi

	# Check if target exists as a regular file/directory
	if [ -e "$target" ]; then
		# Check if source and target are the same. NOT a theoretical case: ~/.agents
		# is a symlink to configs/agents, so agents/setup.sh links that dir's
		# .skill-lock.json onto itself — and the Override branch below would
		# `rm -rf` the real file and leave a self-referential symlink.
		#
		# No `-m`: macOS ships BSD realpath (/bin/realpath), which rejects it, so
		# both lookups fell through to the raw unresolved strings, never matched,
		# and the guard silently never fired on macOS. Both paths exist here
		# (we're inside `[ -e "$target" ]`), so plain realpath is enough.
		local resolved_source="$source"
		local resolved_target="$target"
		if command -v realpath >/dev/null 2>&1; then
			resolved_source=$(realpath "$source" 2>/dev/null || echo "$source")
			resolved_target=$(realpath "$target" 2>/dev/null || echo "$target")
		fi

		if [[ "$resolved_source" == "$resolved_target" ]]; then
			debug "Source and target are the same. Skipping: $target"
			return
		fi

		# Regular file/directory exists - prompt or auto-resolve
		if [ "${DOT_SYMLINK_MODE:-interactive}" != "interactive" ]; then
			choice="${DOT_SYMLINK_MODE:0:1}"
		else
			user "The $type '$target' already exists. [O]verride/[B]ackup/[S]kip?"
			read -r choice
		fi
		case "$choice" in
		[Oo])
			rm -rf "$target" && ln -s "$source" "$target"
			info "Overridden."
			;;
		[Bb])
			DATE_SUFFIX=$(date +%Y%m%d-%H%M%S) # to the second: a same-day rerun must not land on the earlier backup
			mv "$target" "${target}_${DATE_SUFFIX}.bak" && ln -s "$source" "$target"
			info "Backed up and linked."
			;;
		*)
			info "Skipped."
			;;
		esac
	else
		ln -s "$source" "$target"
		success "Created new Symlink $source -> $target."
	fi
}
