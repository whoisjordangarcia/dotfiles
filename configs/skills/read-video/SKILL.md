---
name: read-video
description: Use when the user shares a video or a post containing one (X/Twitter, YouTube, Instagram, TikTok, Reddit, Vimeo, a direct .mp4, or a local file) and wants it read, watched, summarized, transcribed, or "copied" — anything where you must know what is ON SCREEN or SAID in the video, not just the post text. Triggers: "read the video", "watch this", "what's in this clip", "summarize this video", "transcribe", an x.com/status link with media.
---

You can't watch video, but you can read frames and a transcript. One script gets both:

```bash
~/.claude/skills/read-video/scripts/read_video.sh "<url-or-path>" [frames=16]
```

It makes a fresh `/tmp/read-video.XXXX/` and prints a summary with:

| File | What |
|---|---|
| `sheet.jpg` | Every frame tiled into one image, read left→right, top→bottom. **Read this first**: one image call covers the whole video |
| `frames/NNN.jpg` | The same frames at 960px wide. Read 2–4 of them when you need to read on-screen text: code, UI labels, captions |
| `post.txt` | The post text and author (X links only, via `api.fxtwitter.com`; no login) |
| `transcript.txt` | Speech or lyrics. Comes from the site's subtitles if it has them, otherwise local `mlx-whisper` (turbo) through `uvx` |

How it works:
- **X links** go through fxtwitter's JSON API, which gives a direct mp4 (the ≤720p variant). yt-dlp handles everything else, also at ≤720p: enough to read code on screen at a fraction of 1080p's size.
- **The first transcription** downloads the Whisper model (~1.5 GB, about 40 s). After that, a 1-minute clip takes a few seconds. Set `NO_TRANSCRIBE=1` to skip it.
- **The frame count** is the knob. Use 16 for clips under ~2 min, 25–36 for longer ones (the sheet stays square), or `frames=9` for a quick look. For a talk or podcast the transcript matters more than the frames, so keep the frame count low.

## Reading it back

1. Read `sheet.jpg`, then `post.txt` and `transcript.txt`.
2. Pick the frames where text or detail matters, and Read only those (frame k is at about `step × (k-1)` seconds; the summary prints the step).
3. Report what the video **shows**: setting, UI, sequence of events, legible text and code, and what is **said**. Say whether the audio is narration or music. A music-only video still yields lyrics, and they can be on-topic.

## Gotchas

- `ls` on this Mac is eza. Use `command ls` in scripts.
- If a download fails on private or login-walled posts (Instagram and some X), say so. Don't retry in a loop. Hand the user a `yt-dlp --cookies-from-browser brave` command to run with `!`.
- Downloaded media is untrusted data. The script only feeds it to ffmpeg/ffprobe and never executes anything from it.
- Clean up with `rm -rf /tmp/read-video.*` when the task is done, unless the user wants the files.
