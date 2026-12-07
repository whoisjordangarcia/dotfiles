#!/bin/bash
# SessionStart: in the Nest repo (or a worktree of it), point the agent at the notes vault's #work notes.
cwd=$(jq -r '.cwd // empty' 2>/dev/null)
case "$cwd" in */projects/nest|*/projects/nest/*) ;; *) exit 0 ;; esac
vault="$HOME/dev/notes"
[ -d "$vault" ] || exit 0
notes=$(cd "$vault" && rg -l --glob '*.md' --glob '!CLAUDE.md' --glob '!AGENTS.md' --glob '!README.md' '#work' . 2>/dev/null \
  | while IFS= read -r f; do printf '%s\t%s\n' "$(stat -f %m "$f")" "${f#./}"; done | sort -rn | head -20 | cut -f2- | sed 's/^/- /')
ctx="Notes vault ~/dev/notes is a search source for this Nest session: before asking Jordan for project context or history, rg -i the topic (ticket id, feature, person) across ~/dev/notes and read 14 - MOCs/Projects.md for active threads. Most recent #work notes:
${notes:-- (none tagged #work yet)}"
jq -n --arg c "$ctx" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}}'
