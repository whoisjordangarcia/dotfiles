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

- Verified 2026-12-21: the user's liked/saved items live at `https://mobbin.com/saved/<mobile|web|sites>/<apps|screens|flows|sections>`
  (`/collections` redirects there). Saved site sections link to `/sites/sections/<uuid>`.
- Verified 2026-12-21: site-section modals are often `<video>`s, so a screenshot shows a grey box. Grab the dialog's first
  `video.poster` (a 1920x1200 WebP despite the `.mp4` name), `curl` it, and save as `.webp` to view it. No ffmpeg on atelier.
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

- 2026-12-22: `usage dashboard`, `billing usage`, `monitoring dashboard` and `token usage` (web screens) gave strong usage and spend
  screens. `cost breakdown` was mostly off-topic. Screen images fade in: wait for the image and its parents to reach full opacity
  before a screenshot, or it comes out as a grey box.

- 2026-12-22 (browser): run one search per `execute` and never call `page.mouse.wheel` on a results page (it hung for 20 s). Result
  thumbnails stay grey for a while; open each `/screens/<uuid>` and read `img.currentSrc` or the video `poster` instead.

## Best references by pattern

- 2026-12-22 Plan limits and quota lists: Searchable, the one budget that matters drawn big and the rest quiet
  `https://mobbin.com/screens/fe472f9f-ee12-454c-90de-02048e12c138`; Luma, usage as one full-width ledger instead of cards
  `https://mobbin.com/screens/41b44494-5bc3-44dd-b7f2-fdba55bee191`; VEED plan limits, counts phrased as "remaining"
  `https://mobbin.com/screens/f73e6929-dfbc-4229-b013-128dd548d47c`. Query: `usage limits` (web screens).
  To find the screen image, take the first `img` over 900px wide whose URL doesn't contain `dictionary` (those are menu art).
- 2026-12-22 Competitor and pricing reports: Productboard competitive analysis, section rail beside a readable column
  `https://mobbin.com/screens/6dc306d4-406a-438f-85fd-0b9e969d7999`; Mailchimp benchmarking, table and bars read together
  `https://mobbin.com/screens/1893d1d2-0366-49a7-b93e-94d632b7ac84`; Stripe benchmarking, you against the median
  `https://mobbin.com/screens/ffd6ce71-f622-4094-b3f1-2bde913a63e9`. Queries: `competitor analysis`, `benchmark report`.
- 2026-12-22 Reviewing one large photo: FLORA review mode, big image left, notes and related photo in a side column
  `https://mobbin.com/screens/c5f4d036-e0f5-41cb-96ee-fa9b48f6435f` (query `image comparison`; no true before/after slider in the top results).

- 2026-12-22 Photo-led pages, lookbooks and pick trays: H&M campaign, edge-to-edge photo pair with one caption row
  `https://mobbin.com/screens/0743cb64-c1dc-4179-a824-926247efcce3`; Nike campaign, tight photo mosaic
  `https://mobbin.com/screens/117345ef-aff1-4053-8526-65ca7058fd1c`; Gentle Monster lookbook, one row of large photos
  `https://mobbin.com/screens/658aeb02-b265-401f-af7b-c01f1c4f83d0`; FLORA model maker, picks as a thumbnail tray
  `https://mobbin.com/screens/e8f2b912-7a6f-490a-a70e-fc2a49b338e0`; Midjourney moodboards, heading then All/Selected row then grid
  `https://mobbin.com/screens/c6c5763a-3d41-4129-a14a-1242bcbafad5`; Luma, labelled source image next to the result
  `https://mobbin.com/screens/507306e4-1fff-4a1d-bac8-df47e1003413`.

- 2026-12-22 Usage, spend and ops dashboards: Tines AI monitoring, one stat strip plus one segmented spend bar
  `https://mobbin.com/screens/d5f562e4-ebc7-4824-b2a0-bf7424487785`; FLORA usage, dark, share bar over a quiet list
  `https://mobbin.com/screens/93a17b3f-2979-4161-9887-f019744af77a`; Braintrust billing, daily bars with plan usage
  `https://mobbin.com/screens/dbdfbea8-9952-418a-ba6a-ce0c09e19d0c`; Replit usage, totals above the chart
  `https://mobbin.com/screens/2c7b7330-0e99-4758-ac1c-3ae965838fb5`; Snowflake, dense small charts
  `https://mobbin.com/screens/9d47d927-7738-4af1-ae1e-a18166983c76`.

- 2026-12-21 Logos (TryTheFit): FLORA Fashion Studio, one solid four-part symbol
  `https://mobbin.com/screens/367cbe09-3c0b-4e4b-9045-b0d8d73042da`; Gentle Monster, high-contrast caps wordmark alone
  `https://mobbin.com/screens/40b5aaac-8e7b-4172-a1df-fce35f49e6d3`. Web screen query `fashion logo` found both.
  App icons lazy-load and were still blank 5 s after opening the page.

- 2026-12-21 Fonts on the user's saved brands (computed styles on the live sites; Mobbin pages don't name fonts): Metalab PP Eiko +
  Basis Grotesque, Paraform Bureau Serif/Sans, Whop Acid Grotesk + Inter, Ada Roobert, Ditto ABC Social, Cosmos custom
  `cosmosOracle`, Stripe Söhne; also FLORA Exposure + Geist (not a save). Newer saves: Paraform
  `https://mobbin.com/sites/sections/25505391-659c-4d67-978e-83b976c6e211`, Stripe
  `https://mobbin.com/sites/sections/033e268c-5938-4b45-97c3-4f355f1a63c8`.
- 2026-12-21 User's saved taste (TryTheFit refresh): Metalab stats (black, huge serif numerals, thin accent rules)
  `https://mobbin.com/sites/sections/d1ec1b21-2244-4713-a2d1-613fa0c98f87`; Whop stats (dark product shot + mono numbers)
  `https://mobbin.com/sites/sections/87bd4d14-a351-43c2-b72a-9c9caeef9eb7`; Ada (saturated flat color blocks, pill nav)
  `https://mobbin.com/sites/sections/40eaa33f-a818-4076-aaa0-d6e5b87dd195`; Ditto hero (giant bold sans, one highlight block)
  `https://mobbin.com/sites/sections/a7822b4f-e90a-459a-a187-ee5a1cc2e478`; iOS apps Cosmos and One Year.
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
