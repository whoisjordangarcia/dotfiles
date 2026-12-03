#!/bin/bash
# Usage: kill_stale_configs.sh <config-pid>
#
# SketchyBar never kills the previous config on --reload: SbarLua exits only when
# SketchyBar messages its event ports, so a config still starting up when the next
# reload lands (helpers' make, scale.lua's queries) misses that and idles forever.
# The starting config kills every sibling started before it. Only older ones, so
# two overlapping starts can't kill each other; equal start seconds tie-break on pid.

me=$1
parent=$(ps -o ppid= -p "$me" | tr -d ' ')
[ -n "$parent" ] || exit 0

started() {
	local s
	s=$(ps -o lstart= -p "$1") || return 1
	# lstart pads with trailing spaces, which date warns about.
	date -j -f '%a %b %d %T %Y' "${s%"${s##*[! ]}"}" +%s 2>/dev/null
}

mine=$(started "$me") || exit 0

# Matching on the parent skips sbar.exec's forked children, which are also `lua …sketchybarrc`.
ps -axo pid=,ppid=,command= | while read -r pid ppid cmd; do
	[ "$ppid" = "$parent" ] && [ "$pid" != "$me" ] || continue
	case $cmd in *lua*sketchybarrc*) ;; *) continue ;; esac
	theirs=$(started "$pid") || continue
	if [ "$theirs" -lt "$mine" ] || { [ "$theirs" = "$mine" ] && [ "$pid" -lt "$me" ]; }; then
		kill "$pid" 2>/dev/null
	fi
done
