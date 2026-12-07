#!/bin/bash
# SessionStart (personal): point the agent at the notes vault as a running log of what we do.
# Skipped inside the vault itself — its own AGENTS.md runs the daily-note flow there.
# Portable (macOS, Linux, Git Bash): no stat; daily notes sort by their YYYY-MM-DD filename.
cwd=$(jq -r '.cwd // empty' 2>/dev/null)
vault="$HOME/dev/notes"
[ -d "$vault" ] || exit 0
case "$cwd" in */dev/notes|*/dev/notes/*) exit 0 ;; esac
projects=$(grep '^## ' "$vault/14 - MOCs/Projects.md" 2>/dev/null | sed 's/^## /- /' | head -15)
recent=$(ls "$vault/03 - Daily Notes" 2>/dev/null | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}' | sort -r | head -8 | sed 's/\.md$//; s/^/- /')
ctx="Notes vault ~/dev/notes is the running log. Before asking Jordan for context or history, check 14 - MOCs/Projects.md and rg -i the topic across the vault.
Log what we do: when a session does real work (setup, fixes, decisions, research), keep a daily note at ~/dev/notes/03 - Daily Notes/YYYY-MM-DD <topic>.md, following ~/dev/notes/AGENTS.md (template, closed tag list, commit locally, never push). Update the note as the session goes, recording what changed, why, and the next step. For a multi-session thread, also update its Status and Resume from entry in 14 - MOCs/Projects.md.
Projects.md threads:
${projects:-- (none)}
Recent daily notes:
${recent:-- (none)}"
jq -n --arg c "$ctx" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}}'
