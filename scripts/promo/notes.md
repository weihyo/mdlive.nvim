# mdlive.nvim

Edit [Markdown](https://commonmark.org) in [Neovim](https://neovim.io).
[GitHub](https://github.com/weihyo/mdlive.nvim) · [YouTube](https://www.youtube.com/) · [README](README.md)

> [!NOTE]
> Move onto a line to edit it.
> Move away to render it again.

- [x] Style links and headings
- [x] Reveal the current line
- [ ] Add a custom renderer

```lua
require('mdlive').setup({
  heading = { style = 'codex' },
  link = { icons = true },
})
```

## Quick commands

1. `:MdLive toggle` to switch views
2. `:MdLive inspect` to read a row
