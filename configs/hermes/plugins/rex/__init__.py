"""Hermes plugin: drive Claude Code in Rex on the user's machines via the rex CLI."""

from __future__ import annotations

import json
import logging
from typing import Callable

from . import schemas
from .rexctl import Rex, RexError, Settings, rex_available

logger = logging.getLogger(__name__)

TOOLSET = "rex"


def make_handlers(get_config: Callable[[str, object], object], factory=Rex) -> dict:
    """Tool name -> handler(args, **kwargs) -> JSON string. Never raises."""

    def rex() -> Rex:
        return factory(Settings.from_lookup(get_config))

    def wrap(fn):
        def handler(args, **kwargs):
            args = args or {}
            try:
                return json.dumps(fn(rex(), args), ensure_ascii=False)
            except RexError as e:
                return json.dumps({"error": str(e)})
            except Exception as e:  # a handler must never raise into Hermes
                logger.exception("rex plugin tool failed")
                return json.dumps({"error": f"{type(e).__name__}: {e}"})
        return handler

    return {
        "rex_hosts": wrap(lambda r, a: {"hosts": r.hosts()}),
        "rex_list_agents": wrap(lambda r, a: r.list_agents(a.get("host"), bool(a.get("include_all")))),
        "rex_start_claude": wrap(lambda r, a: r.start_claude(
            a.get("host"), a.get("cwd"), a.get("prompt"), a.get("label"))),
        "rex_read": wrap(lambda r, a: r.read(a.get("host"), a.get("block", ""), int(a.get("lines") or 40),
                                             bool(a.get("raw")))),
        "rex_send": wrap(lambda r, a: r.send(
            a.get("host"), a.get("block", ""), a.get("text"), a.get("keys"),
            a.get("submit", True) is not False, int(a.get("wait_seconds") or 0))),
        "rex_wait": wrap(lambda r, a: r.wait(a.get("host"), a.get("block", ""), int(a.get("timeout") or 120))),
    }


def register(ctx):
    def get_config(key, default):
        return ctx.get_config(key, default=default)

    def check() -> bool:
        try:
            return rex_available(str(ctx.get_config("rex_path", default="rex") or "rex"))
        except Exception:
            return False

    handlers = make_handlers(get_config)
    emoji = {"rex_hosts": "🖥️", "rex_list_agents": "📋", "rex_start_claude": "🚀",
             "rex_read": "📖", "rex_send": "💬", "rex_wait": "⏳"}
    for schema in schemas.ALL:
        name = schema["name"]
        ctx.register_tool(name=name, toolset=TOOLSET, schema=schema, handler=handlers[name],
                          check_fn=check, description=schema["description"], emoji=emoji[name])
