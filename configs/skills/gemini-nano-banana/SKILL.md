---
name: gemini-nano-banana
description: Generate or edit images with Google's Gemini image models (Nano Banana) from the command line - logo concepts, mockups, moodboards, product shots, variants to choose from, image edits with reference pictures. Use when the user asks for Nano Banana, Gemini image generation, "generate a few logo options", "make variants I can pick from", or wants images made for a design task and no other image tool is set up.
---

# Gemini Nano Banana

`scripts/generate.mjs` calls the Gemini API (`generateContent` with `responseModalities: ["IMAGE"]`) and writes PNGs plus a
`.json` sidecar holding the exact prompt, model and refs for each image.

## Key

The script reads `GEMINI_API_KEY`, else the file `~/.config/gemini/api-key` (one line, `chmod 600`). It never prints the key
and sends it only in the `x-goog-api-key` header. If neither exists, stop and ask the user to create the file themselves (do
not ask them to paste the key into chat):

```sh
install -d -m 700 ~/.config/gemini && install -m 600 /dev/null ~/.config/gemini/api-key
$EDITOR ~/.config/gemini/api-key   # paste the key from aistudio.google.com/apikey, save
```

Never read a project's `.env`/`.dev.vars` or a Worker secret to find a key.

## Run

Use the Node from the user's nvm (`~/.nvm/versions/node/*/bin/node`, 22+) or any Node 22+.

```sh
node ~/.claude/skills/gemini-nano-banana/scripts/generate.mjs \
  --prompt "Minimal wordmark for TryTheFit, a fashion try-on studio. Black on white, high-contrast serif, no mockup." \
  --n 4 --size 1K --aspect 1:1 --out ./.design/logos/wordmark
```

| Flag | Default | Meaning |
| --- | --- | --- |
| `--prompt` / `--prompt-file` | required | What to make. |
| `--n` | 1 | Variants, generated in parallel (max 8). Files are `<out>-1.png`, `<out>-2.png`, … |
| `--model` | `quality` | `quality` = `gemini-nano-banana-3` (Nano Banana 3), `fast` = `gemini-nano-banana-2.1`, or any model id. |
| `--size` | `1K` | `1K`, `2K`, `4K`, or `8K` (Nano Banana 3 only). About $0.03, $0.05, $0.11 and $0.34 an image, plus thinking. |
| `--aspect` | model default | e.g. `1:1`, `3:4`, `16:9`. |
| `--ref` | none | Reference image (png/jpg/webp), repeatable: style anchors, or the image to edit. |
| `--out` | `./nano-banana` | Output path prefix (directories are created). |

Use Nano Banana 3 (the default) for everything; the per-image price is the same as 2.1. Pass `--model fast` only when the
user asks for 2.1. "Low quality for now" means `--size 1K`. Final assets: `--size 2K`.

## Working with the user

- **Variants to choose from:** vary the *concept* across the prompts (run the script once per direction with `--n 2`),
  not only the seed: e.g. monogram, wordmark, emblem, abstract mark. Then show them together: build a contact sheet
  (an HTML grid of the PNGs) and screenshot it, or open each image so it is shown in the conversation, labelled
  A, B, C… with a one-line rationale each.
- **Logos:** ask for "flat vector-style, solid background, no mockup, no 3D, no text other than <name>". Image models
  misspell words, so check every letter and regenerate misspelt ones. A chosen raster logo is a concept, not the
  final asset: rebuild it as SVG (or have the user's designer do it) before shipping.
- **Edits:** pass the source with `--ref` and describe only the change.
- Keep outputs out of the repo's shipped assets until the user picks one (`.design/` or `/tmp`), and keep the sidecars:
  they are the provenance.
- Costs real money per image on the user's key: don't batch more than they asked for.
