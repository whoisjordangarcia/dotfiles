#!/bin/bash
# Which processes count as a dev server, and what gets moved. Needs only python3.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
command -v python3 >/dev/null || exit 77
PYTHONDONTWRITEBYTECODE=1 python3 - <<'PY'
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
loader = SourceFileLoader("dev_cap", "configs/dev-cap/dev-cap")
d = module_from_spec(spec_from_loader("dev_cap", loader))
loader.exec_module(d)
count = 0
def check(name, got, want):
    global count
    assert got == want, f"{name}: got {got!r}, want {want!r}"
    count += 1
nm = "/r/node_modules"
for cmd, want in {
    f"node {nm}/.bin/vite": True, f"node {nm}/.bin/vite dev --port 5174": True, f"node {nm}/vite/bin/vite.js": True,
    f"node {nm}/.bin/vite preview": True, f"node {nm}/.bin/vite build": False, f"node {nm}/.bin/vitest run": False,
    f"node --max-old-space-size=512 {nm}/.bin/next dev": True, f"node {nm}/.bin/next build": False,
    "next-server (v16.0.0)": True, f"node {nm}/wrangler/wrangler-dist/cli.js dev": True,
    f"node {nm}/.bin/wrangler deploy": False, f"{nm}/@cloudflare/workerd-linux-64/bin/workerd serve --binary": True,
    f"node -r x.js {nm}/.bin/astro dev": True, "bun run dev": False, "claude --resume": False,
    "node /x/_npx/tavily-mcp": False, "zsh": False, "": False,
}.items():
    check(cmd, d.is_dev_server(cmd.split(" ")), want)
rex, own = "/app.slice/rex-server.service", "/app.slice/site.service"
capped = "/devservers.slice/devserver-9-1.scope"
vite, other = ["node", f"{nm}/.bin/vite"], ["x"]
check("moves the server and its children, not the shell",
      d.plan({1: (0, rex, ["zsh"]), 2: (1, rex, vite), 3: (2, rex, other), 4: (1, rex, other)}), ({2: [2, 3]}, {}))
check("two servers get a scope each", d.plan({2: (1, rex, vite), 3: (1, rex, vite)}), ({2: [2], 3: [3]}, {}))
check("a server inside a server stays with the outer one",
      d.plan({2: (1, rex, vite), 3: (2, rex, vite)}), ({2: [2, 3]}, {}))
check("a server with its own unit is left alone", d.plan({2: (1, own, vite)}), ({}, {}))
check("a late child joins its server's scope", d.plan({9: (1, capped, vite), 10: (9, rex, other)}), ({}, {10: capped}))
check("sizes", (d.size("2G"), d.size("256M"), d.size("5")), (2 << 30, 256 << 20, 5))
print(f"All {count} tests passed")
PY
