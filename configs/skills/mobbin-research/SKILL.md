---
name: mobbin-research
description: Find real, shipped UI references on Mobbin (mobbin.com) for a screen, flow or pattern - login and sign-up, onboarding, paywalls, pricing, generation studios, galleries, settings - and return direct Mobbin links with what to take from each. Use when the user says "use Mobbin", "find references", "how do other apps do X", "show me Mobbin links", or before designing a surface where proven patterns matter. Learns: every run appends what worked to LEARNINGS.md.
---

# Mobbin research

Mobbin is a library of 600k+ screens from shipped apps and sites. Use it to ground a design in what real products do,
then design something of our own: references inform structure and behaviour, never get copied (no lifted assets,
copy, logos or trade dress).

**Read `LEARNINGS.md` first** (next to this file). It holds verified URL patterns, queries that worked, and the best
reference apps per pattern from earlier runs.

## Access (check in this order)

1. **Mobbin MCP** (Pro/Team plan; setup at https://mobbin.com/mcp). In Claude Code: `searchTools("mobbin")`. If its tools
   exist, use them: they return screens with app names and links, no browser needed.
2. **The user's browser** through the `browse` MCP, signed in to Mobbin. Search pages redirect to the homepage when
   signed out (`mobbin.com/?redirect_to=...`), so check the URL after loading. If signed out, call
   `handoff("Log in to Mobbin in this tab, then tell me")` once. Never create accounts or enter credentials yourself
   unless the user gave them for this.
3. Neither available: say so and stop. Do not substitute generic web search results and call them Mobbin.

## Run

1. Turn the need into 2-4 concrete pattern queries (e.g. "sign in with google", "login", "image generation", "AI
   avatar"), and pick platform: web vs iOS/Android.
2. Search, open the strongest results, and collect 5-10 references. Prefer apps with real craft in the relevant
   pattern over famous names.
3. Report as a list, each item: app name, **direct Mobbin link** (screen or flow URL), and one line on what to take
   (a structural or behavioural idea, e.g. "Google button is the only primary action; email is a text link").
   Group by pattern. Add a short synthesis: the 3-5 moves most references share, and one that is worth doing better.
4. If the user wants images in the conversation, screenshot the screens (respect Mobbin's terms: for internal reference,
   not redistribution).

## Learn (always, at the end)

Append to `~/dev/dotfiles/configs/skills/mobbin-research/LEARNINGS.md` (the source; the installed copy is overwritten
by sync), then run `bash ~/dev/dotfiles/script/skills/setup.sh` so the next session reads it:

- URL patterns you verified (search, filters, screen and flow links), marked verified with the date.
- Queries that returned good results, and ones that did not.
- Best reference apps per pattern, with their links.
- Anything about access (login, plan limits, MCP tool names).

Keep entries short and dated; merge duplicates instead of appending repeats; remove anything proven wrong.
