# rexinbox

A terminal view of your Linear tickets and the Rex tabs working on them. Click a row to jump to its tab;
when a Claude session's tab has closed, click it to resume that session where it left off.

```
rexinbox            # run it in any Rex pane
```

Install with `./bin/dot run rexinbox`. It builds the Rust TUI in place (`cargo`) and links
`~/.local/bin/rexinbox`. Data comes from `rexinbox-data`, a python3 script next to this file with no
dependencies. The binary finds it through the path it was built from; `REXINBOX_DATA` overrides that.

## What it shows

**Tickets** (default view): one row per Linear issue assigned to you, from Todo onward (no backlog, triage, done or canceled). Each row has:

| Column | From |
|---|---|
| Ticket, Title, Linear | Linear (state coloured by type: started yellow, triage magenta, backlog dim) |
| Labels | Chips after the title, each in its Linear label colour (dim when the terminal doesn't advertise truecolor in `COLORTERM`). They come from the same Linear query. The title keeps at least 3/5 of the column; chips that don't fit become `+N` |
| Rex tab | The live tab whose labels, branch or cwd carry the ticket id (`● session › tab`, `+N` for more); otherwise `↻` and the closed session you can resume; otherwise `—` |
| Stage | The skill stage adapter (below), for example `review R13 not ready` or `PR open · R27 ready` |
| PR | Linear's GitHub attachment and its status (open PRs before merged ones), else `PR #n` in a session label or `claims.md` |
| Inbox | Open `- [ ]` lines in `~/.rex-main/inbox.md` that mention the ticket or its PR |
| Orchestrator | `claims.md` owner of the ticket, else the tab's orchestrator, then `~$N`: the cost of that whole run (its orchestrator and workers, from `REX_MAIN_RUN`) |
| Age | Time since the live Claude sessions on it started |
| Cost est. | Lifetime API-equivalent cost of the ticket (below), not just the open tabs |

Tickets with a live tab come first, then resumable ones, then the rest by workflow state. A **No ticket** group at the end lists Claude tabs and closed sessions with no Linear ticket (not main or the `◆` orchestrators).

**Sessions**: every live Rex session and its tabs (`●` = a Claude session runs there), then **Closed**,
the sessions you can resume, with their `last_state` in Note.

Cost is an estimate (`~$`), priced by `configs/ai-stats/ai_stats.py`. A session's cost is its transcript plus its
subagent transcripts in `~/.claude/projects`. A ticket's **Cost est.** is its lifetime total from the shared cost
attribution below, the same number `rexinbox cost` and the cost report show.

### Cost attribution

One background job, `rexinbox-data scan`, reads every transcript (subagents included), counts each reply once
across all files (a resumed or forked session repeats earlier replies; the oldest file wins) and allocates each
session's cost, per cwd + branch + UTC day, to the first that applies:

1. a ticket id in the worktree name (`…/.worktrees/nes-1234-x` or `.claude/worktrees/`)
2. a ticket id in the branch
3. the ticket in the title of the pull request on that branch (from `gh pr list`: yours in each repo, plus anyone's
   since the oldest transcript; cached a day in `~/.cache/rexinbox/pr-branches.json`)
4. on a generic branch (`main`, `stg`, `release/*`, `HEAD`): the ticket the worktree's other sessions worked on, else
   the ticket the session's prompts mostly name
5. otherwise a work item: the first rule in `$REXINBOX_HOME/work-items.json` (`{"rules": [[label, regex], …],
   "multi": label}`) matching the cwd, branch, project dir or first prompt, then its branches and skills; `multi` when
   the prompts name four or more tickets; else `Other / ad hoc`

Ticket ids count only for team keys seen in your Linear tickets, with 3–5 digits (`NES-1234` the placeholder is
ignored). Prompts are read only for ticket ids and which rules the first one matches; no prompt text is stored.
Results: per-file cache `~/.cache/rexinbox/transcripts.json` (by mtime, size, price table and rules), then
`cost.json` and `usage-weeks.json`. The scan runs at most every `REXINBOX_USAGE_REFRESH` seconds; an unchanged
transcript is not reread.

When a scanned transcript uses a model priced only by a family entry (`claude-opus`, `claude-sonnet`,
`claude-haiku`, `claude-fable`, `claude-mythos`) or by none, the header adds `⚠ priced by fallback: claude-opus-6`
or `⚠ unpriced: claude-x`. Add a price entry for the model in `ai_stats.py`.

When rexinbox starts inside Rex (`REX_BLOCK` set) it renames its own block to `rexinbox` (`rex block rename`; a failure is ignored), so agents can find the pane by label.

## Keys

`↑↓`/`jk` move · `Enter` or a click opens (focus the tab, or resume) · `Tab` or a click on the tab
names switches view (Tickets, Sessions, Needs you, Throughput) · `r` refreshes now (Linear included) · `p` marks or unmarks ▲ Priority on the selected row · `P` pins or unpins its ticket's project · `s` turns auto-sort on or off · `q` quits.

## Config

| Variable | Default | |
|---|---|---|
| `REXINBOX_LINEAR_ASSIGNEE` | `me` | `me` = the API key's own user; or a Linear user id or email |
| `REXINBOX_LINEAR_STATES` | `unstarted,started` | Linear state types to list (`backlog`, `triage`, `completed`, `canceled` are the others) |
| `LINEAR_API_KEY` | | Used first when set |
| `REXINBOX_LINEAR_ENV_FILE` | `~/.config/nest-skills/linear.env` | Read for `LINEAR_API_KEY=` when the env var is unset |
| `REXINBOX_HOME` | `~/.rex-main` | Where `sessions/`, `claims.md`, `inbox.md` and `runs/` live |
| `REXINBOX_REFRESH` | `30` | Seconds between refreshes |
| `REXINBOX_LINEAR_REFRESH` | `300` | Seconds a Linear answer is reused (cached in `~/.cache/rexinbox/`) |
| `REXINBOX_CLOSED_DAYS` | `14` | How far back closed sessions are listed |
| `REXINBOX_STALE_HOURS` | `6` | A run still in flight whose `status.md` is older than this shows in Needs you |
| `REXINBOX_SORT_STATES` | `In Progress,In Review,Acceptance Testing on TST,Acceptance Testing on STG` | Status sessions are made in this order; other statuses follow |
| `REXINBOX_ALIASES` | `open-sessions=open,esc-migration=esc,3d-blender=blender,claude-audits=audits,backup-exclusions=backup,resume-in-progress=resume,claude-refresh=refresh` | Short names for `◆` orchestrator tabs (default: the run slug) |
| `REXINBOX_SORT_EXCLUDE` | | Comma-separated window or session labels, or id suffixes, that are never renamed or moved |
| `REXINBOX_THROUGHPUT_WEEKS` | `26` | ISO weeks shown in Throughput |
| `REXINBOX_THROUGHPUT_REFRESH` | `86400` | Seconds the done-tickets answer is reused (`r` refetches) |
| `REXINBOX_USAGE_REFRESH` | `900` | Seconds before transcripts are rescanned in the background (cost attribution and weekly usage) |
| `REXINBOX_PR_REPOS` | | Comma-separated `owner/repo` list for the branch → PR title map; default: every repo your Linear tickets link a PR in |
| `REXINBOX_AUTOSORT` | | `0`/`off` or `1`/`on`; overrides the saved `s` toggle (`~/.cache/rexinbox/autosort`, default on) |

Without a Linear key the Tickets view is empty and the bar says why. Everything else keeps working.

## Needs you

One view for everything waiting on you, grouped by session (same order as Sessions). Each item has a context line (source, id, ticket and Linear title, or its tab), then the question with shorthand spelled out, wrapped to 2 lines.

| Source | From | ⏎ | `a` |
|---|---|---|---|
| `inbox` | open `- [ ]` lines in `$REXINBOX_HOME/inbox.md` | the session's main-thread | types `<id>: answer` into main, no Enter |
| `rexorch` | open questions in `~/.rex-orchestrator/inbox/<TICKET>.jsonl` (`rexorch ask`) | the session's main-thread | `rexorch answer TICKET ID TEXT`, so the worker gets it |
| `demo` | registry entries with `demo_ready` | the session's main-thread | (none) |
| `picker` | a Claude tab with a picker open (AskUserQuestion) | that tab | (none: rexinbox never types into it) |
| `run` | a run under `$REXINBOX_HOME/runs/` with no `status.md` (or an empty one), or whose phase isn't `done` / `handed off…` and whose `status.md` hasn't changed for `REXINBOX_STALE_HOURS`: `run <slug>: no status`, `run <slug>: status unchanged 21h` | the session's main-thread | (none) |

Inbox lines may end ` · @<local ISO minute>` (for example `· @2026-12-10T08:30`). The stamp is not shown; the item shows its age (`5h`, `3d`) instead, and items are listed oldest first, with undated lines (the old backlog) before dated ones. An inbox line whose ticket ids are all completed or canceled in Linear is hidden (display only; `inbox.md` is never written). Tickets outside your assigned list are looked up in one Linear query and cached in `~/.cache/rexinbox/ticket-states.json`. A run's `status.md` first line may be `<phase> · <local ISO minute>`; that time is used for staleness instead of the file's mtime.

A rexorch question that repeats an inbox line (same ticket, most words shared) shows once, as `inbox+rexorch`, and is answered through rexorch. Picker detection is read-only: it captures the last lines of Claude tabs that aren't busy, requires the picker's own hint line (`… Enter to select · Esc to cancel`) at the bottom, and caches each tab's answer for 60 s. `REXORCH_HOME` overrides `~/.rex-orchestrator`.

## Throughput

Are more tickets getting done? One row per ISO week (Monday start, local time), oldest first, the running week last
and marked `so far`:

| Cell | From |
|---|---|
| Done + bar | Your tickets that reached a status of Linear type `completed` that week, by `completedAt`. On the NES team that is only **Done**; Post Release and Acceptance Testing are `started`, so they don't count. Bars scale to the busiest week |
| `┃` / 4-wk avg | Mean of the four complete weeks ending there; the running week shows the four before it (the pace to beat) |
| Cost, Tokens | Claude Code transcripts in `~/.claude/projects` (subagents included), priced by `ai_stats.cost_usd`, from the same scan as the cost attribution (each reply once) |
| `/t` | Cost and tokens per ticket done that week |
| In/out, Cache | Fresh input, output, cache write (`cw`) and cache read (`cr`) tokens |
| Models | Share of the week's tokens per model family (opus, sonnet, haiku, …) |

The line under the title compares this month so far (with its pace) to each of the three months before. Done moves
come in release batches, so a week's count follows the release cadence more than the day work finished.

Transcripts only reach back as far as Claude Code keeps them: weeks before the oldest one say `no data`, and the week
it starts in shows `≥` (a lower bound). The first scan of every transcript runs in the background (`rexinbox-data scan`, saved every 1000 files, so an
interrupted scan resumes) and the cells say `scanning…` until it ends. Later scans only reread transcripts that
changed.

## Commands

One command; every subcommand reads the same functions as its view, so the numbers match:

| Command | |
|---|---|
| `rexinbox` | the TUI |
| `rexinbox priority add\|rm\|ls <TICKET\|window id\|here>` | mark ▲ Priority and move that tab now |
| `rexinbox throughput [--weeks N] [--json] [--refresh]` | the Throughput view as a terminal chart |
| `rexinbox cost [--by ticket\|item\|week] [--json] [--full]` | the cost attribution; `--full` is everything the cost report reads |
| `rexinbox needs [--json]` | the Needs you list |

## Naming and placement

`rexinbox-data sort [--dry-run]` renames tabs to the scheme, then places each tab in its session. It
prints one line per action; `rename` and `place` run just one of the two steps. With auto-sort on, the
TUI runs `sort` before every refresh.

Roles come from the Claude process's environment (`REX_MAIN_ROLE`, `REX_MAIN_RUN`), never from labels.

**Names** (under 32 characters):

| Tab | Name |
|---|---|
| Orchestrator | `◆ <alias>`, with aliases from `REXINBOX_ALIASES` |
| One ticket (a worker or a standalone tab) | `<TICKET> <2 words>`: the title words that set it apart from your other tickets |
| A Claude tab or run worker with no ticket | `⌀ <task>` |

A tab you've already named `<TICKET> …` keeps its name. Main's window, and any tab that no run or
`claims.md` line owns (your own), are never renamed.

**Placement**: each tab goes to the first session that applies.

1. `▲ Priority`: tabs you marked. Marks are manual only (`p`, or `rexinbox priority add`). This session is kept first in Rex's order.
2. `▣ <project>`: tickets whose Linear project you pinned (`P`). The footer suggests a pin when 2+ live tabs share an unpinned project.
3. The ticket's Linear status, by its real name (`In Review`, `In Progress`, …).
4. `No ticket`: Claude tabs and run workers with no ticket. Plain terminals stay where you put them.

These never move: orchestrator tabs, main's window, `REXINBOX_SORT_EXCLUDE` matches, tabs with several
tickets, and tickets that aren't in your Linear list. A tab's tickets come from its label, the branch
and cwd of its Claude session, and any `claims.md` line that names its session, window or block id.

A move runs `rex window move <window> -s <from> --to <session>`. It never uses `--focus`, so the app's
view doesn't change. A new session's idle placeholder shell is closed. A source session left with no
windows is killed (never main's). A moved Claude session's registry file follows it.

A moved run worker can no longer reach its orchestrator with a bare `rex send -b`. So both get one
line, sent with `-s`: the worker learns its new session, and the orchestrator learns where the worker
went.

Marks and pins live in `$REXINBOX_HOME/config.json` (`{"priority": [ticket or Claude session id], "projects": [project id]}`).

### Priority from any tab

```
rexinbox priority add here        # this tab (from REX_BLOCK): mark it and move it to ▲ Priority now
rexinbox priority add NES-7520    # a ticket's tab
rexinbox priority rm <window id>  # unmark: back to its project, status or No ticket session
rexinbox priority ls
```

An agent in any role can run it when you say "make this high priority". It doesn't need
`REX_MAIN_BLOCK`. It prints one line saying what moved.

## Session registry and resume

**Resume puts a session back in its group.** Enter on a closed row runs `rexinbox-data resume <claude session id>`:

1. It works out where the session belongs, using the same rules as placement (▲ Priority, ▣ project, Linear status, No ticket). A session with several tickets, or with a ticket not assigned to you, has no single group: it reopens in its old Rex session if that still exists, else in No ticket.
2. If that Rex session doesn't exist yet, it's created. If it has no main-thread + ◆ orchestrator pair, one is started from a copy of an existing pair's briefs (`~/.rex-main/sessions/<slug>/brief-{main,orch}.md`).
3. It reopens `claude --resume <id>` in the session's cwd, named by the tab scheme, as that orchestrator's worker (`REX_MAIN_ROLE=worker`, `REX_ORCH_BLOCK`, `REX_ORCH_SESSION`). The first prompt tells the session who its orchestrator is.
4. It tells the ◆ orchestrator to adopt the worker and record it in `claims.md`, then focuses the new tab. `REXINBOX_NO_FOCUS=1` skips the focus, for tests only.

**`n` starts a new worker for the selected ticket** (`rexinbox-data new <TICKET> [--prompt TEXT]`). It uses the same path as resume: the group's session (created with its pair if missing), worker env, the adopt message, then focus. The bottom line is prefilled with the group's instruction, which you can edit before ⏎:

| Group | Default instruction |
|---|---|
| Acceptance Testing on STG | load `nest-stg-acceptance`, read the ticket, its PR and AC, test on stg (reads OK, never prd) |
| Acceptance Testing on TST | the same with `nest-tst-acceptance` on tst |
| In Progress | pick up the work, making a worktree with `wt` if needed |
| In Review | check PR state, unresolved comments and CI |
| anything else | read the ticket and wait for instructions |

A ▲ Priority or ▣ project row uses its ticket's status for the instruction. A ticket whose status has no session group (Backlog, Triage) starts in No ticket. The worker starts in the ticket's last known checkout, else `REXINBOX_NEW_CWD`, else the main repo the live ticket tabs use.

### Registry


One file per Claude session: `$REXINBOX_HOME/sessions/<claude_session_id>.json`

```json
{"claude_session_id", "cwd", "branch", "rex_session", "rex_window", "rex_block", "label", "ticket",
 "orch", "started_at", "last_state", "closed_at"}
```

Times are ISO-8601 UTC, and an unknown field is `null`. Every writer merges and never overwrites a
field that is already set, and writes atomically (tmp file, then `mv`).

- **The SessionStart hook** `configs/claude/hooks/rex-session-registry.sh` (wired in both
  `settings.{work,personal}.json`) creates the file when Claude starts inside Rex (`REX_BLOCK` set).
  Outside Rex it does nothing. The one exception to never overwriting: on `source: resume` it moves
  `rex_*` to the new tab and clears `closed_at`.
- **rexinbox** fills in sessions that started before the hook existed. It reads Claude Code's own
  `~/.claude/sessions/<pid>.json` (pid → session id, cwd, start time) and the process's `REX_BLOCK`.
- **Whoever closes a session** (for example an orchestrator) sets `last_state`, one line on where the
  work stands, and `closed_at`.

A session is resumable when it isn't running (no live `~/.claude/sessions/<pid>.json` names it) and
either `closed_at` is set or its `rex_block` no longer exists. Resume opens
`claude --resume <claude_session_id>` in `cwd`, as a new tab in its old Rex session if that still exists
(otherwise in the current one), and shows it.

Focus uses the Rex app client: `rex -C <app> do session.select session_id=… window_id=…`, which switches
the session the app shows. With no app connected it only makes the tab active within its session.

## Stage adapters

`STAGE_ADAPTERS` in `rexinbox-data` is a list of functions that each take a session (`Sess`: cwd,
branch, skills used, PRs…) and return a stage string or `None`. The first non-`None` answer wins. To
add one for another skill, append a function.

`nest_factory_stage` applies when the session's transcript used `nest-factory` or
`nest-sequester-review`. It reads only files the factory leaves in the worktree, and of these the most
recently changed one wins:

| File | Stage |
|---|---|
| `.context/brief.md` | `AC agreed` (`building` once `HEAD` has a commit newer than it) |
| `tmp/review/*/log.md`, the last `## Round N` for this branch | `review RN <verdict>` |
| `.context/runbook/*` | `runbook` |
| `.context/pr-body.md` | `PR open` (when a PR is known), else `PR body` |

A later stage keeps the last review verdict, for example `PR open · R27 ready`. The local `log.md` is
the factory's mirror of the Linear review log, so a round published only to Linear isn't seen.

## Tests

`bash configs/rexinbox/rexinbox_test.sh`: the hook's merge rules (with a stub `rex`), the registry
writer, ticket matching, the nest-factory adapter and, when `cargo` exists, column fitting.
