#!/usr/bin/env bash
# read_video.sh <url-or-file> [frames=16]
# Downloads a video, writes evenly spaced frames, a contact sheet, post text (X) and a transcript
# into a fresh /tmp/read-video.XXXX directory, and prints a summary of what it wrote.
set -uo pipefail
SRC=${1:?usage: read_video.sh <url-or-file> [frames]}
N=${2:-16}
OUT=$(mktemp -d /tmp/read-video.XXXX)
mkdir -p "$OUT/frames"
cd "$OUT" || exit 1

# --- 1. get the video --------------------------------------------------------
if [[ -f "$SRC" ]]; then
  cp "$SRC" video.mp4
else
  # X/Twitter: fxtwitter gives post text + direct mp4 without login
  if [[ "$SRC" =~ (x\.com|twitter\.com)/([^/]+)/status/([0-9]+) ]]; then
    curl -sf "https://api.fxtwitter.com/${BASH_REMATCH[2]}/status/${BASH_REMATCH[3]}" -o post.json || true
    if [[ -s post.json ]]; then
      jq -r '.tweet | "@\(.author.screen_name) (\(.author.name)) — \(.created_at)\n\n\(.text)"' post.json > post.txt
      # pick the 720p-ish variant: good enough to read on-screen text, a fraction of 1080p's size
      VURL=$(jq -r '[.tweet.media.videos[0].formats[]? | select(.container=="mp4")] | sort_by(.bitrate) | (map(select(.bitrate<=2500000)) | last // .[0]) | .url' post.json)
      [[ -n "$VURL" && "$VURL" != null ]] && curl -sfL "$VURL" -o video.mp4
    fi
  fi
  if [[ ! -s video.mp4 ]]; then
    yt-dlp -q --no-playlist -f 'bv*[height<=720]+ba/b[height<=720]/b' --merge-output-format mp4 \
      --write-subs --write-auto-subs --sub-langs 'en.*' --sub-format vtt --convert-subs srt \
      -o 'video.%(ext)s' "$SRC" || { echo "download failed: $SRC" >&2; echo "dir: $OUT"; exit 1; }
    [[ -f video.mp4 ]] || mv video.* video.mp4 2>/dev/null
  fi
fi

# --- 2. frames + contact sheet ----------------------------------------------
DUR=$(ffprobe -v error -show_entries format=duration -of csv=p=0 video.mp4)
STEP=$(awk -v d="$DUR" -v n="$N" 'BEGIN{s=d/n; if(s<0.5)s=0.5; printf "%.3f", s}')
ffmpeg -loglevel error -i video.mp4 -vf "fps=1/$STEP,scale=960:-2" -q:v 3 frames/%03d.jpg
COLS=$(awk -v n="$N" 'BEGIN{c=int(sqrt(n)); if(c*c<n)c++; print c}')
ffmpeg -loglevel error -y -i video.mp4 -vf "fps=1/$STEP,scale=480:-2,tile=${COLS}x${COLS}" -frames:v 1 -q:v 3 sheet.jpg

# --- 3. transcript ------------------------------------------------------------
HAS_AUDIO=$(ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 video.mp4)
if ls video*.srt >/dev/null 2>&1; then
  mv video*.srt transcript.srt
elif [[ -n "$HAS_AUDIO" && "${NO_TRANSCRIBE:-0}" != 1 ]]; then
  ffmpeg -loglevel error -i video.mp4 -vn -ac 1 -ar 16000 audio.wav
  uvx --quiet --from mlx-whisper mlx_whisper audio.wav --model mlx-community/whisper-turbo \
      --output-format srt --output-dir . --output-name transcript >/dev/null 2>&1 \
    || echo "(transcription failed — run mlx_whisper by hand)" > transcript.srt
  rm -f audio.wav
fi
[[ -f transcript.srt ]] && grep -vE '^[0-9]+$|-->|^\s*$' transcript.srt | awk '!seen[$0]++' > transcript.txt

# --- 4. summary ----------------------------------------------------------------
echo "dir:        $OUT"
echo "duration:   ${DUR%.*}s, frame every ${STEP}s ($(command ls frames | wc -l | tr -d ' ') frames)"
echo "sheet:      $OUT/sheet.jpg  (${COLS}x${COLS} grid, left→right, top→bottom)"
echo "frames:     $OUT/frames/NNN.jpg  (frame k ≈ $(awk -v s="$STEP" 'BEGIN{print s}')s × (k-1))"
[[ -f post.txt ]] && { echo "post:"; sed 's/^/  /' post.txt; }
if [[ -s transcript.txt ]]; then echo "transcript: $OUT/transcript.txt ($(wc -w < transcript.txt | tr -d ' ') words)"
elif [[ -z "$HAS_AUDIO" ]]; then echo "transcript: none (no audio track)"
else echo "transcript: empty — audio is probably music only"; fi
