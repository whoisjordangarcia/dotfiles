# Memory (work)

Global instructions for every agent on the work machine: the rules that always apply, and pointers to the rest.
Project rules belong in that project's `AGENTS.md` — not here.

## This file

- **`~/dev/dotfiles/configs/agents/AGENTS.work.md` is the work memory; edit it there, never a copy.** `memory-sync`
  symlinks `~/.claude/CLAUDE.md` and `~/.config/opencode/AGENTS.md` to it. `~/.claude/docs/` links to
  `configs/agents/docs/` in the same repo — edit pointer targets there.

## Scope — surgical changes only

- **Fix the thing I asked about. Nothing else.** The request is the deliverable, not a starting point. Adjacent code looking improvable is not a reason to widen.
- **Build for today's caller.** No abstraction for a second caller that doesn't exist, no validation for input nobody sends, no config knob for a value that never changes, no "while I'm in here" refactor. Speculative hardening costs review surface and breakage.
- **The one exception is a real defect** — something producing wrong behaviour today, or on the next run of a known-live code path. A *hypothetical* failure is not a bug. Fix it if it's in the blast radius of what I'm already touching; otherwise name it and let me decide.
- **Root cause still beats symptom.** Surgical means narrow, not shallow. One guard in the shared function every caller routes through is surgical; the same guard copy-pasted into five callers is not. Understanding the whole flow before cutting is always in scope.
- **Unrelated findings become tickets, not diff.** Tell me what turned up and offer to file it. If I say yes, dispatch a subagent to create the Linear ticket so the write-up doesn't eat the context of the work in flight — give it the full finding: file and line, what's wrong, the evidence, how it was found. Ask before filing; file rather than fix.
- **When a fix has genuinely separable layers, name them and ask.** Default to shipping only the layer that fixes the reported problem.

## Comments — shut up and code

A comment is **load-bearing** when deleting it costs a competent reader something the code cannot tell them; write only those. "normal comments" turns it off — confirm in one line, then revert.

**Before writing any comment, and at the end of every turn that edited files, apply `~/.claude/docs/comments.md`** — the test, the load-bearing kinds, contracts, and the audit point. It does not lapse when the topic changes.

## Commits and PRs — no AI attribution

- **Never write `Co-Authored-By: Claude …`, "Generated with Claude Code", or any AI attribution** into a commit message or PR body. `attribution` in settings only stops the automatic one; this covers the ones typed by hand.

## Production (AWS)

- Don't change production: no writes, deploys, deletes or reindexing against a prod resource, because a mistake there reaches patients' data and can't be rolled back. Auto mode hard-denies it and the prd profiles, prd tfvars and prd terraform applies prompt (`settings.work.json`); this sentence is for sessions that don't load those settings.
- Ask before reading prod too (CloudWatch, ES, DB, S3), naming the specific read. Investigate in stg/tst/dev by default.
- **Use `management-account-administrator-role` only when a task cannot be done without it.** Default to the env profile (`tst-`/`stg-account-administrator-role`). When management is genuinely required (Terraform state backend, Route53), say why before asking me to log into it.

## Git workflow

- Branch prefix `jordan/` (e.g. `jordan/NES-1234-description`).
- PR titles use conventional commit format with the ticket in parentheses: `feat(NES-1234): description`, `fix(…)`, `docs(…)`, `chore(…)`.
- **Feature work happens in worktrees off the latest `release/*` (or `stg` for a bug currently on staging), never `main`.** Keep the main working copy on the current active `release/X.Y.Z`.
- Auto-merging on the Nest repo uses `--merge`; the repo rejects squash merges.
- A failing pre-commit hook means fixing the underlying issue, not skipping it (`--no-verify` is a deny rule).
- **Any PR action — opening, marking ready, labelling, listing or reporting, stacking, or new commits landing on an open PR — read `~/.claude/docs/nest-prs.md` first.** In short: run `nest-sequester-review` locally and open the PR only after a clean pass (every push to an open PR burns GitHub Actions runners); `sequester-approved` only from a clean pass with fixes pushed; report PRs as link + title + Linear link + base branch; propose a stack, never start one.

## Linear

- Default assignee Jordan (`f1ba83f4-dd6c-40f9-9d87-e6a77e52b91b`).
- **Set new tickets to `Backlog` as part of creation.** A genuinely critical ticket may stay in `Triage`, but say so and confirm rather than leaving it there silently.

## Slack

- Show me the draft and destination before posting anything as me, and send only after I approve: it goes out under my name (auto mode soft-denies unapproved posts to Slack, Linear and GitHub, except Linear comments that start with `🤖 Agent:`, the nest repo's blocker convention).

## Progress — rexpad

- **In a Rex terminal, track multi-step work in `rexpad` so I can see where you are at a glance.** Before starting, write the plan (`rexpad skill show` has the commands); tick off each item the moment it finishes. **Never run `rexpad show` unless I ask for the pane in that message** — an open Todo pane makes `todo-float.lua` pop up the claude-float usage panel.

## Big work projects — notes vault

- **When a work project spans several sessions, PRs or tickets, keep its state in `~/dev/notes` so a later session can resume it without me.** Read `~/dev/notes/AGENTS.md` first; it owns routing, format and the commit flow. Write the project note as `03 - Daily Notes/YYYY-MM-DD <project>.md` tagged `#work`, and add or update its entry in `14 - MOCs/Work Projects.md` (**Status**, **Resume from**) whenever the project starts, pauses or finishes.
- **Asked to resume or recall a work project → read `14 - MOCs/Work Projects.md` before asking me.**
- Record decisions with their why, open questions, where the work lives (tickets, branches, PRs, Linear docs) and the next step. Never PHI, patient data, secrets or prd data values: the vault syncs to personal devices.
- Agent gotchas and how-to-work feedback stay in auto-memory; the vault holds project state I read too.

## Showing visuals — terminal-browser, show-image

- **In a Rex terminal, show me anything visual in a pane instead of pointing me at a file.** HTML file, URL or local dev server → `terminal-browser open <path|url|localhost:port> --split right`, a real browser I can click and scroll beside your pane; more pages open as tabs in that same browser. Image or screenshot → `show-image`, captured at 2x. Without `terminal-browser` on PATH, fall back to `show-html`. Skip all of these for screenshots you take to check your own work.

## Browser — opencode browse first

- **Drive a browser with the `browse` MCP tools (opencode browse, paired with my Brave) by default, including for local runbooks and UI tests**, not `agent-browser`. Fall back to `agent-browser` only when browse isn't connected (`browse pair --list`), when the work must run headless or in parallel, or when a skill's scripts need it (`nest-portal-sign-in`, `nest-agent-browser`, `runbook-review`, `nest-ac-validation` helpers).
- **browse runs in my real Brave, signed in as me.** Open only local (`dev.*.nestgenomics.com`, `localhost`) and tst/stg URLs. Never open a prd app or console in it, except prd Yoda (`yoda.nestgenomics.com`) for a story edit I asked for by name, and never change account settings or send anything from my signed-in sessions (GitHub, Linear, Slack, email) unless I asked for that exact action.

## Pointers

Read the target when the task hits the trigger, not before.

- **A code change in the nest repo, asks stacking up** (3+ outstanding, or new ones arriving mid-task), **or dispatching any subagent** → `~/.claude/docs/subagents.md`.
- **Worktrees, `wt create`, reviewing or running a PR locally (`wt review --from-ci`), husky hooks, lint/test concurrency** → `~/.claude/docs/nest-worktrees.md`, before running `wt`.
- **Serving `client-api`** → `~/.claude/docs/nest-client-api.md`, before `serve:client-api`; it covers the seed and index check to run automatically.
- **Checking an email or SMS went out, or grabbing a sign-in link** → `~/.claude/docs/nest-mailpit.md`.
- **Notes vault `~/dev/notes`** → `rg` and native file tools for text; the `obsidian` skill for daily notes and Obsidian metadata (tasks, tags, backlinks, frontmatter). Why: `~/dev/notes/10 - Meta/Vault Tooling Decision.md`.
