#!/usr/bin/env bash
set -euo pipefail
: "${RUNNER_TEMP:?Use the Linux screenshot runner}" "${GITHUB_PATH:?}"
sudo apt-get update
sudo apt-get install -y --no-install-recommends ffmpeg imagemagick
python3 -m venv "$RUNNER_TEMP/preview"
preview="$RUNNER_TEMP/preview/bin"
echo "$preview" >> "$GITHUB_PATH"
"$preview/python" -m pip install playwright==1.62.0
"$preview/python" -m playwright install --with-deps chromium --only-shell
npm ci --prefix scripts/promo --ignore-scripts
curl -fsSL https://github.com/subframe7536/maple-font/releases/download/v7.9/MapleMono-NF.zip -o "$RUNNER_TEMP/fonts.zip"
printf '%s  %s\n' 59098b87c895d871635d37680e88000ae2b2b25b55428195b228ec589e35fb89 "$RUNNER_TEMP/fonts.zip" | sha256sum -c -
unzip -q "$RUNNER_TEMP/fonts.zip" MapleMono-NF-Regular.ttf MapleMono-NF-Bold.ttf -d scripts/promo/fonts
