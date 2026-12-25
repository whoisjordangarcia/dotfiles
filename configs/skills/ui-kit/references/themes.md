# Themes

Every theme sets the same shadcn CSS variables, so components never change; only tokens do.

| Theme               | Feel                         | Radius   | Primary                   |
| ------------------- | ---------------------------- | -------- | ------------------------- |
| verdigris (default) | warm paper, teal accent      | 0.375rem | deep verdigris teal       |
| ivory               | bone paper, ink, hairlines   | 0.125rem | near-black ink            |
| noir                | ink ground, bone type, brass | 0.125rem | bone (dark at all times)  |
| oxblood             | bone paper, deep oxblood     | 0.125rem | oxblood red               |
| graphite            | cool editorial neutrals      | 0.25rem  | near-black, amber accent  |
| cobalt              | crisp white, technical       | 0.5rem   | saturated cobalt blue     |
| moss                | sand, organic                | 0.75rem  | deep moss green           |
| mono                | pure black and white         | 0        | black                     |
| sahgood             | loud studio, ink + lime      | 1rem     | ink (light) / lime (dark) |

## Install into a project

`npx shadcn@latest add @ui-kit/theme-<name>`; the CLI merges the variables into the project's global CSS.
Install only one. To switch, install another; the later one overwrites the variables.

## Fonts

Themes set colors and radius only; fonts stay in the project's CSS. The kit ships five font pairings (`fonts/*.json` → previewable in the navbar FontPicker and on the Themes page):

| Pairing   | Serif / display              | Sans / body   | Mono       |
| --------- | ---------------------------- | ------------- | ---------- |
| editorial | Instrument Serif             | Geist         | Geist Mono |
| newsprint | Newsreader                   | Geist         | Geist Mono |
| heritage  | Fraunces                     | Geist         | Geist Mono |
| modern    | Space Grotesk                | Space Grotesk | Geist Mono |
| studio    | Sora (for the sahgood theme) | Sora          | Fira Code  |

### Install a pairing

Install the Fontsource packages and import their CSS, then set the three override variables (the kit's `@theme inline` maps `font-sans`, `font-serif`, `font-mono`, and `font-heading` to them):

```sh
bun add @fontsource-variable/geist @fontsource-variable/geist-mono @fontsource-variable/newsreader
```

```css
@import "@fontsource-variable/geist";
@import "@fontsource-variable/geist-mono";
@import "@fontsource-variable/newsreader/wght.css";
@import "@fontsource-variable/newsreader/wght-italic.css";

:root {
  --font-sans-override: "Geist Variable", sans-serif;
  --font-serif-override: "Newsreader Variable", ui-serif, Georgia, serif;
  --font-mono-override: "Geist Mono Variable", ui-monospace, monospace;
}
```

The editorial blocks use `font-serif` for headlines and numerals and `font-mono` for tracked labels, so they pick up the pairing automatically. Pairs that need italics: editorial (Instrument Serif, `@fontsource/instrument-serif/latin-400-italic.css`), newsprint (`newsreader/wght-italic.css`), heritage (`fraunces/wght-italic.css`).

### Suggested pairings by theme

- ivory, noir, oxblood (editorial): **editorial**, **newsprint**, or **heritage**. Instrument Serif is the default; Newsreader reads longer, Fraunces is more old-world.
- sahgood: **studio** (Sora + Fira Code). For display sizes use `tracking-[-0.035em]`.
- cobalt, graphite, moss, mono: **modern** or **editorial**.

## Rules for agents

- Never hardcode colors. Every color comes from a token: `bg-primary`, `text-muted-foreground`, `border-border`, `ring-ring`.
- Use `primary` sparingly: main CTA, active nav item, focus ring, one icon color. Everything else is neutral.
- `accent` is a subtle tint for hover and selected states, not a second brand color.
- Dark mode is the `.dark` class on `<html>`. Use `ThemeToggle` from the kit; do not write your own.
- Pick a theme by mood: quiet editorial luxury = ivory (light) or noir (dark), oxblood for heritage warmth; marketing site with warmth = verdigris or moss; studio, agency or launch page that should feel loud = sahgood; dev tool or data-heavy app = cobalt or graphite; brutalist or fashion = mono; expensive-minimal editorial (with the editorial blocks) = ivory (light) or noir (dark), oxblood for a warmer heritage feel.
