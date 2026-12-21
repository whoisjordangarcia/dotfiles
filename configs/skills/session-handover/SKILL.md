---
name: session-handover
description: "Use when a Claude Code session stopped at a usage limit — the last line is \"You've hit your weekly limit\", \"You've hit your 5-hour limit\", \"You've hit your session limit\", or \"Claude AI usage limit reached\" — and the user wants to carry it over, hand it over, or resume it in this session. Also use when the user says handover, pick up where I left off, resume that Claude session, carry over the session, or wants to pick and choose which limited sessions or interrupted pieces to resume. Lists limited sessions, dumps the conversation and subagents, verifies real repo/worktree/PR state, then continues only what is unfinished."
---

# Session handover

Carry a Claude Code session that hit a usage limit into the current session (or any other agent harness).
Claude's transcripts live under `~/.claude/projects/<encoded-cwd>/<session-id>.jsonl`; subagent transcripts
live beside them under `<session-id>/subagents/agent-*.jsonl`. The transcript is a map, not the terrain:
clock out the real state in git and on disk before changing anything.

Scripts live in `scripts/` next to this file:

- `list-limited.py` — finds sessions whose last real answer is a limit notice, newest first, with title,
  cwd, limit line, last prompt and any limited subagents. `--json` for scripting.
- `dump_session.py <id-prefix | path | list-index>` — writes a compact Markdown handover: title, cwd,
  limit line, conversation (tool calls condensed to one line each; `--no-tools` to omit), then every
  subagent with its task, last report, last few tool calls and whether it hit a limit. `--out FILE` saves it
  (useful because big sessions are thousands of lines); `--subagents-only` skips the main transcript.

## 1. Find the candidates and let the user pick

Run `python3 scripts/list-limited.py`. Present the matching sessions as a short table (number, title,
session id, age, cwd, limit line, last prompt). If the user already named a topic or session, filter to the
plausible ones. If more than one is plausible — or the user asked to pick and choose — ask which session(s)
to carry over with a `question` tool; do not guess. If exactly one clearly matches, proceed.

If the user actually wants to continue after Claude's limit reset, tell them they can resume in Claude with
`claude --resume <session-id>` (from the session's cwd) — this skill is for carrying the work into another
session so a limit never blocks it.

## 2. Read the handover before touching files

```bash
python3 scripts/dump_session.py <id-prefix-or-index> --out /tmp/handover-<short-id>.md
```

Read the file (or its head/tail plus grep). Pull out:

- the original ask and any follow-up instructions the user added (tone, scope, what not to do);
- the plan and which pieces were reported done (look for PR links, commit hashes, "waiting on…" lines);
- every subagent that hit the limit: map each to its repo/branch and last tool calls — it was probably mid-edit;
- owner-only actions the session was holding back (deploys, merges, DNS, secrets, merges of PRs, etc.).

Big transcripts are mostly tool noise. Skip large tool outputs; read user/assistant text and the last tool
calls of each interrupted subagent.

## 3. Verify the real state on disk

Transcripts go stale and agents can die mid-write. For each repo/worktree/branch mentioned:

- `git status --short`, `git log --oneline -3`, `git worktree list`, `git branch -vv`;
- check remote/PR state (`gh pr list --state open`, `gh pr view`) when the repo uses GitHub;
- look for stale blockers left by dead runs: dev/preview servers still listening, leftover containers, lock
  files, generated artefacts that changed incidentally (revert those), lint/knip hints from a half-finished fix;
- do not discard unrelated user changes; do not trust a "done" report without checking the files/PR exists.

Classify every piece as **done** (committed/pushed/PR open), **interrupted** (dirty worktree or branch with
no PR, or promised output missing), or **not started**.

## 4. Pick and choose what to resume

Show the user a compact checklist: piece → status → what finishing it means (e.g. "sahgoodgroup: dirty
worktree, needs prepr + commit + PR"). If several pieces are interrupted, let them pick (all / numbers / a
subset) with `question`; if they already said resume everything, go ahead. Also note anything that was
promised (e.g. a preview page) and finish it when it belongs to the resumed work.

## 5. Resume the unfinished work in this session

Work from the actual branches/worktrees the dead session used — don't restart from scratch:

- Read each repo's `AGENTS.md` / `CLAUDE.md` first; follow its rules, checks and hooks.
- Re-run the project's checks before committing (`format:check`, `lint`, `typecheck`, unit tests, build, or
  the repo's `prepr` script). Never `--no-verify`. Fix what fails; clear blockers left by the dead run
  only when they are clearly safe (e.g. remove a stale mock container holding a name conflict, revert an
  incidental cache refresh, drop a now-unused ignore entry).
- Commit on the same branch with the session's commit style, push, and open the PR the session intended
  (base branch from the repo, concise body describing the change and checks). Never merge or deploy;
  those stay with the owner unless they explicitly ask.
- If a piece turns out already finished, verify it and say so instead of redoing it.
- Spawn subagents for remaining independent pieces if useful — give each the minimum context from the
  handover, repo, branch/worktree, goal, constraints and output path. Keep their reports short and spot-check
  them rather than trusting "done" blindly.
- Keep the user informed as pieces land; don't leave background servers/containers running when done.

## 6. Report

Summarise: what was already done before the limit, what you finished (with PR links / commits / checks),
any promises completed (preview pages, notes), and what remains owner-only. Mention anything unverified.
