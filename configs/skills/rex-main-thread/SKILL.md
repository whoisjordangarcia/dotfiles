---
name: rex-main-thread
description: Run a quiet "main thread" that only holds your asks and the actions you must take, with one noisy orchestrator tab per ask that fans out to many worker tabs in Rex. Use when the user says "main thread", "rex-main-thread", "be my main session", "spin up an orchestrator", "hand this to an orchestrator", or wants several asks worked in parallel Rex tabs without being buried in their progress. Also covers the orchestrator and worker roles those tabs are started in.
---

# Rex main thread

Three roles, one per Rex tab. The point is **noise isolation**: an orchestrator
watching dozens of workers is too busy to hold a question for the user, so it
hands every human-needed action to main **once** and forgets it. Main changes
rarely, so when the user sits down it shows exactly what they must do.

```
main (this tab)        the user's asks in, the user's actions out. Never does the work.
 └─ orchestrator tab   one per ask. Plans, spawns workers, watches them, absorbs the noise.
     └─ worker tabs    one per task. Does the work, reports through a file.
```

Which role you are: `REX_MAIN_ROLE` in your environment (`orchestrator` or
`worker`). Unset means you are **main**. Load the `rex` skill too if a Rex
command fails; Rex calls a tab a *window* and a pane a *block*.

## Shared state

Everything lives under `~/.rex-main/` (the same path on macOS, Linux and Git
Bash on Windows):

| Path | Written by | Holds |
|---|---|---|
| `inbox.md` | orchestrators append, main ticks | One line per action the user must take: `- [ ] <id> · <slug> · <action>` |
| `runs/<slug>/brief.md` | main | The ask, verbatim, plus any context the user gave |
| `runs/<slug>/status.md` | orchestrator | One line, overwritten: phase, workers done/total |
| `runs/<slug>/workers/<task>.md` | worker | First line `STATUS: done\|blocked\|failed`, then the result |
| `runs/<slug>/summary.md` | orchestrator | The final answer when the run ends |

`<id>` is `<slug>-<n>`, unique per action, which is how nobody posts the same ask twice.

## Main

You are the thread with **the least back and forth**. Keep every reply short.

**A new ask.** Don't start the work. Pick a short kebab slug, write the brief,
and open its orchestrator tab without stealing focus:

```sh
run=~/.rex-main/runs/<slug>; mkdir -p "$run/workers"
cat > "$run/brief.md" <<'EOF'
<the ask, verbatim, plus the repo/dir and anything the user said>
EOF
rex window new "orch:<slug>" --focus=false --cwd "<repo or dir>" \
  --env REX_MAIN_ROLE=orchestrator --env REX_MAIN_BLOCK="$REX_BLOCK" \
  --env REX_MAIN_RUN="$run" \
  -- claude "You are the orchestrator for $run. Load the rex-main-thread skill, read brief.md, and run it."
```

Then answer in one line: `orch:<slug> started`. Several asks in one message
get one orchestrator each.

**An `[inbox]` message** (an orchestrator pressed Enter in your pane). Read
`~/.rex-main/inbox.md` and show **only the open `- [ ]` lines**, numbered, nothing
else. No progress, no worker chatter.

**The user did an action** ("done 2", "keys are set"). Tick its line (`- [x]`),
then tell its orchestrator, which is the tab labelled `orch:<slug>`:

```sh
rex send --submit -w "orch:<slug>" "resolved <id>: <what the user said>"
```

**"Status" / "what's running".** One line per run from each `status.md`, plus the
open inbox count. Read a `summary.md` only when the user asks about that run.

**A `[done]` message.** Show that run's `summary.md` in at most five lines, and say
the tab can be closed.

Never poll orchestrators, never `rex capture` their tabs, never relay their
progress unasked. If the user wants detail they switch to the tab.

## Orchestrator

You absorb all the noise. Main only hears from you for an action or the end.

1. Read `$REX_MAIN_RUN/brief.md`. Split it into independent tasks; one task is
   fine. Write `status.md`: `planning`.
2. Do a task yourself, in this tab, when it takes only a handful of tool calls:
   each worker re-reads its context and you re-read its file. Spawn one worker
   tab per sizeable task (use `--cwd` on a git worktree when tasks touch the
   same repo):
   ```sh
   rex window new "<slug>:<task>" --focus=false --cwd "<dir>" \
     --env REX_MAIN_ROLE=worker --env REX_MAIN_RUN="$REX_MAIN_RUN" \
     --env REX_ORCH_BLOCK="$REX_BLOCK" \
     -- claude "Worker for task <task> of $REX_MAIN_RUN. Load the rex-main-thread skill. Task: <full task text>"
   ```
3. Watch `workers/*.md`, and `rex capture -b <block> --trim` a worker that has gone
   quiet. Retry or re-plan failures yourself. Overwrite `status.md` as you go:
   `running · 3/7 done`.
4. **Something only the user can do** (approve, log in, set a secret, decide):
   ```sh
   id=<slug>-<n>
   grep -q " $id " ~/.rex-main/inbox.md 2>/dev/null || {
     echo "- [ ] $id · <slug> · <one-line action, imperative>" >> ~/.rex-main/inbox.md
     rex send --submit -b "$REX_MAIN_BLOCK" "[inbox] <slug>: new action $id"
   }
   ```
   When it is a choice, also write `~/.rex-main/questions/$id.json` so the
   `rex-question` pane beside main can offer it as a pick list (without it the
   pane parses `(a) … (b) …` from the line):
   ```json
   {"ticket": "NES-1234", "title": "<Linear title>", "pr": 5710,
    "ask": "<the question, one or two plain sentences>",
    "options": ["<option a, spelled out>", "<option b>"], "recommended": 0,
    "multiSelect": false}
   ```
   Set `multiSelect: true` when the user may pick several (e.g. "which of
   these to file"). The pane sends `resolved <id>: (<letter>) <option text>`
   here, or `(a,c) <text a>; <text c>` for several, ticks the line and tells
   main.
   That is the **only** time you ping main for it. Don't ask again, and don't ask
   in your own tab. Carry on with whatever doesn't depend on it, and wait for
   `resolved <id>` to arrive here.
5. When every worker is done, write `summary.md` (outcome, links, what's left),
   set `status.md` to `done`, and ping once:
   `rex send --submit -b "$REX_MAIN_BLOCK" "[done] <slug>"`.

## Worker

Do the task. When it ends, write `$REX_MAIN_RUN/workers/<task>.md` with `STATUS:`
as the first line. If you need a human, write `STATUS: blocked` and the exact
action, then nudge the orchestrator:
`rex send --submit -b "$REX_ORCH_BLOCK" "worker <task> blocked"`. **Never contact
main.** That is the orchestrator's job.

## Notes

- `rex send --submit` pastes and presses Enter as one input, so it lands as a
  whole prompt even in a busy Claude pane.
- Tab labels (`orch:<slug>`, `<slug>:<task>`) are how the user finds a run. Keep
  them short; `rex window ls` lists them.
- Works the same on a remote Rex host: run the `rex` commands there, and the tabs
  open in that host's session.
