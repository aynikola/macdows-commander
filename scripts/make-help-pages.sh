#!/bin/bash
# Writes the help pages for GitHub Pages from Manual.txt: docs/help/ (English) and docs/help/tr/ (Turkish).
# VIDEO_BASE can point the clips elsewhere, such as another web server; by default they come from docs/videos.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p docs/help/tr
python3 scripts/make-help.py en Resources/en.lproj/Manual.txt docs/help/index.html "${VIDEO_BASE:-../videos/}en/" --other tr/
python3 scripts/make-help.py tr Resources/tr.lproj/Manual.txt docs/help/tr/index.html "${VIDEO_BASE:-../../videos/}tr/" --other ../
echo "Wrote docs/help/index.html and docs/help/tr/index.html"
