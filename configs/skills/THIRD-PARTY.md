# Third-party skills (installed from skills.sh, not vendored here)

Everything in `configs/skills/` is a skill **I** wrote for this machine. Third-party skills are installed on demand
with [`skills`](https://skills.sh) (the `npx skills` CLI) so they stay current instead of rotting as a vendored copy:

```bash
bash script/skills/install.sh          # install everything in the manifest below, for every agent
bash script/skills/install.sh agent-browser vercel-labs/agent-browser   # or one at a time: <name> <source>
npx -y skills update -g -y             # refresh the installed ones
npx -y skills ls -g                    # what is installed, from where
npx -y skills find <query>             # find something new (interactive)
```

`script/skills/install.sh` runs `npx -y skills add <source> -g -a '*' --copy -y -s <name>`, which installs into every
agent directory the CLI knows (Claude Code, Codex, Cursor, OpenCode, Pi), so one command covers all four harnesses.
`script/skills/setup.sh` copies the local skills from this repo into `~/.agents/skills`, beside the CLI's installs,
and symlinks every skill there into the farms under `~/.claude/skills`, `~/.codex/skills` and `~/.cursor/skills`.

## Manifest

| Skill | skills.sh source | Why |
|---|---|---|
| `agent-browser` | `vercel-labs/agent-browser` | all browser automation (CDP, OAuth logins, testing) |
| `find-skills` | `vercel-labs/skills` | discovering/installing skills |
| `vercel-react-best-practices` | `vercel-labs/agent-skills` | React/Next.js performance (trythefit) |
| `vercel-composition-patterns` | `vercel-labs/agent-skills` | React composition patterns (trythefit) |
| `web-design-guidelines` | `vercel-labs/agent-skills` | UI review guidelines (trythefit) |
| `mobile-ios-design` | `wshobson/agents` | iOS HIG / SwiftUI reference |
| `gws-calendar`, `gws-docs`, `gws-sheets` | `googleworkspace/cli` | Google Workspace; the full generated set lives in `configs/gws/` and is refreshed with `gws generate-skills` |
| `stageshow` | `benjitaylor/skills` | faux product UI stills, cursor-story animations, bento grids (React kit; needs Node ≥20.19 + Chrome to film) |

Sources are tracked with hashes in `configs/agents/.skill-lock.json`.

## Skills that were vendored here and are now parked

`~/.claude/skills-disabled/` holds the marketing/CRO/SEO/design/process/AI set (aso-audit, social-content,
copywriting, copy-editing, seo-audit, signup-flow-cro, paywall-upgrade-cro, analytics-tracking,
design-shotgun, code-review-advanced, grill-with-docs, grilling, teach, domain-modeling, babysit,
plan-ceo-review, office-hours, pre-commit-check). They came from public
marketplaces whose upstream each was installed from, and nothing on this machine used them; when one is wanted,
find it with `npx skills find <query>` and install it rather than restoring a stale copy.

## Tool-shipped skills (kept here so every machine gets them)

`reverse-engineer-anything` (ships with the `rea` MCP) and `rex` (the stub from `rex skill setup`) are committed in
`configs/skills/` like local skills. They are not on skills.sh, so the manifest cannot fetch them. The repo copy wins
on every sync: after upgrading REA or Rex, copy the new skill over the one here and commit it.

## Local skills (kept here on purpose)

`configs/skills/` holds only skills written for this machine (`ls configs/skills` is the list; `omarchy-ida-vm`,
`diagnose-crash` and `meal-planning` are personal-only — the list lives in `script/skills/setup.sh`). `nest-*` skills
are never kept here: they come from `Nest-Genomics/ai-skills` (Claude Code plugins, `npx skills add` for other harnesses). Omarchy's own skills (`omarchy`) are not copied from this repo — they are symlinked from
`/usr/share/omarchy/default/agents/skills/`, so an Omarchy update lands on its own. Omarchy also ships a
`diagnose-crash`; where the local one is synced (personal) it wins and Omarchy's is skipped, so only one loads.

Keep a skill description to one line of purpose plus triggers: every description is in the context of every session,
and the whole set is ~8 KB.