#!/usr/bin/env python3
"""Dump a Claude Code session (and its subagents) as a compact Markdown handover.

Usage:
  dump_session.py <session-id-prefix | path | list-index> [--out FILE]
                  [--tools | --no-tools] [--subagents-only]

The output keeps the conversation text (user prompts, assistant messages),
condenses tool calls to one line each, and ends with a per-subagent section:
first task line, last meaningful assistant text, last tool calls, and whether
it hit a limit. Read this before touching anything: transcripts are a map,
not the terrain.
"""
from __future__ import annotations

import argparse
import glob
import json
import os
import re
import sys
from pathlib import Path

PROJECTS = Path(
    os.environ.get("CLAUDE_PROJECTS_DIR", str(Path.home() / ".claude" / "projects"))
)
MAX_TEXT = 4000
MAX_TOOL_INPUT = 260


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


def condense_input(inp) -> str:
    if not isinstance(inp, dict):
        return str(inp)[:MAX_TOOL_INPUT]
    for key in ("description", "command", "file_path", "pattern", "url", "code"):
        if inp.get(key):
            return f"{key}={str(inp[key])[:MAX_TOOL_INPUT]}".replace("\n", " ")
    return json.dumps(inp)[:MAX_TOOL_INPUT]


def dump_transcript(path: Path, include_tools: bool) -> tuple[list[str], dict]:
    lines: list[str] = []
    meta = {"title": "", "cwd": "", "last_assistant": "", "limit": ""}
    synthetic = re.compile(r"^(\[Image:|Your claude\.ai usage limit has reset)")
    with path.open(encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            if not raw.strip():
                continue
            try:
                d = json.loads(raw)
            except json.JSONDecodeError:
                continue
            t = d.get("type")
            if t == "ai-title" and d.get("aiTitle"):
                meta["title"] = d["aiTitle"]
                continue
            if d.get("cwd") and not meta["cwd"]:
                meta["cwd"] = d["cwd"]
            if t not in ("user", "assistant"):
                continue
            content = d.get("message", {}).get("content")
            ts = d.get("timestamp", "")
            if isinstance(content, str):
                if content.lstrip().startswith("<") or synthetic.match(content.strip()):
                    continue
                lines.append(f"\n### {t} {ts}\n{content[:MAX_TEXT]}\n")
                if t == "assistant":
                    meta["last_assistant"] = content
                continue
            if not isinstance(content, list):
                continue
            for block in content:
                if not isinstance(block, dict):
                    continue
                bt = block.get("type")
                if bt == "text":
                    txt = block.get("text", "").strip()
                    if not txt:
                        continue
                    if t == "user" and txt.startswith("<"):
                        continue
                    if synthetic.match(txt):
                        continue
                    lines.append(f"\n### {t} {ts}\n{txt[:MAX_TEXT]}\n")
                    if t == "assistant":
                        meta["last_assistant"] = txt
                        if re.search(
                            r"you'?ve hit your .*limit|usage limit reached", txt[:300], re.I
                        ):
                            meta["limit"] = txt[:200]
                        else:
                            meta["limit"] = ""
                elif bt == "tool_use" and include_tools:
                    lines.append(
                        f"- [{block.get('name')}] {condense_input(block.get('input'))}\n"
                    )
    return lines, meta


def dump_subagent(path: Path, include_tools: bool) -> list[str]:
    task_first = ""
    last_text = ""
    last_tools: list[str] = []
    limit = ""
    with path.open(encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            if not raw.strip():
                continue
            try:
                d = json.loads(raw)
            except json.JSONDecodeError:
                continue
            t = d.get("type")
            if t == "user":
                c = text_of(d.get("message", {}).get("content"))
                if not c.strip() or c.lstrip().startswith("<"):
                    continue
                if not task_first:
                    m = re.search(r"Repo:\s*(\S+)", c)
                    task_first = f"Repo: {m.group(1)}" if m else c.strip()[:300]
                    task_first = task_first.replace("\n", " ")
            elif t == "assistant":
                content = d.get("message", {}).get("content")
                if not isinstance(content, list):
                    continue
                for block in content:
                    if not isinstance(block, dict):
                        continue
                    if block.get("type") == "text":
                        txt = block.get("text", "").strip()
                        if not txt:
                            continue
                        if re.search(
                            r"you'?ve hit your .*limit|usage limit reached",
                            txt[:300],
                            re.I,
                        ):
                            limit = txt[:200]
                            continue
                        last_text = txt
                    elif block.get("type") == "tool_use" and include_tools:
                        inp = block.get("input", {})
                        desc = condense_input(inp)
                        last_tools.append(f"{block.get('name')}: {desc}")
                        last_tools = last_tools[-12:]
    out = [f"\n## Subagent {path.stem}\n"]
    out.append(f"- task: {task_first or '(unknown)'}\n")
    if limit:
        out.append(f"- **hit limit:** {limit}\n")
    if last_text:
        snippet = last_text[:1500].replace("\n", " ")
        out.append(f"- last report: {snippet}\n")
    if last_tools:
        out.append("- last tool calls:\n")
        for tl in last_tools:
            out.append(f"  - {tl}\n")
    return out


def resolve(arg: str) -> Path:
    p = Path(arg).expanduser()
    if p.is_file():
        return p
    if arg.isdigit():
        # index into list-limited.py order (newest first)
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        import importlib.util

        spec = importlib.util.spec_from_file_location(
            "list_limited", Path(__file__).resolve().parent / "list-limited.py"
        )
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        sessions = mod.collect()
        idx = int(arg) - 1
        if 0 <= idx < len(sessions):
            return Path(sessions[idx]["path"])
        raise SystemExit(f"index {arg} out of range (1..{len(sessions)})")
    matches = list(PROJECTS.glob(f"**/{arg}*.jsonl"))
    matches = [m for m in matches if "subagents" not in m.parts]
    if len(matches) == 1:
        return matches[0]
    if not matches:
        raise SystemExit(f"no session matched {arg!r}")
    raise SystemExit(
        "ambiguous session id, matches:\n" + "\n".join(f"  {m}" for m in matches[:10])
    )


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("session", help="session id prefix, exact path, or list index")
    ap.add_argument("--out", help="write Markdown to this file instead of stdout")
    ap.add_argument(
        "--no-tools", action="store_true", help="omit tool call lines from the transcript"
    )
    ap.add_argument(
        "--subagents-only", action="store_true", help="only print the subagent sections"
    )
    args = ap.parse_args()

    path = resolve(args.session)
    include_tools = not args.no_tools
    out: list[str] = []
    lines, meta = dump_transcript(path, include_tools)

    out.append(f"# Claude session handover: {path.stem}\n")
    if meta["title"]:
        out.append(f"- title: {meta['title']}\n")
    out.append(f"- transcript: {path}\n")
    if meta["cwd"]:
        out.append(f"- cwd: {meta['cwd']}\n")
    if meta["limit"]:
        out.append(f"- stopped on: {meta['limit']}\n")
    if not args.subagents_only:
        out.append("- conversation follows (tool calls condensed)\n")
        out.extend(lines)

    sub_files: list[Path] = []
    sub_dir = path.with_suffix("")
    if sub_dir.is_dir():
        sub_files = sorted(sub_dir.glob("*.jsonl")) + sorted(
            (sub_dir / "subagents").glob("*.jsonl")
        )
    if sub_files:
        out.append("\n\n# Subagents\n")
        for sf in sub_files:
            out.extend(dump_subagent(sf, include_tools))

    out.append(
        "\n---\nNext: check the actual worktrees/repos/branches/PRs in the transcript "
        "paths before continuing; transcripts can be stale. Then ask the user which "
        "items to resume (all by default) per the skill."
    )
    md = "".join(out)
    if args.out:
        Path(args.out).write_text(md, encoding="utf-8")
        print(f"wrote {args.out} ({len(md)} bytes)")
    else:
        print(md)
    return 0


if __name__ == "__main__":
    sys.exit(main())
