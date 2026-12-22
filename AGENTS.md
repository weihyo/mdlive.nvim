# mdlive.nvim

## Scope

`mdlive.nvim` is a Neovim 0.13+ in-place WYSIWYG Markdown renderer inspired by Codex terminal typography, with an incremental row-indexed extmark engine, a first-class node renderer registry, and optional built-in Meruni character Mermaid rendering.

## Runtime contract

- Require Neovim >= 0.13.0 and the bundled `markdown` and `markdown_inline` Tree-sitter parsers. Do not add compatibility shims for older Neovim releases.
- Use persistent extmarks with row-indexed symmetric-diff updates so Neovim 0.13's conceal-aware `'wrap'`, cursor positioning, mouse mapping, and native `multicursor` anti-conceal work accurately.
- Never use `conceal_lines` for table wrapping. Render tables in-place when they fit `available_width`; degrade cleanly to compact layout and provide `:MdLive inspect` (Key/Value float) when wider than the viewport.
- Define all `MdLive*` highlight groups with `default = true` linked to standard Treesitter or theme groups. Never synthesize RGB backgrounds at runtime.
- Track window-local `conceallevel` and `concealcursor` per window via `args.win` and restore them on leave, disable, diff mode, or detach.
- Keep pure layout algorithms under `lua/mdlive/layout/` free of `vim.api` calls so unit tests remain fast and deterministic.
- Never download Meruni native modules implicitly during render or tests. Only explicit `mdlive.mermaid.install()` / `:MdLive mermaid install` may download, verify pinned SHA-256 via `vim.fn.sha256(vim.fn.readblob(...))`, and atomically replace the binary. Close evicted or disposed Meruni `Diagram` handles explicitly.

## Checks

- Run `make check` for read-only repository checks (`hk`), Lua unit tests, and Neovim 0.13 integration tests.
- Run `make terminal` on Unix to verify real PTY terminal cells, editing anti-conceal, split resizing, inspect floats, and table scrolling.
- Run `make fmt` separately to format code; review changes before staging.

## Contribution workflow

For any change intended for commit, read [contribution-flow](.agents/skills/contribution-flow/SKILL.md) before starting. Keep the [pinned copy](.agents/contribution-flow.lock.json) unchanged between upgrades. Put project rules here.

- Target `main` by default. Write commits and PRs in English. Issues are optional for focused fixes and small enhancements. Link an Issue for larger features or user-reported bugs. Use the [PR template](.github/PULL_REQUEST_TEMPLATE.md).
- Follow [Checks](#checks). Documentation-only edits still require `hk check --all --check`; validate `:helptags doc` when editing `doc/mdlive.txt`. Run the Unix terminal tests for rendering or runtime changes and a fresh `make install` when changing the pinned Meruni module.
- Before merge, require every [CI](.github/workflows/ci.yml) job to pass on the latest PR head, including `Lint GitHub Actions`, `Format and lint` and the full Neovim test matrix on Linux, macOS and Windows. Start maintaining `CHANGELOG.md` once `v0.1.0` ships.
