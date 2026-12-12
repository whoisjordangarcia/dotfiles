#!/bin/bash
#
# Single source of truth for the Arch Linux component list.
# Sourced by linux_arch_installation.sh and bin/dot's module-selection menu.

component_installation=(
	apps/arch
	# code
	git
	notes
	node
	lazygit/linux
	# essentials
	zsh
	vim
	tmux
	rex
	zmx/linux
	bat/linux
	ghostty/linux
	fonts/linux
	starship
	# symlinks custom overrides on top of HyDE
	hypr/linux
	theming/linux
	rofi/linux
	btop/linux
	gh/linux
	brave/linux
	fastfetch
	ssh
	codex
	pi
	opencode
	claude
	agents
	dolphin/linux
	vpn/linux
	ufw/linux
	# T2 MacBook Touch Bar (tiny-dfr drop-in; no-ops on non-T2 hardware)
	touchbar/arch
)

# The rex-main-thread orchestrator stack (inbox TUI, question picker) is work-only, like its skill.
if [[ "${WORK_ENV:-}" == "1" ]]; then component_installation+=(rexinbox rex-question); fi
