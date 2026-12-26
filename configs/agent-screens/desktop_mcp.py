#!/usr/bin/python3
"""Desktop MCP server: lets an agent see and drive its own private screen. Adapted from t3os (MIT, see LICENSE-t3os).

One of these runs per agent session. The first tool that needs a screen asks the agent-screens daemon for one over a
connection that stays open; the daemon removes the screen when it closes, even if this process is killed. A screen
that no tool used for 30 minutes is given back, because sessions can stay open for days and there are few screens.

Standard library only. Registered by script/agent-screens/setup.sh.
"""

import base64
import glob
import inspect
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import uuid

SOCK = f"/run/user/{os.getuid()}/agent-screens/ctl.sock"
VIEW_PORT = 6081
IDLE = int(os.environ.get("AGENT_SCREENS_IDLE", "1800"))
BUTTONS = {"left": "1", "middle": "2", "right": "3"}
SCROLL = {"up": "4", "down": "5", "left": "6", "right": "7"}

INSTRUCTIONS = """A private screen for this session, for GUI apps and for looking at a page as a person sees it. It
starts at your first desktop tool call. It has a new, signed-out browser profile: for a site that needs the user's
login, use the browse tools instead. Shells stay headless; start GUI apps with the launch tool, or prefix a shell
command with the DISPLAY from screen_info. Call close_screen as soon as you are done: there are only a few screens."""

screen: dict = {}  # n, display, conn, io once this session has a screen
lock = threading.RLock()  # tools can run in parallel; they share one screen
notices: list[str] = []  # told to the agent once, in the next tool result
used = time.monotonic()
busy = 0  # tool calls running now


class Image:
    """A PNG tool result."""

    def __init__(self, data: bytes) -> None:
        self.data = data


def ask(msg: dict) -> dict:
    """Sends one request on this session's daemon connection. Call with lock held."""
    if "conn" not in screen:
        conn = socket.socket(socket.AF_UNIX)
        try:
            conn.connect(SOCK)
        except OSError as error:
            conn.close()
            raise RuntimeError(f"the screen service does not answer ({error}). "
                               "Check: systemctl --user status agent-screens") from None
        screen["conn"], screen["io"] = conn, conn.makefile("rw")
    try:
        screen["io"].write(json.dumps(msg) + "\n")
        screen["io"].flush()
        line = screen["io"].readline()
    except OSError:
        line = ""
    if not line:
        drop()
        raise RuntimeError("the screen service restarted and removed this screen. Call screen_info for a new one.")
    reply = json.loads(line)
    if "error" in reply:
        if "n" not in screen:
            drop()
        raise RuntimeError(reply["error"])
    return reply


def drop() -> None:
    """Closes the daemon connection, which removes this session's screen."""
    if "conn" in screen:
        for end in (screen["io"], screen["conn"]):
            try:
                end.close()
            except OSError:
                pass
    screen.clear()


def alive() -> bool:
    """Whether the daemon still holds our connection and the X server answers."""
    try:
        if screen["conn"].recv(1, socket.MSG_PEEK | socket.MSG_DONTWAIT) == b"":
            return False
    except BlockingIOError:
        pass
    except OSError:
        return False
    with socket.socket(socket.AF_UNIX) as probe:
        probe.settimeout(2)
        try:
            probe.connect(f"/tmp/.X11-unix/X{100 + screen['n']}")
        except OSError:
            return False
    return True


def display() -> str:
    """This session's display. Gets a screen on first use."""
    with lock:
        lost = "n" in screen and not alive()
        if lost:
            drop()
        if "n" not in screen:
            with open(f"/proc/{os.getppid()}/comm") as f:
                agent = f.read().strip()
            screen.update(ask({"op": "create", "label": f"{agent} in {os.path.basename(os.getcwd())}"}))
            if lost:
                notices.append(f"Your old screen is gone. This is a new, empty one: DISPLAY={screen['display']}. "
                               "Start your apps again.")
        return screen["display"]


def told(text: str = "ok") -> str:
    """A tool's reply, plus any notice the agent has not seen yet."""
    with lock:
        extra = notices[:]
        notices.clear()
    return "\n".join([text, *extra])


def run(*args: str, timeout: float = 30) -> bytes:
    """Runs a command on this session's screen and returns its stdout."""
    out = subprocess.run(args, env={**os.environ, "DISPLAY": display()}, capture_output=True, timeout=timeout)
    if out.returncode != 0:
        raise RuntimeError(out.stderr.decode(errors="replace").strip() or f"{args[0]} failed")
    return out.stdout


def spawn(args: list[str]) -> str:
    """Starts a GUI program in the screen's slice, in the session's working directory. Returns its unit."""
    with lock:
        display()
        unit = f"agent-screen-{screen['n']}-{uuid.uuid4().hex[:8]}.service"
        ask({"op": "run", "argv": args, "cwd": os.getcwd(), "unit": unit})
    return unit


def browser() -> str:
    """Newest Chrome for Testing that a tool downloaded, or an installed one."""
    home = os.path.expanduser("~")
    found = sorted(glob.glob(f"{home}/.agent-browser/browsers/chrome-*/chrome"),
                   key=lambda p: [int(x) for x in re.findall(r"\d+", os.path.basename(os.path.dirname(p)))])
    for name in ("google-chrome-stable", "google-chrome", "chromium", "brave-browser"):
        if found:
            break
        found = [p for p in [shutil.which(name)] if p]
    if not found:
        raise RuntimeError("no Chrome or Chromium found")
    return found[-1]


def address() -> str:
    """This machine's address on its own network."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        try:
            probe.connect(("192.0.2.1", 9))  # sends nothing, only picks the route
            return probe.getsockname()[0]
        except OSError:
            return os.uname().nodename


def xprop(d: str, *args: str) -> str | None:
    out = subprocess.run(["xprop", *args], env={**os.environ, "DISPLAY": d}, capture_output=True,
                         text=True, timeout=10)
    return out.stdout if out.returncode == 0 else None


def app_windows(d: str, first_only: bool = False) -> list[str] | None:
    """Top-level app windows on display d as "id x y width height title" lines,
    None if the window manager is not up yet.
    Windows that close during the scan are skipped. first_only stops at the
    first app window."""
    env = {**os.environ, "DISPLAY": d}
    out = xprop(d, "-root", "_NET_CLIENT_LIST")
    if out is None:
        raise RuntimeError(f"cannot read windows on {d}")
    if "window id" not in out:
        return None  # no _NET_CLIENT_LIST yet: openbox is still starting
    rows = []
    for wid in re.findall(r"0x[0-9a-f]+", out.split("#", 1)[1]):
        kind = xprop(d, "-id", wid, "_NET_WM_WINDOW_TYPE")
        if kind is None or "_NET_WM_WINDOW_TYPE_DOCK" in kind:
            continue
        if first_only:
            return [wid]
        name = subprocess.run(["xdotool", "getwindowname", wid], env=env, capture_output=True, text=True, timeout=5)
        geo = subprocess.run(["xdotool", "getwindowgeometry", "--shell", wid], env=env, capture_output=True,
                             text=True, timeout=5)
        if name.returncode != 0 or geo.returncode != 0:
            continue
        g = dict(line.split("=", 1) for line in geo.stdout.split())
        rows.append(f"{wid} {g['X']} {g['Y']} {g['WIDTH']} {g['HEIGHT']} {name.stdout.strip()}")
    return rows


# ------------------------------------------------------------------ tools

TOOLS: dict = {}


def tool(fn):
    """Registers fn as an MCP tool. Its docstring is the description, and its
    typed parameters are the input schema."""
    types = {int: "integer", float: "number", str: "string"}
    params = inspect.signature(fn).parameters.values()
    TOOLS[fn.__name__] = (fn, {
        "name": fn.__name__,
        "description": inspect.cleandoc(fn.__doc__ or ""),
        "inputSchema": {"type": "object",
                        "properties": {p.name: {"type": types[p.annotation]} for p in params},
                        "required": [p.name for p in params if p.default is inspect.Parameter.empty]},
    })
    return fn


@tool
def screen_info() -> str:
    """Get this session's private screen: its DISPLAY for shell commands, and the address where the user can watch it
    or take over the mouse and keyboard."""
    d = display()
    if subprocess.run(["xdpyinfo", "-display", d], capture_output=True, timeout=5).returncode:
        raise RuntimeError(f"Cannot connect to screen {d}.")
    return told(f"Private screen {screen['n']}: DISPLAY={d}, 1440x900. The user can watch at http://{address()}:{VIEW_PORT}"
                f"/vnc.html?autoconnect=1&resize=scale&path=websockify%3Ftoken%3Dscreen{screen['n']} "
                "(it asks for the VNC password). Call close_screen when you are done.")


@tool
def close_screen() -> str:
    """Close this session's screen and every app on it. Do this as soon as you are done with it."""
    with lock:
        had = "n" in screen
        drop()
    return told("closed" if had else "there was no screen")


@tool
def screenshot():
    """Take a screenshot of the full screen (1440x900). Other tools use the pixel coordinates of this image."""
    image = Image(run("import", "-window", "root", "png:-"))
    try:
        hint = "" if app_windows(display(), first_only=True) else "No app windows on this screen yet."
    except Exception:  # the hint is optional; never fail the screenshot
        hint = ""
    note = told(hint).strip()
    return [image, note] if note else image


@tool
def click(x: int, y: int, button: str = "left", count: int = 1) -> str:
    """Move the mouse to (x, y) and click. button: left, middle, or right.
    count: 2 gives a double click."""
    run("xdotool", "mousemove", str(x), str(y), "click", "--repeat", str(count), BUTTONS[button])
    return told()


@tool
def move(x: int, y: int) -> str:
    """Move the mouse to (x, y) with no click. Use this for hover menus."""
    run("xdotool", "mousemove", str(x), str(y))
    return told()


@tool
def drag(x1: int, y1: int, x2: int, y2: int) -> str:
    """Drag with the left button from (x1, y1) to (x2, y2)."""
    run("xdotool", "mousemove", str(x1), str(y1), "mousedown", "1",
        "mousemove", str(x2), str(y2), "mouseup", "1")
    return told()


@tool
def type_text(text: str) -> str:
    """Type text into the window that has focus."""
    # It types about 140 characters per second. Leave room for a busy box.
    run("xdotool", "type", "--delay", "12", "--", text, timeout=30 + len(text) / 30)
    return told()


@tool
def key(keys: str) -> str:
    """Press keys. Use xdotool syntax. Examples: "Return", "ctrl+l", "alt+Tab".
    For keys in order, use "ctrl+a BackSpace"."""
    run("xdotool", "key", "--", *keys.split())
    return told()


@tool
def scroll(x: int, y: int, direction: str = "down", amount: int = 3) -> str:
    """Scroll at (x, y). direction: up, down, left, or right. amount: number of wheel steps."""
    run("xdotool", "mousemove", str(x), str(y), "click", "--repeat", str(amount), SCROLL[direction])
    return told()


@tool
def windows() -> str:
    """List the app windows on this screen. Each row gives: id, x, y, width, height, title."""
    rows = app_windows(display())
    if rows is None:
        return told("no windows yet. The screen is still starting.")
    return told("\n".join(rows) or "no windows")


@tool
def open_url(url: str) -> str:
    """Open a URL in a browser window on this screen. The profile is new and signed out."""
    d = display()
    profile = f"{os.path.expanduser('~')}/.cache/agent-screens/{int(d[1:]) - 100}/chrome"
    spawn([browser(), f"--user-data-dir={profile}", "--ozone-platform=x11", "--password-store=basic", "--no-first-run",
           "--no-default-browser-check", "--disable-dev-shm-usage", "--start-maximized", "--new-window", "--", url])
    return told("opened. Wait for it to load, then take a screenshot.")


@tool
def launch(command: str) -> str:
    """Start a GUI program on this screen, in a login shell in your working directory. Does not wait for it."""
    return told(f"started. Read output with: journalctl --user -u {spawn(['bash', '-lc', command])}")


@tool
def wait(seconds: float = 1.0) -> str:
    """Wait up to 30 seconds. Use this while a page or app loads."""
    time.sleep(min(seconds, 30))
    return told()


# ------------------------------------------------------------------ MCP over stdio

out_lock = threading.Lock()


def send(msg: dict) -> None:
    with out_lock:
        sys.stdout.write(json.dumps(msg) + "\n")
        sys.stdout.flush()


def content(result) -> list[dict]:
    """A tool's return value as MCP content blocks."""
    items = result if isinstance(result, list) else [result]
    return [{"type": "image", "data": base64.b64encode(i.data).decode(), "mimeType": "image/png"}
            if isinstance(i, Image) else {"type": "text", "text": str(i)} for i in items]


def call(rid, params: dict) -> None:
    """Runs one tool call and sends its result. Tool errors go back as an error result, not a protocol error."""
    global used, busy
    with lock:
        busy += 1
    try:
        fn = TOOLS[params["name"]][0]
        result = {"content": content(fn(**(params.get("arguments") or {})))}
    except Exception as e:
        result = {"content": [{"type": "text", "text": f"{type(e).__name__}: {e}"}], "isError": True}
    finally:
        with lock:
            busy -= 1
            used = time.monotonic()
    send({"jsonrpc": "2.0", "id": rid, "result": result})


def give_back() -> None:
    """Gives the screen back after IDLE seconds without a tool call."""
    while True:
        time.sleep(min(30, IDLE))
        with lock:
            if "n" in screen and not busy and time.monotonic() - used > IDLE:
                drop()
                notices.append(f"Your screen was closed after {IDLE // 60} minutes without use. This is a new, empty one.")


def serve() -> None:
    """Reads JSON-RPC requests from stdin, one per line. Tool calls run in
    their own threads, so a long wait does not block a screenshot."""
    threading.Thread(target=give_back, daemon=True).start()
    for line in sys.stdin:
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        rid, method, params = msg.get("id"), msg.get("method"), msg.get("params") or {}
        if rid is None or method is None:
            continue  # a notification, or a reply to us
        if method == "tools/call":
            threading.Thread(target=call, args=(rid, params), daemon=True).start()
            continue
        if method == "initialize":
            result = {"protocolVersion": params.get("protocolVersion", "2025-06-18"),
                      "capabilities": {"tools": {}}, "serverInfo": {"name": "desktop", "version": "1"},
                      "instructions": INSTRUCTIONS}
        elif method == "tools/list":
            result = {"tools": [schema for _, schema in TOOLS.values()]}
        elif method == "ping":
            result = {}
        else:
            send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": f"no method {method}"}})
            continue
        send({"jsonrpc": "2.0", "id": rid, "result": result})


if __name__ == "__main__":
    serve()
