# backup-exclusions (macOS)

Keeps AI agent harnesses' constantly-rewritten state out of Time Machine and Spotlight (SSD wear, backup bloat).
The lists live in `paths.sh`; `script/backup-exclusions/mac/setup.sh` applies them (`./bin/dot run backup-exclusions/mac`).
Only paths that exist are touched, so listing a harness that isn't installed is harmless. Safe to re-run.

## Two lists

- **`NO_BACKUP`** (Time Machine): churny state only. Each path gets `tmutil addexclusion`, a sticky xattr on the item
  that needs no sudo, works with no backup destination configured, and follows the item if it moves.
  An exclusion drops everything beneath it, so config stays backed up and only its churny siblings are listed:
  - Claude Code: `~/.claude` keeps `settings*.json`, `CLAUDE.md`, `skills/`, `hooks/`, `plugins/installed_plugins.json`,
    `plugins/known_marketplaces.json`, `keybindings.json`, `history.jsonl`. Excluded: `projects/` transcripts,
    `file-history/`, `todos/`, `shell-snapshots/`, `paste-cache/`, `sessions/`, `debug/`, caches, `plugins/cache` and
    `plugins/marketplaces` (re-cloned on demand). `~/.claude.json` stays backed up because it holds MCP server config
    beside its state. The versioned binaries in `~/.local/share/claude` are excluded.
  - Codex: `~/.codex` keeps `config.toml`, `AGENTS.md`, `auth.json`, `rules/`, `skills/`, `memories*`, `hooks.json`.
    Excluded: `sessions/`, `archived_sessions/`, the `logs_2`/`state_5` sqlite files, `packages/` (1 GB), caches, tmp.
    The Codex desktop app's `Application Support/Codex` is excluded whole: it is a browser profile with no user config.
  - opencode: `~/.config/opencode` keeps everything but `node_modules`. Excluded: the session db, snapshots, logs
    and shell under `~/.local/share/opencode` (keeps `auth.json`), and all of `~/.local/state/opencode` and `~/.cache/opencode`.
  - Cursor: `Application Support/Cursor/User/{settings.json,keybindings.json,snippets}` stay; caches, logs and
    `User/{globalStorage,workspaceStorage,History}` go. `~/.cursor` keeps `mcp.json`, `cli-config.json`, `plans/`,
    `skills*`, `hooks.json`; chats, projects and plugin caches go.
  - Claude desktop, Grok Bot, Zed, Antigravity: Electron/editor caches, VM bundles and agent session dirs only.
  - `~/Library/Caches` and `~/Library/pnpm` (the pnpm store) whole.
- **`NO_INDEX`** (Spotlight): whole directories, since nothing there needs to be searchable.

## Spotlight: what works without sudo

Tested on macOS 27.2.1 on a throwaway APFS image with indexing enabled (`mdutil -i on` works without sudo on a volume you
mounted, but the system Data volume needs sudo):

- `.metadata_never_index` inside a folder is **ignored**: its files were indexed.
- Anything under a **dot-directory** is **not indexed**, even when `mdimport` is pointed straight at it. So `~/.claude`,
  `~/.codex`, `~/.local/...`, `~/.cache/...` and the other dot-dirs need nothing.
- Folders named `*.noindex` are skipped, but renaming an app's data folder isn't an option.
- The Search Privacy list (`VolumeConfiguration.plist`) is SIP-protected and has no supported CLI.

So the visible paths (`~/Library/Caches`, `~/Library/pnpm`, the `Application Support/*` dirs) are a **manual step**,
which setup prints with the paths that exist: System Settings > Spotlight > Search Privacy > **+**, then Cmd+Shift+G and
paste the path (or Cmd+Shift+. to show hidden folders such as `~/Library`).

## Notes

- `tmutil addexclusion` takes ~11 s per call when no destination is configured, so setup batches every new path into
  one call; a re-run only calls the fast `tmutil isexcluded`.
- Undo one: `tmutil removeexclusion <path>`.
