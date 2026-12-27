---
name: sahgood-setup
description: Use when starting a new Sahgood project, or bringing an existing repo onto the Sahgood way - the house stack (Next.js on Cloudflare Workers via vinext, D1 + Drizzle, R2, Better Auth, Stripe, Bun), the lint/format setup (oxlint + oxfmt with oxlint-config-sahgood, knip, TypeScript 7) analytics (Tally at tally.sahgood.com) or the security baseline (site lock, admin allowlist, headers, fail-closed flags, deploy preflight), auto-deploy on merge to main (Cloudflare Workers / Vercel / Netlify), for product apps, Hono APIs on Workers, or marketing sites. Not for visual design. Triggers - "sahgood way", "sahgood setup", "set up a new project", "our stack", "our lint setup", "oxlint config", "add analytics", "tally tracker", "security baseline", "pre-commit hook", "GitHub Actions minutes", "CI setup", "auto-deploy", "deploy workflow", "release versions", "changelog", "what goes in AGENTS.md", "free to host", "free plan limits", "public data feed", "cron to R2", "edge caching".
---

# Sahgood setup

The house way to build and ship a web app: **$0 hosting on Cloudflare's free plan, Rust/native tooling, the fewest
dependencies that do the job, and security that fails closed.** This covers stack, tooling, analytics and security
only. **Design is per project**: each app keeps its own look, fonts and components.

Pick the project shape, then copy from its reference repo rather than reinventing:

| Shape | Reference repo | Runtime |
| --- | --- | --- |
| Product app with accounts, files or payments | `~/dev/sahgood-sites/trythefit` (branch `feat/cloudflare` until merged) | Next.js on Workers via **vinext** (`cloudflare.config.ts`, `cf`) |
| API or service with a small UI | `~/dev/sahgood-sites/tally` | **Hono** on Workers (`wrangler.jsonc`) + a Vite web app |
| Marketing or company site | `~/dev/sahgood-sites/sahgoodgroup` | Next.js; prerendered pages, no accounts |
| Live dashboard over public data feeds | `~/dev/sahgood-sites/omniscope` (after its Cloudflare migration) | Vite SPA on Workers static assets + cron Worker → R2 snapshots on a cached custom domain |
| Shared lint/format config | `~/dev/sahgood-sites/oxlint-config-sahgood` (published to npm) | — |

Every shape uses the Tooling, Analytics and Security sections below.

## Stack

| Layer | Choice | Not |
| --- | --- | --- |
| App | Next.js App Router, run on Workers by **vinext** (`cloudflare.config.ts`, `cf` CLI) | Vercel (Hobby bars commercial use), OpenNext unless vinext can't |
| Data | **D1** (SQLite) + **Drizzle**; migrations in `drizzle/`, applied with `cf d1 migrations apply` | Supabase, Postgres, an ORM-less query layer |
| Files | **R2**, private bucket, presigned URLs (`aws4fetch`), keys `uploads/<userId>/…` (7-day lifecycle) and `generated/<userId>/…` | public buckets, proxying files through the Worker |
| Auth | **Better Auth** on D1: email+password (PBKDF2 via Web Crypto, ≤100k iterations), Google, verification + reset emails via **Resend** | Supabase Auth, JS scrypt (blows the 10 ms CPU budget) |
| Payments | **Stripe** Checkout + webhook (`constructEventAsync`), idempotent per event id, prices on an allowlist | trusting client-sent price ids or metadata |
| API shape | server components read D1; **server actions** for mutations; route handlers only for outside callers (webhooks, polling, upload URLs) | GraphQL, tRPC (more code, bigger Worker, more attack surface) |
| Runtime/pkg | **Bun** pinned via `"packageManager": "bun@<x>"`; **Node 26** in every repo: `.nvmrc` is `26`, and **every workflow job** has a `setup-node` step with `node-version-file: .nvmrc` (without it, a job silently uses the runner's own Node), never a number of its own. **Vercel ignores `.nvmrc`**: any repo it builds also needs `"engines": { "node": "26.x" }` in `package.json`, or it uses the project's dashboard setting | npm/yarn/pnpm |

## Tooling (Rust/native first)

| Job | Tool | Config |
| --- | --- | --- |
| Lint | **oxlint** + `oxlint-tsgolint` | `.oxlintrc.json` extends `./node_modules/oxlint-config-sahgood/oxlint/<base>.json`: `next.json` for Next.js apps and sites, `recommended-react.json` for a Hono API with a React/Vite UI (as Tally), `recommended.json` with no UI |
| Format | **oxfmt** | `oxfmt.config.ts`: `import { oxfmt } from "oxlint-config-sahgood"; export default defineConfig({ ...oxfmt })` |
| Types | **TypeScript 7** (native, Go) | `"typecheck": "tsc --noEmit"` (vinext: prefix `cf workers types && `). `@typescript/native-preview`/`tsgo` is the retired preview of the same thing; keep TS 5.x only if a tool needs it as a library |
| CSS | Tailwind v4 via **`@tailwindcss/vite`** | no PostCSS |
| Bundling | Vite 8 (Rolldown + Oxc) via vinext | — |
| Dead code | **knip** with a `knip.json` (mark files started by scripts as entries) | run in `prepr` |
| Tests | `bun test` (unit, D1 via a bun:sqlite shim) — or vitest 5 + `@cloudflare/vitest-plugin` for Worker code in workerd (as Tally); Playwright latest (e2e + billing suite on a local stack) | see "Fast Playwright in CI" below |

Never add ESLint, Prettier, husky or lefthook. The only config package is **`oxlint-config-sahgood`** (the owner's own),
installed from npm as `^1.x` (`npm view oxlint-config-sahgood`) — never a GitHub commit pin. Keep every package on its
latest release (`bun outdated` should list only real constraints, e.g. a peer that pins an exact version); resolve
`vite` to the latest 8.x (add it as an explicit devDependency if a transitive copy lags).

## Dependencies: essentials only, copy the rest

Every package is code you trust to run on your machine, in CI and in production. **Install a library only if it is
essential; otherwise copy the function you need into the project.**

A library is **essential** when at least one of these holds:
- It is the framework or runtime (Next.js, React, vinext, Vite, Hono, Drizzle, the Cloudflare plugins).
- It is **security-critical** and maintained by people whose job is that domain: auth (Better Auth), payments
  (Stripe), request signing/crypto (`aws4fetch`), webhook verification. Never hand-copy these: you'd stop getting
  their security fixes.
- Replacing it would mean owning a large or subtle body of code (an ORM, a charting or animation engine, a rich-text
  editor).

Everything else gets **copied in** instead of installed: class-name joiners (`clsx`-style, ~15 lines), the handful of
icons actually used (SVG components, not an icon package), small hooks, debounce/throttle, slugify, date formatting
(use `Intl`), tiny validators, one-off helpers.

When you copy:
- Put it in `lib/` (or `components/icons.tsx` for icons), typed, with only the parts you use.
- Keep a one-line attribution comment with the source and license (MIT/ISC/Apache need the notice).
- Add a unit test for the behaviour you rely on.

Before every `bun add`, ask: is this essential by the rules above? If not, copy it. Run `knip` to delete anything
unused, and re-check the list when a dependency's use shrinks to a few functions.

**Supply chain** (`bunfig.toml`): `[install] minimumReleaseAge = 259200` (3 days) and
`minimumReleaseAgeExcludes = ["oxlint-config-sahgood"]`. Keep `trustedDependencies` empty or minimal; Bun blocks
install scripts by default, so leave that on.

## Gates: local first, CI minimal

Most checking happens on the developer's machine; GitHub Actions minutes are spent only on what must never break.

| Gate | When | Runs |
| --- | --- | --- |
| `.githooks/pre-commit` | every commit | oxfmt `--check` + oxlint on the **staged files only** (NUL-safe paths, so another session's unfinished files never block a commit), then **typecheck, unit tests and build** (owner's rule: local checks gate every commit, rebase and PR — CI no longer runs them). Fails loudly if `bun` is missing. |
| `bun run prepr` | before opening a PR | `bash scripts/prepr.sh`, the **same file in every repo**: `bun install --frozen-lockfile`, then each of `format:check`, `lint`, `knip`, `typecheck`, `test:unit`, `build`, `test:e2e` the repo defines (missing ones are skipped, so never add a no-op). Repo-specific gates (Worker-size ≤3 MiB gzip, integration stack up → test → down) go inside those scripts, e.g. `build` or `test:e2e`. `test:unit` must not watch |
| CI `e2e` job | PR + push | **E2E only** (Playwright, plus the billing suite where there is one). No lint, typecheck, unit or build jobs. |
| CI `deploy` job | push to `main` only | typecheck + unit as a last guard, apply remote D1 migrations, deploy with `CLOUDFLARE_API_TOKEN` + `CLOUDFLARE_ACCOUNT_ID` (repo secrets; a **custom API token** scoped to the one account + zone: the "Edit Cloudflare Workers" template plus D1 Edit) and plain vars from repo variables |

Install the hook per worktree, never in the shared config (a plain `git config core.hooksPath` in one worktree rewires every worktree of the repo): `"prepare": "git config extensions.worktreeConfig true && git config --worktree core.hooksPath .githooks || true"` (runs on `bun install`). No husky,
lefthook or lint-staged.

`.githooks/pre-commit` (chmod +x; the project needs `typecheck`, `test:unit` and `build` scripts):

```sh
#!/usr/bin/env sh
# Local gate (CI runs only E2E): oxfmt + oxlint on the STAGED files, then typecheck, unit tests, build.
# Staged-only lint means another session's unfinished files never block a commit.
if ! command -v bun >/dev/null 2>&1; then
  echo "pre-commit: bun is not installed or not on PATH (https://bun.sh)." >&2
  exit 1
fi
set -e
cd "$(git rev-parse --show-toplevel)"
# Added/copied/modified/renamed files, NUL-separated (paths like app/(protected)/... survive).
staged() { git diff --cached -z --name-only --diff-filter=ACMR -- "$@"; }
has_staged() { ! git diff --cached --quiet --diff-filter=ACMR -- "$@"; }

if has_staged; then
  staged | xargs -0 bun --bun oxfmt --check --no-error-on-unmatched-pattern --
fi
set -- '*.js' '*.jsx' '*.mjs' '*.cjs' '*.ts' '*.tsx' '*.mts' '*.cts'
if has_staged "$@"; then
  staged "$@" | xargs -0 bun x oxlint --no-error-on-unmatched-pattern --
fi
bun run typecheck
bun run test:unit
exec bun run build
```

**GitHub Actions usage** (minutes are the cost to watch):
- One E2E job, not a matrix: lint, format, typecheck, unit and build run locally in the hook and `prepr`, not in CI.
- Runners are pinned to `ubuntu-24.04`, never `ubuntu-latest` (it moved to 26.04, where Playwright can't install browsers).
- `concurrency: { group: ci-${{ github.ref }}, cancel-in-progress: true }` so a new push cancels the old run.
- `timeout-minutes: 20` on every job; cache `~/.bun/install/cache` keyed on `bun.lock`; Bun from
  `bun-version-file: package.json`, Node from `node-version-file: .nvmrc`.
- Trigger on `pull_request` to `main` and `push` to `main` only; no scheduled runs, no runs on every branch push.
- Deploy only from `main`; never deploy from a PR. The deploy job uses
  `environment: production`, its own `concurrency: { group: deploy, cancel-in-progress: false }`, fails loudly when
  `CLOUDFLARE_API_TOKEN` is missing, and applies remote D1 migrations before deploying (Tally's `deploy.yml`).
- No per-workflow notify job: the `ci.sahgood.com` webhook Worker (a GitHub webhook on the repo) posts one live
  Discord message per commit. Add the repo to it instead of adding `ci-notify` steps: webhook URL
  `https://ci.sahgood.com/github`, events `workflow_run`, JSON, secret from `~/.config/ci-notify/github-webhook-secret`
  (exact `gh api` command in the ci-notify README). Zero Actions minutes; the daily minutes alert stays in ci-notify.

## Auto-deploy on merge to main

**Every repo deploys itself when `main` moves.** A separate `.github/workflows/deploy.yml` runs only on
`push: branches [main]` (plus `workflow_dispatch`), never on PRs. It uses one `concurrency: { group: deploy,
cancel-in-progress: false }`, `environment: production`, `permissions: contents: read`, the self-hosted
`[self-hosted, proxmox]` runner (zero minutes, internet-only), and gives the deploy token only to the steps that call
the host — never to install/test/build. It runs `bun install --frozen-lockfile`, typecheck + unit tests, build with
the production vars, then deploy. `main` CI queues instead of cancelling so a deploy is never cut off.

### Pick the host the repo already uses

| Host | Use it for | Pros | Cons |
| --- | --- | --- | --- |
| **Cloudflare Workers** (`vinext` product apps, Hono APIs, Workers static assets) | **Default for every Sahgood app**: `trythefit`, `tally`, `omniscope`, `sahgoodgroup` | Same account as D1/R2/Analytics; free plan; `cf` CLI deploys the Worker and assets; remote `cf d1 migrations apply <db> --dir drizzle` runs before `cf deploy --prebuilt`; one scoped token; edge caching/rate limits | Node 26 from `.nvmrc` (`cf`/Vite need it to load `cloudflare.config.ts`); every `bindings.secret()` must already exist on the Worker or deploy refuses; build vars come from the workflow env, not committed files |
| **Vercel** | Only repos already living there: `ui-kit`, legacy Next.js sites (e.g. `personal-website-nextjs`) | Native Next.js/Vite builds and previews; `vercel deploy --prod` works without extra config once `.vercel/project.json` exists | Hobby plan bars commercial use; no D1/R2 (you end up split across providers); tokens are account-wide (no read-only); separate build minutes/billing |
| **Netlify** | Legacy static/marketing sites already on it — **do not start new ones** | Simple static builds and `netlify deploy --prod --dir dist`; fine for a pure static page | Another platform to manage; free build-minute cap; no integrated D1/R2/auth; its Next.js support drifts from Workers/vinext. Prefer migrating a static marketing site to Workers static assets |

**Recommendation for our need:** standardize auto-deploy on **Cloudflare Workers** for all house apps and APIs
(`trythefit`, `tally`, `omniscope`, `sahgoodgroup` and new projects); keep **Vercel** only for the repos already
there (`ui-kit` and legacy Next sites) with `VERCEL_TOKEN`; **Netlify** only while a legacy site is still on it, no new
Netlify projects. Reference workflows:
- Cloudflare Workers: `trythefit/.github/workflows/deploy.yml` (vinext + D1 migration + `cf deploy --prebuilt`),
  `tally/.github/workflows/deploy.yml` (Hono + D1 + `wrangler deploy`), `omniscope/.github/workflows/deploy.yml`
  (Vite build + `wrangler deploy`).
- Vercel: `ui-kit/.github/workflows/deploy.yml` (`VERCEL_TOKEN`, `.vercel/project.json`, `vercel deploy --prod`).

**Don't stack workflows on a working platform integration.** In `sahgood-sites`, `personal-website-nextjs` and
`zahraqayoom` already auto-deploy on `main` through Vercel's Git integration, and `sahgoodgroup` deploys through
Cloudflare Workers Builds (GitHub holds no Cloudflare deploy token for it). Adding a second `deploy.yml` there would
deploy every merge twice. Use the Actions `deploy.yml` when the repo needs preflight checks, remote D1 migrations,
build-time env vars, or self-hosted runner minutes; otherwise let the host's Git integration do it. Netlify has no
active site in `sahgood-sites` — `trythefit/netlify.toml` only makes the old Netlify project skip builds.

Credentials and vars live on the GitHub repo, never in the workflow:
- **Cloudflare:** secrets `CLOUDFLARE_API_TOKEN` (a custom token scoped to the one account + zone: “Edit Cloudflare
  Workers” + D1 Edit + Workers R2 Storage; the shared house token is kept at `~/.config/tally/cloudflare-deploy-token`
  and is named “sahgood-sites deploy (CI)”) and `CLOUDFLARE_ACCOUNT_ID`; repo **variables** for the deploy preflight and
  build (`BETTER_AUTH_URL`, `NEXT_PUBLIC_SITE_URL`, `GOOGLE_CLIENT_ID`, `EMAIL_FROM`, the seven Stripe
  `NEXT_PUBLIC_*` price IDs, `VITE_*` for Tally/Omniscope); secrets for `R2_ACCOUNT_ID`, `ADMIN_EMAILS`,
  `ADMIN_ALLOWED_IPS` and any other plain value that should not be public in repo settings. Worker **secrets**
  (`BETTER_AUTH_SECRET`, `STRIPE_*`, `GEMINI_API_KEY`, `VERTEX_API_KEY`, `OPENCODE_GO_API_KEY`, etc.) stay on the
  Worker and are set once; the deploy only needs to see they exist.
- **Vercel:** secret `VERCEL_TOKEN` (account token, full access — no read-only exists); project/team IDs are written
  into `.vercel/project.json` in the workflow.
- **Netlify:** secrets `NETLIFY_AUTH_TOKEN` and `NETLIFY_SITE_ID`; deploy with
  `bunx netlify deploy --prod --dir <build-dir>`.

**Fail loudly after onboarding.** Have the deploy job exit non-zero with a clear message when the host token is missing
(silently skipping hides a broken deploy); while a repo is still being onboarded, a one-line `ready=false` notice is
acceptable, but add the secrets before merging. Verify the first deploy with the repo's smoke check (live URL status,
Worker version ID or D1 migration list) and record it in the PR/runbook.

**Fast Playwright in CI** (Tally 2m25s → 1m04s, trythefit 2m21s → 1m02s):
- No browser download: `channel: "chrome"` when `process.env.CI` (Google Chrome ships on `ubuntu-24.04` runners),
  and no `playwright install` step.
- `fullyParallel: true`, `workers: CI ? "100%" : "50%"`. Specs that write shared data run last as their own project
  (`dependencies: [...]`) or with `test.describe.configure({ mode: "serial" })`; animation-timing specs get a later
  project so they run once the CPU is free.
- CI-only: `retries: 1`, `grepInvert: /screenshots?:/` (review screenshots are local-only), the phone project at
  `deviceScaleFactor: 1` (no GPU on runners, so WebGL/canvas renders in software), `expect: { timeout: 15_000 }`.
- Build once with a cache (`.next/cache` keyed on `bun.lock` + a source hash), serve that production build
  (`next start`) to Playwright in CI, and upload reports/traces only on failure.

## Releases: a version and a changelog line per merge

**Every merge to `main` is a release, and nobody types a version.** `scripts/release.mjs` works it out from git history:
it starts at the newest `CHANGELOG.md` entry and gives each merge since then the next number. Parallel branches never
claim the same version, and a deploy that was cancelled or failed is picked up by the next one.

| PR title | Bump | Changelog section |
| --- | --- | --- |
| `feat: …` | minor | Features |
| `fix: …` | patch | Fixes |
| `feat!: …`, `fix!: …` or a `BREAKING CHANGE:` line | major | Features or Fixes (Other for the rest), marked **Breaking** |
| anything else | patch | Other |

The PR title becomes the changelog line, so write it in plain words. PRs stacked into another PR's branch are listed
under the one that landed.

**Copy from TryTheFit:**

| File | Change for this repo |
| --- | --- |
| `scripts/release.mjs` | `REPO`, the repo's GitHub URL. Needs Node 26 from `.nvmrc`: before 24.2 there is no `import.meta.main`, so it exits cleanly having done nothing. Repos that lint `no-console` need `// oxlint-disable-next-line no-console -- the release job reads this output` above its `console.log` |
| `tests/unit/release.test.ts` | the import paths; it needs real git, so where vitest runs tests in workerd, run it with `bun test` and exclude it from vitest; where vitest already has a Node project, run it there |
| `.github/workflows/deploy.yml` | in the job that **builds**: checkout with `fetch-depth: 0` and `filter: blob:none`, `setup-node` from `.nvmrc`, then `node scripts/release.mjs` before the build. After the deploy: the `release` job, which `needs` the deploy job and its `ready` output (add `outputs:` if the job has none) |
| `lib/version.ts` | nothing for Next.js; a Vite app imports `version` from its `package.json` the same way |
| `AGENTS.md` "Releases", PR template comment | where the version shows |

Show the version small and grey: site footer after the copyright, the account menu, and the admin header linked to the
changelog.

**First setup, in order:**
1. Branch from an up-to-date `main` and commit nothing yet: the script counts every commit since the newest entry, your own included.
2. `package.json` needs a `"version"` field (Tally has none). The script only replaces one; without it the version silently stays unset.
3. Pick the commit that is **1.0.0**: the merge that first put the current product live (ask the owner if several fit).
   Not launched yet? Start at `0.1.0` instead, and keep `feat!:`/`fix!:` for the launch: the first one makes it `1.0.0`. Write its entry by hand, with the
   full 40-character sha, and set `package.json` to `1.0.0`:
   `## [1.0.0](https://github.com/<owner>/<repo>/commit/<sha>) (YYYY-MM-DD)`
4. `node scripts/release.mjs` backfills every merge since. Reword unclear lines now; after this, never edit versions or entries by hand.
5. Sum up anything older as a few `0.x` entries by period. Backfilled versions get no git tags.

**Traps:**
- **Each site has its own version, changelog and script copy.** Never share a number or a release job between repos.
- The `release` job alone gets `contents: write`. It pushes with the built-in `GITHUB_TOKEN`, which starts no workflow,
  so its `chore(release): vX.Y.Z` commit doesn't deploy again. With a personal token every merge
  would deploy twice.
- It checks out into its own folder (`path: release`): the self-hosted runner keeps the deploy's checkout, where the
  pre-commit hook is installed.
- A branch rule that requires PRs on `main` blocks its push; allow GitHub Actions to bypass that rule.
- **Public repo:** `runs-on: ubuntu-24.04`.
- **Repo deployed by Cloudflare Workers Builds:** put the `release` job alone in `.github/workflows/release.yml`, on push
  to `main` (copy sahgoodgroup's). The bot's commit makes the host build a second
  time, now with the new version; that is accepted.
- **Repo deployed by Vercel's Git integration:** stop and ask the owner. Vercel may refuse to deploy the bot's commit on a
  private repo (Hobby plan; not tested). Deploying from Actions with `vercel deploy`, as ui-kit does, avoids that.
- **npm package** (`oxlint-config-sahgood`): keeps its own flow, a `version` bump in the PR.

## Project `AGENTS.md`

Every repo has an `AGENTS.md` (and never a `CLAUDE.md`, which hides it). Keep it to rules and traps, one line each;
anything readable from the source stays in the source. Sections, in order:

1. **What it is**: one line (product, runtime, which shape above).
2. **Commands**: `dev`, `build`, `typecheck`, `lint`, `format`, `test:unit`, `test:e2e`, `prepr`, `deploy`,
   `db:migrate:local`; Node 26 (`.nvmrc`) and the Bun version.
3. **Before committing / before a PR**: the hook runs automatically; run `bun run prepr` before a PR. CI runs only
   E2E (and the deploy). Any PR that changes what a user sees carries **before and after screenshots** (see Pull requests).
4. **Config and secrets**: where each kind lives (Worker secrets, plain vars from the deploy shell, `NEXT_PUBLIC_*` at
   build), the fail-closed dev flags, and "never commit secrets".
5. **Layout**: where routes, server logic (`lib/`), schema/migrations, tests and scripts live.
6. **Traps**: the project's own gotchas (migrations before deploy, `.dev.vars` precedence, anything that bit before).
7. **Owner-only actions**: deploys, DNS, Cloudflare/Stripe/Google account changes, secrets, merges: stop and ask.
8. **Releases**: every merge is a release, the PR title is the changelog line, where the version shows.
9. **Runbooks**: link `docs/runbooks/` and say which runbook covers deploy, migrations and rollback.

## Pull requests: show it works

Every repo ships `.github/pull_request_template.md`, **copied from TryTheFit**. A PR proves the change works, not just that it
compiles:

```markdown
<!-- The PR title becomes the changelog line: "feat: ..." or "fix: ...", in plain words. -->

## What

<!-- What changes for users or developers, and why. -->

## Before and after

<!-- Required for any visible change: the same page, screen size and state, before and after. Write "No visible change" otherwise. -->

| Before | After |
| ------ | ----- |
|        |       |

## Checks

- [ ] `bun run prepr` passes

## To confirm

<!-- Open questions, risks or follow-ups. Delete if there are none. -->
```

- **Change only what doesn't fit the repo:** the check commands (a Rust repo lists its `cargo test`, `clippy` and `fmt`
  commands instead of `bun run prepr`), and the title comment when there is no changelog ("becomes the commit on main").
- **"Before and after" holds real screenshots** for any visible change: `| ![before](url) | ![after](url) |`, one row per
  page or screen size. Otherwise replace the table with "No visible change".
- **Existing repo without the template:** add it in its own small PR. GitHub only fills it in once it is on the default
  branch.
- **Screenshots come from the running app**, never a mockup: "before" from `main` (a temporary worktree at
  `origin/main`, or production), "after" from the branch. Same route, viewport and theme; add a mobile pair (390 px wide)
  when the layout can change. Capture with `browse` (`browse navigate <url>` → tab id, `browse emulate` for the viewport, `browse screenshot --tab <id> --fullPage --scale device --path <file>`; the `show-image` skill has the full sequence).
- **Wait for animations** before capturing (staggered or typed-in content): wait for the last element, or capture with
  `prefers-reduced-motion` set.
- **Hosting the images:** GitHub has no API for PR attachments. Push them to an orphan `pr-assets` branch
  (`pr-<number>/before.png`) and embed `https://github.com/<owner>/<repo>/blob/pr-assets/pr-<n>/after.png?raw=true`.
  Never commit screenshots to the feature branch.
- Agents tick a Checks box only for what they actually ran; anything left unchecked is named in the PR.

## Runbooks

Operational steps live in `docs/runbooks/<task>.md` (deploy, D1 migrations, rollback, secret rotation, site-lock
removal, DNS switch), not in someone's head or chat history. Each runbook:

1. **When to use it** and who may run it (owner-only steps marked; agents stop and ask there).
2. **Preconditions**: the checks to run first (`bun run prepr` green, migrations applied to remote D1, required vars set).
3. **Steps**, one command each, copy-pasteable.
4. **Verify after every step that changes something**: the command or page that proves it worked and what "good" looks
   like (status code, row count, `wrangler tail` line). For anything visible, capture a screenshot of the result and
   compare it with the before shot.
5. **Rollback**: how to undo each step, and the point after which undo is no longer possible.

Run a runbook end to end on a preview or test hostname before trusting it for production, and update it in the same PR
as any change to the steps it covers.

## Analytics: Tally

Tally (`~/dev/sahgood-sites/tally`, served at `tally.sahgood.com`) is the house analytics, Umami-compatible and privacy-focused (no
ad cookies). Every project gets the tracker in the root layout's `<head>`:

```tsx
<Script src="https://tally.sahgood.com/script.js" data-website-id="<this site's id from Tally>"
  data-domains="<prod hostname(s), comma-separated>" strategy="afterInteractive" />
```

- Create the site in Tally first to get its website id (one id per site, never reused). `data-domains` keeps local
  and preview traffic out of the stats.
- Custom events with `umami.track('event-name', { ...props })` (TryTheFit wraps this in `lib/analytics.ts`).
- Signed-in users: `umami.identify(hmac(user.id))`, a server-computed keyed hash. Never send emails, names or raw ids.
- The privacy policy names Tally as the analytics provider. If a CSP `script-src` is ever added, allow
  `https://tally.sahgood.com`.
- Env names: `NEXT_PUBLIC_TALLY_SCRIPT_URL` and `NEXT_PUBLIC_TALLY_WEBSITE_ID` (never `UMAMI_*`); add them in the
  host (Vercel/Netlify/Workers) before shipping code that reads them.
- Location comes free (country, region, city from Cloudflare; no IPs stored). Where to look: the **last 24 h–1 week
  in Tally** (dashboard or the `tally` MCP); **anything longer in Grafana** on the Proxmox VM (nightly SQLite copy,
  `grafana` MCP).

## Free plan: $0, safe and fast

Every project must run on Cloudflare's **free plan** with nothing that can bill. Design around these limits up front;
they decide the architecture, not just the config.

| Limit (free plan) | Value | Design rule |
| --- | --- | --- |
| CPU per invocation, **crons included** | 10 ms | Never `JSON.parse` or transform a multi-MB payload in a Worker. Store upstream bytes as received; trim in the browser. Network wait does not count. |
| Worker requests | 100k / day | Anything polled by browsers must not go through the Worker. Static assets and cached R2 custom-domain reads don't count. |
| Subrequests | 50 per invocation | Stagger scheduled fetches across minutes; one `* * * * *` cron picks what is due from the minute. |
| Cron triggers | 5 per Worker, 1 min minimum | One trigger, cadence per job in code. |
| R2 | 10 GB, 1M Class A, 10M Class B / month | Budget writes in the design; guard them in code (Tally's `R2_MAX_*` vars) so the month stops writing before it bills. |
| Cache Rules / rate limiting | 10 rules; rate-limit binding free | Edge caching and per-IP limits cost nothing: use them. |

**Shared public data (feeds, catalogues, open APIs): pull once, serve from the edge.** A scheduled Worker fetches each
feed on its own cadence and writes it to R2 (`feeds/v1/<name>`, overwritten in place, `httpMetadata.cacheControl` set
to `public, max-age=<ttl>, stale-while-revalidate=<2×ttl>`). Browsers read it from the bucket's **custom domain**
(`data.<app>.<domain>`) behind one Cache Rule (eligible for cache, edge TTL from origin; JSON isn't cached by default).
Upstream load is then fixed by the schedule, not by traffic, and reads never touch the Worker. Omniscope
(`~/dev/sahgood-sites/omniscope`) is the reference.
- Only republished **public** data may live in a public bucket, in its own bucket. User files stay in a private
  bucket with presigned URLs (Stack table). `r2.dev` access stays off; CORS allows only the app's origins.
- Validate before overwriting (status, content-type, minimum size); on failure keep the old object, so the app shows
  slightly older data instead of an error. Expose `Last-Modified` so the UI can show the data's age.
- Respect upstream rules: one request where one will do, a `User-Agent` naming the app, treat "not modified" answers
  as success, no retry loops on throttling (CelesTrak, Nominatim and Overpass all ban hammering).

**Per-user or per-viewport lookups** (geocoding, search, map-area queries) go through same-origin Worker routes that
normalise the input (round coordinates, upper-case ids), serve from `caches.default` first, check `Sec-Fetch-Site`
(set `Vary` on every outcome, `no-store` on errors) and sit behind a rate-limit binding.

**Secrets never ship to the browser.** A key in `VITE_*` / `NEXT_PUBLIC_*` is public; move the call behind a Worker
route with the key as a secret. Keys that must be client-side (map tiles) get an HTTP-referrer restriction in the
provider's console.

**Fast by default:** static assets for the app shell, edge-cached snapshots with stale-while-revalidate (no visitor
waits on an upstream), small payloads (store the most compact format the upstream offers), and no upstream call on
the request path that a cached copy could answer.

## Security baseline (every project)

- **Fail closed, opt into dev conveniences:** dev-only behaviour needs an explicit flag that the deploy preflight
  refuses: `EMAIL_LOG_ONLY=true` (log emails instead of sending), `R2_LOCAL_FALLBACK=true` (same-origin signed file
  URLs). Missing provider config throws; it never silently degrades.
- **Every env var declared** in `cloudflare.config.ts` (`bindings.secret()` / `bindings.text(process.env.X || default)`);
  undeclared vars never reach the Worker. Plain vars and `NEXT_PUBLIC_*` come from the **deploy shell** at deploy/build
  time, so `scripts/deploy-preflight.sh` (first step of `bun run deploy`) refuses empty required vars, dev flags, and
  non-https origins. Secrets go on the Worker; never in git, chat, or shell history (`read -rs`, a `chmod 600` file
  outside the repo, shred after).
- **Authorization from the session only:** every query scoped by the session user id; never trust ids from the body.
- **Redirects:** every `next`/`redirect_to`/`callbackURL` through `toSafeInternalPath`, which rejects `//` and `/\`.
- **Site lock** while pre-launch: `SITE_LOCK_PASSWORD` secret → password page; cookie = HMAC keyed with a separate
  secret (not a plain hash), constant-time compare, `noindex` header and `robots` disallow while locked, an edge rate
  limit on the unlock endpoint, webhook and OAuth callbacks exempt. In production an unset password must fail
  **closed** unless the lock is explicitly disabled.
- **IP allowlists** (admin, MCP, internal endpoints) fail closed when unset in production and accept CIDR ranges
  (Tally's `mcp/ip.ts`). Cookie-authenticated mutations check `Origin`/`Sec-Fetch-Site` (Tally's `auth/guard.ts`);
  bearer-token auth never falls back to the cookie.
- **Admin:** `ADMIN_EMAILS` (verified accounts only) + `ADMIN_ALLOWED_IPS` (checks `cf-connecting-ip`) in the app, and
  a Cloudflare WAF custom rule blocking `/admin*` outside the owner's IP; non-admins get a plain 404.
- **Headers** via `next.config.mjs headers()` (applies to prerendered pages too): HSTS, nosniff, `X-Frame-Options: DENY`,
  `Referrer-Policy: strict-origin-when-cross-origin`, Permissions-Policy, CSP `frame-ancestors 'none'; base-uri 'self';
  object-src 'none'; form-action 'self' https://checkout.stripe.com https://accounts.google.com`.
- **Edge rate limit** (free plan: 1 rule): `/api/auth/*` and `/api/unlock`, 10 requests / 10 s per IP.
- **Emails** link to website pages (`/verify-email?token=…`, `/reset-password?token=…`), not `/api/auth/…`.

### Same baseline in a Hono service (Tally shape)

The rules are identical; only where they live changes. Headers: `hono/secure-headers` middleware with the same values.
Site lock and admin allowlist: Hono middleware reusing the pure helpers from TryTheFit's `lib/site-lock.ts` and
`lib/admin/access.ts` (no Next.js imports in them). Redirect targets: the same `toSafeInternalPath`. Stripe webhook:
a `POST` route that verifies with `constructEventAsync` against the `STRIPE_WEBHOOK_SECRET` secret, then records
`event.id` in a `processed_stripe_events` table in the same D1 `batch()` as its effect (TryTheFit's `lib/credits.ts`
pattern), so a Stripe retry is a no-op whatever the effect is. Env vars:
declared in `wrangler.jsonc` (`vars`) and set with `wrangler secret put`; the deploy preflight checks the same things.

## New project, in order

1. Copy, per shape:
   - **Every shape**, from TryTheFit: `.oxlintrc.json` (then pick the base), `oxfmt.config.ts`, `bunfig.toml`,
     `knip.json`, `.githooks/`, `.github/pull_request_template.md`, `scripts/{prepr,deploy-preflight,worker-size}.sh`, `.nvmrc`, `utils/safe-redirect.ts`,
     the `"packageManager"`, `"prepare"` (per-worktree form) and script entries in `package.json`. Then the files in
     Releases above, starting the changelog at `0.1.0`; title the PR that goes live `feat!: …`, which makes it `1.0.0`.
   - **Product app**, also from TryTheFit: `cloudflare.config.ts`, `vite.config.ts`, `next.config.mjs`,
     `lib/{db,auth,session,password,email,email-templates,storage,site-lock,security-headers}`, `scripts/test-stack.sh`.
   - **API/service**, from Tally: `wrangler.jsonc`, `src/worker` layout, `web/` (Vite) and its build/deploy scripts;
     then add the baseline as in the section above.
   - **Marketing site**, from sahgoodgroup: its Next.js setup; host it on Workers via vinext like the product app.
2. `bun install` (sets the hook), then `bun run db:generate && bun run db:migrate:local`.
3. Owner steps (stop and ask): `cf auth login`, create D1/R2, R2 token + CORS + lifecycle, secrets, Google OAuth client,
   Resend domain, Stripe products/webhook, `CLOUDFLARE_API_TOKEN` for CI. Follow TryTheFit's
   `docs/superpowers/notes/cloudflare-owner-checklist.md`.
4. Deploy behind the site lock on a test hostname; smoke-test sign-up email, Google sign-in, checkout, refund, the main
   feature; then switch the real domain.

## Next.js and marketing-site extras

- Every Next repo sets `agentRules: false` in `next.config` so `next dev` never rewrites `AGENTS.md`.
- Validate env vars at startup and fail fast (`@t3-oss/env-nextjs` or a small zod schema) where a project has many.
- Marketing sites ship `app/robots.ts`, `sitemap.ts`, `manifest.ts` and JSON-LD, each with a test, and gate motion
  on `prefers-reduced-motion`. A site with no server logic can be a static export on Workers static assets instead
  of a full vinext Worker (cheaper, nothing to secure); move to vinext once it needs server code.
- Contact forms: Turnstile plus an edge rate limit, and a server-side endpoint, never a secret in `NEXT_PUBLIC_*`.
- Every site names its operator: the footer reads "<Product> is operated by SAH GOOD GROUP LLC" next to the
  copyright (the legal entity in the privacy policy and terms), and signed-in app shells carry the same line.
- `typecheck` runs `tsc` over every tsconfig project in the repo (root, `web/`, `tests/e2e`), not only the root.
- Tests: `bun test` for logic; vitest + happy-dom is acceptable for React component tests.

## Gotchas

- oxfmt needs a runtime that can load its `.ts` config: run it as `bun --bun oxfmt`.
- On Workers `process.env.NODE_ENV` is **not set at runtime**: never gate fail-closed behaviour on it (a
  "production only" check silently fails open). Decide from explicit vars instead (e.g. lock on unless
  `SITE_LOCK_DISABLED=true`) and test the no-secrets case in `vite preview`/`wrangler dev`.

- System Node without TS stripping can't load `cloudflare.config.ts` (`ERR_UNKNOWN_FILE_EXTENSION ".ts"`): use nvm's
  Node from `.nvmrc`. Vite refuses to run under Bun.
- `.dev.vars`, when present, is the **only** source of local secrets (shell and `.env.local` are ignored).
- New Drizzle migrations must be applied to the **remote** D1 before deploying code that uses them.
- Prerendered pages still invoke the Worker (`runWorkerFirst: '/*'`); exclude only static asset folders.
- Workers' 10 ms CPU limit: measure PBKDF2 on a preview deploy; lower `PBKDF2_ITERATIONS` before real users exist.
- Stripe Tax needs a head-office address even in test mode, or Checkout fails.
- A `<img>` loaded without CORS poisons the cache for a later CORS `fetch` of the same URL: use `cache: 'no-store'`.
