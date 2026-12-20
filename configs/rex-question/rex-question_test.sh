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

# Checks are queued and reported in order by report() at the end, so every `qc` check (below) can be evaluated by
# one python3 run instead of one per check.
CN=() CE=() CA=() CS=() QI=() QX=()
check() { CN+=("$1"); CE+=("$2"); CA+=("$3"); CS+=(""); QI+=(""); QX+=(""); }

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

# The tool is the slow part, so `list --json` runs once per inbox state, not once per check.
# qc NAME EXPECTED ID EXPR queues a check whose actual value is str(EXPR), a python expression over `i` (the parsed
# item with that id, or None), `I` (items by id) and `L` (the whole list) as the next qrun saw them.
# qrun [ARGS...] saves "$RQ list ARGS --json" for the qc checks queued since the last qrun. It runs in the background
# on a copy of the inbox dir as it is now (later steps change the sidecars), and report() waits for it.
SNAP=0 QPIDS=()
qc() { CN+=("$1"); CE+=("$2"); CA+=(""); CS+=("$T/list.$SNAP.json"); QI+=("$3"); QX+=("$4"); }
qrun() {
	cp -R "$REX_MAIN_DIR" "$T/home.$SNAP"
	REX_MAIN_DIR="$T/home.$SNAP" "$RQ" list "$@" --json >"$T/list.$SNAP.json" &
	QPIDS+=("$!")
	SNAP=$((SNAP + 1))
}

report() {
	local k v actual
	local -a args=() vals=()
	for k in "${QPIDS[@]}"; do wait "$k" || { echo "rex-question list failed" >&2; FAIL=$((FAIL + 1)); }; done
	for k in "${!CN[@]}"; do [ -n "${CS[$k]}" ] && args+=("${CS[$k]}" "${QI[$k]}" "${QX[$k]}"); done
	if [ "${#args[@]}" -gt 0 ]; then
		while IFS= read -r -d '' v; do vals+=("$v"); done < <(python3 -c '
import json, sys
a, seen = sys.argv[1:], {}
for k in range(0, len(a), 3):
    if a[k] not in seen:
        with open(a[k], encoding="utf-8") as f:
            L = json.load(f)
        seen[a[k]] = (L, {x["id"]: x for x in L})
    L, I = seen[a[k]]
    i = I.get(a[k + 1])
    try:
        v = str(eval(a[k + 2]))
    except Exception as e:
        v = "error: %r" % e
    sys.stdout.write(v + "\0")
' "${args[@]}")
	fi
	v=0
	for k in "${!CN[@]}"; do
		if [ -n "${CS[$k]}" ]; then
			actual=${vals[$v]-}
			v=$((v + 1))
		else
			actual=${CA[$k]}
		fi
		if [ "${CE[$k]}" = "$actual" ]; then
			printf '✓ %s\n' "${CN[$k]}"
			PASS=$((PASS + 1))
		else
			printf '✗ %s\n  expected: %q\n  actual:   %q\n' "${CN[$k]}" "${CE[$k]}" "$actual"
			FAIL=$((FAIL + 1))
		fi
	done
}

# --- parsing -------------------------------------------------------------------
qc "ticked lines are not listed" "None" open-sessions-1 "i"
qc "ticket from the header" "ABC-120" open-sessions-3 "i['ticket']"
qc "title without the PR" "Show widget metrics as a table" open-sessions-3 "i['title']"
qc "PR number" "210" open-sessions-3 "i['pr']"
qc "options split, trailing 'or' dropped" "a|build it in #210 (code change, then push)" open-sessions-3 "i['options'][0]['key']+'|'+i['options'][0]['text']"
qc "last option stops at its sentence" "drop the criterion and record it as out of scope" open-sessions-3 "i['options'][1]['text']"
qc "the rest becomes the note" "UPDATE: does not hold the #210 merge; if Sam says it is needed, it becomes a follow-up ticket." open-sessions-3 "i['note']"
qc "'Options once she replies:' leaves the ask" "Nothing for you unless you want to answer instead." open-sessions-3 "i['ask'][-50:]"
qc "no options, nothing recommended" "False" open-sessions-3 "any(o['recommended'] for o in i['options'])"
qc "'No ticket ·' header: no ticket" "|Demo website" 3d-blender-2 "i['ticket']+'|'+i['title']"
qc "'Answer E or F.' becomes two options" "e:E f:F" 3d-blender-2 "' '.join(o['key']+':'+o['text'] for o in i['options'])"
qc "trailing 'yes / no.' becomes yes/no" "yes no" no-ticket-1 "' '.join(o['text'] for o in i['options'])"
qc "numbered options" "1 2 3 4" open-sessions-16 "' '.join(o['key'] for o in i['options'])"
qc "'(recommended)' marks that option" "True False" open-sessions-16 "' '.join(str(o['recommended']) for o in i['options'][:2])"
qc "PR with a suffix" "214" open-sessions-16 "i['pr']"
qc "trailing 'Detail:' is a note" "Detail: runs/open-sessions/workers/abc-127-export.md" open-sessions-16 "i['note']"
qc "'— recommended' marks option a" "True False" in-progress-1 "' '.join(str(o['recommended']) for o in i['options'])"
qc "'Either way' sentence is a note" "Either way the worker force-pushes its own branch (no PR is open)." in-progress-1 "i['note']"
qc "'(no PR yet)' stays in the title" "Wallet pass (no PR yet)" in-progress-1 "i['title']"
qc "trailing period dropped" "something else (say what)" in-progress-2 "i['options'][2]['text']"
qc "uppercase (A)/(B) keys lowered" "a b" no-ticket-4 "' '.join(o['key'] for o in i['options'])"
qc "two PRs" "163, 146" acceptance-testing-on-tst-2 "i['pr']"
qc "every open line is listed" "10" - "len(L)"

qc "'Pick any' is multi-select" "True" open-sessions-16 "i['multi']"
qc "'both' … 'none' is multi-select" "True" 3d-blender-4 "i['multi']"
qc "a plain choice is single" "False False" in-progress-1 "str(i['multi']) + ' ' + str(I['no-ticket-4']['multi'])"

# --- trailing date ---------------------------------------------------------------
qc "the ' · @date' suffix is hidden from the ask and options" "Ship it?|no" dated-1 "i['ask']+'|'+i['options'][1]['text']"
qc "the date is kept on the item" "2026-12-10T11:30" dated-1 "i['date']"
qc "a line without a date has none" "" open-sessions-3 "i['date']"
qrun --all
check "the date stays in the file" "1" "$(grep -c 'dated-1 .* · @2026-12-10T11:30$' "$T/home/inbox.md")"

# --- sidecar -------------------------------------------------------------------
cat >"$T/home/questions/in-progress-2.json" <<'EOF'
{"ticket": "ABC-177", "title": "Wallet pass check-in", "pr": "#301", "ask": "Keep the new card-found screen?",
 "options": ["keep it as built", {"key": "b", "text": "go straight to the record"}], "recommended": "b"}
EOF
qc "sidecar title, pr, ask" "Wallet pass check-in|301|Keep the new card-found screen?" in-progress-2 "i['title']+'|'+i['pr']+'|'+i['ask']"
qc "sidecar options replace the parsed ones" "a:keep it as built:False b:go straight to the record:True" \
	in-progress-2 "' '.join(o['key']+':'+o['text']+':'+str(o['recommended']) for o in i['options'])"
qc "no multiSelect key: single" "False" in-progress-2 "i['multi']"
qrun --all
echo '{"multiSelect": true}' >"$T/home/questions/acceptance-testing-on-tst-2.json"
qc "sidecar multiSelect: true, prose options kept" "True 3" acceptance-testing-on-tst-2 "str(i['multi']) + ' ' + str(len(i['options']))"
qrun --all
echo '{"multiSelect": false}' >"$T/home/questions/open-sessions-16.json"
qc "sidecar multiSelect: false beats the prose" "False" open-sessions-16 "i['multi']"
qrun --all
rm "$T/home/questions/open-sessions-16.json"
echo '{not json' >"$T/home/questions/in-progress-1.json"
qc "a broken sidecar falls back to the prose" "2" in-progress-1 "len(i['options'])"
qrun --all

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

qc "this session's items only" "dated-1 in-progress-1 in-progress-2" - "' '.join(x['id'] for x in L)"
qrun
qc "--session by label" "3d-blender-2 no-ticket-1 no-ticket-4 3d-blender-4" - "' '.join(x['id'] for x in L)"
qrun --session 'No ticket'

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

report
echo
if [ "$FAIL" -eq 0 ]; then
	echo "All $PASS tests passed"
else
	echo "$FAIL of $((PASS + FAIL)) tests failed"
	exit 1
fi
