#!/bin/bash
# The desktop MCP server answers without a screen service, and its error says what is wrong. Needs only python3.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[[ "$OSTYPE" == linux* ]] && command -v python3 >/dev/null || exit 77
PYTHONDONTWRITEBYTECODE=1 python3 - <<'PY'
import json, re, subprocess, sys
source = open("configs/agent-screens/desktop_mcp.py").read()
source = re.sub(r'^SOCK = .*$', 'SOCK = "/nonexistent/ctl.sock"', source, flags=re.M)
p = subprocess.Popen([sys.executable, "-c", source], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
def rpc(rid, method, **params):
    p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": rid, "method": method, "params": params}) + "\n")
    p.stdin.flush()
    return json.loads(p.stdout.readline())
count = 0
def check(name, ok):
    global count
    assert ok, name
    count += 1
check("initialize", "private screen" in rpc(1, "initialize")["result"]["instructions"])
tools = {t["name"]: t for t in rpc(2, "tools/list")["result"]["tools"]}
check("tools", {"screen_info", "close_screen", "screenshot", "click", "type_text", "open_url", "launch"} <= set(tools))
check("schema", tools["click"]["inputSchema"]["required"] == ["x", "y"])
r = rpc(3, "tools/call", name="screen_info", arguments={})["result"]
check("no service is a tool error that names it", r["isError"] and "agent-screens" in r["content"][0]["text"])
check("closing without a screen is fine", "no screen" in rpc(4, "tools/call", name="close_screen")["result"]["content"][0]["text"])
check("unknown method", rpc(5, "nope")["error"]["code"] == -32601)
p.stdin.close()
check("exits with its session", p.wait(5) == 0)
tokens = dict(l.split(": ") for l in open("configs/agent-screens/tokens.cfg").read().splitlines())
limit = int(re.search(r'"AGENT_SCREENS_MAX", "(\d+)"', open("configs/agent-screens/agent-screens").read())[1])
check("the viewer knows every screen", tokens == {f"screen{n}": f"127.0.0.1:{5910 + n}" for n in range(1, limit + 1)})
print(f"All {count} tests passed")
PY
