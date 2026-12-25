"""Tool schemas: what the model reads to decide when and how to call each tool."""

_HOST = {
    "type": "string",
    "description": "Rex host label (from rex_hosts), e.g. 'mac-mini'. Omit to use the configured default host.",
}
_BLOCK = {
    "type": "string",
    "description": (
        "Which agent: the block_id from rex_list_agents (best), the last 8+ characters of it, "
        "or its tab name/title if that is unique."
    ),
}

REX_HOSTS = {
    "name": "rex_hosts",
    "description": (
        "List the user's Rex machines (hosts) and whether each one is reachable right now. "
        "Use to find a host label or to diagnose why another rex_* tool could not connect."
    ),
    "parameters": {"type": "object", "properties": {}},
}

REX_LIST_AGENTS = {
    "name": "rex_list_agents",
    "description": (
        "List the coding agents (Claude Code etc.) running in Rex on a machine, with each one's "
        "status: 'waiting' (needs the user: a permission prompt or question; see kind/msg), "
        "'working', 'done' (finished its turn), 'error', or 'idle'. Sorted so agents waiting on "
        "the user come first. Each row has block_id, the tab name (window), and the terminal "
        "title, which usually summarizes the task. Use this before reading from or replying to an agent."
    ),
    "parameters": {
        "type": "object",
        "properties": {
            "host": _HOST,
            "include_all": {
                "type": "boolean",
                "description": "Also list plain terminals that report no status (shells, editors). Default false.",
            },
        },
    },
}

REX_START_CLAUDE = {
    "name": "rex_start_claude",
    "description": (
        "Start a new Claude Code session in a new Rex session on a machine, optionally with a first "
        "prompt. Returns its block_id plus the first lines of its screen. If the screen shows a "
        "'trust this folder' or other prompt, tell the user and answer it with rex_send keys only "
        "if they agree. Fails clearly if the directory does not exist."
    ),
    "parameters": {
        "type": "object",
        "properties": {
            "host": _HOST,
            "cwd": {
                "type": "string",
                "description": "Directory on that machine to work in, e.g. '~/dev/dotfiles'. Defaults to the configured default_cwd.",
            },
            "prompt": {
                "type": "string",
                "description": "The task to give Claude, sent as its first message. Omit to just open it.",
            },
            "label": {
                "type": "string",
                "description": "Name for the new Rex session (letters, digits, . _ -). Defaults to claude-<folder>.",
            },
        },
    },
}

REX_READ = {
    "name": "rex_read",
    "description": (
        "Read the most recent output (the end of the terminal screen) of an agent in Rex, plus its "
        "status. Use to see what Claude did, what it is asking, or why it is waiting. Summarize for "
        "the user rather than pasting it all."
    ),
    "parameters": {
        "type": "object",
        "properties": {
            "host": _HOST,
            "block": _BLOCK,
            "lines": {"type": "integer", "description": "How many lines from the end to return (default 40, max 400)."},
            "raw": {
                "type": "boolean",
                "description": "Include Claude's input box and status bar at the bottom (default false: they are cut).",
            },
        },
        "required": ["block"],
    },
}

REX_SEND = {
    "name": "rex_send",
    "description": (
        "Send a follow-up message to a Claude Code agent in Rex (typed into its prompt and submitted), "
        "and/or press keys, e.g. to answer a permission prompt ('1', 'enter', 'escape'). Only works "
        "on blocks running Claude Code. Set wait_seconds to wait for Claude to finish the turn and "
        "get its final output in the same call."
    ),
    "parameters": {
        "type": "object",
        "properties": {
            "host": _HOST,
            "block": _BLOCK,
            "text": {"type": "string", "description": "Message to send. Submitted with Enter unless submit is false."},
            "keys": {
                "type": "array",
                "items": {"type": "string"},
                "description": "Keys to press after the text, in Rex key syntax: enter, escape, tab, up, down, ctrl+c, shift+tab, 1, y.",
            },
            "submit": {"type": "boolean", "description": "Press Enter after the text (default true)."},
            "wait_seconds": {
                "type": "integer",
                "description": "Wait up to this many seconds for the turn to finish and return the output (default 0 = return at once).",
            },
        },
        "required": ["block"],
    },
}

REX_WAIT = {
    "name": "rex_wait",
    "description": (
        "Wait until an agent in Rex stops working (done, waiting on the user, or error), then return "
        "its status and last lines of output. Returns at once if it is not working now."
    ),
    "parameters": {
        "type": "object",
        "properties": {
            "host": _HOST,
            "block": _BLOCK,
            "timeout": {"type": "integer", "description": "Give up after this many seconds (default 120, max 1800)."},
        },
        "required": ["block"],
    },
}

ALL = [REX_HOSTS, REX_LIST_AGENTS, REX_START_CLAUDE, REX_READ, REX_SEND, REX_WAIT]
