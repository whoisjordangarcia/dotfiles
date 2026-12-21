#!/usr/bin/env python3
"""List Claude Code sessions whose last answer is a usage-limit message.

Reads ~/.claude/projects/**/*.jsonl (or $CLAUDE_PROJECTS_DIR) and prints a
compact table, newest first. --json emits the full records for scripting.

A session counts as limited when its last assistant text matches Claude's
limit notices ("You've hit your weekly limit · resets 10am (UTC)",
"You've hit your 5-hour limit ...", "You've hit your session limit ...",
"Claude AI usage limit reached", etc.). If a later user message exists the
session shows up as limited too until Claude answers again.
"""
from __future__ import annotations

import argparse
import glob
import json
import os
import re
import sys
import time
from pathlib import Path

PROJECTS = Path(
    os.environ.get("CLAUDE_PROJECTS_DIR", str(Path.home() / ".claude" / "projects"))
)

LIMIT_RE = re.compile(
    r"(you'?ve hit your (?:weekly|session|5-hour|\d+[- ]hour) limit"
    r"|you'?ve hit your limit"
    r"|claude ai usage limit reached"
    r"|usage limit reached)"
    r"(?:[^.\n]{0,80}resets[^.\n]{0,40})?",
    re.IGNORECASE,
)


def text_of(content) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts = []
        for block in content:
            if isinstance(block, dict) and block.get("type") == "text":
                parts.append(block.get("text", ""))
        return "\n".join(parts)
    return ""


def read_session(path: Path) -> dict | None:
    title = ""
    first_prompt = ""
    last_assistant_text = ""
    last_user_text = ""
    limit_text = ""
    cwd = ""
    last_ts = ""
    synthetic = re.compile(r"^(\[Image:|Your claude\.ai usage limit has reset|Base directory for this skill:)")
    try:
        with path.open(encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if not line.strip():
                    continue
                try:
                    d = json.loads(line)
                except json.JSONDecodeError:
                    continue
                t = d.get("type")
                if t == "ai-title" and d.get("aiTitle"):
                    title = d["aiTitle"]
                    continue
                if d.get("cwd") and not cwd:
                    cwd = d["cwd"]
                if t == "user":
                    c = text_of(d.get("message", {}).get("content"))
                    # skip injected caveats / tool results / system events
                    if (
                        not c
                        or c.lstrip().startswith("<")
                        or c.startswith("[tool")
                        or synthetic.match(c.strip())
                    ):
                        continue
                    if not first_prompt:
                        first_prompt = c.strip()
                    last_user_text = c.strip()
                    last_ts = d.get("timestamp", last_ts)
                elif t == "assistant":
                    c = text_of(d.get("message", {}).get("content"))
                    c = c.strip()
                    if not c or synthetic.match(c):
                        continue
                    if LIMIT_RE.search(c[:400]):
                        limit_text = c[:200]
                        last_assistant_text = c[:500]
                    else:
                        # a real answer after an earlier limit means the session
                        # was resumed and is no longer sitting on a limit
                        limit_text = ""
                        last_assistant_text = c[:500]
                    last_ts = d.get("timestamp", last_ts)
    except OSError:
        return None

    if not limit_text:
        return None

    # Limit already followed by a new user prompt still counts as limited
    # (Claude never answered it), so keep the session.
    title = title or first_prompt[:60] or path.stem[:8]
    try:
        st = path.stat()
        mtime = st.st_mtime
        size = st.st_size
    except OSError:
        mtime = size = 0

    children = []
    sub_dir = path.with_suffix("")
    if sub_dir.is_dir():
        for child in sorted(sub_dir.glob("*.jsonl")) + sorted(
            (sub_dir / "subagents").glob("*.jsonl")
        ):
            try:
                raw = child.read_text(encoding="utf-8", errors="replace")
            except OSError:
                continue
            hit = ""
            for line in raw.splitlines()[-30:]:
                if "limit" not in line.lower():
                    continue
                try:
                    cd = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if cd.get("type") != "assistant":
                    continue
                ct = text_of(cd.get("message", {}).get("content")).strip()
                if LIMIT_RE.search(ct[:400]):
                    hit = ct[:200]
            if hit:
                children.append({"id": child.stem, "file": str(child), "limit": hit})

    return {
        "sessionId": path.stem,
        "title": title,
        "cwd": cwd,
        "path": str(path),
        "mtime": mtime,
        "size": size,
        "limit": limit_text,
        "firstPrompt": first_prompt[:300],
        "lastUser": last_user_text[:300],
        "lastAssistant": last_assistant_text[:500],
        "lastTs": last_ts,
        "limitedSubagents": children,
    }


def collect() -> list[dict]:
    sessions = []
    for p in glob.glob(str(PROJECTS / "**" / "*.jsonl"), recursive=True):
        path = Path(p)
        # skip subagent transcripts; they are reported under their parent
        if "subagents" in path.parts:
            continue
        rec = read_session(path)
        if rec:
            sessions.append(rec)
    sessions.sort(key=lambda r: r["mtime"], reverse=True)
    return sessions


def fmt_age(ts: float) -> str:
    if not ts:
        return "-"
    delta = max(0, time.time() - ts)
    if delta < 3600:
        return f"{int(delta // 60)}m ago"
    if delta < 86400:
        return f"{int(delta // 3600)}h ago"
    return f"{int(delta // 86400)}d ago"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--json", action="store_true", help="emit JSON")
    ap.add_argument("--all", action="store_true", help="include all projects")
    args = ap.parse_args()

    sessions = collect()
    if args.json:
        print(json.dumps(sessions, indent=2))
        return 0

    if not sessions:
        print("No sessions ending on a usage-limit message.")
        return 0

    for i, s in enumerate(sessions, 1):
        proj = s["cwd"] or Path(s["path"]).parent.name
        sub = (
            f" · {len(s['limitedSubagents'])} limited subagent(s)"
            if s["limitedSubagents"]
            else ""
        )
        print(
            f"{i:2}. {s['title'][:44]:44}  {s['sessionId'][:8]}  "
            f"{fmt_age(s['mtime']):>7}  {s['size'] // 1024:>6} KB{sub}"
        )
        print(f"    dir:   {proj}")
        print(f"    limit: {s['limit'][:110]}")
        prompt = (s["lastUser"] or s["firstPrompt"]).replace("\n", " ")[:150]
        print(f"    last:  {prompt}")
    print(
        "\nResume one with: python3 <skill>/scripts/dump_session.py <session-id-or-index>"
    )
    print("Then read the skill's SKILL.md workflow to pick what to finish.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
