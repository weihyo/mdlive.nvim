# Release notes

Read the [guide](README.md) or visit
[GitHub](https://github.com/weihyo/mdlive.nvim).

> [!NOTE]
> Move onto a line to edit its source.
> Move away to render it again.

## Checklist

- [x] Style links and headings
- [x] Reveal the current line
- [ ] Add a custom renderer

| Feature | Style    | Status |
| ------- | -------- | ------ |
| Tables  | booktabs | Ready  |
| Links   | icons    | Ready  |

```lua
require('mdlive').setup({
  link = { icons = true },
})
```
