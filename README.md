# mdlive.nvim

[![Latest release](https://img.shields.io/github/v/release/weihyo/mdlive.nvim)](https://github.com/weihyo/mdlive.nvim/releases/latest)

In-place WYSIWYG Markdown renderer for Neovim 0.13+, inspired by Codex terminal typography.

`mdlive.nvim` decorates the Markdown buffer you are actively editing instead of opening a separate read-only preview. Moving the cursor onto a line (or placing native Neovim 0.13 multicursors) restores the raw Markdown on those rows immediately and re-renders them as you move away.

<p align="center">
  <img src="https://raw.githubusercontent.com/weihyo/images/main/mdlive.nvim/hero.png" alt="mdlive.nvim layered light and dark Neovim 0.13 showcase showing headings, callouts, cursor anti-conceal, a framed Lua block, a Meruni Mermaid flowchart, a Codex booktabs table, and a floating :MdLive inspect card" width="88%">
</p>

## Why Neovim 0.13+ only

Targeting Neovim 0.13 directly removes legacy compatibility layers and lets the plugin build on modern editor primitives:

- **Conceal-aware `'wrap'`**: persistent extmarks align visual wrapping, `wincol()`, cursor movement, and mouse clicks with concealed Markdown syntax automatically.
- **Row-indexed $O(1)$ anti-conceal**: cursor movement updates only the symmetric difference between previous and current hidden rows, including native `nvim.multicursor` and visual ranges.
- **Trailing-edge debounce and block-level dirty tracking**: rapid typing never drops the final edit, and edits inside one block do not rebuild untouched blocks elsewhere in the buffer.
- **Per-window option isolation (`args.win`)**: `conceallevel` and `concealcursor` are saved and restored per window on leave, diff mode, or disable without affecting other splits.
- **Native OSC 8 hyperlinks**: Markdown links carry `url` extmarks so terminals that support OSC 8 make rendered links directly clickable.
- **First-class node renderer registry**: built-in renderers and external extensions share the same `mdlive.register()` protocol.

## Visual style

Defaults follow a restrained Codex-inspired terminal aesthetic that works out of the box with pure Unicode and no Nerd Font requirement:

- **Headings**: preserve `#` markers so cursor entry never shifts text horizontally, differentiating levels through bold, underline, italic, and theme foregrounds (`heading.style = 'codex' | 'block'`).
- **Tables**: booktabs-style layout without vertical pipes (`━━━` header rules and `───` body rules), with an optional full `grid` style. Wide tables budget columns (preserving compact label/date columns first) and wrap long cells using zero-`conceal_lines` continuation `virt_lines` (`table.overflow = 'wrap' | 'truncate' | 'compact'`); extreme narrow splits degrade cleanly and `:MdLive inspect` opens a Codex-style Key/Value floating card for the row under the cursor.
- **Lists and task checkboxes**: `•`, `☐`, and `☑` (task markers replace unordered bullets and keep ordered numbering).
- **Blockquotes and callouts**: subtle `▎` bar with semantic callout labels (`NOTE`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`).
- **Code blocks**: thin muted Unicode frame (`box`, degenerating to top and bottom rules on narrow splits), frameless `minimal`, or `block` background style.
- **Optional Mermaid diagrams**: built-in [Meruni](https://github.com/weihyo/meruni) character diagram renderer registered through `mdlive.register()`. Installation is explicit (`:MdLive mermaid install`), verified by pinned SHA-256 checksums, requires no Node.js or browser, and falls back cleanly to the code block on narrow windows or syntax errors.

<p align="center">
  <img src="https://raw.githubusercontent.com/weihyo/images/main/mdlive.nvim/mdlive-cursor.gif" width="840" alt="Moving the Neovim cursor onto a link, a task or a table row reveals its Markdown source. Moving away restores the rendered line.">
</p>

## Requirements

- Neovim >= 0.13.0 (with the bundled `markdown` and `markdown_inline` Tree-sitter parsers)
- Optional: `curl` and LuaJIT Neovim if you install the Meruni Mermaid module
- Optional: `mini.icons` or `nvim-web-devicons` if you enable `code.icons`, and a Nerd Font if you enable `code.icons` or `link.icons`

## Installation

The examples select `0.1.x` releases. Remove the `version` line to track `main`. During `0.x`, patch releases preserve compatibility. Minor releases may introduce breaking changes. Check the [changelog](CHANGELOG.md) for migration steps before switching minor versions.

With Neovim's built-in `vim.pack`:

```lua
vim.pack.add({
    {
        src = 'https://github.com/weihyo/mdlive.nvim',
        version = vim.version.range('0.1'),
    },
})

require('mdlive').setup()
```

With `lazy.nvim`:

```lua
{
    'weihyo/mdlive.nvim',
    version = '^0.1.0',
    ft = { 'markdown' },
    opts = {},
}
```

`mdlive.nvim` also bootstraps automatically on `FileType markdown` if `setup()` is not called manually.

## Configuration

All options are flat and optional:

```lua
require('mdlive').setup({
    enabled = true,
    filetypes = { 'markdown' },
    max_file_size = 1024 * 1024,
    ignore = nil, -- fun(buf: integer): boolean?
    debounce_ms = 80,
    anti_conceal = {
        enabled = true,
        above = 0,
        below = 0,
        modes = { 'n', 'c', 't' },
    },
    heading = {
        enabled = true,
        style = 'codex', -- 'codex' | 'block'
        keep_hashes = true,
    },
    list = {
        enabled = true,
        bullet = '•',
        checkbox = { unchecked = '☐', checked = '☑' },
    },
    quote = {
        enabled = true,
        bar = '▎',
        callout = true,
    },
    rule = {
        enabled = true,
        style = 'codex', -- 'codex' | 'full'
    },
    code = {
        enabled = true,
        style = 'box', -- 'box' | 'minimal' | 'block'
        icons = false,
    },
    table = {
        enabled = true,
        style = 'codex', -- 'codex' | 'grid'
        overflow = 'wrap', -- 'wrap' | 'truncate' | 'compact'
        min_column_width = 6,
        column_gap = 2,
        cell_padding = 1,
        row_separator = true,
    },
    inline_code = {
        enabled = true,
        background = false,
    },
    link = {
        enabled = true,
        hide_destination = true,
        url_hyperlink = true,
        icons = false, -- false | true | table (semantic/site overrides or { pattern, icon, kind?, priority?, highlight? } rules)
    },
    mermaid = {
        enabled = 'auto', -- 'auto' | true | false
        cache_size = 128,
        allow_warnings = false,
        notice = true,
    },
    icon_provider = 'auto', -- 'auto' | false | fun(kind, key)
})
```

## Commands and mappings

`mdlive.nvim` sets no default keymaps. Use `:MdLive` or map the provided `<Plug>` targets:

| Command / Plug | Action |
| --- | --- |
| `:MdLive toggle` (`!`: global) | Toggle rendering in the current buffer (or globally) |
| `:MdLive enable` / `:MdLive disable` (`!`: global) | Enable or disable rendering |
| `:MdLive inspect` | Open a floating Key/Value card for the table row or target URL under the cursor |
| `:MdLive copy_code` | Copy the fenced code block under the cursor with container prefixes stripped |
| `:MdLive status` | Show buffer rendering status and Mermaid diagnostics |
| `:MdLive mermaid install` | Download and SHA-256 verify the pinned Meruni LuaJIT module |
| `:MdLive mermaid status` | Show Meruni installation and diagram status |
| `<Plug>(mdlive-toggle)` | Normal-mode toggle target |
| `<Plug>(mdlive-inspect)` | Normal-mode inspect target |
| `<Plug>(mdlive-copy-code)` | Normal-mode copy code target |

## Extending with custom node renderers

Built-in renderers and third-party extensions share `require('mdlive').register(spec)`:

```lua
require('mdlive').register({
    name = 'my.custom_rule',
    node_types = { 'thematic_break' },
    priority = 80, -- higher priority runs first; built-ins default to 50, mermaid is 100
    match = function(ctx)
        return ctx.available_width >= 20
    end,
    render = function(ctx)
        return {
            {
                row = ctx.start_row,
                col = 0,
                end_row = ctx.start_row,
                end_col = #(ctx.lines[1] or ''),
                conceal = true,
                opts = {
                    conceal = '',
                    virt_text = { { '═════════', 'MdLiveRule' } },
                    virt_text_pos = 'inline',
                },
            },
        }, false -- return true as second value to fall through to lower-priority renderers
    end,
})
```

## Highlights

Every `MdLive*` highlight group is defined with `default = true` and refreshed on `ColorScheme`, linking to standard Treesitter or theme groups without runtime RGB synthesis. See `:help mdlive-highlights` for the full list.

## Development

Install arbitre 3.1.0 and ShellCheck on your `PATH` for the GitHub Actions checks in `make check`.

```sh
make check     # hk repository checks + pure Lua unit tests + Neovim 0.13 integration tests
make terminal  # real PTY screen, anti-conceal, narrow split, inspect float, and scroll tests
make fmt       # format Lua and Python files with stylua and ruff
```

### Social preview and README screenshots

On Linux or macOS, use Neovim 0.13+ with LuaJIT, Python 3.11+, npm,
FFmpeg and ImageMagick (6 or 7).
In a Python virtual environment, set up the optional tooling once:

```sh
python3 -m pip install playwright
python3 -m playwright install chromium
npm ci --prefix scripts/promo --ignore-scripts
curl -fsSL https://github.com/subframe7536/maple-font/releases/download/v7.9/MapleMono-NF.zip -o scripts/promo/fonts.zip
unzip -oq scripts/promo/fonts.zip MapleMono-NF-Regular.ttf MapleMono-NF-Bold.ttf -d scripts/promo/fonts
rm scripts/promo/fonts.zip
make install  # explicitly install the pinned Meruni module
```

Run `make promo` to write `build/promo/social-preview.png` (1280 × 640)
and `build/promo/social-preview@2x.png` (2560 × 1280).
The same run generates `hero.png` and `mdlive-cursor.gif` in that directory.
The GIF records cursor movements in a real Neovim session. Edit
`scripts/promo/cursor/notes.md` and the key sequence in `render.py` together.
Set `CHROMIUM` to an existing browser executable to skip the browser download.
The command replays dark notes on the left and a light pipeline on the right.
It uses two real Neovim PTY sessions in xterm.js and captures
the local card in Chromium. It does not upload anything. Edit the Markdown
fixtures in `scripts/promo/` for content, `init.lua` for editor settings and
`card.html` for layout and individual window shadows.

The [screenshots workflow](.github/workflows/screenshots.yml) runs on relevant
changes to `main` or manually. Download the `mdlive-screenshots` artifact within
14 days and review the loop and the hero. To publish, copy only `hero.png`
and `mdlive-cursor.gif` into `mdlive.nvim/` in a checkout
of [weihyo/images](https://github.com/weihyo/images) and commit them together.
The workflow has read-only repository access. GitHub social preview uploads
remain separate.

## License

MIT — see [LICENSE](LICENSE).
