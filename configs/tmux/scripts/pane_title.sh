#!/bin/bash
# Pane border title with gradient effect by command type
# Args: $1=pane_active $2=pane_current_command $3=pane_current_path_basename

active="$1"
cmd="$2"
path="$3"

# Claude Code sets pane_current_command to its version (e.g. "2.1.32")
is_claude() { [[ "$1" == [0-9]* || "$1" == *claude* ]]; }

# Catppuccin Mocha (matches the @thm_* palette in .tmux.conf)
dim='#45475a'; mid='#6c7086'

if [[ "$active" != "1" ]]; then
    label="$cmd"
    is_claude "$cmd" && label="claude"
    [[ "$cmd" == "zsh" ]] && label="$path"
    echo "#[align=left,fg=$mid] $label "
    exit 0
fi

# Active pane: dim → accent → dim rule around an icon + label
title() { # $1=accent $2=label
    echo "#[align=left]#[fg=$dim]━━#[fg=$mid]━━#[fg=$1,bold] $2 #[nobold,fg=$mid]━━#[fg=$dim]━━"
}
if is_claude "$cmd"; then
    title '#cba6f7' '󰚩 claude'
elif [[ "$cmd" == *nvim* ]]; then
    title '#a6e3a1' ' nvim'
elif [[ "$cmd" == *nx* ]]; then
    title '#fab387' '󰬡 nx'
else
    label="$cmd"
    [[ "$cmd" == "zsh" ]] && label="$path"
    title '#89b4fa' "$label"
fi
