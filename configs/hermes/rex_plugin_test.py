#!/usr/bin/env python3
"""Tests for the Hermes rex plugin (configs/hermes/plugins/rex).

No Rex server is touched: a fake runner answers each rex command line from a
script, and a fake clock makes the wait loop instant. Run via rex_plugin_test.sh.
"""

import importlib
import json
import logging
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "plugins"))
plugin = importlib.import_module("rex")
rexctl = importlib.import_module("rex.rexctl")
schemas = importlib.import_module("rex.schemas")
Rex, RexError, Settings, Result = rexctl.Rex, rexctl.RexError, rexctl.Settings, rexctl.Result

logging.disable(logging.CRITICAL)  # the handler logs the tracebacks it swallows
passed = 0


def check(name, cond, detail=""):
    global passed
    print(("✓ " if cond else "✗ ") + name + ("" if cond or not detail else f"\n    {detail}"))
    if not cond:
        raise SystemExit(1)
    passed += 1


def raises(fn, needle):
    try:
        fn()
    except RexError as e:
        return needle in str(e), str(e)
    return False, "no error raised"


S1 = "session:aaaaaaaa-0000-0000-0000-000000000001"
B_CLAUDE = "block:11111111-0000-0000-0000-00000000c1a0"
B_WAIT = "block:22222222-0000-0000-0000-00000000b10c"
B_SHELL = "block:33333333-0000-0000-0000-0000000005e1"


def rec(state, t, app="claude-code", **kw):
    return {"state": state, "app": app, "effective_app": app, "updated_at": t, **kw}


COLLECT = [
    {"session_id": S1, "session": "topics", "window": "budgeting", "block_id": B_CLAUDE,
     "title": "Budget review", "records": [rec("done", "2026-12-10T10:00:00Z")]},
    {"session_id": S1, "session": "topics", "window": "homeassistant", "block_id": B_WAIT,
     "title": "Fix automations", "records": [rec("blocked", "2026-12-10T09:00:00Z", kind="permission")]},
    {"session_id": S1, "session": "topics", "window": "scratch", "block_id": B_SHELL,
     "title": "zsh", "records": []},
]


class FakeRex:
    """Answers rex argv from handlers; records every call."""

    def __init__(self, routes=None):
        self.calls = []
        self.routes = routes or {}

    def __call__(self, argv, stdin, timeout):
        self.calls.append((list(argv), stdin))
        args = argv[argv.index("--color=never") + 1:]
        if args[:1] == ["-S"]:
            args = args[2:]
        for key, fn in self.routes.items():
            if args[:len(key)] == list(key):
                out = fn(args, stdin)
                return out if isinstance(out, Result) else Result(0, out, "")
        if args[0] == "do":
            return Result(0, json.dumps(COLLECT), "")
        if args[0] == "capture":
            return Result(0, "line1\nline2\n❯ \n\n\n", "")
        return Result(0, "", "")

    def argvs(self, verb):
        return [a for a, _ in self.calls if verb in a]


class Clock:
    def __init__(self):
        self.t = 0.0

    def now(self):
        return self.t

    def sleep(self, s):
        self.t += s


def make(routes=None, **settings):
    fake, clock = FakeRex(routes), Clock()
    s = Settings(**{"default_host": "mac-mini", **settings})
    return Rex(s, runner=fake, sleep=clock.sleep, now=clock.now), fake


# --- argv basics -------------------------------------------------------------

r, fake = make()
r.list_agents(None)
argv = fake.calls[0][0]
check("every call disables autostart (no stray server in the container)", "--autostart=false" in argv, argv)
check("default host is passed with -S", argv[argv.index("-S") + 1] == "mac-mini", argv)
check("list uses the Lua collector in one call", argv[-3] == "do" and argv[-2].endswith("collect.lua"), argv)

r, fake = make(default_host="")
r.list_agents(None)
check("empty default host talks to the local server (no -S)", "-S" not in fake.calls[0][0])

r, fake = make()
r.list_agents("Atelier")
check("explicit host wins", fake.calls[0][0][fake.calls[0][0].index("-S") + 1] == "Atelier")

ok, msg = raises(lambda: make()[0].list_agents("--evil"), "invalid host")
check("host that looks like a flag is refused", ok, msg)
ok, msg = raises(lambda: make(allowed_hosts=["mac-mini"])[0].list_agents("omarchy"), "not in allowed_hosts")
check("allowed_hosts restricts hosts", ok, msg)
r, fake = make(allowed_hosts=["Mac-Mini"])
r.list_agents("mac-mini")
check("allowed_hosts matches case-insensitively", len(fake.calls) == 1)

# --- listing -----------------------------------------------------------------

r, _ = make()
out = r.list_agents(None)
check("shells without status are hidden by default", out["count"] == 2, out)
check("waiting agents are listed first", out["agents"][0]["block_id"] == B_WAIT, out["agents"][0])
check("blocked is shown as waiting with its kind",
      out["agents"][0]["status"] == "waiting" and out["agents"][0]["kind"] == "permission")
check("rows carry tab name and title", out["agents"][1]["window"] == "budgeting"
      and out["agents"][1]["title"] == "Budget review")
check("include_all lists plain terminals too", make()[0].list_agents(None, True)["count"] == 3)

r, _ = make({("do",): lambda a, i: "{}"})
check("an empty server (Lua {} for []) lists nothing", r.list_agents(None)["count"] == 0)

st = rexctl.status_of([rec("working", "t1", id="sub/task"), rec("done", "t0")])
check("the root record (no id) decides the status", st["status"] == "done", st)
check("unknown states read as idle", rexctl.status_of([rec("dancing", "t")])["status"] == "idle")

# --- resolving a block -------------------------------------------------------

r, _ = make()
check("resolve by full id", r.resolve("mac-mini", B_CLAUDE)["window"] == "budgeting")
check("resolve by id suffix", r.resolve("mac-mini", "0000c1a0")["block_id"] == B_CLAUDE)
check("resolve by tab name, any case", r.resolve("mac-mini", "HomeAssistant")["block_id"] == B_WAIT)
check("resolve by title", r.resolve("mac-mini", "Budget review")["block_id"] == B_CLAUDE)
ok, msg = raises(lambda: r.resolve("mac-mini", "nothing-like-this"), "no block matching")
check("unknown block names the fix", ok, msg)
ok, msg = raises(lambda: r.resolve("mac-mini", "0000"), "no block matching")
check("short suffixes (<6) do not match ids", ok, msg)
ok, msg = raises(lambda: r.resolve("mac-mini", "a"), "matches 2 blocks")
check("ambiguous substring lists candidates", ok, msg)

# --- reading -----------------------------------------------------------------

r, fake = make()
out = r.read(None, "budgeting", lines=2)
cap = fake.argvs("capture")[0]
check("read captures the resolved block, trimmed and unwrapped",
      cap[cap.index("-b") + 1] == B_CLAUDE and "--trim" in cap and "--unwrap" in cap, cap)
check("read returns only the last N lines without trailing blanks", out["output"] == "line2\n❯", repr(out["output"]))
RULE = "─" * 80
SCREEN = "\n".join(["❯ fix it", "", "⏺ PING", "", "✻ Worked for 0s", "", RULE, "❯", RULE,
                     "  💻 o5.5 (m) • $0.39", "  dotfiles • +81 -10", "  ⏵⏵ auto mode on", ""])
check("Claude's input box and statusline are cut", rexctl.strip_claude_footer(SCREEN).rstrip().endswith("✻ Worked for 0s"),
      rexctl.strip_claude_footer(SCREEN))
ASKING = "\n".join(["⏺ Bash(rm -rf build)", RULE, " Do you want to proceed?", " ❯ 1. Yes", "   2. No", ""])
check("a permission question is kept (no input box to cut)", rexctl.strip_claude_footer(ASKING) == ASKING)
check("plain text passes through", rexctl.strip_claude_footer("a\nb") == "a\nb")

r, _ = make({("capture",): lambda a, i: SCREEN})
check("read cuts the footer for Claude blocks", r.read(None, "budgeting")["output"].endswith("✻ Worked for 0s"))
check("raw read keeps it", r.read(None, "budgeting", raw=True)["output"].endswith("auto mode on"))
r, _ = make({("capture",): lambda a, i: SCREEN}, allow_any_block=True)
check("non-Claude blocks are never cut", r.read(None, "scratch")["output"].endswith("auto mode on"))

check("tail_lines caps characters", rexctl.tail_lines("x" * 50, 5, 10) == "…" + "x" * 10)

# --- starting Claude ---------------------------------------------------------

NEW = json.dumps({"session_id": "session:new", "initial_windows": [{"block_ids": ["block:new"]}]})
TIMED_OUT = Result(1, "", "Error: wait timed out after 3s")

r, fake = make({("new",): lambda a, i: NEW, ("wait",): lambda a, i: TIMED_OUT})
out = r.start_claude(None, "~/dev/dotfiles", "-fix the tests")
new = fake.argvs("new")[0]
cmd = new[new.index("--", new.index("new")) + 1:]
check("start runs claude through the cd wrapper", cmd[:3] == ["sh", "-c", rexctl.LAUNCH_SH] and cmd[4] == "~/dev/dotfiles", cmd)
check("prompt is passed after -- so a leading dash is not a flag", cmd[-3:] == ["claude", "--", "-fix the tests"], cmd)
check("~ paths are not given to --cwd (rex would not expand them)", "--cwd" not in new, new)
check("default label comes from the folder", new[new.index("new") + 1] == "claude-dotfiles", new)
check("start returns ids and the first screen", out["block_id"] == "block:new" and out["started"] and "screen" in out, out)

r, fake = make({("new",): lambda a, i: NEW, ("wait",): lambda a, i: TIMED_OUT})
r.start_claude(None, "/srv/app")
new = fake.argvs("new")[0]
check("absolute cwd is also passed to --cwd", new[new.index("--cwd") + 1] == "/srv/app", new)

r, fake = make({("new",): lambda a, i: NEW, ("wait",): lambda a, i: TIMED_OUT}, claude_command=["claude", "--model", "x"])
r.start_claude(None)
new = fake.argvs("new")[0]
check("claude_command setting is used and default_cwd fills in", new[-3:] == ["claude", "--model", "x"] and "~" in new, new)

r, _ = make({("new",): lambda a, i: NEW,
             ("wait",): lambda a, i: Result(97, '{"exit_code":97,"error":"exit status 97"}\n', "Error: exit status 97")})
ok, msg = raises(lambda: r.start_claude(None, "~/nope"), "no such directory")
check("a missing directory is reported, not silently started in $HOME", ok, msg)

r, _ = make({("new",): lambda a, i: NEW, ("wait",): lambda a, i: Result(127, '{"exit_code":127}', "")})
ok, msg = raises(lambda: r.start_claude(None), "exit 127")
check("claude dying at launch is reported with its exit code", ok, msg)

r, _ = make({("new",): lambda a, i: NEW, ("wait",): lambda a, i: Result(3, "", "not found")})
ok, msg = raises(lambda: r.start_claude(None), "exited right after starting")
check("a block already gone when wait starts counts as an early exit", ok, msg)

r, fake = make({("new",): lambda a, i: NEW,
                ("wait",): lambda a, i: Result(97, '{"exit_code":97,"error":"exit status 97"}\n', "")})
raises(lambda: r.start_claude(None, "~/nope"), "no such directory")
check("a failed start kills the session it created", fake.argvs("kill") and fake.argvs("kill")[0][-1] == "session:new",
      fake.argvs("kill"))
r, fake = make({("new",): lambda a, i: NEW, ("wait",): lambda a, i: TIMED_OUT})
r.start_claude(None, "~/dev")
check("a good start kills nothing", not fake.argvs("kill"))

ok, msg = raises(lambda: make()[0].start_claude(None, label="bad label!"), "invalid label")
check("labels are validated", ok, msg)

# --- sending -----------------------------------------------------------------

r, fake = make()
out = r.send(None, "budgeting", "now add tests\nplease")
send = fake.argvs("send")[0]
check("text goes over stdin, never argv", fake.calls[-1][1] == "now add tests\nplease"
      and "now add tests\nplease" not in send, send)
check("send submits by default and targets the block", "--submit" in send and send[send.index("-b") + 1] == B_CLAUDE, send)

r, fake = make()
r.send(None, B_WAIT, keys=["1", "enter"])
check("keys go through send-key", fake.argvs("send-key")[0][-2:] == ["1", "enter"])
check("keys alone send no text", not fake.argvs("send") or all("send-key" in a for a in fake.argvs("send")))

r, fake = make()
r.send(None, "budgeting", "draft", submit=False)
check("submit=false types without Enter", "--submit" not in fake.argvs("send")[0])

ok, msg = raises(lambda: make()[0].send(None, "scratch", "rm -rf ~"), "not running Claude Code")
check("refuses to type into a non-Claude block", ok, msg)
r, fake = make(allow_any_block=True)
r.send(None, "scratch", "ls")
check("allow_any_block lifts that guard", fake.argvs("send"))
ok, msg = raises(lambda: make()[0].send(None, "budgeting", keys=["--help"]), "invalid key")
check("keys that look like flags are refused", ok, msg)
ok, msg = raises(lambda: make()[0].send(None, "budgeting"), "nothing to send")
check("empty send is refused", ok, msg)

# --- waiting -----------------------------------------------------------------


def status_seq(*states):
    seq = list(states)

    def route(a, i):
        state, t = seq.pop(0) if len(seq) > 1 else seq[0]
        return json.dumps({"records": [rec(state, t)]})
    return route


r, fake = make({("block", "call"): status_seq(("working", "t1"), ("working", "t2"), ("done", "t3"))})
out = r.wait(None, "budgeting", timeout=60)
check("wait polls until the agent settles", out["status"] == "done" and not out["timed_out"]
      and len(fake.argvs("program_status")) == 3, out)
check("wait returns the last lines", out["output"] == "line1\nline2\n❯")

r, _ = make({("block", "call"): status_seq(("working", "t1"))})
out = r.wait(None, "budgeting", timeout=10)
check("wait gives up at the timeout", out["timed_out"] and out["status"] == "working", out)

r, fake = make({("block", "call"): status_seq(("done", "2026-12-10T10:00:00Z"), ("working", "t2"), ("done", "t3"))})
out = r.send(None, "budgeting", "go on", wait_seconds=60)
check("send+wait ignores the previous turn's done and waits for the new one",
      out["status"] == "done" and len(fake.argvs("program_status")) == 3, out)

r, _ = make({("block", "call"): status_seq(("done", "2026-12-10T10:00:00Z"))})
out = r.send(None, "budgeting", "go on", wait_seconds=60)
check("send+wait returns after the grace period if the status never moves",
      not out["timed_out"] and out["waited_s"] <= 18, out)

r, _ = make({("block", "call"): lambda a, i: Result(1, "", "Error: block not found")})
check("wait reports a closed block as gone", r.wait(None, "budgeting")["status"] == "gone")

# --- registration and handlers ----------------------------------------------


class Ctx:
    def __init__(self, cfg):
        self.cfg, self.tools = cfg, {}

    def get_config(self, key, default=None):
        return self.cfg.get(key, default)

    def register_tool(self, **kw):
        self.tools[kw["name"]] = kw


ctx = Ctx({"default_host": "mac-mini"})
plugin.register(ctx)
manifest = (Path(plugin.__file__).parent / "plugin.yaml").read_text()
declared = [ln.strip()[2:] for ln in manifest.split("provides_tools:")[1].split("config_schema:")[0].splitlines()
            if ln.strip().startswith("- ")]
check("registered tools match provides_tools in plugin.yaml", sorted(ctx.tools) == sorted(declared),
      f"{sorted(ctx.tools)} vs {declared}")
check("every tool is in the rex toolset", {t["toolset"] for t in ctx.tools.values()} == {"rex"})
check("schemas name their own tool", all(ctx.tools[n]["schema"]["name"] == n for n in ctx.tools))

handlers = plugin.make_handlers(lambda k, d: {"default_host": "mac-mini"}.get(k, d),
                                factory=lambda s: Rex(s, runner=FakeRex()))
res = json.loads(handlers["rex_list_agents"]({}))
check("handler returns JSON", res["count"] == 2, res)
res = json.loads(handlers["rex_read"]({"block": "nope-nope"}))
check("handler turns RexError into {error}", "error" in res and "no block" in res["error"], res)


def boom(s):
    raise ValueError("kaboom")


res = json.loads(plugin.make_handlers(lambda k, d: d, factory=boom)["rex_hosts"]({}))
check("handler never raises on unexpected errors", res == {"error": "ValueError: kaboom"}, res)
check("an empty claude_command setting falls back to claude",
      Settings.from_lookup(lambda k, d: [] if k == "claude_command" else d).claude_command == ["claude"])
ok, msg = raises(lambda: Settings.from_lookup(lambda k, d: ["claude", ""] if k == "claude_command" else d), "claude_command")
check("a claude_command with blank parts is refused", ok, msg)

HOSTS = {"hosts": [{"label": "mac-mini", "status": "reachable"},
                   {"label": "Omarchy", "status": "not reachable from here", "detail": "dial tcp: timeout"}]}
r, fake = make({("hosts",): lambda a, i: json.dumps(HOSTS)}, allowed_hosts=["mac-mini"])
check("rex_hosts filters by allowed_hosts", r.hosts() == [{"host": "mac-mini", "status": "reachable"}])
r, fake = make({("hosts",): lambda a, i: json.dumps(HOSTS)})
check("rex_hosts keeps the failure detail", r.hosts()[1]["detail"] == "dial tcp: timeout")

print(f"All {passed} tests passed")
