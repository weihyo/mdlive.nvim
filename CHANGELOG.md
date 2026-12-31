# Changelog

## Unreleased

## 0.2.0 - 2026-12-31

### Breaking changes

- `MdLiveH1`, `MdLiveH1Block`, and `MdLiveLink` no longer enable `underline` by default. Override those highlight groups in your colorscheme or config to restore underlines.
- In-document `#anchor` links now show a built-in pound icon when `link.icons` is enabled. Set `link.icons = { anchor = false }` to omit anchor icons.

### Improvements

- Align uneven Mermaid flowchart branches, keep horizontal bypasses and local labels inline without crossings, keep more state transition labels beside their paths, and reduce crossings in class diagrams. Run `:MdLive mermaid install` after updating the plugin to install the new module.

### Bug fixes

- Inline images with empty alt text now render a fallback filename label instead of disappearing when concealed.

## 0.1.0 - 2026-12-26

### Notable changes

- The first release requires Neovim 0.13 or later and the bundled `markdown` and `markdown_inline` Tree-sitter parsers.

### New features

- Add in-place rendering for headings, lists, task checkboxes, blockquotes, callouts, and fenced code blocks.
- Reveal Markdown source on cursor lines and in visual selections, including lines under native Neovim multicursors.
- Add tables that adapt to the window width. Use `:MdLive inspect` to read the current row in a floating window.
- Add clickable links in terminals that support OSC 8, with built-in site icons and custom link rules.
- Add optional Mermaid diagrams. Run `:MdLive mermaid install` to install Meruni.
- Add custom Markdown node renderers through `require('mdlive').register()`.
