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

- Follow [local setup](docs/development.md#local-checks-and-tests) and run `mise run verify`. This runs read-only repository checks (`check`) followed by the platform suites (`test`) once each.
- Run `mise run test:terminal` on Unix to repeat the real PTY checks for terminal cells, editing anti-conceal, split resizing, inspect floats and table scrolling.
- Run `mise run fmt` separately to format code and review changes before staging.

## Contribution workflow

For any change intended for commit, read [contribute](.agents/skills/contribute/SKILL.md) before starting. Keep the [pinned copy](.agents/contribute.lock.json) unchanged between upgrades. Put project rules here.

- Write PRs in English. Link existing feature discussions or bug reports in the [PR description](.github/PULL_REQUEST_TEMPLATE.md).
- Follow [Checks](#checks). Documentation-only edits still require `hk check --all --check`; validate `:helptags doc` when editing `doc/mdlive.txt`. Run the Unix terminal tests for rendering or runtime changes and a fresh `mise run setup` when changing the pinned Meruni module.
- Before merge, require the `CI` gate and every planned [CI](.github/workflows/ci.yml) job to pass on the latest PR head. Both plans require classification, Actions lint, formatting/linting and Linux Neovim tests. Fast plans stop after the Linux minimum-version suite. Full plans additionally require Linux stable before macOS stable and Windows minimum-version jobs. Changes to mise inputs, the stable setup script or the promo lockfile require full coverage.

## Releases

- Follow the [0.x compatibility policy](README.md#installation). Use a minor release for new features or incompatible changes and a patch release for compatible fixes and performance improvements.
- Treat documented setup options and defaults, Lua APIs (including custom renderers), commands, highlight groups, Neovim requirements, and Mermaid installation as public contracts. Document migration steps for breaking changes in [CHANGELOG.md](CHANGELOG.md).
- Before tagging a release, verify that full 3-OS CI passed on the exact commit (via its merged PR or a manual workflow run) and that the latest `main` CI passed.
- Use annotated Git tags as the source of plugin versions. Version Meruni independently. At release time, move the entries under `Unreleased` to a dated version heading, keep `Unreleased` at the top, and reuse the version entries for GitHub release notes.
