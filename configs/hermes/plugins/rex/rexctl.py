"""Drive Claude Code in Rex on other machines through the rex CLI.

Everything goes through `rex -S HOST ...` (never ssh). The runner and clock are
injectable so the tests can script rex's replies; tool handlers live in
`handlers.py` and only translate JSON args to these calls.
"""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Optional, Sequence

COLLECT_LUA = Path(__file__).with_name("collect.lua")

# What program_status states mean to someone reading on a phone. Rex says to
# treat unknown states as idle.
FRIENDLY = {
    "working": "working",
    "blocked": "waiting",  # waiting for the user: a permission prompt, a question, a login
    "done": "done",
    "error": "error",
    "idle": "idle",
}
# Order for listings: what needs the user first.
_RANK = {"waiting": 0, "error": 1, "working": 2, "done": 3, "idle": 4, "none": 5}
SETTLED = {"done", "blocked", "error", "idle"}

# Exit code the launch wrapper uses for "no such directory".
EXIT_NO_DIR = 97

# Starts the agent in DIR. `rex new --cwd` neither expands ~ nor fails on a
# missing directory (it silently starts in $HOME), so cd here and fail loudly.
LAUNCH_SH = (
    'd=$1; shift; '
    'case $d in "~") d=$HOME ;; "~/"*) d=$HOME/${d#"~/"} ;; esac; '
    'cd -- "$d" 2>/dev/null || { printf "no such directory: %s\\n" "$d" >&2; exit ' + str(EXIT_NO_DIR) + '; }; '
    'exec "$@"'
)

_HOST_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$")
_REF_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9:._ -]{0,79}$")
_LABEL_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$")
_KEY_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9+_\[\]-]{0,31}$")
_RULE_RE = re.compile(r"^\s*─{20,}\s*$")


class RexError(Exception):
    """A failure to report to the model as {"error": ...}."""


@dataclass
class Result:
    rc: int
    stdout: str
    stderr: str


Runner = Callable[[Sequence[str], Optional[str], float], Result]


def subprocess_runner(argv: Sequence[str], stdin: Optional[str], timeout: float) -> Result:
    try:
        p = subprocess.run(list(argv), input=stdin, capture_output=True, text=True, timeout=timeout)
    except FileNotFoundError:
        raise RexError(f"rex not found: {argv[0]!r} (install the rex CLI or set rex_path)")
    except subprocess.TimeoutExpired:
        raise RexError(f"rex timed out after {timeout:.0f}s: {' '.join(argv[1:4])} ...")
    return Result(p.returncode, p.stdout, p.stderr)


@dataclass
class Settings:
    default_host: str = ""
    allowed_hosts: list = field(default_factory=list)
    claude_command: list = field(default_factory=lambda: ["claude"])
    default_cwd: str = "~"
    allow_any_block: bool = False
    rex_path: str = "rex"
    command_timeout: int = 30

    @classmethod
    def from_lookup(cls, get: Callable[[str, object], object]) -> "Settings":
        d = cls()
        s = cls(
            default_host=str(get("default_host", d.default_host) or ""),
            allowed_hosts=list(get("allowed_hosts", d.allowed_hosts) or []),
            claude_command=list(get("claude_command", d.claude_command) or d.claude_command),
            default_cwd=str(get("default_cwd", d.default_cwd) or d.default_cwd),
            allow_any_block=bool(get("allow_any_block", d.allow_any_block)),
            rex_path=str(get("rex_path", d.rex_path) or d.rex_path),
            command_timeout=int(get("command_timeout", d.command_timeout) or d.command_timeout),
        )
        if not s.claude_command or not all(isinstance(a, str) and a for a in s.claude_command):
            raise RexError("claude_command must be a non-empty list of strings")
        return s


def rex_available(rex_path: str = "rex") -> bool:
    return shutil.which(rex_path) is not None


def status_of(records) -> dict:
    """Summarize a block's program_status records (root record wins)."""
    if not records:
        return {"status": "none"}
    root = next((r for r in records if not r.get("id")), records[0])
    state = root.get("state") or "idle"
    out = {
        "status": FRIENDLY.get(state, "idle"),
        "state": state,
        "app": root.get("effective_app") or root.get("app") or "",
        "updated_at": root.get("updated_at", ""),
    }
    for k in ("kind", "msg", "progress"):
        if root.get(k) not in (None, ""):
            out[k] = root[k]
    return out


def is_claude(row: dict) -> bool:
    return "claude" in (row.get("app") or "").lower()


def strip_claude_footer(text: str) -> str:
    """Drop Claude Code's input box and everything under it (statusline, mode hints).

    The box is a rule line, the ❯ prompt, and another rule. While Claude asks for
    permission that box is replaced by the question, so nothing is cut then.
    """
    lines = text.split("\n")
    rules = [i for i, ln in enumerate(lines) if _RULE_RE.match(ln)]
    if len(rules) >= 2:
        a, b = rules[-2], rules[-1]
        if b > a + 1 and lines[a + 1].lstrip().startswith("❯"):
            return "\n".join(lines[:a])
    return text


def tail_lines(text: str, lines: int, max_chars: int) -> str:
    rows = text.rstrip("\n").split("\n")
    while rows and not rows[-1].strip():
        rows.pop()
    out = "\n".join(r.rstrip() for r in rows[-lines:])
    if len(out) > max_chars:
        out = "…" + out[-max_chars:]
    return out


class Rex:
    def __init__(self, settings: Settings, runner: Runner = subprocess_runner,
                 sleep: Callable[[float], None] = time.sleep, now: Callable[[], float] = time.monotonic):
        self.s = settings
        self.run = runner
        self.sleep = sleep
        self.now = now

    # --- plumbing ---------------------------------------------------------

    def host(self, host: Optional[str]) -> str:
        h = (host or self.s.default_host or "").strip()
        if not h:
            return ""  # the rex server on the machine Hermes runs on
        if not _HOST_RE.match(h):
            raise RexError(f"invalid host label {h!r}: use a label from rex_hosts")
        allowed = [a.lower() for a in self.s.allowed_hosts]
        if allowed and h.lower() not in allowed:
            raise RexError(f"host {h!r} is not in allowed_hosts ({', '.join(self.s.allowed_hosts)})")
        return h

    def rex(self, host: str, args: Sequence[str], stdin: Optional[str] = None,
            timeout: Optional[float] = None, check: bool = True) -> Result:
        # --autostart=false: in the container a bare `rex` would otherwise start
        # an empty local server instead of reporting that the host is missing.
        argv = [self.s.rex_path, "--autostart=false", "--color=never"]
        if host:
            argv += ["-S", host]
        argv += list(args)
        r = self.run(argv, stdin, float(timeout or self.s.command_timeout))
        if check and r.rc != 0:
            msg = (r.stderr or r.stdout).strip().splitlines()
            raise RexError(f"rex {' '.join(args[:2])} failed on {host or 'local'}: "
                           f"{msg[0] if msg else f'exit {r.rc}'}")
        return r

    def rex_json(self, host: str, args: Sequence[str], **kw):
        r = self.rex(host, args, **kw)
        try:
            return json.loads(r.stdout or "null")
        except json.JSONDecodeError:
            raise RexError(f"rex {' '.join(args[:2])} returned non-JSON output")

    # --- reading ----------------------------------------------------------

    def hosts(self) -> list:
        # hosts check ignores -S; it tries every host from here.
        data = self.rex_json("", ["hosts", "check", "--json"]) or {}
        allowed = [a.lower() for a in self.s.allowed_hosts]
        out = []
        for h in data.get("hosts", []):
            if allowed and str(h.get("label", "")).lower() not in allowed:
                continue
            row = {"host": h.get("label"), "status": h.get("status")}
            if h.get("detail"):
                row["detail"] = h["detail"]
            out.append(row)
        return out

    def blocks(self, host: str) -> list:
        data = self.rex_json(host, ["do", str(COLLECT_LUA), "--json"])
        if not isinstance(data, list):  # Lua's empty table encodes as {}
            data = []
        rows = []
        for b in data:
            row = {
                "block_id": b.get("block_id"),
                "session_id": b.get("session_id"),
                "session": b.get("session") or "",
                "window": b.get("window") or "",
                "title": b.get("title") or "",
            }
            row.update(status_of(b.get("records")))
            rows.append(row)
        return rows

    def list_agents(self, host: Optional[str], include_all: bool = False) -> dict:
        h = self.host(host)
        rows = [r for r in self.blocks(h) if include_all or r["status"] != "none"]
        rows.sort(key=lambda r: r.get("updated_at", ""), reverse=True)  # newest first...
        rows.sort(key=lambda r: _RANK.get(r["status"], 9))  # ...within each status (stable sort)
        return {"host": h or "local", "count": len(rows), "agents": rows}

    def resolve(self, host: str, ref: str) -> dict:
        """Find one block by full ID, ID suffix, tab (window) label, or title."""
        ref = (ref or "").strip()
        if not ref or not _REF_RE.match(ref):
            raise RexError("block is required: pass a block_id from rex_list_agents (or its tab name)")
        rows = self.blocks(host)
        low = ref.lower()
        tiers = [
            [r for r in rows if r["block_id"] == ref],
            [r for r in rows if len(ref) >= 6 and r["block_id"].lower().endswith(low)],
            [r for r in rows if r["window"].lower() == low],
            [r for r in rows if r["title"].lower() == low],
            [r for r in rows if low in r["title"].lower() or low in r["window"].lower()],
        ]
        for hits in tiers:
            if len(hits) == 1:
                return hits[0]
            if len(hits) > 1:
                names = ", ".join(f"{r['window'] or r['session']} ({r['block_id'][-8:]})" for r in hits[:6])
                raise RexError(f"{ref!r} matches {len(hits)} blocks: {names}. Pass a block_id.")
        raise RexError(f"no block matching {ref!r} on {host or 'local'}; call rex_list_agents")

    def capture(self, host: str, block_id: str, lines: int = 40, max_chars: int = 6000,
                claude: bool = False) -> str:
        r = self.rex(host, ["capture", "-s", block_id, "-b", block_id, "--trim", "--unwrap"])
        text = strip_claude_footer(r.stdout) if claude else r.stdout
        return tail_lines(text, max(1, min(int(lines), 400)), max_chars)

    def status(self, host: str, block_id: str) -> dict:
        data = self.rex_json(host, ["block", "call", "-s", block_id, "-b", block_id, "program_status"])
        return status_of((data or {}).get("records"))

    def read(self, host: Optional[str], block: str, lines: int = 40, raw: bool = False) -> dict:
        h = self.host(host)
        row = self.resolve(h, block)
        claude = is_claude(row) and not raw
        return {**_brief(row), "output": self.capture(h, row["block_id"], lines, claude=claude)}

    # --- acting -----------------------------------------------------------

    def start_claude(self, host: Optional[str], cwd: Optional[str] = None, prompt: Optional[str] = None,
                     label: Optional[str] = None) -> dict:
        h = self.host(host)
        cwd = (cwd or self.s.default_cwd or "~").strip()
        if "\x00" in cwd or "\n" in cwd:
            raise RexError("invalid cwd")
        if not label:
            base = re.sub(r"[^A-Za-z0-9._-]+", "-", cwd.rstrip("/").split("/")[-1] or "home").strip("-.")
            label = f"claude-{base or 'home'}"[:40]
        if not _LABEL_RE.match(label):
            raise RexError(f"invalid label {label!r}: letters, digits, . _ - only")

        cmd = list(self.s.claude_command)
        if prompt:
            cmd += ["--", prompt]  # `--` so a prompt starting with "-" is not read as a flag
        args = ["new", label, "--json"]
        if cwd.startswith("/"):
            args += ["--cwd", cwd]
        args += ["--", "sh", "-c", LAUNCH_SH, "sh", cwd] + cmd
        made = self.rex_json(h, args) or {}
        try:
            session_id = made["session_id"]
            block_id = made["initial_windows"][0]["block_ids"][0]
        except (KeyError, IndexError, TypeError):
            raise RexError("rex new did not return a session and block ID")

        # A missing directory or a broken claude exits at once. `rex wait --for`
        # prints the exit payload if it ended, and times out if it is running.
        w = self.rex(h, ["wait", "-s", block_id, block_id, "--for", "3s", "--json"], check=False, timeout=20)
        ended = _exit_payload(w)
        if ended is not None or w.rc == 3:
            # The program is gone but its session is not: remove what we made.
            self.rex(h, ["kill", session_id], check=False)
            code = (ended or {}).get("exit_code")
            if code == EXIT_NO_DIR:
                raise RexError(f"no such directory on {h or 'local'}: {cwd}")
            raise RexError(f"claude exited right after starting (exit {code if code is not None else '?'}); "
                           f"check claude_command and that claude is on PATH on {h or 'local'}")

        out = {"host": h or "local", "session": label, "session_id": session_id, "block_id": block_id,
               "cwd": cwd, "started": True}
        try:
            out["screen"] = self.capture(h, block_id, lines=15, max_chars=2000, claude=True)
        except RexError:
            pass
        return out

    def send(self, host: Optional[str], block: str, text: Optional[str] = None,
             keys: Optional[Sequence[str]] = None, submit: bool = True, wait_seconds: int = 0) -> dict:
        h = self.host(host)
        if not text and not keys:
            raise RexError("nothing to send: pass text and/or keys")
        for k in keys or []:
            if not isinstance(k, str) or not _KEY_RE.match(k):
                raise RexError(f"invalid key {k!r}: use names like enter, escape, ctrl+c, up, 1")
        row = self.resolve(h, block)
        if not self.s.allow_any_block and not is_claude(row):
            raise RexError(f"block {row['block_id'][-8:]} is not running Claude Code "
                           f"(status app: {row.get('app') or 'none'}); refusing to type into it")
        bid = row["block_id"]
        before = row.get("updated_at", "")
        if text:
            self.rex(h, ["send", "-s", bid, "-b", bid] + (["--submit"] if submit else []), stdin=text)
        if keys:
            self.rex(h, ["send-key", "-s", bid, "-b", bid] + list(keys))
        out = {**_brief(row), "sent": True}
        if wait_seconds and int(wait_seconds) > 0:
            out.update(self._wait(h, bid, int(wait_seconds), changed_since=before, claude=is_claude(row)))
        return out

    def wait(self, host: Optional[str], block: str, timeout: int = 120) -> dict:
        h = self.host(host)
        row = self.resolve(h, block)
        return {**_brief(row), **self._wait(h, row["block_id"], timeout, claude=is_claude(row))}

    def _wait(self, host: str, block_id: str, timeout: int, changed_since: Optional[str] = None,
              claude: bool = False, poll: float = 3.0, change_grace: float = 15.0) -> dict:
        """Wait until the agent stops working, then return its status and last lines.

        With changed_since (right after a send) the status must first move off the
        record it had before, or it still reads the previous turn's "done"; if it
        never moves within change_grace seconds, return what is there.
        """
        timeout = max(1, min(int(timeout), 1800))
        start = self.now()
        st = {"status": "none"}
        while True:
            try:
                st = self.status(host, block_id)
            except RexError as e:
                return {"status": "gone", "detail": str(e), "waited_s": round(self.now() - start)}
            elapsed = self.now() - start
            moved = changed_since is None or st.get("updated_at", "") != changed_since
            if st.get("state") in SETTLED or st["status"] == "none":
                if moved or elapsed >= change_grace:
                    break
            if elapsed >= timeout:
                return {**st, "timed_out": True, "waited_s": round(elapsed),
                        "output": self._safe_capture(host, block_id, claude)}
            self.sleep(poll)
        return {**st, "timed_out": False, "waited_s": round(self.now() - start),
                "output": self._safe_capture(host, block_id, claude)}

    def _safe_capture(self, host: str, block_id: str, claude: bool = False) -> str:
        try:
            return self.capture(host, block_id, lines=30, max_chars=4000, claude=claude)
        except RexError as e:
            return f"(could not read output: {e})"


def _brief(row: dict) -> dict:
    keep = ("block_id", "session_id", "session", "window", "title", "status", "state", "kind", "msg", "app")
    return {k: row[k] for k in keep if row.get(k) not in (None, "")}


def _exit_payload(r: Result):
    line = (r.stdout or "").strip().splitlines()
    if not line:
        return None
    try:
        data = json.loads(line[-1])
    except json.JSONDecodeError:
        return None
    return data if isinstance(data, dict) and "exit_code" in data else None

