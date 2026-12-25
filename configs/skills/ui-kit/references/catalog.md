# Catalog

Import paths assume the default shadcn alias `@/components`.

## Kit components (`@/components/kit/<name>`)

### Container

`size?: "sm" | "md" | "lg" | "full"` (default `lg`). Horizontal gutter + max width.
Wrap every page and every marketing section. Nest a `sm` container for prose.

### PageHeader

`title`, `description?`, `actions?`. App page title row, renders the page `h1`.
Put primary page actions (New, Save, Export) in `actions`.

### Section

`title?`, `description?`, `actions?`, `children`. Groups related content under an `h2`.
Stack several inside a `Container` with `space-y-10`.

### StatCard

`label`, `value`, `delta?: number`, `icon?`, `description?`, `trend?: "up" | "down" | "neutral"` (default `up`). Metric tile. Put 2 to 4 in a responsive grid:
`grid gap-4 sm:grid-cols-2 lg:grid-cols-4`. Use `trend="down"` for metrics such as churn where decreases are desirable, and `neutral` when change has no positive/negative meaning. Use `description` for comparison context.

### EmptyState

`icon?`, `title`, `description?`, `action?`, `variant?: "plain" | "outline"`, `size?: "sm" | "md"`. Defaults to plain, medium. Use plain inside tables/panels and outline for a standalone region.
Always give it an `action` when the user can create the missing thing.

### FormField

All `Input` props plus `label`, `description?`, `error?`, `wrapperClassName?`.
Generates an id and wires `aria-describedby` / `aria-invalid`, preserving external description IDs. Description hides while an error is shown. Required fields display an indicator; errors are announced.

### LoadingButton

All `Button` props plus `loading?: boolean`, `loadingText?: ReactNode`. Disabled and spinner while loading, with an optional pending label. Spinner respects reduced motion.

### CoordinatesBadge

`latitude: number`, `longitude: number`, `precision?: number` (default 6), `label?: string` (accessible prefix, default "Coordinates"), `spin?` (default true), `glow?` (default true), plus span props.
Monospace lat/long pill with a compass glyph that turns slowly (static under reduced motion). Use as a `FlowingHero` / `Hero` eyebrow or in a footer for a studio or venue location. Pass real coordinates; never hardcode the string.

### FlowingPaths

`lines?: number` (default 4), `colors?: string[]` (any CSS color; default is the canvas's text color, `text-primary`), `speed?: number` (default 1, 0 freezes), `intensity?: number` (0 to 1, default 0.35), `glow?` (default true), `seed?: number`, plus canvas props.
Animated background of slow layered sine paths. Absolutely positioned and `aria-hidden`: put it first inside a `relative overflow-hidden` parent and wrap the content after it in a `relative` element. Paints one static frame under prefers-reduced-motion, pauses off-screen and in hidden tabs, recolors on theme change, renders nothing if canvas 2D is unavailable. One per page, behind a hero or a CTA band; use `FlowingHero` for the common case.

### Reveal / FocusReveal

`Reveal`: `delay?` (ms), `duration?` (ms, default 600), `once?` (default true), `rootMargin?`, plus div props. Fades and lifts children in as they scroll into view.
`FocusReveal`: `delay?` (ms, default 300), `duration?` (ms, default 900), plus span props. Pulls content from blur to sharp on mount; wrap the hero headline text in it.
CSS transitions plus IntersectionObserver, no animation library. Reduced motion: Reveal shows content immediately, FocusReveal is a short fade. Use Reveal on marketing sections below the fold, staggering siblings by 80 to 120 ms; never on app UI, forms or anything above the fold except the one FocusReveal headline.

## Blocks (`@/components/blocks/<name>`)

### Hero

`eyebrow?`, `title`, `description?`, `actions?`, `align?: "center" | "start"`, `children?`, `media?`. Marketing hero, centered by default. Use `align="start"` for a left-aligned layout and `children` for supporting content such as an install command. Optional `media` places a preview or image beside the copy on wide screens and below it on mobile. First section of a landing page.
`actions` usually holds one `Button` and one `Button variant="outline"`.

### FlowingHero

`eyebrow?`, `title`, `description?`, `actions?`, `tone?: "default" | "primary"`, `fullHeight?`, `scrollTo?: string` (id of the next section; adds a scroll-down link), `scrollLabel?`, `paths?: FlowingPathsProps`.
Loud editorial hero: oversized left-aligned headline over a `FlowingPaths` background. `tone="primary"` drenches the section in the primary color (best with the sahgood theme). Use instead of `Hero` for studio, agency, portfolio or launch pages; put a `CoordinatesBadge` or `Badge` in `eyebrow` and wrap the title text in `FocusReveal`. Pill buttons (`className="rounded-full px-6"`, `size="lg"`) match it. With `tone="primary"`, invert the buttons (`className="bg-primary-foreground text-primary hover:bg-primary-foreground/90 h-11 px-5"`) so they stay visible on the primary ground.

### HorizontalShowcase

`eyebrow?`, `title?`, `items: { title, description?, number?, media?, action? }[]`, `label?: string` (accessible name of the scroller, default "Showcase").
Oversized numbered panels in a horizontal snap-scrolling track with previous/next buttons, a "01 / 03" counter and a progress rail. Native scrolling: swipe, trackpad, or Tab to the track and use the arrow keys. Use for 3 to 6 services, process steps or case studies on a marketing page; use `FeatureGrid` when they should be scannable at a glance.

### ContactForm

`onSubmit?(values)` (async; throw to show the error), `endpoint?: string` (POSTs `{ name, email, message }` as JSON), `mailto?: string` (zero-backend fallback), `labels?`, `placeholders?`, `submitLabel?`, `pendingLabel?`, `successMessage?`, `errorMessage?`, `honeypotName?` (default "company"), plus form props.
Name, email and message with client validation (focuses the first invalid field), a hidden honeypot, a loading button, and an `<output>` status line announced to screen readers. Values are read as strings only. Give it exactly one of `onSubmit`, `endpoint` or `mailto`. Put it in a `Container size="sm"` on a /contact page under a `PageHeader` or `Section` heading.

### FeatureGrid

`title?`, `description?`, `features: { icon?, title, description }[]`, `columns?: 2 | 3 | 4`, `variant?: "cards" | "plain"`. Cards are the default; plain uses top dividers and a left-aligned section heading.
Marketing feature section. Three features is the default and reads best.

### StatsSection

`eyebrow?`, `title?`, `description?`, `stats: { label, value, detail? }[]`, `footnote?`. Sticky title column beside numbered ruled rows with oversized serif figures. Use for 3 to 5 proof metrics under a short statement.

### AboutStory

`eyebrow?`, `title`, `paragraphs: ReactNode[]`, `media?`, `caption?`, `quote?`, `quoteAttribution?`, `milestones?: { year, title, description? }[]`, `actions?`. Framed media on the left, narrow-measure manifesto on the right, optional pull quote, and a ruled milestone rail below. Without `media`, milestones move to the right column.

### HowItWorks

`eyebrow?`, `title?`, `description?`, `steps: { title, description }[]`. Ruled editorial index rows: oversized italic serif numerals, serif titles, quiet descriptions. Good after AboutStory or FeatureGrid.

### BlogGrid

`eyebrow?`, `title?`, `description?`, `action?`, `posts: { title, href, category?, excerpt?, date?, readTime?, imageUrl?, imageAlt?, featured? }[]`. Editorial journal. Mark one post `featured: true` for a large lead story beside a ruled list of the rest; without a featured post it renders an even 3-up grid. `imageUrl` renders a 16:9 cover / square thumbnail.

### ComparisonTable

`eyebrow?`, `title?`, `description?`, `columns: { key, label, note?, featured? }[]`, `rows: { feature, description?, values: Record<string, boolean | ReactNode> }[]`. Feature matrix with serif column heads, ruled rows, sticky first column, tinted `featured` column, and circular check marks for booleans. Keep to ~7 rows.

### DownloadBand

`eyebrow?`, `title`, `description?`, `actions?`, `media?`, `variant?: "band" | "plain"`. Serif app-download band; `band` inverts to primary. On `band`, invert the actions: primary `className="bg-primary-foreground text-primary hover:bg-primary-foreground/90 h-11 px-5"`, outline `className="bg-transparent border-primary-foreground/40 text-primary-foreground hover:bg-primary-foreground/10 hover:text-primary-foreground"`.

### NewsletterInline

`eyebrow?` (default "Dispatch"), `title`, `description?`, `placeholder?`, `buttonLabel?`, `onSubscribe?(email)` (async; reject to show error), `successMessage?`, `errorMessage?`, `note?`. Oversized serif statement beside a hairline email field with a round arrow submit and live status.

### NotFoundBlock

`code?` (default "404"), `title?`, `description?`, `links?: { label, href }[]`. Editorial 404 with oversized italic serif numerals and inline text links.

## shadcn primitives the kit depends on

button, card, badge, input, label, skeleton, separator. Add others as needed with `npx shadcn@latest add <name>`.

### Navbar

`brand`, `links?: { label, href, active? }[]`, `actions?`, `linkComponent?`. Sticky header with a mobile menu below the large breakpoint. Set `active` to indicate the current page. First element on every marketing page.
Links are plain anchors by default. Pass a `linkComponent` that maps `href` to your router's destination and forwards the remaining props, including `aria-current`.

### Footer

`brand`, `description?`, `columns?: { title, links }[]`, `legal?`. Last element on every marketing page. Two or three columns is typical.

### Pricing

`title?`, `description?`, `tiers: PricingTier[]`. Each tier: `name`, `price`, `period?`, `description?`, `features[]`, `cta`, `href?` or `onSelect?`, `highlighted?`, `badge?`.
Highlight exactly one tier. Three tiers reads best.

### AuthCard

`mode?: "sign-in" | "sign-up"`, `loading?`, `errors?`, `onSubmit?(values)`, `footer?`, `title?`, `description?`.
Full-viewport centered card. Use as the entire route for /sign-in and /sign-up; put the "switch mode" link in `footer`.

### DataTable (kit)

`columns: { key, header, cell?, align?, className? }[]`, `rows`, `rowKey(row)`, `empty?`, `onRowClick?`.
Generic over the row type. Pass `empty={<EmptyState .../>}`. Do sorting/paging outside and pass the slice.

### Testimonials

`title?`, `description?`, `items: { quote, name, role?, avatarUrl? }[]`. Three items is ideal; six max.

### Faq

`title?`, `description?`, `items: { question, answer }[]`. Narrow container; 4 to 8 questions.

### Cta

`title`, `description?`, `actions`, `variant?: "card" | "band"`. One per page, directly before Footer.

### AppShell

`brand`, `nav: { label, href, icon?, active? }[]`, `sidebarFooter?`, `headerActions?`, `children`.
Wrap every authenticated route. Set `active` on the current item. Page content inside uses `PageHeader` + `Section`, no extra `Container` needed.

### ThemeToggle (kit)

No required props (accepts Button props). Light/dark switch, persisted. Put it in `Navbar` actions or `AppShell` headerActions.
