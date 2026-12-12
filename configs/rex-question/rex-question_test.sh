#!/usr/bin/env bash
# Tests for rex-question: parsing inbox lines (fixtures are real lines), sidecar overrides, the session filter and
# answer delivery. A stub `rex` records what would be sent; no Rex server needed.
set -uo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
RQ="$HERE/rex-question"
PASS=0
FAIL=0
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

check() {
	if [ "$2" = "$3" ]; then
		printf '✓ %s\n' "$1"
		PASS=$((PASS + 1))
	else
		printf '✗ %s\n  expected: %q\n  actual:   %q\n' "$1" "$2" "$3"
		FAIL=$((FAIL + 1))
	fi
}

command -v python3 >/dev/null || { echo "python3 missing: skipped"; exit 77; }
export PYTHONIOENCODING=utf-8 REX_MAIN_DIR="$T/home"
mkdir -p "$T/home/questions" "$T/bin"

cat >"$T/home/inbox.md" <<'EOF'
- [x] open-sessions-1 · in-review · #101 ABC-187 is approved, green, sequester-approved: merge it? (recommend yes) → merged by Jordan 10:31
- [ ] open-sessions-3 · in-review · ABC-120 Show widget metrics as a table (PR #210) — Acceptance criterion 6 is unclear and isn't built. Waiting on Sam: I asked in a comment on ABC-120. Nothing for you unless you want to answer instead. Options once she replies: (a) build it in #210 (code change, then push), or (b) drop the criterion and record it as out of scope. UPDATE: does not hold the #210 merge; if Sam says it is needed, it becomes a follow-up ticket.
- [ ] 3d-blender-2 · no-ticket · No ticket · Demo website — which design goes forward: site E (current: photo collage + dashboard cards) or site F (minimal style)? Drafts in ~/projects/demo-site/. Answer E or F.
- [ ] dated-1 · in-progress · ABC-300 Dated item (PR #300) — Ship it? (a) yes (b) no · @2026-12-10T11:30
- [ ] no-ticket-1 · no-ticket · No ticket · rex-claude-refresh skill (restarts Claude sessions across Rex tabs; ~/dev/dotfiles, untracked, tests 15/15) — commit it as `feat(skills): rex-claude-refresh`, staging only that directory? yes / no.
- [ ] open-sessions-16 · acceptance-testing-on-stg · ABC-127 List export: let settings add extra fields (PR #214, merged) — You reported on stg that the extra export columns come out empty. Pick any: (1) no fix PR, mark the investigation done (recommended); (2) post one Linear comment on ABC-127 with the finding (field names and counts only); (3) file a Backlog ticket to make the seed write the missing answers; (4) open a fix PR against stg. Detail: runs/open-sessions/workers/abc-127-export.md
- [ ] in-progress-1 · in-progress · ABC-177 Wallet pass (no PR yet) — Which release train should this PR go to? Everything else is green. Options: (a) rebase onto release/2.58.0 and PR to 2.58.0 — recommended, new work rides the newest train; (b) rebase onto the current release/2.57.0 and PR to 2.57.0. Either way the worker force-pushes its own branch (no PR is open).
- [ ] in-progress-2 · in-progress · ABC-177 Wallet pass (no PR yet) — Behaviour change to OK: scanning a pass no longer jumps straight to the record. Options: (a) keep it as built; (b) go straight to the record and put Replace card on the record page instead; (c) something else (say what).
- [ ] no-ticket-4 · no-ticket · No ticket · Demo Studio → a hosted tool (you asked to drop the custom studio) — (A) keep the screen-capture part and move rendering to the hosted tool, or (B) remove the studio entirely? And tag jordan/demo-studio before removing anything (yes/no)? Nothing is removed yet.
- [ ] acceptance-testing-on-tst-2 · acceptance-testing-on-tst · ABC-172 Save an event as a named custom event (PRs #163 and #146) — tested on tst today. Options: (a) post the drafted comment on ABC-172; (b) post it and also move ABC-172 to the next status (say which); (c) don't post.
- [ ] 3d-blender-4 · no-ticket · No ticket · app e2e tests — file Backlog tickets for two mock bugs found while building Demo Studio? (a) app e2e mocks lack a __typename, causing a refetch loop; (b) plan.spec's mock renders an empty page but the spec still passes. Answer 'both', a, b, or 'none'.
EOF
cp "$T/home/inbox.md" "$T/inbox.orig"

# q ID EXPR: a python expression over `i`, the parsed item with that id (or None).
q() { "$RQ" list --all --json | python3 -c "import json,sys; i=next((x for x in json.load(sys.stdin) if x['id']=='$1'),None); print($2)"; }

# --- parsing -------------------------------------------------------------------
check "ticked lines are not listed" "None" "$(q open-sessions-1 i)"
check "ticket from the header" "ABC-120" "$(q open-sessions-3 "i['ticket']")"
check "title without the PR" "Show widget metrics as a table" "$(q open-sessions-3 "i['title']")"
check "PR number" "210" "$(q open-sessions-3 "i['pr']")"
check "options split, trailing 'or' dropped" "a|build it in #210 (code change, then push)" "$(q open-sessions-3 "i['options'][0]['key']+'|'+i['options'][0]['text']")"
check "last option stops at its sentence" "drop the criterion and record it as out of scope" "$(q open-sessions-3 "i['options'][1]['text']")"
check "the rest becomes the note" "UPDATE: does not hold the #210 merge; if Sam says it is needed, it becomes a follow-up ticket." "$(q open-sessions-3 "i['note']")"
check "'Options once she replies:' leaves the ask" "Nothing for you unless you want to answer instead." "$(q open-sessions-3 "i['ask'][-50:]")"
check "no options, nothing recommended" "False" "$(q open-sessions-3 "any(o['recommended'] for o in i['options'])")"
check "'No ticket ·' header: no ticket" "|Demo website" "$(q 3d-blender-2 "i['ticket']+'|'+i['title']")"
check "'Answer E or F.' becomes two options" "e:E f:F" "$(q 3d-blender-2 "' '.join(o['key']+':'+o['text'] for o in i['options'])")"
check "trailing 'yes / no.' becomes yes/no" "yes no" "$(q no-ticket-1 "' '.join(o['text'] for o in i['options'])")"
check "numbered options" "1 2 3 4" "$(q open-sessions-16 "' '.join(o['key'] for o in i['options'])")"
check "'(recommended)' marks that option" "True False" "$(q open-sessions-16 "' '.join(str(o['recommended']) for o in i['options'][:2])")"
check "PR with a suffix" "214" "$(q open-sessions-16 "i['pr']")"
check "trailing 'Detail:' is a note" "Detail: runs/open-sessions/workers/abc-127-export.md" "$(q open-sessions-16 "i['note']")"
check "'— recommended' marks option a" "True False" "$(q in-progress-1 "' '.join(str(o['recommended']) for o in i['options'])")"
check "'Either way' sentence is a note" "Either way the worker force-pushes its own branch (no PR is open)." "$(q in-progress-1 "i['note']")"
check "'(no PR yet)' stays in the title" "Wallet pass (no PR yet)" "$(q in-progress-1 "i['title']")"
check "trailing period dropped" "something else (say what)" "$(q in-progress-2 "i['options'][2]['text']")"
check "uppercase (A)/(B) keys lowered" "a b" "$(q no-ticket-4 "' '.join(o['key'] for o in i['options'])")"
check "two PRs" "163, 146" "$(q acceptance-testing-on-tst-2 "i['pr']")"
check "every open line is listed" "10" "$("$RQ" list --all --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')"

check "'Pick any' is multi-select" "True" "$(q open-sessions-16 "i['multi']")"
check "'both' … 'none' is multi-select" "True" "$(q 3d-blender-4 "i['multi']")"
check "a plain choice is single" "False False" "$(q in-progress-1 "i['multi']") $(q no-ticket-4 "i['multi']")"

# --- trailing date ---------------------------------------------------------------
check "the ' · @date' suffix is hidden from the ask and options" "Ship it?|no" "$(q dated-1 "i['ask']+'|'+i['options'][1]['text']")"
check "the date is kept on the item" "2026-12-10T11:30" "$(q dated-1 "i['date']")"
check "a line without a date has none" "" "$(q open-sessions-3 "i['date']")"
check "the date stays in the file" "1" "$(grep -c 'dated-1 .* · @2026-12-10T11:30$' "$T/home/inbox.md")"

# --- sidecar -------------------------------------------------------------------
cat >"$T/home/questions/in-progress-2.json" <<'EOF'
{"ticket": "ABC-177", "title": "Wallet pass check-in", "pr": "#301", "ask": "Keep the new card-found screen?",
 "options": ["keep it as built", {"key": "b", "text": "go straight to the record"}], "recommended": "b"}
EOF
check "sidecar title, pr, ask" "Wallet pass check-in|301|Keep the new card-found screen?" "$(q in-progress-2 "i['title']+'|'+i['pr']+'|'+i['ask']")"
check "sidecar options replace the parsed ones" "a:keep it as built:False b:go straight to the record:True" \
	"$(q in-progress-2 "' '.join(o['key']+':'+o['text']+':'+str(o['recommended']) for o in i['options'])")"
check "no multiSelect key: single" "False" "$(q in-progress-2 "i['multi']")"
echo '{"multiSelect": true}' >"$T/home/questions/acceptance-testing-on-tst-2.json"
check "sidecar multiSelect: true, prose options kept" "True 3" "$(q acceptance-testing-on-tst-2 "i['multi'], len(i['options'])" | tr -d '(),')"
echo '{"multiSelect": false}' >"$T/home/questions/open-sessions-16.json"
check "sidecar multiSelect: false beats the prose" "False" "$(q open-sessions-16 "i['multi']")"
rm "$T/home/questions/open-sessions-16.json"
echo '{not json' >"$T/home/questions/in-progress-1.json"
check "a broken sidecar falls back to the prose" "2" "$(q in-progress-1 "len(i['options'])")"

# --- session filter + delivery (stub rex) --------------------------------------
cat >"$T/bin/rex" <<'EOF'
#!/bin/sh
echo "$*" >>"$REX_LOG"
case "$*" in
"ls --json") echo '{"sessions":[{"session_id":"session:gone","label":"In Progress"},{"session_id":"session:ip","label":"In Progress"},{"session_id":"session:nt","label":"No ticket"},{"session_id":"session:stg","label":"Acceptance Testing on STG"}]}' ;;
"whoami --json") echo '{"session_id":"session:ip"}' ;;
"window ls -s session:ip --json") cat <<'J'
{"windows":[
 {"label":"main-thread","focused_block_id":"block:main","layers":[{"blocks":[{"block_id":"block:pane"},{"block_id":"block:main"}]}]},
 {"label":"ABC-177 wallet pass","focused_block_id":"block:w","layers":[{"blocks":[{"block_id":"block:w"}]}]},
 {"label":"◆ orchestrator","focused_block_id":"block:orch","layers":[{"blocks":[{"block_id":"block:orch"}]}]}]}
J
;;
"window ls -s session:stg --json") echo '{"windows":[{"label":"◆ orchestrator","layers":[{"blocks":[{"block_id":"block:stgorch"}]}]}]}' ;;
"window ls -s session:nt --json") echo '{"windows":[{"label":"main-thread","layers":[{"blocks":[{"block_id":"block:ntmain"}]}]}]}' ;;
send\ *) [ -n "${REX_FAIL_SEND:-}" ] && exit 1 ;;
esac
exit 0
EOF
chmod +x "$T/bin/rex"
export PATH="$T/bin:$PATH" REX_LOG="$T/rex.log" REX_BLOCK="block:pane"
: >"$REX_LOG"

check "this session's items only" "dated-1 in-progress-1 in-progress-2" \
	"$("$RQ" list --json | python3 -c 'import json,sys; print(" ".join(i["id"] for i in json.load(sys.stdin)))')"
check "--session by label" "3d-blender-2 no-ticket-1 no-ticket-4 3d-blender-4" \
	"$("$RQ" list --json --session 'No ticket' | python3 -c 'import json,sys; print(" ".join(i["id"] for i in json.load(sys.stdin)))')"

: >"$REX_LOG"
out=$("$RQ" answer in-progress-2 --dry-run 1)
check "dry run names the target" "would send to block:orch: resolved in-progress-2: (a) keep it as built; echo to block:main" "$out"
check "of two same-named sessions, the pane's own wins" "0" "$(grep -c 'window ls -s session:gone' "$REX_LOG")"
check "dry run sends nothing" "" "$(grep '^send' "$REX_LOG")"
check "dry run leaves the inbox alone" "" "$(diff "$T/inbox.orig" "$T/home/inbox.md")"

: >"$REX_LOG"
out=$("$RQ" answer in-progress-2 b)
check "answer by letter prints the message" "resolved in-progress-2: (b) go straight to the record" "$out"
check "orchestrator gets the message, then Enter" \
	"send -s session:ip -b block:orch resolved in-progress-2: (b) go straight to the record|send-key -s session:ip -b block:orch enter" \
	"$(grep '^send' "$REX_LOG" | sed -n 1,2p | paste -sd'|' -)"
check "main-thread (not this pane) gets the echo" \
	"send -s session:ip -b block:main [rex-question] resolved in-progress-2: (b) go straight to the record (sent to ◆ orchestrator, inbox line ticked; nothing to relay)" \
	"$(grep '^send' "$REX_LOG" | sed -n 3p)"
check "the line is ticked" "1" "$(grep -c '^- \[x\] in-progress-2 · ' "$T/home/inbox.md")"
check "answering deletes the item's sidecar" "no" "$([ -e "$T/home/questions/in-progress-2.json" ] && echo yes || echo no)"
check "nothing else changed" "1" "$(diff "$T/inbox.orig" "$T/home/inbox.md" | grep -c '^>')"
check "a ticked item is no longer answerable" "1" "$("$RQ" answer in-progress-2 a 2>/dev/null; echo $?)"

: >"$REX_LOG"
"$RQ" answer in-progress-1 --main block:other "hold until Friday" >/dev/null
check "free text is sent as is; --main overrides the echo target" \
	"send -s session:ip -b block:orch resolved in-progress-1: hold until Friday|send -s session:ip -b block:other [rex-question] resolved in-progress-1: hold until Friday (sent to ◆ orchestrator, inbox line ticked; nothing to relay)" \
	"$(grep '^send ' "$REX_LOG" | paste -sd'|' -)"

check "multi: letters sent in option order" "resolved open-sessions-16: (1,3) no fix PR, mark the investigation done (recommended); file a Backlog ticket to make the seed write the missing answers" \
	"$("$RQ" answer open-sessions-16 --dry-run "3, 1" | sed 's/^would send to [^ ]* //; s/; echo to.*//')"
check "multi: one pick is a plain answer" "resolved open-sessions-16: (2) post one Linear comment on ABC-127 with the finding (field names and counts only)" \
	"$("$RQ" answer open-sessions-16 --dry-run 2 | sed 's/^would send to [^ ]* //; s/; echo to.*//')"
check "multi: an unknown letter makes it free text" "resolved open-sessions-16: 1,9" \
	"$("$RQ" answer open-sessions-16 --dry-run 1,9 | sed 's/^would send to [^ ]* //; s/; echo to.*//')"
echo '{"multiSelect": false}' >"$T/home/questions/open-sessions-16.json"
check "single: '1,3' is free text" "resolved open-sessions-16: 1,3" \
	"$("$RQ" answer open-sessions-16 --dry-run 1,3 | sed 's/^would send to [^ ]* //; s/; echo to.*//')"

rm "$T/home/questions/open-sessions-16.json"

cp "$T/home/inbox.md" "$T/inbox.before"
err=$("$RQ" answer 3d-blender-2 e 2>&1)
check "no orchestrator in the owner's session: refused" "no '◆ orchestrator' tab for owner 'no-ticket' (no Rex session slugs to it)" "$err"
err=$("$RQ" answer acceptance-testing-on-tst-2 a 2>&1)
check "owner with no Rex session: refused" "no '◆ orchestrator' tab for owner 'acceptance-testing-on-tst' (no Rex session slugs to it)" "$err"
REX_FAIL_SEND=1 "$RQ" answer open-sessions-3 a >/dev/null 2>&1
check "a failed send leaves the line open" "" "$(diff "$T/inbox.before" "$T/home/inbox.md")"

echo
if [ "$FAIL" -eq 0 ]; then
	echo "All $PASS tests passed"
else
	echo "$FAIL of $((PASS + FAIL)) tests failed"
	exit 1
fi
