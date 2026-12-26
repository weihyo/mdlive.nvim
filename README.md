<h1 align="center">mdlive.nvim</h1>

<p align="center">
<a href="https://github.com/weihyo/mdlive.nvim/releases"><img src="https://img.shields.io/github/v/release/weihyo/mdlive.nvim" alt="Release"></a>
<a href="https://neovim.io/"><img src="https://img.shields.io/badge/Neovim-0.13%2B-green" alt="Neovim 0.13+"></a>
<a href="https://github.com/weihyo/mdlive.nvim/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License"></a>
</p>

<p align="center">In-place WYSIWYG Markdown renderer for Neovim 0.13+, inspired by Codex terminal typography.</p>

<p align="center">
<img src="https://cdn.jsdelivr.net/gh/weihyo/images@main/mdlive.nvim/hero.png" alt="mdlive.nvim layered light and dark Neovim 0.13 showcase showing headings, callouts, cursor anti-conceal, a framed Lua block, a Meruni Mermaid flowchart, a Codex booktabs table, and a floating :MdLive inspect card" width="88%">
</p>

## Features

- **In-place rendering with instant anti-conceal**: decorates the active Markdown buffer and reveals raw source on cursor lines, visual selections, and native Neovim 0.13 multicursors.
- **Restrained Codex typography, pure Unicode**: clean headings, bullets, checkboxes (`☐`/`☑`), blockquotes, GitHub callouts, and framed code blocks with no Nerd Font required.
- **Width-adaptive tables**: booktabs-style tables (or optional `grid`) that budget columns and wrap cells cleanly, plus `:MdLive inspect` to view a row in a floating card on narrow splits.
- **Clickable terminal links**: emits native OSC 8 hyperlinks, with optional built-in site icons and custom link rules.
- **Optional offline Mermaid diagrams**: renders character-grid diagrams via [Meruni](https://github.com/weihyo/meruni) with no Node.js or browser dependency.
- **Extensible renderer registry**: add or override Markdown node renderers through `require('mdlive').register()`.

## Installation

Requires **Neovim >= 0.13.0** with the bundled `markdown` and `markdown_inline` Tree-sitter parsers. Optional extras: `curl` and LuaJIT Neovim for Mermaid diagrams; `mini.icons` or `nvim-web-devicons` and a Nerd Font for `code.icons` or `link.icons`.

The examples pin `0.1.x` releases; remove `version` to track `main`. During `0.x`, patch releases stay compatible and minor releases may include breaking changes—check [CHANGELOG.md](CHANGELOG.md) before upgrading minor versions.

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

## Usage

Open any Markdown file to render it in place; move the cursor onto a line to edit raw Markdown.

<p align="center">
<img src="https://cdn.jsdelivr.net/gh/weihyo/images@main/mdlive.nvim/mdlive-cursor.gif" width="840" alt="Moving the Neovim cursor onto a link, a task or a table row reveals its Markdown source. Moving away restores the rendered line.">
</p>

No default keymaps are set. Use `:MdLive` commands or map the `<Plug>` targets:

| Command | Plug mapping | Action |
| --- | --- | --- |
| `:MdLive toggle` (`!`: global) | `<Plug>(mdlive-toggle)` | Toggle rendering in the current buffer (or globally) |
| `:MdLive enable` / `disable` (`!`: global) | — | Enable or disable rendering |
| `:MdLive inspect` | `<Plug>(mdlive-inspect)` | Open a floating card for the table row or link under the cursor |
| `:MdLive copy_code` | `<Plug>(mdlive-copy-code)` | Copy the fenced code block under the cursor |
| `:MdLive status` | — | Show buffer rendering state and Mermaid diagnostics |
| `:MdLive mermaid install` / `status` | — | Install (SHA-256 verified) or inspect the pinned Meruni module |

## Configuration

All options are optional. Common tweaks:

```lua
require('mdlive').setup({
    heading = { style = 'codex' },                  -- 'codex' | 'block'
    code = { style = 'box', icons = false },        -- 'box' | 'minimal' | 'block'
    table = { style = 'codex', overflow = 'wrap' }, -- style: 'codex' | 'grid'; overflow: 'wrap' | 'truncate' | 'compact'
    link = { icons = false },                       -- false | true | custom rules table
    mermaid = { enabled = 'auto' },                 -- 'auto' | true | false
})
```

See `:help mdlive-config` ([doc/mdlive.txt](doc/mdlive.txt)) or [lua/mdlive/config.lua](lua/mdlive/config.lua) for all defaults, and `:help mdlive-highlights` for `MdLive*` highlight groups.

## Documentation

- **User reference**: [Vim help (`:help mdlive`)](doc/mdlive.txt) · [Default options](lua/mdlive/config.lua) · [Changelog](CHANGELOG.md)
- **Extending & development**: [Custom node renderers (`:help mdlive-register`)](doc/mdlive.txt) · [Development and promo captures](docs/development.md) · [Pull request checks](AGENTS.md#contribution-workflow)

## Scope

- **Neovim 0.13+ only**: built directly on conceal-aware `'wrap'`, native multicursors, per-window `args.win` isolation, and OSC 8 extmarks without legacy compatibility shims.
- **Text-only image rendering**: images render inline as alt text (or the filename when alt text is empty) with optional icons and `:MdLive inspect` details; pair with `snacks.image` or `image.nvim` for terminal graphics previews.
- **Opt-in Mermaid binary**: Meruni is never downloaded automatically; run `:MdLive mermaid install` when you want diagram rendering.
- **Theme-linked highlights**: all `MdLive*` groups use `default = true` and link to standard Treesitter or colorscheme groups with no runtime RGB synthesis.

## Acknowledgements

- Visual defaults inspired by OpenAI Codex terminal Markdown typography.
- Offline character-grid Mermaid rendering powered by [Meruni](https://github.com/weihyo/meruni).
- Licensed under [MIT](LICENSE).
