# Nest PRs — opening, approving, reporting, stacking

## Opening and approving

- **Run `nest-sequester-review` locally, then open the PR.** Every push to an open PR — drafts included — burns GitHub Actions runners, so review and fix on the branch first: run it from the branch's checkout with the default `TARGET=branch`, so the report stays local. Open the PR once a pass leaves no Critical or Important findings. A draft PR (`gh pr create --draft`) is allowed earlier only when CI is genuinely needed mid-work; never mark one ready until a pass is clean and CI is green. Paste the verdict in the report.
- **`sequester-approved` = the sequester review passed.** In PR mode (`TARGET=<n>`) `nest-sequester-review` adds it on a clean pass and removes it when a later pass finds a Critical or Important issue. New commits on an approved PR mean removing it and running another pass. Never add it by hand. `agent-approved` is retired; don't add it.
- **Keep the open PR and Linear ticket in sync as scope grows.** When new commits or findings land on a branch with an open PR, ask whether to update the PR title/body and the Linear ticket.

- **Resolving PR comments always means replying.** Every review thread: reply in the thread with what changed (and the SHA), then resolve it. Every top-level comment or review body with no thread (a pasted GPT review, a Bugbot summary): answer with one `gh pr comment` listing each item as fixed (SHA), declined (reason) or deferred (ticket). Never fix silently.

- **Re-query, never cache.** Pull a PR's threads, comments, reviews and checks fresh right before merging or calling it done. A status table from earlier in the session is already stale.
- **Cursor reviews once, when the PR opens; Dmitry reviews every push.** `Cursor Automation: Nest Code Review` runs once, on the head commit at open, and takes 11–30 min, so wait for it before calling a fresh PR comment-free. Later pushes never get a Cursor review: their suites sit `QUEUED` for good, so don't gate on them. After each fix push, the feedback to wait for is Dmitry's (`dt-globelaxy`) next review.

## Reporting on a PR

Always four things — clickable PR link, title, clickable Linear link, base branch. Never a bare `#4291`; that hides what it is and which train it ships on.

| PR                                                       | Title                                                      | Ticket                                                      | Targets          |
| -------------------------------------------------------- | ---------------------------------------------------------- | ----------------------------------------------------------- | ---------------- |
| [#4291](https://github.com/Nest-Genomics/nest/pull/4291) | chore(NES-5796): drain knip unlisted + unused dependencies | [NES-5796](https://linear.app/nest-genomics/issue/NES-5796) | `release/2.40.0` |

- PR link: `https://github.com/Nest-Genomics/nest/pull/<number>`
- Linear link: `https://linear.app/nest-genomics/issue/NES-<id>`, id taken from the title's conventional-commit scope.
- Scope with no real ticket (`ci`, `deps`, `portal`, `NES-QA`): write `—` rather than guessing a link.

Applies everywhere PRs are listed — status tables, triage summaries, progress updates, questions, final reports. Truncate a long title if the table needs it; keep both links and the base.

## Stacked PRs

**One PR is the default. Propose a stack, never start one unprompted.**

While researching a ticket, judge whether the work has more than one reviewable layer (schema → API → UI, refactor → feature). If it does, the proposed stack is *part of the plan*: name the layers, their order, and the branch per layer, then ask. Raise it mid-flight too — if a branch grows to contain a self-contained refactor, migration, or shared util a teammate could review alone, say so and ask. Never silently convert an in-flight branch into a stack.

Once approved: use the `gh-stack` skill for mechanics. Each layer gets its sequester pass before its PR opens, `jordan/` prefix and `type(NES-1234): …` titles on every layer, created inside the worktree off the latest `release/X.Y.Z`. Merge bottom-up — merging a layer lands every unmerged layer below it.
