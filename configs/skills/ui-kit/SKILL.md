---
name: ui-kit
description: Design and build web pages with the UI Kit (components and page blocks built on shadcn/ui). Use whenever the user asks to create, design, or scaffold a landing page, dashboard, form, settings screen, or any UI in a project that uses this kit, or when adding kit components to a Vite, TanStack, Next.js, or Remix app.
---

# UI Kit

A registry of opinionated React components and page blocks layered on shadcn/ui.
Everything is plain React + Tailwind source copied into the user's repo, so you can
read and edit any installed component directly.

## Workflow

1. **Check the project.** Look for `components.json`. If missing, initialize shadcn first
   (`npx shadcn@latest init`). Then check `components/kit/` and `components/blocks/` for
   what is already installed.
2. **Pick components** from `references/catalog.md`. Prefer a kit component or block over
   hand-writing markup. Prefer a block over assembling components when one matches.
3. **Install what is missing** with one command per item:
   `npx shadcn@latest add <REGISTRY_URL>/r/<name>.json`
   (`REGISTRY_URL` is set in the project's `components.json` under `registries["@ui-kit"]`,
   in which case `npx shadcn@latest add @ui-kit/<name>` works.)
4. **Compose the page** following `references/recipes.md`. Every page is wrapped in
   `Container`; app pages start with `PageHeader`; marketing pages start with `Hero`.
5. **Verify** by running the project's dev server and, if a browser tool is available,
   screenshotting the page. Fix layout at mobile width first, then desktop.

## Rules

- Use the theme tokens (`bg-background`, `text-muted-foreground`, `border`, `text-primary`).
  Never hardcode hex colors or arbitrary Tailwind values.
- Spacing scale: 2, 4, 6, 8, 10, 16 (Tailwind units). Sections use `py-16`, app pages `py-8`.
- One `h1` per page. `PageHeader` and `Hero` render it; do not add another.
- Every text input goes through `FormField` so labels and errors are wired for accessibility.
- Buttons that trigger async work use `LoadingButton`.
- Lists that can be empty render `EmptyState` when there is nothing to show.
- Icons come from `lucide-react`. Pass the icon element, not the component.
- Do not edit files in `components/ui/`; those are shadcn primitives. Edit `components/kit/`
  and `components/blocks/` freely, they belong to the user.

## References

- `references/catalog.md`: every component and block, its props, and when to use it.
- `references/recipes.md`: page-level compositions (landing page, dashboard, settings, auth).
- `references/themes.md`: the nine theme presets, the five font pairings, how to install them, and color rules.
