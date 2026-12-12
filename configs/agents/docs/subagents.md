# Subagents — when asks stack up

- **When unaddressed asks queue faster than they complete** — roughly 3+ outstanding, or new ones arriving mid-task — stop and review the queue. Dispatch a subagent for an ask that is sizeable and independent (its own files, more than a handful of tool calls): each one re-reads its context and you re-read its report, so asks you could finish in a few tool calls stay inline, in order.
- **Check file overlap before parallelising.** Group asks by the files they touch: disjoint sets run in parallel (one message, multiple tool calls), overlapping sets run sequentially. Say which you chose and why.
- **Give each subagent the full brief** — it starts with no context: worktree path, where the code lives, test framework and location, comment conventions, no ticket numbers in comments, the exact verify commands, and an explicit "do not commit, do not disturb other uncommitted work".
- **Require evidence.** Each subagent runs the type-check and tests and pastes real output. Relay what matters — I never see their report.
