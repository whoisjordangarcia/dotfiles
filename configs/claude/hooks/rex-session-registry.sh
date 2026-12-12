#!/bin/bash
# SessionStart: record which Rex tab runs this Claude session in $REXINBOX_HOME/sessions/<id>.json, so
# rexinbox can jump to it while it runs and `claude --resume` it after the tab closes. Schema and merge
# rule: configs/rexinbox/README.md.
[ -n "${REX_BLOCK:-}" ] || exit 0
command -v jq >/dev/null || exit 0
input=$(cat)
sid=$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null)
[ -n "$sid" ] || exit 0
cwd=$(jq -r '.cwd // empty' <<<"$input")
source=$(jq -r '.source // empty' <<<"$input")

who=$(rex whoami --json 2>/dev/null | jq -c '{session_id, window_id}' 2>/dev/null) || who='{}'
[ -n "$who" ] || who='{}'
rex_session=$(jq -r '.session_id // empty' <<<"$who")
rex_window=$(jq -r '.window_id // empty' <<<"$who")
label=""
if [ -n "$rex_session" ] && [ -n "$rex_window" ]; then
	label=$(rex window ls -s "$rex_session" --json 2>/dev/null |
		jq -r --arg w "$rex_window" '.windows[]? | select(.window_id == $w) | .label' 2>/dev/null)
fi
branch=$(git -C "$cwd" branch --show-current 2>/dev/null)
ticket=$(printf '%s\n%s\n%s\n' "$branch" "$label" "$cwd" | tr '[:lower:]' '[:upper:]' |
	grep -oE '[A-Z][A-Z0-9]+-[0-9]+' | head -1)
orch=""
[ -z "${REX_MAIN_RUN:-}" ] || orch=$(basename "$REX_MAIN_RUN")

dir="${REXINBOX_HOME:-$HOME/.rex-main}/sessions"
mkdir -p "$dir"
file="$dir/$sid.json"
old='{}'
[ -s "$file" ] && old=$(jq -c . "$file" 2>/dev/null || echo '{}')

new=$(jq -cn --arg sid "$sid" --arg cwd "$cwd" --arg branch "$branch" --arg rs "$rex_session" \
	--arg rw "$rex_window" --arg rb "$REX_BLOCK" --arg label "$label" --arg ticket "$ticket" --arg orch "$orch" '
	def n: if . == "" then null else . end;
	{claude_session_id: $sid, cwd: ($cwd|n), branch: ($branch|n), rex_session: ($rs|n), rex_window: ($rw|n),
	 rex_block: $rb, label: ($label|n), ticket: ($ticket|n), orch: ($orch|n),
	 started_at: (now | strftime("%Y-%m-%dT%H:%M:%SZ")), last_state: null, closed_at: null}')

# Set fields win, except that a resumed session lives in a new tab: it takes the new Rex location and is
# no longer closed.
tmp=$(mktemp "$dir/.$sid.XXXXXX") || exit 0
if jq -n --argjson old "$old" --argjson new "$new" --arg src "$source" '
	($new + ($old | with_entries(select(.value != null))))
	| if $src == "resume" then . + ($new | {rex_session, rex_window, rex_block}) + {closed_at: null} else . end
	' >"$tmp"; then
	mv -f "$tmp" "$file"
else
	rm -f "$tmp"
fi
exit 0
