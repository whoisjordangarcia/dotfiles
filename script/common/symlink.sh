#!/usr/bin/env bash
# Use a private var — this file is sourced by setup scripts, and reusing
# SCRIPT_DIR here would clobber the caller's SCRIPT_DIR.
_SYMLINK_LIB_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

source "$_SYMLINK_LIB_DIR/log.sh"

# Git Bash / Cygwin: make `ln -s` create real NTFS symlinks or fail loudly, never silently copy the file
# (which would break "edit the repo and the live config changes").
# Done here, not in the installer, so `dot run`, `dot -m` and a directly-run setup.sh get it too.
case "$OSTYPE" in
msys* | cygwin*) export MSYS=winsymlinks:nativestrict CYGWIN=winsymlinks:nativestrict ;;
esac

# True on Git Bash / Cygwin, where links need an elevated shell or Developer Mode (see require_native_symlinks).
_dot_windows_links() {
	case "$OSTYPE" in
	msys* | cygwin*) return 0 ;;
	*) return 1 ;;
	esac
}

# Windows only: stop before anything is moved or deleted if `ln -s` cannot make a link. Without this, link_file's
# Backup/Override branches and the setup scripts' `rm` would remove the existing config and only then fail to link.
#
# Two ways to be allowed to link:
#   - an elevated shell (Run as administrator): its links are always followed;
#   - Developer Mode, which lets a normal user link. Turned on here through script/windows/enable-developer-mode.ps1
#     (one UAC prompt) when it is off.
# Caveat: an earlier session saw Claude Code report EUNKNOWN on a non-elevated ~/.claude/settings.json link (Windows'
# "untrusted" link, ERROR_UNTRUSTED_MOUNT_POINT). Re-tested 2026-12-11 on build 26200: non-elevated file and directory
# links into the repo were followed by Node fs.statSync, PowerShell and cmd. If a linked config stops loading, re-run
# the module from an admin shell: link_file recreates Windows links on every run, replacing it with a trusted one.
require_native_symlinks() {
	_dot_windows_links || return 0
	[[ "${_DOT_NATIVE_SYMLINKS_OK:-}" == "1" ]] && return 0
	if ! _dot_is_elevated && ! _dot_developer_mode; then
		info "Not elevated and Developer Mode is off: asking Windows to turn Developer Mode on (UAC prompt)"
		_dot_enable_developer_mode ||
			fail "Symlinks need Developer Mode (Settings > System > For developers) or an elevated terminal (Run as administrator). Turn one on and run this again"
	fi
	_can_symlink || fail "Cannot create symlinks from this shell"
	_DOT_NATIVE_SYMLINKS_OK=1
}

# `net session` succeeds only with an administrator token. Tests stand in a fake `net` on PATH.
_dot_is_elevated() {
	net session >/dev/null 2>&1
}

# Developer Mode = AppModelUnlock\AllowDevelopmentWithoutDevLicense is 1 (what the Settings toggle writes).
# MSYS2_ARG_CONV_EXCL stops Git Bash rewriting /v into a path. Tests stand in a fake `reg` on PATH.
_dot_developer_mode() {
	MSYS2_ARG_CONV_EXCL='*' reg query 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' \
		/v AllowDevelopmentWithoutDevLicense 2>/dev/null | grep -q '0x1'
}

# Exit 0 once Developer Mode is on (the script re-runs itself elevated). Tests stand in a fake `powershell.exe`.
_dot_enable_developer_mode() {
	powershell.exe -NoProfile -ExecutionPolicy Bypass -File \
		"$(cygpath -w "$_SYMLINK_LIB_DIR/../windows/enable-developer-mode.ps1")" >/dev/null 2>&1
}

_can_symlink() {
	local probe ok=0
	probe=$(mktemp -d)
	touch "$probe/target"
	ln -s "$probe/target" "$probe/link" 2>/dev/null || ok=1
	rm -rf "$probe"
	return "$ok"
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
			if _dot_windows_links; then
				# Git Bash cannot tell a trusted link from an untrusted one, so recreate it: from an admin shell this
				# upgrades a Developer Mode link to a trusted one. Cheap either way.
				rm -f "$target" && ln -s "$source" "$target"
				debug "Symlink recreated: $target → $source"
			else
				debug "Symlink already in place: $target → $link_dest"
			fi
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
