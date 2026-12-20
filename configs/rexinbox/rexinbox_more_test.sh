#!/usr/bin/env bash
# rexinbox_more_test.sh — second half of the rexinbox tests (Needs you sources, costs, throughput)
# Shared setup, helpers and the summary live in rexinbox_testlib.sh.
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)/rexinbox_testlib.sh"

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
out=$(REXORCH_HOME="$T/ny/ro" XDG_CACHE_HOME="$T/ny/xdg" REX_LOG="$T/ny/log" PATH="$T/ny/bin:$PATH" py - "$HERE/rexinbox-data" <<'EOF'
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
REXORCH_HOME="$T/ny/ro" XDG_CACHE_HOME="$T/ny/xdg" REX_LOG="$T/ny/log" PATH="$T/ny/bin:$PATH" py "$HERE/rexinbox-data" reply rexorch:NES-1:1 "wait for Laura" >/dev/null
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
out=$(PATH="$T/idle:$PATH" py - "$HERE/rexinbox-data" <<'EOF'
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
out=$(HOME="$T/co/home" XDG_CACHE_HOME="$T/co/xdg" py - "$HERE/rexinbox-data" <<'EOF'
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

# --- model pricing warning and run cost ---------------------------------------------------------------
usage_line() { printf '{"timestamp":"2026-12-01T10:00:00Z","sessionId":"%s","requestId":"%s","gitBranch":"%s","message":{"id":"%s","model":"%s","usage":{"input_tokens":1000000,"output_tokens":0}}}\n' "$1" "$1" "$2" "$1" "$3"; }
lc="$T/lc/home/.claude/projects"
mkdir -p "$lc/-w"
usage_line sC release/2.57.0 claude-opus-6 >"$lc/-w/sC.jsonl"
usage_line sE release/2.57.0 claude-x >"$lc/-w/sE.jsonl"
out=$(HOME="$T/lc/home" XDG_CACHE_HOME="$T/lc/xdg" py - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
used = set()
m.usage_of("sC", "/nowhere", used); m.usage_of("sE", "/nowhere", used)
print(m.model_warning(used))
print(m.run_text("r", {"r": 12.4}), "|", m.run_text("q", {"q": 3}))
EOF
)
check "model warning: family fallback and unpriced models are named" "⚠ priced by fallback: claude-opus-6  ⚠ unpriced: claude-x" "$(sed -n 1p <<<"$out")"
check "run cost is appended to the run status" "~\$12 | ~\$3" "$(sed -n 2p <<<"$out")"

# --- shared cost attribution: Tickets Cost column, `rexinbox cost` and the cost report read one result ---------
ca="$T/ca"
mkdir -p "$ca/home/.claude/projects/-r/sB/subagents" "$ca/home/.claude/projects/-r-wt" "$ca/xdg/rexinbox" "$ca/rex"
py - "$ca" <<'EOF'
import json, sys, time
root = sys.argv[1]; P = root + "/home/.claude/projects/"
def reply(sid, mid, cwd, br, model="claude-opus-5-5", day="2026-12-01"):
    return {"timestamp": f"{day}T10:00:00Z", "sessionId": sid, "requestId": "q" + mid, "cwd": cwd, "gitBranch": br,
            "message": {"id": mid, "role": "assistant", "model": model, "usage": {"input_tokens": 1000000, "output_tokens": 0}}}
def prompt(sid, text, cwd="/r", br="main"):
    return {"type": "user", "sessionId": sid, "cwd": cwd, "gitBranch": br, "timestamp": "2026-12-01T09:00:00Z",
            "message": {"role": "user", "content": text}}
def write(path, lines):
    open(P + path, "w").write("\n".join(json.dumps(l, separators=(",", ":")) for l in lines) + "\n")
write("-r-wt/sA.jsonl", [reply("sA", "a1", "/r/.worktrees/nes-901-foo", "main")])
write("-r-wt/sD.jsonl", [reply("sD", "d1", "/r/.worktrees/nes-9012-other", "main")])
write("-r/sB.jsonl", [reply("sB", "b1", "/r", "jordan/NES-901-bar"), reply("sB", "b1", "/r", "jordan/NES-901-bar"),
                      reply("sB", "b2", "/r", "jordan/NES-901-bar")])
write("-r/sB/subagents/agent-a.jsonl", [reply("sB", "ba", "/r", "jordan/NES-901-bar", "claude-sonnet-5-5")])
write("-r/sF.jsonl", [reply("sF", "b1", "/r", "jordan/NES-901-bar", day="2026-12-02"), reply("sF", "f1", "/r", "jordan/NES-901-bar", day="2026-12-02")])
write("-r/sP.jsonl", [reply("sP", "p1", "/r", "feat-x")])
write("-r/sQ.jsonl", [prompt("sQ", "please pick up NES-555, see NES-555 and nes-901; ignore NES-1234 NES-1234 NES-1234"),
                      reply("sQ", "q1", "/r", "main")])
write("-r-wt/sW0.jsonl", [reply("sW0", "w0", "/r/.worktrees/wt1", "jordan/nes-313-x")])
write("-r-wt/sW.jsonl", [reply("sW", "w1", "/r/.worktrees/wt1", "main")])
write("-r/sI.jsonl", [prompt("sI", "let us polish the showcase deck for patient 4471"), reply("sI", "i1", "/r/tools", "main")])
write("-r/sM.jsonl", [prompt("sM", "NES-301 NES-301 NES-302 NES-302 NES-303 NES-303 NES-304 NES-304 NES-305"), reply("sM", "m1", "/r", "main")])
X = root + "/xdg/rexinbox/"
json.dump({"at": time.time(), "query": ["me", ["unstarted", "started"], "labels", "project", "pr_urls", "ac"], "error": None,
           "tickets": [{"id": "NES-901", "title": "t", "state": "In Progress", "type": "started", "prs": [], "labels": [],
                        "pr_urls": {"5": "https://github.com/o/r/pull/5"}}]}, open(X + "linear.json", "w"))
json.dump({"at": time.time(), "repos": ["o/r"], "prs": [{"number": 5, "title": "fix(NES-777): thing", "headRefName": "feat-x",
           "state": "MERGED", "repo": "o/r"}]}, open(X + "pr-branches.json", "w"))
json.dump({"rules": [["Showcase", "showcase"], ["Tools", "/r/tools"]], "multi": "Multi-ticket"}, open(root + "/rex/work-items.json", "w"))
EOF
cx() { HOME="$ca/home" XDG_CACHE_HOME="$ca/xdg" REXINBOX_HOME="$ca/rex" TZ=UTC PATH="/nonexistent:$PATH" "$@"; }
out=$(cx py - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
cost, usage = m.scan_all()
one = lambda model="claude-opus-5-5": m.ai_stats.cost_usd(model, {"input_tokens": 1000000})
t = cost["tickets"]
how = lambda k: max(t[k]["methods"], key=t[k]["methods"].get)
print(sorted(t), sorted(cost["items"]))
print(round(t["NES-901"]["cost"], 6) == round(4 * one() + one("claude-sonnet-5-5"), 6), sorted(t["NES-901"]["methods"]))
print(how("NES-777"), how("NES-555"), sorted(t["NES-313"]["methods"]), round(t["NES-313"]["cost"], 6) == round(2 * one(), 6))
print(round(cost["items"]["Showcase"]["cost"], 6) == round(one(), 6), round(cost["items"]["Multi-ticket"]["cost"], 6) == round(one(), 6))
print(round(cost["total"], 6) == round(11 * one() + one("claude-sonnet-5-5"), 6), cost["sessions"]["sB"]["subfiles"])
blob = (m.CACHE / "transcripts.json").read_text() + (m.CACHE / "cost.json").read_text()
print("showcase deck" in blob, "4471" in blob, "please pick up" in blob)
costs = m.ticket_costs(refresh=False)
report = {}
for a in cost["alloc"]:
    if a["kind"] == "ticket":
        report[a["key"]] = report.get(a["key"], 0) + a["cost"]
print(json.dumps({k: round(costs[k], 6) for k in ("NES-555", "NES-777")}, separators=(",", ":")), json.dumps({k: round(report[k], 6) for k in ("NES-555", "NES-777")}, separators=(",", ":")))
EOF
)
check "attribution: worktree, branch, PR title, prompt, worktree's branch; NES-9012 is not NES-901; rules in order for the rest (first prompt before cwd)" \
	"['NES-313', 'NES-555', 'NES-777', 'NES-901', 'NES-9012'] ['Multi-ticket', 'Showcase']" "$(sed -n 1p <<<"$out")"
check "attribution: a reply repeated in a stream or a forked transcript counts once; subagents count" \
	"True ['branch', 'worktree']" "$(sed -n 2p <<<"$out")"
check "attribution: PR-title, prompt (placeholder NES-1234 ignored) and worktree's-branch tickets" \
	"branch→PR title prompt ['branch', \"worktree's branch\"] True" "$(sed -n 3p <<<"$out")"
check "attribution: work-item rules match the first prompt without storing it; four named tickets is multi" "True True" "$(sed -n 4p <<<"$out")"
check "attribution: the total is every unique reply once" "True 1" "$(sed -n 5p <<<"$out")"
check "attribution: no prompt text in the caches" "False False False" "$(sed -n 6p <<<"$out")"
check "Tickets Cost column (ticket_costs) equals the report's alloc sums for a prompt- and a PR-title-attributed ticket" \
	"$(sed -n 7p <<<"$out" | cut -d' ' -f1)" "$(sed -n 7p <<<"$out" | cut -d' ' -f2)"
out=$(cx py "$HERE/rexinbox-data" cost --json | py -c 'import json,sys; d=json.load(sys.stdin); print(json.dumps({k: round(d[k]["cost"], 6) for k in ("NES-555", "NES-777")}, separators=(",", ":")))')
check "rexinbox cost --json equals the Tickets Cost column for the same tickets" "$(sed -n 7p <<<"$(cx py - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
c = m.ticket_costs(refresh=False)
for _ in range(6): print()
print(json.dumps({k: round(c[k], 6) for k in ("NES-555", "NES-777")}, separators=(",", ":")))
EOF
)")" "$out"
out=$(cx py "$HERE/rexinbox-data" cost --by item | tail -n +2 | awk '{print $1}' | sort | tr '\n' ' ')
check "rexinbox cost --by item lists work items by cost" "Multi-ticket Showcase " "$out"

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
out=$(REXINBOX_HOME="$sr" XDG_CACHE_HOME="$T/sr/xdg" REXINBOX_LINEAR_ENV_FILE="$T/none" LINEAR_API_KEY= py - "$HERE/rexinbox-data" <<'EOF'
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

# --- throughput: tickets done per ISO week from a cached Linear answer (no network) --
mkdir -p "$T/tp/rexinbox"
py - "$T/tp/rexinbox/done.json" <<'EOF'
import json, sys, time
done = [("A-1", "2026-12-09T10:00:00Z"), ("A-2", "2026-12-07T00:30:00Z"), ("A-3", "2026-12-06T23:59:00Z"),
        ("A-4", "2026-11-25T12:00:00Z"), ("A-5", "2026-11-18T12:00:00Z"), ("A-6", "2026-11-11T12:00:00Z"),
        ("A-7", "2026-11-11T13:00:00Z"), ("A-8", "2026-10-01T12:00:00Z"), ("A-9", "2026-09-15T12:00:00Z"),
        ("A-0", "2025-01-01T12:00:00Z")]
json.dump({"at": time.time(), "query": ["me", 26], "error": None,
           "done": [{"id": i, "title": i, "done": d} for i, d in done]}, open(sys.argv[1], "w"))
EOF
out=$(TZ=UTC XDG_CACHE_HOME="$T/tp" REXINBOX_LINEAR_ASSIGNEE=me py - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys
from datetime import date
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
tp = m.throughput(today=date(2026, 12, 10), refresh_usage=False)
w = tp["weeks"]
print(len(w), w[0]["monday"], w[-1]["monday"], w[-1]["partial"], w[-2]["partial"])
print([(x["monday"][5:], x["done"]) for x in w if x["done"]])
print([x["avg4"] for x in w[-6:]])
print(tp["compare"])
print(m.trailing_avg([1, 2, 3, 4, 5, 100]))
rows = m.throughput_rows(tp)
print(rows[-1]["bar"], rows[-1]["detail"], rows[-1]["cells"][-1])
print(m.month_compare([], date(2027, 1, 31)))
EOF
)
check "throughput: 26 ISO weeks, Monday-based, oldest first; only this week is partial" \
	"26 2026-06-15 2026-12-07 True False" "$(sed -n 1p <<<"$out")"
check "throughput: a Sunday 23:59 finish lands in the week before, Monday 00:30 in this one" \
	"[('09-14', 1), ('09-28', 1), ('11-09', 2), ('11-16', 1), ('11-23', 1), ('11-30', 1), ('12-07', 2)]" "$(sed -n 2p <<<"$out")"
check "throughput: trailing 4-week average; this (running) week shows the 4 before it" \
	"[0.0, 0.5, 0.75, 1.0, 1.25, 1.25]" "$(sed -n 3p <<<"$out")"
check "throughput: this month vs the three before, with the pace" \
	"Dec so far: 3 (day 10 of 31, on pace for 9)  ·  Sep 1  Oct 1  Nov 4  ·  3-month avg 2/month" "$(sed -n 4p <<<"$out")"
check "throughput: no average until four weeks exist" "[None, None, None, 2.5, 3.5, 3.5]" "$(sed -n 5p <<<"$out")"
check "throughput: the bar row scales to the busiest week and lists the week's tickets" \
	"[2, 2, 1.25] A-1 A-2 [['so far', 'dim']]" "$(sed -n 6p <<<"$out")"
check "throughput: month compare across a year boundary" \
	"Jan so far: 0 (day 31 of 31, on pace for 0)  ·  Oct 0  Nov 0  Dec 0  ·  3-month avg 0/month" "$(sed -n 7p <<<"$out")"
out=$(TZ=UTC HOME="$T/tp" XDG_CACHE_HOME="$T/tp" py "$HERE/rexinbox-data" throughput --json | py -c 'import json,sys; d=json.load(sys.stdin); print(len(d["weeks"]), sum(w["done"] for w in d["weeks"]), d["error"])')
check "throughput subcommand: JSON from the cache, no Linear call" "26 9 None" "$out"

# --- throughput usage: weekly Claude tokens and cost from transcripts, via the shared ai_stats parser --
mkdir -p "$T/uh/.claude/projects/-w"
py - "$T/uh/.claude/projects/-w/s1.jsonl" <<'EOF'
import json, sys
def line(ts, mid, model, inp, out, cw, cr):
    return json.dumps({"timestamp": ts, "cwd": "/w", "sessionId": "s1", "requestId": "r" + mid,
                       "message": {"id": mid, "role": "assistant", "model": model, "content": [],
                                   "usage": {"input_tokens": inp, "output_tokens": out,
                                             "cache_creation_input_tokens": cw, "cache_read_input_tokens": cr}}})
with open(sys.argv[1], "w") as f:
    f.write("\n".join([line("2026-12-01T10:00:00Z", "m1", "claude-opus-5-5", 1000, 2000, 3000, 40000),
                       line("2026-12-08T10:00:00Z", "m2", "claude-opus-5-5", 10, 100, 0, 0),
                       line("2026-12-08T10:00:01Z", "m2", "claude-opus-5-5", 10, 500, 0, 0),
                       line("2026-12-09T10:00:00Z", "m3", "claude-haiku-5-5", 4490, 0, 0, 0)]) + "\n")
EOF
out=$(TZ=UTC HOME="$T/uh" XDG_CACHE_HOME="$T/tp" py - "$HERE/rexinbox-data" <<'EOF'
import importlib.machinery, importlib.util, json, sys
from datetime import date
loader = importlib.machinery.SourceFileLoader("rexinbox_data", sys.argv[1])
spec = importlib.util.spec_from_loader("rexinbox_data", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
m.scan_all()
tp = m.throughput(today=date(2026, 12, 10), refresh_usage=False)
w = {x["monday"]: x for x in tp["weeks"]}
a, b = w["2026-11-30"], w["2026-12-07"]
print(w["2026-11-23"]["usage"], a["usage"], b["usage"])
print(a["kinds"], a["tokens"], b["kinds"], b["tokens"])
price = lambda model, i, o, cw, cr: m.ai_stats.cost_usd(model, {"input_tokens": i, "output_tokens": o, "cache_creation_input_tokens": cw, "cache_read_input_tokens": cr})
print(round(a["cost"], 6) == round(price("claude-opus-5-5", 1000, 2000, 3000, 40000), 6),
      round(b["cost"], 6) == round(price("claude-opus-5-5", 10, 500, 0, 0) + price("claude-haiku-5-5", 4490, 0, 0, 0), 6))
print(b["models"], b["tokens_per_done"], round(b["cost_per_done"], 6) == round(b["cost"] / 2, 6))
cells = m.usage_cells(a, False)
import re
print(cells[0][0][0][0], cells[2][0][0][0], cells[3][0][0], bool(re.fullmatch(r"\$0\.\d\d/t", cells[1][0][0])), m.usage_cells(w["2026-11-23"], False)[0])
print(m.usage_cells(b, True)[0])
EOF
)
check "usage: weeks before the oldest transcript have no data; the week it starts in is partial" "none partial full" "$(sed -n 1p <<<"$out")"
check "usage: input, output, cache write and cache read apart; a streamed reply counts once (largest copy)" \
	"{'input': 1000, 'output': 2000, 'cache_write': 3000, 'cache_read': 40000} 46000 {'input': 4500, 'output': 500, 'cache_write': 0, 'cache_read': 0} 5000" "$(sed -n 2p <<<"$out")"
check "usage: cost is ai_stats.cost_usd, the shared price table" "True True" "$(sed -n 3p <<<"$out")"
check "usage: model mix and per-ticket-done tokens and cost" "{'haiku': 4490, 'opus': 510} 2500.0 True" "$(sed -n 4p <<<"$out")"
check "usage cells: a partial week is a lower bound (≥); cents under \$10; a week without data says so" \
	"≥ ≥ 46k/t True [['no data', 'dim']]" "$(sed -n 5p <<<"$out")"
check "usage cells: scanning while the first scan runs" "[['scanning…', 'dim']]" "$(sed -n 6p <<<"$out")"

if command -v cargo >/dev/null; then
	if cargo test --quiet --manifest-path "$HERE/Cargo.toml" >"$T/cargo.log" 2>&1; then
		check "rust: column fitting" ok ok
	else
		check "rust: column fitting" ok "$(tail -5 "$T/cargo.log")"
	fi
fi


finish
