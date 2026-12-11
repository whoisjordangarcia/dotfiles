#!/bin/bash
#
# Single source of truth for the Windows (Git Bash) component list.
# Sourced by windows_installation.sh and bin/dot (module selection menu) -
# edit here, never in the installer.
#
# Side-effect-free: it only defines component_installation. Add a component here
# in the same change that adds its script/<component>/setup.sh (windows_test.sh
# enforces it), and put it in a group in configs/windows/groups.json so
# bootstrap.ps1 offers it. Design: docs/windows-native.md

component_installation=(
	python/windows
	git
	ssh
	gh/windows
	lazygit/windows
	powershell
	node/windows
	claude
	agents
	codex
	opencode
	rex
	skills
)
