#!/bin/bash
#
# Single source of truth for the Linux server (LXC) component list.
# Sourced by linux_server_installation.sh and bin/dot's module-selection menu.

component_installation=(
	apps/server
	git
	zsh
	vim-starter
	tmux
	rex
	zmx/linux
	starship
	fastfetch
	claude
	agents
)

# The rex-main-thread orchestrator stack (inbox TUI, question picker) is work-only, like its skill.
if [[ "${WORK_ENV:-}" == "1" ]]; then component_installation+=(rexinbox rex-question); fi
