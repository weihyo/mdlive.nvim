# Development

## Local checks and tests

Install [mise](https://mise.jdx.dev/), Bash (Git Bash on Windows), Python 3, `arbitre` 3.1.0 and ShellCheck. Review [mise.toml](../mise.toml) before trusting it. The [lockfile](../mise.lock) pins Neovim 0.13.0, hk, StyLua and uv for the CI platforms.

```sh
mise trust
mise install --locked
mise run verify          # check followed by test
mise run check           # read-only hk checks, including StyLua and Ruff
mise run test            # unit, integration, Vimdoc and Unix PTY tests
mise run test:terminal   # repeat the PTY tests on Linux or macOS
mise run fmt             # apply formatting fixes without staging
```

Use `mise tasks` to list individual tasks. Set `NVIM` to an executable path to test another build. To run a suite directly, use e.g. `nvim --headless -u NONE -i NONE -n -l tests/unit/run.lua`. To enable the pre-commit hook, activate mise in your shell and run `hk install`.

The [CI workflow](../.github/workflows/ci.yml) runs the shared Linux checks against Neovim 0.13.0. Full plans also require Linux stable, then macOS stable and Windows 0.13.0 with LuaJIT. CI explicitly runs `mise run setup` on each host to install and smoke-test the pinned Meruni module. Local `test` and `verify` never download the module.

## Social preview and README screenshots

On Linux or macOS, use Neovim 0.13+ with LuaJIT, Python 3.11+, npm, FFmpeg, and ImageMagick (6 or 7). In a Python virtual environment, set up the optional tooling once:

```sh
python3 -m pip install playwright
python3 -m playwright install chromium
npm ci --prefix scripts/promo --ignore-scripts
curl -fsSL https://github.com/subframe7536/maple-font/releases/download/v7.9/MapleMono-NF.zip -o scripts/promo/fonts.zip
unzip -oq scripts/promo/fonts.zip MapleMono-NF-Regular.ttf MapleMono-NF-Bold.ttf -d scripts/promo/fonts
rm scripts/promo/fonts.zip
mise run setup  # explicitly install and check the pinned Meruni module
```

Run `mise run promo` to write `social-preview.png` (1280 × 640), `hero.png`, and `mdlive-cursor.gif` to `build/promo/`. Set `CHROMIUM` to an existing browser executable to skip the browser download.

The social preview replays dark notes on the left and a light pipeline on the right using two real Neovim PTY sessions in xterm.js and captures the local card in Chromium without uploading anything. Edit the Markdown fixtures in `scripts/promo/` for content, `scripts/promo/init.lua` for editor settings, and `scripts/promo/card.html` for layout and individual window shadows. For `mdlive-cursor.gif`, edit `scripts/promo/cursor/notes.md` and the key sequence in `scripts/promo/render.py` together.

The [screenshots workflow](../.github/workflows/screenshots.yml) runs on relevant changes to `main` or manually. Download the `mdlive-screenshots` artifact within 14 days and review the loop and the hero. To publish, copy only `hero.png` and `mdlive-cursor.gif` into `mdlive.nvim/` in a checkout of [weihyo/images](https://github.com/weihyo/images) and commit them together. The workflow has read-only repository access; GitHub social preview uploads remain separate.
