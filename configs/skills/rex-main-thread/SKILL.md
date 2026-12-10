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
| `inbox.md` | orchestrators append, main ticks | One line per action the user must take: `- [ ] <id> · <slug> · <action> · @<date>` |
| `runs/<slug>/brief.md` | main | The ask, verbatim, plus any context the user gave |
| `runs/<slug>/status.md` | orchestrator | One line, overwritten: `<phase> · <date>`. Phases: `planning`, `running · 3/7 done`, `handed off → <to> (<file>)`, `done` |
| `questions/<id>.json` | orchestrator | Pick-list options for an inbox line; deleted when the line is ticked |
| `runs/<slug>/msgs/<n>.md` | `rexrun send` | A message too long to send, which the receiver reads by path |
| `runs/<slug>/workers/<task>.md` | worker | First line `STATUS: done\|blocked\|failed`, then the result |
| `runs/<slug>/summary.md` | orchestrator | The final answer when the run ends |

`<id>` is `<slug>-<n>`, unique per action, which is how nobody posts the same ask twice.

**Touch this state through `rexrun`**, never by hand: it dates the lines, dedups, locks
the inbox against concurrent writers and keeps `questions/` in step with it. Its commands
are below; `rexrun --help` lists them.

**Long messages go through a file.** `rex send` splits a long message mid-word in the
receiving pane. Anything longer than a couple of lines goes through
`rexrun send (--main | --orch | -b <block> [-s <session>] | -w "<window>") "<text>"`,
which writes it to `runs/<slug>/msgs/<n>.md` and sends only `read <path>`.

## Main

You are the thread with **the least back and forth**. Keep every reply short.

**You never do the work.** Past a handful of tool calls on an ask, hand it off as a new
orchestrator: single main-thread sessions that did multi-ticket work themselves cost
$190-$220 each and buried the user's asks.

**A new ask.** Don't start the work. Pick a short kebab slug, write the brief,
and open its orchestrator tab without stealing focus:

```sh
run=~/.rex-main/runs/<slug>; mkdir -p "$run/workers"
cat > "$run/brief.md" <<'EOF'
<the ask, verbatim, plus the repo/dir and anything the user said>
EOF
rex window new "◆ <slug>" --focus=false --cwd "<repo or dir>" \
  --env REX_MAIN_ROLE=orchestrator --env REX_MAIN_BLOCK="$REX_BLOCK" \
  --env REX_MAIN_RUN="$run" \
  -- claude "You are the orchestrator for $run. Load the rex-main-thread skill, read brief.md, and run it."
```

Then answer in one line: `◆ <slug> started`. Several asks in one message
get one orchestrator each.

**An `[inbox]` message** (an orchestrator pressed Enter in your pane). Read
`~/.rex-main/inbox.md` and show **only the open `- [ ]` lines**, numbered, nothing
else. No progress, no worker chatter.

**The user did an action** ("done 2", "keys are set"). Tick its line, then tell its
orchestrator, which is the tab labelled `◆ <slug>`:

```sh
rexrun resolve <id> "<what the user said>"
rexrun send -w "◆ <slug>" "resolved <id>: <what the user said>"
```

**"Status" / "what's running".** One line per run from each `status.md`, plus the
open inbox count. A status older than a few hours on a run that is not `done` or
`handed off` is stale: say so. Read a `summary.md` only when the user asks about that run.

**A `[done]` message.** Show that run's `summary.md` in at most five lines, and say
the tab can be closed.

`rexrun prune` clears question files whose line is ticked or gone.

Never poll orchestrators, never `rex capture` their tabs, never relay their
progress unasked. If the user wants detail they switch to the tab.

## Orchestrator

You absorb all the noise. Main only hears from you for an action or the end.

1. Read `$REX_MAIN_RUN/brief.md`. Split it into independent tasks; one task is
   fine. `rexrun status planning`.
2. Do a task yourself, in this tab, when it takes only a handful of tool calls:
   each worker re-reads its context and you re-read its file. Spawn one worker
   tab per sizeable task (use `--cwd` on a git worktree when tasks touch the
   same repo):
   ```sh
   rex window new "<TICKET|⌀> <task>" --focus=false --cwd "<dir>" \
     --env REX_MAIN_ROLE=worker --env REX_MAIN_RUN="$REX_MAIN_RUN" \
     --env REX_ORCH_BLOCK="$REX_BLOCK" \
     --env REX_ORCH_SESSION="$(rex whoami --json | jq -r .session_id)" \
     -- claude "Worker for task <task> of $REX_MAIN_RUN. Load the rex-main-thread skill. Task: <full task text>"
   ```
3. **Wait on the files, never on a clock.** `rexrun wait` blocks until a file under
   `workers/` appears or changes, prints it with its first line, and exits 124 on
   `--timeout`: one tool call where `sleep`, `rex capture` and `rex window ls` loops
   took dozens. Run it again after each result, and `rexrun status "running · 3/7 done"`
   whenever the count moves. Only a worker silent past its timeout earns a
   `rex capture -s <session> -b <block> --trim`; `rexinbox` moves ticket tabs between
   sessions, so find its current one with `rex window ls -A`. Retry or re-plan
   failures yourself. Handing the run to another tab: `rexrun handoff <to> <file>`.
4. **Something only the user can do** (approve, log in, set a secret, decide):
   ```sh
   rexrun ask <n> "<one-line action, imperative>" \
     [--ticket NES-1234 --title "<Linear title>" --pr 5710 \
      --option "<option a, spelled out>" --option "<option b>" --recommended 0 --multi]
   ```
   It dedups on `<slug>-<n>`, dates the inbox line, writes `questions/<id>.json`
   when you give `--option`s (so the `rex-question` pane beside main shows a pick
   list; without it the pane parses `(a) … (b) …` from the line) and pings main once.
   `--multi` lets the user pick several (e.g. "which of these to file"). The pane
   sends `resolved <id>: (<letter>) <option text>` here, or `(a,c) <text a>; <text c>`
   for several, ticks the line and tells main.
   That is the **only** time you ping main for it. Don't ask again, and don't ask
   in your own tab. Carry on with whatever doesn't depend on it, and `rexrun wait`
   or watch for `resolved <id>` to arrive here.
5. When every worker is done, write `summary.md` (outcome, links, what's left),
   then `rexrun done`. It refuses without a summary, sets `done`, deletes the run's
   stale question files, pings main once and lists the inbox items still open.

## Worker

Do the task. When it ends, write `$REX_MAIN_RUN/workers/<task>.md` with `STATUS:`
as the first line. If you need a human, write `STATUS: blocked` and the exact
action, then nudge the orchestrator: `rexrun send --orch "worker <task> blocked"`
(it carries the session, which matters: your tab may have been moved). The
orchestrator's `rexrun wait` already wakes on your file, so the nudge only matters
when it is not waiting. **Never contact main.** That is the orchestrator's job.

To show an HTML report, run `show-report <file-or-url>`. It puts the page in a pane
below `rexinbox` and reloads it when you rewrite the file, so run it again instead
of opening a second browser.

## Notes

- Any role: when Jordan says to make something high priority, run
  `rexinbox priority add <TICKET|window id|here>` (`here` = your own tab;
  `rm` undoes it). It moves the tab to the ▲ Priority session.
- `rexrun send` pastes the text, then presses Enter. This Rex build has no
  `rex send --submit`.
- Tab labels are how the user finds a run: `◆ <slug>` for an orchestrator,
  `<TICKET> <2-3 word title>` for a worker, `⌀ <task>` when no Linear ticket
  backs it; the owning run shows in `rexinbox`, not the label. Keep them under
  32 characters; `rex window ls` lists them. `rexinbox` renames tabs to this
  scheme, so find a role by `REX_MAIN_ROLE`, never by parsing a label.
- Works the same on a remote Rex host: run the `rex` commands there, and the tabs
  open in that host's session.
