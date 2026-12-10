# rex-question

A pane beside a session's main-thread for answering its open `~/.rex-main/inbox.md` items with a pick list
instead of typing replies to long prose.

Each item shows the Linear ticket, its title and PR, the ask, and the options, with the recommended one starred
(★). There is always an "other…" row for a free-text answer.

```sh
rex split --split right --focus=false -b <main-thread block> -- rex-question --main <main-thread block>
rex-question list [--all] [--session "In Review"]   # the same items as plain text (or --json)
rex-question answer in-progress-2 b                 # answer without the TUI
```

Keys: `↑↓`/`jk` move, `←→`/`Tab` jump between items, a number or letter picks that option of the current item,
`Enter` picks the highlighted row, `o` types a free-text answer, `r` reloads, `q` quits. Every pick asks for
Enter before it sends. The list reloads by itself when the inbox or a sidecar changes.

On a multi-select item each option has a `[ ]` box: Space (or its number or letter) checks it, and Enter sends the
checked ones as `(a,c) <option a text>; <option c text>`, in option order. Enter with nothing checked only shows a
hint. `answer ID a,c` does the same from the shell.

## What a pick does

1. Sends `resolved <id>: (<key>) <option text>` (or the free text, or the checked options) to the `◆ orchestrator` tab of the Rex
   session the item's owner names. That session is the one whose label, slugged, equals the owner:
   `In Progress` → `in-progress`. If several sessions share that label, the pane's own session wins. This Rex build has no `rex send --submit`, so it sends the text and then Enter.
2. Ticks the line (`- [ ]` → `- [x]`) by rewriting that one byte in place, so a line an orchestrator appends
   at the same moment is never lost, and deletes the item's `questions/<id>.json` so the pane never offers its
   stale choices again.
3. Echoes the answer into the session's `main-thread` pane, so main-thread knows the item has been handled.

When the send fails, or the owner has no session with a `◆ orchestrator` tab (owners of retired orchestrators,
like `open-sessions`), nothing is ticked and the pane shows why.

## Where the options come from

`~/.rex-main/questions/<id>.json`, written by the orchestrator next to the inbox line (rex-main-thread
skill, orchestrator step 4). Every field is optional and overrides what the prose gave:

```json
{"ticket": "NES-1234", "title": "Linear title", "pr": 5710, "ask": "One or two sentences.",
 "options": ["option a", {"key": "b", "text": "option b", "recommended": true}], "recommended": 0,
 "multiSelect": false}
```

`recommended` can be an option's index, key or text. `multiSelect: true` lets the user check several options;
absent or false is a single choice. Without a sidecar the line itself is parsed:
`<TICKET> <title> (PR #N) — <ask> (a) … (b) …`, with `(1) (2)`, `(A) (B)`, a trailing `yes / no` or
`Answer E or F.` also understood. An option that says "recommended", "best guess" or "lean" is starred, and a
sentence after the last option becomes a note. A line that says `Pick any` or `'all'`/`'both'` … `'none'` is
multi-select. A line it can't split still gets the "other…" row.

A trailing ` · @<YYYY-MM-DDTHH:MM>` (written by `rexrun ask`) is the date the item was asked: it stays in the file
and is left out of the ask, the options and the display.

## Tests

`bash configs/rex-question/rex-question_test.sh`: the parser on real inbox lines, sidecars, the session
filter and delivery, against a stub `rex` and a temporary `REX_MAIN_DIR`.
