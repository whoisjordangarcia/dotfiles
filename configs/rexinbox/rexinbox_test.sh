#!/usr/bin/env bash
# Tests for rexinbox: the SessionStart registry hook's merge rules, the data helper's registry writer,
# ticket matching and the nest-factory stage adapter. No Rex server, Linear or Claude needed.
set -uo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
HOOK="$HERE/../claude/hooks/rex-session-registry.sh"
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

# --- the hook (needs jq; a stub `rex` stands in for the server) ----------------
if command -v jq >/dev/null; then
	mkdir -p "$T/bin"
	cat >"$T/bin/rex" <<'EOF'
#!/bin/sh
case "$1 $2" in
"whoami --json") echo '{"session_id":"session:s1","window_id":"window:w1"}' ;;
"window ls") echo '{"windows":[{"window_id":"window:w1","label":"◆ some label"}]}' ;;
esac
EOF
	chmod +x "$T/bin/rex"
	mkdir -p "$T/repo" && git -C "$T/repo" init -q -b jordan/ABC-12-thing
	hook() { PATH="$T/bin:$PATH" REXINBOX_HOME="$T/home" REX_BLOCK="${BLOCK:-block:b1}" REX_MAIN_RUN="$T/runs/demo" bash "$HOOK"; }
	reg="$T/home/sessions/c1.json"

	echo '{"session_id":"c1","cwd":"'"$T/repo"'","source":"startup"}' | hook
	check "hook writes the session file" "c1|block:b1|demo|ABC-12" \
		"$(jq -r '[.claude_session_id, .rex_block, .orch, .ticket] | join("|")' "$reg")"
	check "hook writes every field" "12" "$(jq 'keys | length' "$reg")"

	jq '.last_state = "half way" | .closed_at = "2026-01-01T00:00:00Z"' "$reg" >"$T/x" && mv "$T/x" "$reg"
	echo '{"session_id":"c1","cwd":"/elsewhere","source":"compact"}' | BLOCK=block:b2 hook
	check "set fields survive a later start" "$T/repo|block:b1|half way|2026-01-01T00:00:00Z" \
		"$(jq -r '[.cwd, .rex_block, .last_state, .closed_at] | join("|")' "$reg")"

	echo '{"session_id":"c1","cwd":"/elsewhere","source":"resume"}' | BLOCK=block:b3 hook
	check "a resume moves the session to its new tab and reopens it" "block:b3|half way|null" \
		"$(jq -r '[.rex_block, .last_state, (.closed_at | tostring)] | join("|")' "$reg")"

	echo '{"session_id":"c2","cwd":"/tmp"}' | PATH="$T/bin:$PATH" REXINBOX_HOME="$T/home" REX_BLOCK= bash "$HOOK"
	check "hook does nothing outside Rex" "no" "$([ -e "$T/home/sessions/c2.json" ] && echo yes || echo no)"
else
	echo "- jq missing: hook cases skipped"
fi

# --- the data helper's pure parts ---------------------------------------------
mkdir -p "$T/wt/.context/runbook" "$T/wt/tmp/review/x"
printf 'brief\n' >"$T/wt/.context/brief.md"
cat >"$T/wt/tmp/review/x/log.md" <<'EOF'
## Round 2 · delta · `a..b` · `jordan/ABC-12-thing`
**Verdict:** not ready — R2-1
## Round 3 · delta · `b..c` · `jordan/ABC-12-thing`
**Verdict:** ready
EOF
touch -t 202601010000 "$T/wt/.context/brief.md"

out=$(REXINBOX_HOME="$T/home2" python3 - "$HERE/rexinbox-data" "$T/wt" <<'EOF'
import importlib.machinery, importlib.util, json, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
print(",".join(m.tickets_in("jordan/nes-7520-histogram PR #5710 · see ABC-9", {"NES"})))
print(",".join(m.tickets_in("window-2 nes-1 ab-12")))
m.write_registry("z", {"claude_session_id": "z", "cwd": "/a", "label": None})
m.write_registry("z", {"cwd": "/b", "label": "tab"})
print(json.dumps({k: m.json.loads((m.REGISTRY / "z.json").read_text())[k] for k in ("cwd", "label")}))
s = m.Sess("x", cwd=sys.argv[2], branch="jordan/ABC-12-thing", skills={"nest-factory:nest-factory"})
print(m.stage_of(s))
print(repr(m.stage_of(m.Sess("y", cwd=sys.argv[2]))))
print(m.tab_name(m.Tab("s", "nes-1-x · PR #2 green", "w", "Window 60ec94a5", [])))
EOF
)
check "tickets: known team keys only" "NES-7520" "$(sed -n 1p <<<"$out")"
check "tickets: any KEY-n without known keys" "WINDOW-2,NES-1,AB-12" "$(sed -n 2p <<<"$out")"
check "registry writer fills unset fields only" '{"cwd": "/a", "label": "tab"}' "$(sed -n 3p <<<"$out")"
check "nest-factory stage: latest review round and verdict" "review R3 ready" "$(sed -n 4p <<<"$out")"
check "no stage without the skill" "''" "$(sed -n 5p <<<"$out")"
check "made-up tab labels are left out" "nes-1-x" "$(sed -n 6p <<<"$out")"

mkdir -p "$T/refuse"
cat >"$T/refuse/rex" <<'EOF'
#!/bin/sh
case "$*" in
"client ls --json") echo '{"clients":[{"client_id":"client:a","info":{"kind":"app"},"session_ids":["session:s1"]}]}' ;;
*session.select*) echo "Error: Rex.app is not accepting actions. Turn on Remote Control in its Settings under General." >&2; exit 1 ;;
esac
EOF
chmod +x "$T/refuse/rex"
out=$(PATH="$T/refuse:$PATH" python3 "$HERE/rexinbox-data" focus session:s1 window:w1)
rc=$?
check "focus: the app's refusal reaches the status line" \
	"1 Rex.app is not accepting actions. Turn on Remote Control in its Settings under General." "$rc $out"

# --- naming and placement: plans, plus apply with a stub rex that logs every call --
mkdir -p "$T/pl/bin" "$T/pl/home/sessions"
printf '{"claude_session_id": "c-s1", "rex_session": "session:S1", "cwd": "/w"}\n' >"$T/pl/home/sessions/c-s1.json"
cat >"$T/pl/bin/rex" <<'EOF'
#!/bin/sh
echo "$*" >>"$REX_LOG"
case "$*" in
"new No ticket --json") echo '{"session_id":"session:nt"}' ;;
"new ▲ Priority --json") echo '{"session_id":"session:pri"}' ;;
"session ls --json") echo '{"sessions":[{"session_id":"session:S0"},{"session_id":"session:pri"}]}' ;;
"window ls -s session:nt --json") echo '{"windows":[{"window_id":"w:ph","layers":[{"blocks":[{"block_id":"b:ph"}]}]}]}' ;;
"do -s session:nt -b b:ph com.superlogical.terminal.process --json")
	echo '{"child":{"pid":7,"argv0":null,"name":"login"},"foreground":{"pid":8,"argv0":"-zsh","name":"zsh"}}' ;;
"window ls -s session:S1 --json") echo '{"windows":[]}' ;;
"window ls -s session:S6 --json") echo '{"windows":[{"window_id":"w:S6b"}]}' ;;
esac
EOF
chmod +x "$T/pl/bin/rex"
out=$(REXINBOX_HOME="$T/pl/home" REX_LOG="$T/pl/log" PATH="$T/pl/bin:$PATH" python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)

def tab(sid, slabel, wid, label, own=(), claude=(), blocks=(), role="", run="", owned=True):
    t = m.Tab(sid, slabel, wid, label, [{"block_id": b} for b in blocks])
    t.own_tickets, t.role, t.run, t.owned = list(own), role, run, owned
    t.run_path = str(m.HOME / "runs" / run) if run else ""
    t.claude = [m.Sess(c) if isinstance(c, str) else c for c in claude]
    return t

T = lambda st, ty, title="x", project=None: {"state": st, "type": ty, "title": title, "project": project}
tickets = {"NES-1": T("In Review", "started", "Show program dashboard histogram metrics as a table"),
           "NES-2": T("In Review", "started", "Program dashboard milestone annotations"),
           "NES-3": T("Todo", "unstarted", "Program dashboard filters"),
           "NES-4": T("In Progress", "started", "Wallet card", {"id": "p1", "name": "Wallet"}),
           "NES-5": T("In Progress", "started", "Passkeys"),
           "NES-9": T("Backlog", "backlog")}
worker = m.Sess("c-w", role="worker", rex_block="b:w", orch_block="b:orch", orch_session="session:S0")

# naming
named = [
    tab("s", "x", "w1", "orch:claude-audits", claude=["c"], role="orchestrator", run="claude-audits"),
    tab("s", "x", "w2", "Claude", own=["NES-1"], claude=["c"]),
    tab("s", "x", "w3", "claude-audits:api-harness", claude=["c"], role="worker", run="claude-audits"),
    tab("s", "x", "w4", "Claude", own=["NES-1"], claude=["c"], owned=False),
    tab("s", "x", "w5", "a-very-long-task-name-that-will-not-fit-at-all", claude=["c"], role="worker", run="r"),
    tab("s", "x", "w6", "Claude", claude=["c"], blocks=["b:main"]),
    tab("s", "x", "w7", "NES-1 my own name", own=["NES-1"], claude=["c"]),
]
print(json.dumps([r[3] for r in m.plan_rename(named, tickets, "b:main")], ensure_ascii=False))

# placement precedence and the never-move rules
cfg = {"priority": ["NES-5"], "projects": ["p1"]}
tabs = [
    tab("session:S0", "main", "w:main", "main", claude=["c-main"], blocks=["b:main"]),
    tab("session:S0", "main", "w:orch", "◆ open", claude=["c-o"], blocks=["b:orch"], role="orchestrator", run="open-sessions"),
    tab("session:S0", "main", "w:wk", "⌀ harness", claude=[worker], blocks=["b:w"], role="worker", run="claude-audits"),
    tab("session:S1", "nes-1-x", "w:S1", "NES-1 histogram", own=["NES-1"], claude=["c-s1"]),
    tab("session:S3", "x3", "w:S3", "two", own=["NES-2", "NES-3"], claude=["c"]),
    tab("session:S4", "x4", "w:S4", "NES-4 wallet", own=["NES-4"], claude=["c"]),
    tab("session:S5", "x5", "w:S5", "NES-5 passkeys", own=["NES-5"], claude=["c"]),
    tab("session:S6", "x6", "w:S6a", "NES-9 old", own=["NES-9"], claude=["c"]),
    tab("session:S6", "x6", "w:S6b", "shell"),
    tab("session:S7", "x7", "w:S7", "NES-77 theirs", own=["NES-77"], claude=["c"]),
    tab("session:S9", "In Review", "w:S9", "NES-2 milestones", own=["NES-2"], claude=["c"]),
]
moves, skips = m.plan_place(tabs, tickets, cfg, "b:main", [], ["In Progress", "In Review"])
print(json.dumps([(x["label"], x["target"], x["to"], x["kill_from"]) for x in moves], ensure_ascii=False))
print(json.dumps(sorted(x.split(": ")[-1] for x in skips)))
m.apply_place(moves, block_session={"b:orch": "session:S0"})
print(json.loads((m.REGISTRY / "c-s1.json").read_text())["rex_session"])

# priority marks persist in config.json; toggling twice round-trips
m.save_config({"priority": [], "projects": []})
print(json.loads(m.CONFIG.read_text()))
EOF
)
check "naming: ◆ alias, ticket short title, ⌀ task, 32-char cap; main, unowned and hand-named tabs untouched" \
	'["◆ audits", "NES-1 histogram metrics", "⌀ api harness", "⌀ a very long task name that wi…"]' "$(sed -n 1p <<<"$out")"
check "placement: ▲ priority > ▣ project > status > No ticket; main and orchestrator tabs never move" \
	'[["NES-5 passkeys", "▲ Priority", null, true], ["NES-4 wallet", "▣ Wallet", null, true], ["NES-1 histogram", "In Review", "session:S9", true], ["⌀ harness", "No ticket", null, false]]' \
	"$(sed -n 2p <<<"$out")"
check "placement: several tickets and other people's tickets stay; Backlog tickets stay" \
	'["NES-77 isn'"'"'t in your Linear list", "NES-9 is Backlog", "several tickets"]' "$(sed -n 3p <<<"$out")"
check "placement apply: never passes --focus" "0" "$(grep -c -- '--focus' "$T/pl/log")"
check "placement apply: a new ▲ Priority session is moved first" "yes" \
	"$(grep -qx 'session move session:pri --index 1' "$T/pl/log" && echo yes || echo no)"
check "placement apply: the moved worker is told its new session, with -s" "yes" \
	"$(grep -q '^send -s session:nt -b b:w rexinbox moved your tab to session No ticket (session:nt)' "$T/pl/log" &&
		grep -qx 'send-key -s session:nt -b b:w enter' "$T/pl/log" && echo yes || echo no)"
check "placement apply: its orchestrator is told too, with -s" "yes" \
	"$(grep -q '^send -s session:S0 -b b:orch rexinbox moved worker ⌀ harness (block b:w) to session No ticket (session:nt); use -s session:nt' "$T/pl/log" &&
		grep -qx 'send-key -s session:S0 -b b:orch enter' "$T/pl/log" && echo yes || echo no)"
check "placement apply: every send names its session" "0" "$(grep -E '^send(-key)? ' "$T/pl/log" | grep -vc -- ' -s ')"
check "placement apply: closes the idle placeholder of a new session" "yes" \
	"$(grep -qx 'window close -s session:nt w:ph' "$T/pl/log" && echo yes || echo no)"
check "placement apply: kills only an emptied source session, never main" "session kill session:S1" \
	"$(grep '^session kill' "$T/pl/log")"
check "placement apply: the moved Claude session's registry follows it" "session:S9" "$(sed -n 4p <<<"$out")"

# priority CLI: `here` resolves from REX_BLOCK alone; add then rm round-trips through config.json
cat >"$T/pl/bin/rex" <<'EOF'
#!/bin/sh
echo "$*" >>"$REX_LOG"
# Phase "add": the tab sits in In Review. Phase "rm": it has moved to ▲ Priority.
x='{"window_id":"w:x","label":"NES-1 histogram","layers":[{"blocks":[{"block_id":"b:x"}]}]}'
y='{"window_id":"w:y","label":"NES-2 other","layers":[{"blocks":[{"block_id":"b:y"}]}]}'
z='{"window_id":"w:z","label":"main","layers":[{"blocks":[{"block_id":"b:z"}]}]}'
case "$REX_PHASE $*" in
*"session ls --json") echo '{"sessions":[{"session_id":"session:A","label":"In Review"},{"session_id":"session:B","label":"▲ Priority"}]}' ;;
"add window ls -s session:A --json") echo "{\"windows\":[$x,$y]}" ;;
"add window ls -s session:B --json") echo "{\"windows\":[$z]}" ;;
"rm window ls -s session:A --json") echo "{\"windows\":[$y]}" ;;
"rm window ls -s session:B --json") echo "{\"windows\":[$z,$x]}" ;;
esac
EOF
mkdir -p "$T/pl/xdg/rexinbox" "$T/pl/claude"
printf '{"at": 9999999999, "query": ["me", ["unstarted", "started"], "labels", "project"], "tickets": [{"id": "NES-1", "title": "histogram", "state": "In Review", "type": "started", "prs": [], "labels": [], "project": null}], "error": null}' \
	>"$T/pl/xdg/rexinbox/linear.json"
pri() { HOME="$T/pl" XDG_CACHE_HOME="$T/pl/xdg" REXINBOX_HOME="$T/pl/home2" REX_LOG="$T/pl/log2" REX_BLOCK=b:x \
	REX_MAIN_BLOCK= PATH="$T/pl/bin:$PATH" python3 "$HERE/rexinbox-data" priority "$@"; }
check "priority add here: REX_BLOCK alone names the tab; it moves to ▲ Priority" \
	'marked NES-1: move NES-1 histogram → "▲ Priority"' "$(REX_PHASE=add pri add here)"
check "priority add writes config.json" '["NES-1"]' "$(jq -c .priority "$T/pl/home2/config.json")"
check "priority rm moves it back to its status session" 'unmarked NES-1: move NES-1 histogram → "In Review"' \
	"$(REX_PHASE=rm pri rm NES-1)"
check "priority add then rm round-trips config.json" '[]' "$(jq -c .priority "$T/pl/home2/config.json")"
check "priority: no --focus anywhere" "0" "$(grep -c -- '--focus' "$T/pl/log2")"

# --- groups, inbox, PRs, closed names, dismiss --------------------------------------
mkdir -p "$T/gr/bin" "$T/gr/home/sessions" "$T/gr/xdg"
cat >"$T/gr/bin/rex" <<'EOF'
#!/bin/sh
echo "rex $*" >>"$REX_LOG"
EOF
cat >"$T/gr/bin/gh" <<'EOF'
#!/bin/sh
echo "gh $*" >>"$REX_LOG"
echo '{"data":{"pr0":{"pullRequest":{"number":5710,"state":"OPEN","isDraft":false,"reviewDecision":"APPROVED","labels":{"nodes":[{"name":"sequester-approved"}]},"reviewThreads":{"nodes":[{"isResolved":false},{"isResolved":false},{"isResolved":true}]},"commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE"}}}]}}},"pr1":{"pullRequest":{"number":5716,"state":"MERGED","isDraft":false,"reviewDecision":null,"labels":{"nodes":[]},"reviewThreads":{"nodes":[]},"commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]}}}}}'
EOF
chmod +x "$T/gr/bin/rex" "$T/gr/bin/gh"
printf '{"claude_session_id": "c-old", "label": "Window 60ec94a5", "rex_session": "session:01a25754-363a-7ca2-aa0b-b80ad4dea896"}\n' \
	>"$T/gr/home/sessions/c-old.json"
out=$(REXINBOX_HOME="$T/gr/home" XDG_CACHE_HOME="$T/gr/xdg" REX_LOG="$T/gr/log" PATH="$T/gr/bin:$PATH" python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)

def tab(sid, slabel, wid, label, own=(), blocks=(), role="", run=""):
    t = m.Tab(sid, slabel, wid, label, [{"block_id": b} for b in blocks])
    t.own_tickets, t.role, t.run = list(own), role, run
    return t

tabs = [tab("s:main", "main", "w:main", "main", blocks=["b:main"]),
        tab("s:main", "main", "w:orch", "◆ open", role="orchestrator", run="open-sessions"),
        tab("s:rev", "In Review", "w:7520", "NES-7520 histogram", own=["NES-7520"])]
items = m.parse_inbox(["- [ ] open-sessions-3 · open-sessions · #5710 NES-7520 R1-2: ship AC6?",
                       "- [ ] open-sessions-9 · open-sessions · Which seed?",
                       "- [ ] esc-1 · esc-migration · Log in to tst",
                       "- [x] done-1 · x · finished", "not an item"])
where = m.map_inbox(items, tabs, "b:main", {"NES"})
print(json.dumps({k: v.window_id for k, v in where.items()}))

labels = ["No ticket", "In Review", "zzz", "main", "▣ Wallet", "In Progress", "▲ Priority", "Acceptance Testing on TST"]
print(json.dumps(sorted(labels, key=lambda l: m.group_rank(l, "main", {"In Progress": 1, "In Review": 2, "Acceptance Testing on TST": 4})),
                 ensure_ascii=False))
print(json.dumps(sorted(["Acceptance Testing on STG", "Code Complete", "Todo", "Post Release Urgent", "In Review"],
                        key=lambda st: m.ticket_group_rank(st, {"position": 5})), ensure_ascii=False))

print(m.reply("open-sessions-3", "ship it", "s:main", "b:main"))

urls = ["https://github.com/o/r/pull/5710", "https://github.com/o/r/pull/5716"]
prs, err = m.fetch_prs(urls)
prs2, _ = m.fetch_prs(list(reversed(urls)))
a, b = prs[urls[0]], prs[urls[1]]
print(json.dumps([a["ci"], a["unresolved"], a["review"], a["sequester"], b["state"], err], ensure_ascii=False))
print("".join(t for t, _ in m.pr_cell("5710", a)) + " | " + "".join(t for t, _ in m.pr_cell("5716", b)))
print(m.pr_suffix(a) + " | " + m.with_suffix("NES-7520 histogram ✓", m.pr_suffix(a))
      + " | " + m.with_suffix("NES-7519 milestones annotations on widgets 👍✓", "✗ 12c"))

c = m.Sess("c-old", label="Window 60ec94a5", rex_session="session:01a25754-363a-7ca2-aa0b-b80ad4dea896")
print(m.closed_name(c, {}, [("testing-tst (dea896): NES-4337 runbook", "open-sessions")]))
m.set_registry("c-old", dismissed=True)
print(json.loads((m.REGISTRY / "c-old.json").read_text())["dismissed"])

lead = tab("s:rev", "In Review", "w:lead", "◆ orchestrator", role="session-main", run="in-review")
print(json.dumps(m.plan_place([lead], {}, {"priority": ["w:lead"]}, None)[0]), m.desired_name(lead, {}))
EOF
)
check "inbox: ticket in the text → its tab; slug → its orchestrator; else main; ticked lines ignored" \
	'{"open-sessions-3": "w:7520", "open-sessions-9": "w:orch", "esc-1": "w:main"}' "$(sed -n 1p <<<"$out")"
check "groups: ▲ Priority, main, ▣ projects, statuses in workflow order, No ticket, the rest" \
	'["▲ Priority", "main", "▣ Wallet", "In Progress", "In Review", "Acceptance Testing on TST", "No ticket", "zzz"]' "$(sed -n 2p <<<"$out")"
check "ticket groups: Todo → … → Post Release, then other statuses" \
	'["Todo", "In Review", "Acceptance Testing on STG", "Post Release Urgent", "Code Complete"]' "$(sed -n 3p <<<"$out")"
check "reply: types into main and says so" "typed into main, press Enter there" "$(sed -n 4p <<<"$out")"
check "reply: never sends Enter" "rex send -s s:main -b b:main open-sessions-3: ship it" "$(grep '^rex ' "$T/gr/log")"
check "PRs: one gh call for every PR, then the 60s cache" "1" "$(grep -c '^gh api graphql' "$T/gr/log")"
check "PRs: CI, unresolved threads, review, sequester label, state" '["fail", 2, "approved", true, "merged", null]' "$(sed -n 5p <<<"$out")"
check "PR cell: #, CI glyph, comments, approval, ⊛, state" "#5710 ✗ 2c ✓ ⊛ | #5716 ✓ merged" "$(sed -n 6p <<<"$out")"
check "In Review tab names: 👍 + CI + comments replace the old suffix; the title is cut, never the status" \
	"👍✗ 2c | NES-7520 histogram 👍✗ 2c | NES-7519 milestones annot… ✗ 12c" "$(sed -n 7p <<<"$out")"
check "closed generic labels get a real name from claims.md" "⌀ testing tst" "$(sed -n 8p <<<"$out")"
check "dismiss sets dismissed in the registry file" "True" "$(sed -n 9p <<<"$out")"
check "stage abbreviations fit the 16-wide Stage column" "R13 ✗ | PR · R27 ✓ | build · R10 ✗ | AC ✓ | runbook" \
	"$(python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
print(" | ".join(m.short_stage(x) for x in ("review R13 not ready", "PR open · R27 ready", "building · R10 not ready", "AC agreed", "runbook")))
EOF
)"
check "acceptance testing: by release (2.9.0 < 2.10.0, Other last), then JORDAN, REGRESSION, the rest" \
	"2.9.0:NES-3 | 2.10.0:NES-4,NES-5,NES-1 | Other:NES-6,NES-2" \
	"$(python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
row = lambda i, *labels: {"ticket": {"id": i, "labels": [[x, "#fff"] for x in labels]}}
groups = m.by_version([row("NES-1", "2.10.0", "EMILIE"), row("NES-2", "BLOCKING"), row("NES-3", "2.9.0"),
                       row("NES-4", "2.10.0", "JORDAN"), row("NES-5", "REGRESSION", "2.10.0"), row("NES-6", "JORDAN")])
print(" | ".join(f"{v}:" + ",".join(r["ticket"]["id"] for r in rows) for v, rows in groups))
EOF
)"
check "acceptance testing renders that order as one flat list, with no version sub-headings" "NES-3 NES-4 NES-5 NES-1 NES-6 NES-2 | other: NES-1 NES-2" \
	"$(python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
row = lambda i, *labels: {"ticket": {"id": i, "labels": [[x, "#fff"] for x in labels]}}
rows = [row("NES-1", "2.10.0", "EMILIE"), row("NES-2", "BLOCKING"), row("NES-3", "2.9.0"),
        row("NES-4", "2.10.0", "JORDAN"), row("NES-5", "REGRESSION", "2.10.0"), row("NES-6", "JORDAN")]
flat = m.group_members("Acceptance Testing on STG", rows)
assert all(set(r) == {"ticket"} for r in flat)
print(" ".join(r["ticket"]["id"] for r in flat), "| other:", " ".join(r["ticket"]["id"] for r in m.group_members("In Review", rows[:2])))
EOF
)"
check "session-lead tabs (session-main) are never moved or renamed" "[] None" "$(sed -n 10p <<<"$out")"

# --- resume into the group's session, registered with its orchestrator ------------
mkdir -p "$T/rs/bin" "$T/rs/home/sessions/in-review" "$T/rs/xdg/rexinbox" "$T/rs/cwd"
printf 'You are the **orchestrator** of Rex session "In Review" (session:R). ids "in-review-<n>"; · in-review ·\n' \
	>"$T/rs/home/sessions/in-review/brief-orch.md"
printf 'You are the **main-thread** of Rex session "In Review" (session:R).\n' >"$T/rs/home/sessions/in-review/brief-main.md"
for n in 1 2; do
	printf '{"claude_session_id": "c-%s", "cwd": "%s", "label": "Claude", "ticket": "NES-%s", "rex_session": "session:gone", "rex_block": "block:gone", "closed_at": "2099-01-01T00:00:00Z", "started_at": "2099-01-01T00:00:00Z"}\n' \
		"$n" "$T/rs/cwd" "$n" >"$T/rs/home/sessions/c-$n.json"
done
printf '{"at": 9999999999, "query": ["me", ["unstarted", "started"], "labels", "project", "pr_urls"], "tickets": [{"id": "NES-1", "title": "histogram", "state": "In Review", "type": "started", "prs": [], "labels": [], "project": null, "pr_urls": {}}, {"id": "NES-2", "title": "met criteria", "state": "Code Complete", "type": "started", "prs": [], "labels": [], "project": null, "pr_urls": {}}], "error": null}' \
	>"$T/rs/xdg/rexinbox/linear.json"
cat >"$T/rs/bin/rex" <<'EOF'
#!/bin/sh
echo "$*" >>"$REX_LOG"
case "$*" in
"session ls --json") echo '{"sessions":[{"session_id":"session:R","label":"In Review"}]}' ;;
"window ls -s session:R --json") echo '{"windows":[{"window_id":"w:lead","label":"main-thread","layers":[{"blocks":[{"block_id":"b:lead"}]}]},{"window_id":"w:orch","label":"◆ orchestrator","layers":[{"blocks":[{"block_id":"b:orch"}]}]}]}' ;;
"new Code Complete --json") echo '{"session_id":"session:CC"}' ;;
"window new -s session:CC ◆ orchestrator"*) echo '{"window_id":"w:cco","block_ids":["b:cco"]}' ;;
"window new -s session:"*"--json"*) echo '{"window_id":"w:new","block_ids":["b:new"]}' ;;
esac
EOF
chmod +x "$T/rs/bin/rex"
rs() { HOME="$T/rs" XDG_CACHE_HOME="$T/rs/xdg" REXINBOX_HOME="$T/rs/home" REX_LOG="$T/rs/log" PATH="$T/rs/bin:$PATH" \
	REX_MAIN_BLOCK=b:top python3 "$HERE/rexinbox-data" resume "$@"; }
rs c-1 >/dev/null
check "resume: reopens in the group's session, named by the scheme, as that orchestrator's worker" "yes" \
	"$(grep -q "^window new -s session:R NES-1 histogram --cwd $T/rs/cwd .*--env REX_MAIN_ROLE=worker .*--env REX_ORCH_SESSION=session:R --env REX_ORCH_BLOCK=b:orch --json -- claude --resume c-1 rexinbox reopened you in Rex session (session:R). Your orchestrator is the ◆ orchestrator tab there (block b:orch)" "$T/rs/log" && echo yes || echo no)"
check "resume: tells the session's ◆ orchestrator to adopt it, then presses Enter" "yes" \
	"$(grep -q '^send -s session:R -w ◆ orchestrator rexinbox resumed a worker (ticket NES-1, claude session c-1) into this session; adopt it and record it in ~/.rex-main/claims.md: tab "NES-1 histogram", block b:new' "$T/rs/log" &&
		grep -qx 'send-key -s session:R -w ◆ orchestrator enter' "$T/rs/log" && echo yes || echo no)"
check "resume: an existing pair isn't started again" "0" "$(grep -c 'main-thread' "$T/rs/log")"
: >"$T/rs/log"
rs c-2 >/dev/null
check "resume: a missing status session is created with a main-thread + ◆ orchestrator pair" "yes" \
	"$(grep -qx 'new Code Complete --json' "$T/rs/log" &&
		grep -q '^window new -s session:CC main-thread --focus=false --env REX_MAIN_ROLE=session-main' "$T/rs/log" &&
		grep -q '^window new -s session:CC ◆ orchestrator --focus=false --env REX_MAIN_ROLE=orchestrator' "$T/rs/log" && echo yes || echo no)"
check "resume: the new pair's briefs name the new session" 'You are the **orchestrator** of Rex session "Code Complete" (session:CC). ids "code-complete-<n>"; · code-complete ·' \
	"$(cat "$T/rs/home/sessions/code-complete/brief-orch.md")"
check "resume: the worker gets the new orchestrator's block" "yes" \
	"$(grep -q -- '--env REX_ORCH_BLOCK=b:cco --json -- claude --resume c-2' "$T/rs/log" && echo yes || echo no)"
check "resume: only the reopened tab is focused (rex focus on it), pairs open with --focus=false" "1" \
	"$(grep -c '^focus -s ' "$T/rs/log")"

out=$(python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
ac = m.acceptance_criteria("Intro\n\n### Acceptance Criteria\n\n- [ ] Widget shows a table\n- [x] **AC2:** Export keeps all rows\n1. Number in the queue next to the link\n\n### Notes\n- not an AC")
print(json.dumps(ac))
print(m.expand_jargon("#5710 NES-7520 R13-3: keep it? Also AC3 and AC9.", ac))
tabs = [m.Tab("s:rev", "In Review", "w:x", "NES-7520 histogram", [])]
tabs[0].own_tickets = ["NES-7520"]
rows = m.needs_rows([{"source": "inbox", "id": "ir-1", "reply": "ir-1", "text": "NES-7520 R1-2: drop AC3?", "tab": tabs[0]}],
                    tabs, None, lambda sid: (3, 0, ""), {"NES-7520": {"title": "Show histogram metrics as a table", "ac": ac}},
                    {"NES-7520": "5710"}, {"NES"})
print(json.dumps(["".join(t for t, _ in c) for c in rows[1]["cells"]][1:] + [rows[1]["wrap"]]))
EOF
)
check "AC list parsed in order from the ticket's Acceptance Criteria section" \
	'["Widget shows a table", "Export keeps all rows", "Number in the queue next to the link"]' "$(sed -n 1p <<<"$out")"
check "jargon: R13-3 → review round, finding; AC3 → its text; unknown AC9 → just the number" \
	"#5710 NES-7520 review round 13, finding 3: keep it? Also acceptance criterion 3 (Number in the queue next to the link) and acceptance criterion 9." \
	"$(sed -n 2p <<<"$out")"
check "Needs you: context line is id, ticket, title and PR; the question is expanded" \
	'["ir-1", "NES-7520  Show histogram metrics as a table  #5710", "NES-7520 review round 1, finding 2: drop acceptance criterion 3 (Number in the queue next to the link)?"]' \
	"$(sed -n 3p <<<"$out")"

# --- n: a new worker for a ticket in its group's session ---------------------------
: >"$T/rs/log"
rs_new() { HOME="$T/rs" XDG_CACHE_HOME="$T/rs/xdg" REXINBOX_HOME="$T/rs/home" REX_LOG="$T/rs/log" PATH="$T/rs/bin:$PATH" \
	REX_MAIN_BLOCK=b:top REXINBOX_NEW_CWD="$T/rs/cwd" python3 "$HERE/rexinbox-data" new "$@"; }
rs_new NES-1 >/dev/null
check "new: opens in the ticket's group session with worker env and the group's instruction first" "yes" \
	"$(grep -q "^window new -s session:R NES-1 histogram --cwd $T/rs/cwd .*--env REX_MAIN_ROLE=worker .*--env REX_ORCH_BLOCK=b:orch --json -- claude Check NES-1 (histogram): PR state, unresolved review comments and CI. Say what needs doing." "$T/rs/log" && echo yes || echo no)"
check "new: tells the session's ◆ orchestrator to adopt it" "yes" \
	"$(grep -q '^send -s session:R -w ◆ orchestrator rexinbox started a new worker for NES-1 into this session; adopt it' "$T/rs/log" && echo yes || echo no)"
: >"$T/rs/log"
rs_new nes-1 --prompt "Only look at CI" >/dev/null
check "new: Jordan's one-liner replaces the default instruction" "yes" \
	"$(grep -q -- '--json -- claude Only look at CI' "$T/rs/log" && echo yes || echo no)"
check "new: a ticket outside the list is refused" "NES-999 isn't in your Linear list" "$(rs_new NES-999)"
check "new: per-group default instructions" "stg+nest-stg-acceptance | tst+nest-tst-acceptance | pick up+wt | check PR #9 | wait" \
	"$(python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
t = {"id": "NES-1", "title": "x"}
p = lambda g, pr=None: m.new_prompt(t, g, pr)
print(" | ".join([
    "stg+nest-stg-acceptance" if "nest-stg-acceptance" in p("Acceptance Testing on STG") and "never touch prd" in p("Acceptance Testing on STG") else "?",
    "tst+nest-tst-acceptance" if "nest-tst-acceptance" in p("Acceptance Testing on TST") else "?",
    "pick up+wt" if p("In Progress").startswith("Pick up NES-1") and "wt" in p("In Progress") else "?",
    "check PR #9" if "PR #9" in p("In Review", "9") else "?",
    "wait" if p("Todo") == "Read NES-1 (x) and wait for instructions." else "?"]))
EOF
)"

check "new: starts in the ticket's own worktree, never in an unrelated cwd that merely mentioned it" \
	"/repo/.worktrees/jordan-NES-5-x | /repo | /repo" \
	"$(python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, os, sys, tempfile
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
m.Path.is_dir = lambda self: True
os.environ.pop("REXINBOX_NEW_CWD", None)
tab = m.Tab("s", "x", "w", "NES-7 y", []); tab.own_tickets = ["NES-7"]
tab.claude = [m.Sess("live", cwd="/repo/.worktrees/jordan-NES-7-y", tickets=["NES-7"])]
d = lambda *closed: {"closed": list(closed), "tabs": [tab]}
own = m.Sess("a", cwd="/repo/.worktrees/jordan-NES-5-x", tickets=["NES-5"], started=2)
stray = m.Sess("b", cwd="/Users/me/dev/dotfiles", tickets=["NES-6"], started=3)
print(" | ".join([m.new_cwd(d(own), "NES-5"), m.new_cwd(d(stray), "NES-6"), m.new_cwd(d(), "NES-9")]))
EOF
)"

# --- Needs you sources: rexorch, demos, pickers, dedupe, answering ------------------
mkdir -p "$T/ny/ro/inbox" "$T/ny/bin" "$T/ny/xdg"
printf '{"NES-1":{"session":"session:A","block":"b:w1","demo_ready":false},"NES-2":{"block":"b:w2","demo_ready":true,"runbook":"/r/NES-2.html"},"NES-3":{"demo_ready":true,"closed":true}}' >"$T/ny/ro/registry.json"
printf '%s\n' '{"id":1,"q":"NES-1 merge the PR now or wait for Laura?","status":"open"}' '{"id":2,"q":"old one","status":"answered"}' >"$T/ny/ro/inbox/NES-1.jsonl"
printf '%s\n' '{"id":4,"q":"NES-2 #5710 keep the table default or show both columns?","status":"open"}' >"$T/ny/ro/inbox/NES-2.jsonl"
cat >"$T/ny/bin/rex" <<'EOF'
#!/bin/sh
echo "rex $*" >>"$REX_LOG"
case "$*" in
*"-b b:ask "*) printf '%s\n' "  Ask · Colour" "" "  Which colour for the picker test?" "  ❯ 1. Red" "    2. Blue" "" "  ↑/↓ to navigate · Enter to select · Esc to cancel" ;;
*"-b b:submit "*) printf '%s\n' "  Which branch should it target?" "  ❯ 3. Type something else" "" "  ↑/↓ to navigate · Enter to submit · ctrl+g to edit in VS Code · Esc to cancel" ;;
*"-b b:quote "*) printf '%s\n' "❯ rexorch's pane_state greps \"Enter to select\", see the spec" "⏺ done" "" "❯ " "  o5.5 (m)" ;;
esac
EOF
cat >"$T/ny/bin/rexorch" <<'EOF'
#!/bin/sh
echo "rexorch $*" >>"$REX_LOG"
EOF
chmod +x "$T/ny/bin/rex" "$T/ny/bin/rexorch"
out=$(REXORCH_HOME="$T/ny/ro" XDG_CACHE_HOME="$T/ny/xdg" REX_LOG="$T/ny/log" PATH="$T/ny/bin:$PATH" python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
ro = m.rexorch_items()
print(json.dumps([(i["source"], i["id"], i.get("reply")) for i in ro]))
tab = lambda sid, w: m.Tab(sid, "x", w, "t", [])
live = {"c1": {"block": "b:ask", "status": "waiting", "status_at": 1}, "c2": {"block": "b:quote", "status": "waiting", "status_at": 1},
        "c3": {"block": "b:busy", "status": "busy"}, "c4": {"block": "b:idle", "status": "idle"}, "c5": {"block": "b:empty", "status": "waiting"},
        "c6": {"block": "b:submit", "status": "waiting", "status_at": 1}}
block_tab = {"b:ask": tab("s:1", "w:ask"), "b:quote": tab("s:1", "w:q"), "b:busy": tab("s:1", "w:b"), "b:idle": tab("s:1", "w:i"),
             "b:empty": tab("s:1", "w:e"), "b:submit": tab("s:1", "w:s")}
print(json.dumps([(i["block"], i["text"]) for i in m.picker_items(live, block_tab)]))
m.picker_items(live, block_tab)
inbox = [{"source": "inbox", "id": "ir-3", "reply": "ir-3", "text": "#5710 NES-2: keep the table default, or show both columns?"}]
merged = m.dedupe(inbox, ro, {"NES"})
print(json.dumps([(i["source"], i.get("also", []), i.get("reply")) for i in merged]))
rows = m.needs_rows([{"source": "picker", "id": "picker", "text": "Which colour?", "tab": block_tab["b:ask"]}],
                    [], None, lambda s: (3, 0, ""), {}, {}, {"NES"})
print(json.dumps(rows[1]["action"]), json.dumps(rows[1]["reply"]))
EOF
)
check "rexorch: open questions and ready demos, not answered or closed ones" \
	'[["rexorch", "NES-1 #1", "rexorch:NES-1:1"], ["rexorch", "NES-2 #4", "rexorch:NES-2:4"], ["demo", "NES-2 demo", null]]' "$(sed -n 1p <<<"$out")"
check "pickers: only waiting panes are captured; the real layout is found, a pane quoting the phrase isn't" \
	'[["b:ask", "Which colour for the picker test?"], ["b:submit", "Which branch should it target?"]]' "$(sed -n 2p <<<"$out")"
check "pickers: read-only (capture only); a second refresh re-captures only the failed (empty) one" "5 0" \
	"$(grep -c '^rex capture' "$T/ny/log") $(grep -vc '^rex capture' "$T/ny/log")"
check "dedupe: a rexorch question repeating an inbox line shows once, answered through rexorch" \
	'[["inbox", ["rexorch"], "rexorch:NES-2:4"], ["rexorch", [], "rexorch:NES-1:1"], ["demo", [], null]]' "$(sed -n 3p <<<"$out")"
check "pickers: Enter jumps to the asking tab; no answer key (rexinbox never types into it)" \
	'{"kind": "focus", "args": ["s:1", "w:ask"]} null' "$(sed -n 4p <<<"$out")"
REXORCH_HOME="$T/ny/ro" XDG_CACHE_HOME="$T/ny/xdg" REX_LOG="$T/ny/log" PATH="$T/ny/bin:$PATH" python3 "$HERE/rexinbox-data" reply rexorch:NES-1:1 "wait for Laura" >/dev/null
check "answering a rexorch question goes through rexorch answer" "rexorch answer NES-1 1 wait for Laura" "$(grep '^rexorch ' "$T/ny/log")"

# --- idle_shell on the process shapes Rex really reports -----------------------
mkdir -p "$T/idle"
cat >"$T/idle/rex" <<'EOF'
#!/bin/sh
case "$*" in
*"-b b:login "*) echo '{"child":{"pid":1,"argv0":null,"name":"login"},"foreground":{"pid":2,"argv0":"-zsh","name":"zsh"}}' ;;
*"-b b:path "*) echo '{"child":{"pid":3,"argv0":"/bin/zsh","name":"zsh"},"foreground":{"pid":3,"argv0":"/bin/zsh","name":"zsh"}}' ;;
*"-b b:busy "*) echo '{"child":{"pid":4,"argv0":null,"name":"login"},"foreground":{"pid":5,"argv0":"node","name":"node"}}' ;;
*"-b b:claude "*) echo '{"child":{"pid":6,"argv0":"claude","name":"2.1.340"},"foreground":{"pid":6,"argv0":"claude","name":"2.1.340"}}' ;;
esac
EOF
chmod +x "$T/idle/rex"
out=$(PATH="$T/idle:$PATH" python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
print(" ".join(str(m.idle_shell("s", b)) for b in ("b:login", "b:path", "b:busy", "b:claude")))
EOF
)
check "idle_shell: zsh under login and /bin/zsh are idle; node and claude are not" "True True False False" "$out"

# --- session cost: rexinbox and the ticket cost analysis both price through ai_stats.cost_usd ---------------
mkdir -p "$T/co/home/.claude/projects/-w/s1/subagents"
cat >"$T/co/home/.claude/projects/-w/s1.jsonl" <<'EOF'
{"timestamp":"2026-12-01T10:00:00Z","sessionId":"s1","requestId":"r1","message":{"id":"m1","model":"claude-opus-5-5","usage":{"input_tokens":1000,"output_tokens":2000,"cache_creation_input_tokens":10000,"cache_creation":{"ephemeral_1h_input_tokens":4000},"cache_read_input_tokens":100000}}}
{"timestamp":"2026-12-01T10:00:01Z","sessionId":"s1","requestId":"r1","message":{"id":"m1","model":"claude-opus-5-5","usage":{"input_tokens":1000,"output_tokens":2000,"cache_creation_input_tokens":10000,"cache_creation":{"ephemeral_1h_input_tokens":4000},"cache_read_input_tokens":100000}}}
EOF
cat >"$T/co/home/.claude/projects/-w/s1/subagents/agent-a.jsonl" <<'EOF'
{"timestamp":"2026-12-01T10:05:00Z","sessionId":"s1","requestId":"r2","message":{"id":"m2","model":"claude-sonnet-5-5","usage":{"input_tokens":0,"output_tokens":1000,"cache_read_input_tokens":1000000}}}
EOF
out=$(HOME="$T/co/home" XDG_CACHE_HOME="$T/co/xdg" python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
used = set()
print(f"{m.usage_of('s1', '/w', used)[0]:.6f}")
for hit in m.scan_cache().values():
    hit["sig"][2], hit["cost"] = "an older price table", 999.0
print(f"{m.usage_of('s1', '/w', used)[0]:.6f}")
print(m.ai_stats.cost_usd("claude-haiku-5-5", {"input_tokens": 200_000}), m.ai_stats.cost_usd("claude-haiku-5-5", {"input_tokens": 100_000}))
EOF
)
# Opus 5.5 $4/$20, read $0.20: 1000*4 + 2000*20 + 6000*4*1.25 + 4000*4*2 + 100000*0.2 = $0.126 (the repeated
# streaming line counts once); Sonnet 5.5 subagent $10 out, read $0.10: 1000*10 + 1e6*0.1 = $0.110.
check "session cost: Opus 5.5 + Sonnet 5.5 subagent priced from the claude-api table" "0.236000" "$(sed -n 1p <<<"$out")"
check "session cost: a price-table change reprices cached transcripts" "0.236000" "$(sed -n 2p <<<"$out")"
check "session cost: Haiku 5.5 bills long-context rates above 100K prompt tokens" "0.1 0.01" "$(sed -n 3p <<<"$out")"

# --- lifetime ticket cost, model pricing warning, stale runs, dated inbox --------------------------------
usage_line() { printf '{"timestamp":"2026-12-01T10:00:00Z","sessionId":"%s","requestId":"%s","gitBranch":"%s","message":{"id":"%s","model":"%s","usage":{"input_tokens":1000000,"output_tokens":0}}}\n' "$1" "$1" "$2" "$1" "$3"; }
lc="$T/lc/home/.claude/projects"
mkdir -p "$lc/-w-nes-9-foo" "$lc/-w-nes-99-other" "$lc/-w/sB/subagents" "$lc/-w"
usage_line sA main claude-opus-5-5 >"$lc/-w-nes-9-foo/sA.jsonl"
usage_line sD main claude-opus-5-5 >"$lc/-w-nes-99-other/sD.jsonl"
{ usage_line sB jordan/NES-9-bar claude-opus-5-5; usage_line sB2 jordan/NES-9-bar claude-opus-5-5; } >"$lc/-w/sB.jsonl"
usage_line sBa jordan/NES-9-bar claude-sonnet-5-5 >"$lc/-w/sB/subagents/agent-a.jsonl"
usage_line sC release/2.57.0 claude-opus-6 >"$lc/-w/sC.jsonl"
usage_line sE release/2.57.0 claude-x >"$lc/-w/sE.jsonl"
out=$(HOME="$T/lc/home" XDG_CACHE_HOME="$T/lc/xdg" python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
used = set()
found = m.ticket_transcripts({"NES-9"}, used)
print(sorted(p.stem for p in found["NES-9"]))
print(f"{sum(m.session_cost(p, used) for p in found['NES-9']):.4f}")
m.usage_of("sC", "/nowhere", used); m.usage_of("sE", "/nowhere", used)
print(m.model_warning(used))
m.save_scan_cache(used)
m._scan_cache = None
print(next(v["branch"] for k, v in m.scan_cache().items() if k.endswith("/sB.jsonl")))
print(m.run_text("r", {"r": 12.4}), "|", m.run_text("q", {"q": 3}))
EOF
)
# NES-9: sA from its worktree dir ($4 at Opus 5.5), sB by branch (two requests, $8) and its Sonnet 5.5 subagent
# ($2) = $14. NES-99 must not match NES-9; sC and sE are on another branch.
check "ticket transcripts: slug and recorded branch match the ticket id exactly, once each" "['sA', 'sB']" "$(sed -n 1p <<<"$out")"
check "lifetime cost: main transcript plus subagents, closed or never in a tab" "14.0000" "$(sed -n 2p <<<"$out")"
check "model warning: family fallback and unpriced models are named" "⚠ priced by fallback: claude-opus-6  ⚠ unpriced: claude-x" "$(sed -n 3p <<<"$out")"
check "the branch is cached with the transcript" "jordan/NES-9-bar" "$(sed -n 4p <<<"$out")"
check "run cost is appended to the run status" "~\$12 | ~\$3" "$(sed -n 5p <<<"$out")"

sr="$T/sr"
mkdir -p "$sr/runs/none" "$sr/runs/empty" "$sr/runs/old" "$sr/runs/fresh" "$sr/runs/done" "$sr/runs/stamped" "$sr/runs/handoff"
: >"$sr/runs/empty/status.md"
echo "running · doing it" >"$sr/runs/old/status.md"
echo "running · doing it" >"$sr/runs/fresh/status.md"
echo "done" >"$sr/runs/done/status.md"
echo "handed off → lead" >"$sr/runs/handoff/status.md"
echo "running · 2026-12-09T08:00" >"$sr/runs/stamped/status.md"
touch -t 202612081000 "$sr/runs/old/status.md"
touch -t 202612100800 "$sr/runs/fresh/status.md" "$sr/runs/stamped/status.md"
out=$(REXINBOX_HOME="$sr" XDG_CACHE_HOME="$T/sr/xdg" REXINBOX_LINEAR_ENV_FILE="$T/none" LINEAR_API_KEY= python3 - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys, time
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
now = time.mktime(time.strptime("2026-12-10 09:00", "%Y-%m-%d %H:%M"))
for it in m.stale_runs(now):
    print(it["source"], it["id"], it["text"])
lines = ["- [ ] a-1 · s · NES-1 old backlog line",
         "- [ ] a-2 · s · NES-2 recent · @2026-12-10T06:00",
         "- [ ] a-3 · s · NES-3 older · @2026-12-07T09:00",
         "- [ ] a-4 · s · NES-4 shipped already · @2026-12-09T09:00",
         "- [x] a-5 · s · NES-5 closed"]
print(m.parse_inbox(lines))
dates = m.inbox_dates(lines)
print([round((now - dates[k]) / 3600) for k in ("a-2", "a-3")])
items = [{"id": i} for i in ("a-2", "a-3", "a-1", "a-4")]
print([it["id"] for it in m.sort_inbox(items, dates)])
m.CACHE.mkdir(parents=True, exist_ok=True)
(m.CACHE / "ticket-states.json").write_text(json.dumps({"NES-4": ["completed", 0], "NES-2": ["started", time.time()]}))
print(sorted(m.ended_tickets({"NES-2", "NES-4", "NES-1"}, [{"id": "NES-1", "type": "canceled"}])))
rows = m.needs_rows([{"source": "inbox", "id": "a-3", "reply": "a-3", "text": "NES-3 older", "age": 3 * 86400, "tab": None},
                     {"source": "run", "id": "old", "reply": None, "text": "run old: no status", "tab": None}],
                    [], m.Tab("s:1", "main", "w:1", "main", []), lambda s: (0,), {}, {}, {"NES"})
print(json.dumps(rows[1]["cells"][2]).count("3d"), rows[2]["cells"][0])
EOF
)
check "stale runs: no status, unchanged for hours (mtime or the status line's own time); done, handed off and fresh ones are left out" \
	"run empty run empty: no status
run none run none: no status
run old run old: status unchanged 47h
run stamped run stamped: status unchanged 25h" "$(sed -n 1,4p <<<"$out")"
check "inbox: the trailing @time is parsed off the displayed text" \
	"[('a-1', 's', 'NES-1 old backlog line'), ('a-2', 's', 'NES-2 recent'), ('a-3', 's', 'NES-3 older'), ('a-4', 's', 'NES-4 shipped already')]" "$(sed -n 5p <<<"$out")"
check "inbox: age is time since the @time" "[3, 72]" "$(sed -n 6p <<<"$out")"
check "inbox: undated lines first, then oldest to newest" "['a-1', 'a-3', 'a-4', 'a-2']" "$(sed -n 7p <<<"$out")"
check "inbox: completed or canceled tickets are found (a fresh in-flight one is not)" "['NES-1', 'NES-4']" "$(sed -n 8p <<<"$out")"
check "needs you: an item's age is shown in its context line; a stale run is a run row" "1 [['run', 'dim']]" "$(sed -n 9p <<<"$out")"

if command -v cargo >/dev/null; then
	if cargo test --quiet --manifest-path "$HERE/Cargo.toml" >"$T/cargo.log" 2>&1; then
		check "rust: column fitting" ok ok
	else
		check "rust: column fitting" ok "$(tail -5 "$T/cargo.log")"
	fi
fi

if [ "$FAIL" -eq 0 ]; then
	echo "All $PASS tests passed"
else
	echo "$FAIL of $((PASS + FAIL)) tests failed"
	exit 1
fi
