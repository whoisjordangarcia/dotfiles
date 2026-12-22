#!/usr/bin/env node
// Generate images with Gemini (Nano Banana). See ../SKILL.md.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const MODELS = { fast: "gemini-nano-banana-2.1", quality: "gemini-nano-banana-3" };
const BASE = process.env.GEMINI_BASE_URL || "https://generativelanguage.googleapis.com";
const MIME = { ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".webp": "image/webp" };

function parseArgs(argv) {
  const a = { n: 1, model: "quality", size: "1K", out: "./nano-banana", ref: [] };
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    const v = () => {
      if (i + 1 >= argv.length) throw new Error(`${k} needs a value`);
      return argv[++i];
    };
    if (k === "--prompt") a.prompt = v();
    else if (k === "--prompt-file") a.prompt = fs.readFileSync(v(), "utf8");
    else if (k === "--n") a.n = Math.min(8, Math.max(1, Number(v())));
    else if (k === "--model") a.model = v();
    else if (k === "--size") a.size = v();
    else if (k === "--aspect") a.aspect = v();
    else if (k === "--ref") a.ref.push(v());
    else if (k === "--out") a.out = v();
    else if (k === "-h" || k === "--help") a.help = true;
    else throw new Error(`Unknown flag ${k}`);
  }
  return a;
}

function readKey() {
  if (process.env.GEMINI_API_KEY) return process.env.GEMINI_API_KEY.trim();
  const file = path.join(os.homedir(), ".config", "gemini", "api-key");
  if (fs.existsSync(file)) return fs.readFileSync(file, "utf8").trim();
  return null;
}

async function generateOne(key, model, args, index) {
  const parts = [{ text: args.prompt }];
  for (const ref of args.ref) {
    const mimeType = MIME[path.extname(ref).toLowerCase()];
    if (!mimeType) throw new Error(`Unsupported reference type: ${ref}`);
    parts.push({ inlineData: { mimeType, data: fs.readFileSync(ref).toString("base64") } });
  }
  const imageConfig = { imageSize: args.size };
  if (args.aspect) imageConfig.aspectRatio = args.aspect;
  const res = await fetch(`${BASE}/v1beta/models/${encodeURIComponent(model)}:generateContent`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-goog-api-key": key },
    body: JSON.stringify({
      contents: [{ role: "user", parts }],
      generationConfig: { responseModalities: ["IMAGE"], imageConfig },
    }),
    signal: AbortSignal.timeout(/^[48]K$/.test(args.size) ? 300_000 : 120_000),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(`HTTP ${res.status}: ${body?.error?.message ?? "request failed"}`);
  const image = body?.candidates?.[0]?.content?.parts?.find((p) => p?.inlineData?.data);
  if (!image) {
    const reason = body?.candidates?.[0]?.finishReason ?? body?.promptFeedback?.blockReason ?? "no image returned";
    throw new Error(`No image (${reason})`);
  }
  const ext = image.inlineData.mimeType === "image/jpeg" ? "jpg" : "png";
  const file = args.n > 1 ? `${args.out}-${index}.${ext}` : `${args.out}.${ext}`;
  fs.mkdirSync(path.dirname(path.resolve(file)), { recursive: true });
  fs.writeFileSync(file, Buffer.from(image.inlineData.data, "base64"));
  fs.writeFileSync(
    file.replace(/\.[a-z]+$/, ".json"),
    JSON.stringify(
      { prompt: args.prompt, model, size: args.size, aspect: args.aspect ?? null, refs: args.ref, createdAt: new Date().toISOString(), tool: "gemini-nano-banana" },
      null,
      2,
    ),
  );
  return file;
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.help || !args.prompt) {
    console.log("usage: generate.mjs --prompt <text> [--n 4] [--model quality|fast|<id>] [--size 1K|2K|4K|8K] [--aspect 1:1] [--ref img]... [--out prefix]");
    process.exit(args.help ? 0 : 2);
  }
  const key = readKey();
  if (!key) {
    console.error("generate.mjs: no key. Set GEMINI_API_KEY or create ~/.config/gemini/api-key (chmod 600).");
    process.exit(3);
  }
  const model = MODELS[args.model] ?? args.model;
  const results = await Promise.allSettled(
    Array.from({ length: args.n }, (_, i) => generateOne(key, model, args, i + 1)),
  );
  let failed = 0;
  for (const r of results) {
    if (r.status === "fulfilled") console.log(r.value);
    else {
      failed++;
      console.error(`failed: ${r.reason?.message ?? r.reason}`);
    }
  }
  process.exit(failed === results.length ? 1 : 0);
}

main().catch((e) => {
  console.error(`generate.mjs: ${e.message}`);
  process.exit(1);
});
