---
name: tingz
description: "Manage tasks in tingz, the self-hosted Things 3-style task server (areas, projects, headings, to-dos, Today/Upcoming, deadlines, tags, checklists). Use for tingz tasks, Today list, Inbox, projects, adding/completing/trashing/deleting tasks, checking what is due, or when an agent needs to read or write Jordan's task list. Tingz lives at https://tingz.baese.casa (Docker on CT 117)."
---

# tingz

Self-hosted task manager (Things 3-inspired) at **https://tingz.baese.casa**, repo `~/dev/tingz`.
One service backs the website, the REST API at `/api/v1`, and the MCP server at `/mcp`; all three share the
same SQLite data, so changes show up everywhere immediately. The deployment is a Docker container `tingz`
on the Proxmox Docker host CT 117 (LAN `http://192.168.1.96:7880`), proxied by NPM proxy host 62.

## From Hermes (CT 127)

- **Environment** (`~/.hermes/.env`): `TINGZ_SERVER=https://tingz.baese.casa`, `TINGZ_TOKEN` — Hermes's own
  token, named `hermes`, with **read, write and admin** scopes (full create / update / complete / trash /
  delete access, same trust level as the owner's own clients). Never print or commit the token.
- **MCP server `tingz`** is configured in `~/.hermes/config.yaml` (`mcp_servers.tingz`) using that token.
  Use its MCP tools directly when they are available.
- **REST fallback** when an action has no MCP tool (e.g. restore, permanent delete, empty trash):

```sh
H="Authorization: Bearer $TINGZ_TOKEN"
curl -s -H "$H" "$TINGZ_SERVER/api/v1/lists/today"
```

- **Health check** (no auth): `curl -s https://tingz.baese.casa/api/v1/health` → `{"ok":true}`.
  If the public URL fails from CT 127, try `http://192.168.1.96:7880/api/v1/health`; if both fail, tell Jordan —
  it runs as Docker compose stack `/opt/stacks/tingz` on CT 117.

## Mental model

- **Areas** (Home, Work) contain **projects**; projects contain **headings** and **to-dos**; **inbox** holds
  loose to-dos. A to-do can also live directly in an area.
- **Lists**: `inbox`, `today`, `upcoming`, `anytime`, `someday`, `logbook` (completed/canceled), `trash`.
- **When**: `{"kind":"inbox"|"evening"|"today"|"anytime"|"someday"}` or `{"kind":"date","date":"YYYY-MM-DD"}`
  (ISO date for Upcoming).
- **Deadline** is separate from When: `"YYYY-MM-DD"` in the server's timezone (`America/New_York`).
- Status is `open`, `completed`, or `canceled`; `trashed` items are hidden from normal lists until restored or purged.
- Tags are titles (missing tags are created on write); checklists are ordered title/done items.

## MCP tools (streamable HTTP)

Endpoint: `POST https://tingz.baese.casa/mcp`, `Authorization: Bearer $TINGZ_TOKEN`. Tools:

| Tool | Use |
|---|---|
| `list_view` | One list or view: `view` = inbox/today/upcoming/anytime/someday/logbook/trash, or `area`, `project`, `tag` by title or id |
| `search` | Full-text search for to-dos |
| `get_item` | One item by id |
| `add_todo` | Create a to-do (`title`, `notes`, `when`, `deadline`, `tags`, `checklist`, `where` = Inbox/area/project/"Project › Heading"/id) |
| `add_project` | Create a project (optional `area`, `notes`, `when`, `deadline`, `tags`, `todos`, `headings`) |
| `add_heading` | Add a heading to a project |
| `add_area` | Create an area |
| `update_item` | Edit title/notes/when/deadline/tags, or `move_to` another place |
| `complete` / `cancel` | Mark to-dos or projects completed / canceled |
| `trash` | Move items to trash (restorable) |
| `checklist_set` | Replace a to-do's checklist (`items`: `[{title, done}]`) |
| `list_areas`, `list_projects`, `list_tags` | Browse the structure |

Prefer **ids** once you have them; titles work too but resolve by exact/unique match. Places can be named
by title or path (`Kitchen reno › Demo phase`). Read the item first before a destructive or bulk change.

## REST API quick reference

Base: `$TINGZ_SERVER/api/v1` (or `https://tingz.baese.casa/api/v1`). All routes need
`Authorization: Bearer $TINGZ_TOKEN` except `/health` and `/auth/*`. JSON in/out; patches take only the
fields you send. `deadline: null` clears a deadline; `tags` replaces tags.

```sh
H="Authorization: Bearer $TINGZ_TOKEN"
B="$TINGZ_SERVER/api/v1"

# Read
curl -s -H "$H" "$B/lists/today"                 # sections of {id,title,...}
curl -s -H "$H" "$B/lists/inbox"
curl -s -H "$H" "$B/projects"; curl -s -H "$H" "$B/areas"; curl -s -H "$H" "$B/tags"
curl -s -H "$H" "$B/projects/<id>/view"          # project with headings/items
curl -s -H "$H" "$B/search?q=plumber"
curl -s -H "$H" "$B/changes?since=0&limit=100"   # change feed (origin = token name)

# Create (parent is optional for to-dos; omit = Inbox)
curl -s -H "$H" -H 'content-type: application/json' -d \
  '{"title":"Call plumber","when":{"kind":"today"},"deadline":"2026-12-24","tags":["home"]}' \
  "$B/todos"
curl -s -H "$H" -H 'content-type: application/json' -d \
  '{"title":"Kitchen reno","notes":"Contractor: Sam"}' "$B/projects"
curl -s -H "$H" -H 'content-type: application/json' -d \
  '{"title":"Kitchen reno","todos":[{"title":"Pick tiles"}]}' "$B/projects"

# Edit, move, status
curl -s -X PATCH -H "$H" -H 'content-type: application/json' -d \
  '{"when":{"kind":"today"},"notes":"Ask about the valve"}' "$B/todos/<id>"
curl -s -X POST -H "$H" -H 'content-type: application/json' -d \
  '{"ids":["<id>"],"to":{"kind":"project","id":"<project-id>"}}' "$B/move"
curl -s -X POST -H "$H" "$B/todos/<id>/complete"   # cancel | reopen, or projects/<id>/complete
curl -s -X PUT  -H "$H" -H 'content-type: application/json' \
  -d '[{"title":"Measure","done":false},{"title":"Order","done":true}]' \
  "$B/todos/<id>/checklist"

# Trash (reversible), restore, permanent delete
curl -s -X POST -H "$H" "$B/todos/<id>/trash"
curl -s -X POST -H "$H" "$B/todos/<id>/restore"
curl -s -X DELETE -H "$H" "$B/todos/<id>"          # purge (must be trashed first for projects/headings/todos)
curl -s -X POST -H "$H" "$B/trash/empty"            # purges everything in trash
```

Areas, projects, headings and tags follow the same REST shape (`/areas`, `/projects`, `/headings`, `/tags`;
create/update/delete by id). Projects, headings and to-dos must be trashed before permanent delete.

## Rules

- Only create, complete, trash, delete or bulk-edit when Jordan asked for it in this conversation.
- Deleting is permanent after trash; use `trash` first, and confirm before `DELETE` / `trash/empty`.
- Do not invent separate task stores — tingz is the single task system. No local SQLite edits; always go through
  the API/MCP.
- If a write returns 401 check `TINGZ_TOKEN`; 403 means the token lacks write scope (Hermes's has it).
- Related local skill: `things3` / `things3-api` are the old Mac mini Things 3 path; prefer tingz for anything
  after the migration.
