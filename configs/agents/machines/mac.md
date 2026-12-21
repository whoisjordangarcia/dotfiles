# mac — personal macOS machine

## Machine

macOS, dotfiles in `~/dev/dotfiles` symlinked home. Read a section when the task touches it, not before.

## Notes vault (`~/dev/notes`)

Plain markdown in a git repo; the vault's own `AGENTS.md` is the rulebook. Rule of thumb: **text matching → native
file tools (`rg`/`Glob`); questions about Obsidian's metadata (tasks, tags, backlinks, frontmatter, orphans) → the
`obsidian` skill** (the official `obsidian` CLI, needs the Obsidian app running), which also covers daily notes and
finding, creating and committing notes. Why: `~/dev/notes/10 - Meta/Vault Tooling Decision.md`.

## Browsing

- **Use the `browse` MCP tools** (the browser extension paired with my real browser). They open background agent tabs
  that close after 10 idle minutes — reuse one tab and close tabs you open (`browse tabs close --tab <id>`); don't
  leave tabs open or launch extra browser instances.
- Public pages with no login can go through browse too. `agent-browser` and `agent-browser-lp` are retired and not
  installed.
- If browse says no browser is connected, open the browser with the browse extension (or check `browse pair --list`)
  and retry. Don't fall back to relaunching Brave with a CDP port.

## Tasks (Things 3)

Use the `things3` skill (`~/dev/things3-cli`); it has the schema, the Groceries project and the add/trash commands.
Never write the Things SQLite DB directly, and don't `add`/`trash`/`push` without an explicit request.
