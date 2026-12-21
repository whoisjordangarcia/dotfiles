# Mobbin research: learnings

Dated, short, verified facts only. Newest first within each section.

## Access

- 2026-12-21: Mobbin MCP is now configured in `~/.config/opencode/opencode.json` (`mcp.servers.mobbin`, remote
  `https://api.mobbin.com/mcp`) and OAuth-authenticated with the user's Mobbin account. Use the `mobbin` namespace
  in Code Mode (or tools after `opencode reload`): `search_screens`, `search_flows`, `search_sections`,
  `list_collections`, `get_collection_contents`, `create_collection`, `save_content`, `add_comment`.
  Endpoint docs: `https://mobbin.com/mcp.md`. OAuth was completed by running
  `opencode mcp auth mobbin --standalone` and opening the printed Supabase URL in the shared login-browser Chrome
  (Mobbin consent -> Continue); it auto-completes.
- 2026-12-21: Use the shared login-browser Chrome at CDP `127.0.0.1:9222` (Playwright `connectOverCDP`) when the browse MCP is down. Signed in via the existing Google session
  (arickho@gmail.com) on the Mobbin login page.
- 2026-12-21: This account is signed in but Pro is expired ("Reactivate Pro" banner). App/screen/search pages still
  load, but each search and each app page shows only 2 preview screens; individual screen pages, flows, and related-app
  links work.

## URL patterns

- Verified 2026-12-21: `https://mobbin.com/search/apps/web?content_type=screens&q=<query>` (logged in; shows 2 preview
  screens + related app links. Signed out it redirects to `/?redirect_to=...`).
- Verified 2026-12-21: `https://mobbin.com/screens/<uuid>` opens a modal with the screen image/video and a `Found in`
  flow link; `https://mobbin.com/flows/<uuid>` and `https://mobbin.com/apps/<slug>/<uuid>/screens` work.
- Verified 2026-12-21: High-res screen media is downloadable from the modal's `img.currentSrc` (e.g. 1440x1020) or the
  `<video>` `poster` attribute for video screens (e.g. 1920x1204). Pick the dialog `<img>` with naturalWidth ~742 as
  the main preview; related-card images are 755px wide.

## Queries that worked

- 2026-12-21: `AI chat`, `AI assistant`, `chat sidebar`, `chat interface` returned strong results. `copilot` and
  `AI copilot` returned 0 results on web screens.

## Best references by pattern

- 2026-12-21 Chat thread + composer: Claude
  (`https://mobbin.com/screens/98255484-f7b1-43c3-b9a1-1c6f971de3bd`), Intercom reply
  (`https://mobbin.com/screens/4fda513e-234e-42c7-a3f6-c36d5e2a28ad`), Tines history popover
  (`https://mobbin.com/screens/5a3d65a2-376d-4fdf-bafa-3f3c93f4d741`).
- 2026-12-21 Empty state / starters: Intercom
  (`https://mobbin.com/screens/c9b71ba0-6b38-4aeb-96e4-26e9f9a8cab1`), Claude home
  (`https://mobbin.com/screens/33b8745d-b1f7-405b-aa9c-a50c06e44ab4`), Notion chat home
  (`https://mobbin.com/screens/1de6d932-63c7-4838-b317-800e02aab879`).
- 2026-12-21 Side panel / tool activity: Notion side panel
  (`https://mobbin.com/screens/a6cb612c-0b41-4a21-afb5-761f4512a48d`), Dropbox Dash thinking + sources
  (`https://mobbin.com/screens/f4ca9d48-c17a-40e5-98a2-f3a293483967`), Mailchimp Analytics AI
  (`https://mobbin.com/screens/3e8a39e1-337d-4062-9311-af05dee96642`), Dovetail context chip
  (`https://mobbin.com/screens/8f409598-67d0-4d03-99b3-b55ca3cc5594`).
- 2026-12-21 Dark / artifacts: FLORA (`https://mobbin.com/screens/303b3c96-301e-47e2-b336-7c8436a37f62`), Langdock
  split view (`https://mobbin.com/screens/3a1f7f69-34db-4716-a240-04a50fb04511`).
