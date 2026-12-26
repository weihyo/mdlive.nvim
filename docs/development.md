# Development

## Local checks and tests

Install `arbitre` 3.1.0 and ShellCheck on your `PATH` for the GitHub Actions checks in `make check`.

```sh
make check     # hk repository checks + pure Lua unit tests + Neovim 0.13 integration tests
make terminal  # real PTY screen, anti-conceal, narrow split, inspect float, and scroll tests
make fmt       # format Lua and Python files with stylua and ruff
```

## Social preview and README screenshots

On Linux or macOS, use Neovim 0.13+ with LuaJIT, Python 3.11+, npm, FFmpeg, and ImageMagick (6 or 7). In a Python virtual environment, set up the optional tooling once:

```sh
python3 -m pip install playwright
python3 -m playwright install chromium
npm ci --prefix scripts/promo --ignore-scripts
curl -fsSL https://github.com/subframe7536/maple-font/releases/download/v7.9/MapleMono-NF.zip -o scripts/promo/fonts.zip
unzip -oq scripts/promo/fonts.zip MapleMono-NF-Regular.ttf MapleMono-NF-Bold.ttf -d scripts/promo/fonts
rm scripts/promo/fonts.zip
make install  # explicitly install the pinned Meruni module
```

Run `make promo` to write `build/promo/social-preview.png` (1280 × 640), `build/promo/social-preview@2x.png` (2560 × 1280), `build/promo/hero.png`, and `build/promo/mdlive-cursor.gif`. Set `CHROMIUM` to an existing browser executable to skip the browser download.

The social preview replays dark notes on the left and a light pipeline on the right using two real Neovim PTY sessions in xterm.js and captures the local card in Chromium without uploading anything. Edit the Markdown fixtures in `scripts/promo/` for content, `scripts/promo/init.lua` for editor settings, and `scripts/promo/card.html` for layout and individual window shadows. For `mdlive-cursor.gif`, edit `scripts/promo/cursor/notes.md` and the key sequence in `scripts/promo/render.py` together.

The [screenshots workflow](../.github/workflows/screenshots.yml) runs on relevant changes to `main` or manually. Download the `mdlive-screenshots` artifact within 14 days and review the loop and the hero. To publish, copy only `hero.png` and `mdlive-cursor.gif` into `mdlive.nvim/` in a checkout of [weihyo/images](https://github.com/weihyo/images) and commit them together. The workflow has read-only repository access; GitHub social preview uploads remain separate.
