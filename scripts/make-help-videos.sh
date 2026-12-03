#!/bin/bash
# Records the help clips (docs/videos/<language>/*.mp4 and a poster .jpg each) from the real window,
# drawn off screen with a copy of a sample folder. Needs ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/docs/videos"
mkdir -p "$OUT"
for LANG_CODE in ${MC_VIDEO_LANGS:-en tr}; do
    MC_VIDEO_DIR="$OUT" MC_VIDEO_LANG="$LANG_CODE" swift test --filter "HelpVideoTests${MC_VIDEO_FILTER:+/$MC_VIDEO_FILTER}"
done
ls -la "$OUT"/*
