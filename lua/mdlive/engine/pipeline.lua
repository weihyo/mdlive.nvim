-- Explicit two-phase rendering pipeline:
--   Phase 1: inline analysis (immutable per-line conceal widths & inline marks)
--   Phase 2: single-pass block AST walk dispatching to registered node renderers
local container = require('mdlive.layout.container')
local dirty = require('mdlive.engine.dirty')
local icons = require('mdlive.icons')
local registry = require('mdlive.engine.registry')

local M = {}

-- Nodes whose children should NOT be walked separately once handled as an atomic block.
local leaf_blocks = {
    pipe_table = true,
    fenced_code_block = true,
    atx_heading = true,
    setext_heading = true,
    thematic_break = true,
}

---@class mdlive.RenderContext
---@field buf integer
---@field win integer
---@field node TSNode
---@field lang string
---@field lines string[]
---@field start_row integer
---@field end_row integer
---@field available_width integer
---@field indent fun(row: integer, max_col?: integer): mdlive.ContainerIndent
---@field inline_width fun(row: integer, start_col: integer, end_col: integer): integer
---@field inline_segments fun(row: integer, start_col: integer, end_col: integer): mdlive.InlineSegment[]
---@field inline_line fun(row: integer): table?
---@field suppress_inline_inserts fun(row: integer, start_col: integer, end_col: integer)
---@field icon fun(kind: 'lang'|'link'|'file', key: string): string?, string?
---@field config mdlive.Config
---@field request_refresh fun(start_row: integer, end_row: integer)

---@param args { buf: integer, win: integer, parser: vim.treesitter.LanguageTree, start_row: integer, end_row: integer, available_width: integer, config: mdlive.Config, request_refresh: fun(start_row: integer, end_row: integer) }
---@return mdlive.MarkSpec[]
function M.run(args)
    local buf = args.buf
    local parser = args.parser
    local start_row = args.start_row
    local end_row = args.end_row
    local config = args.config
    if start_row > end_row then
        return {}
    end

    -- Ensure trees covering [start_row, end_row] (including markdown_inline injections) are parsed.
    parser:parse({ start_row, end_row + 1 })

    -- Phase 1: inline metrics & marks (immutable snapshot consumed by Phase 2).
    local inline = require('mdlive.render.inline')
    local phase1 = inline.analyze(buf, parser, start_row, end_row, config)
    local marks = {}
    local suppressed_inserts = {}

    local function suppress_inline_inserts(row, s_col, e_col)
        if e_col <= s_col then
            return
        end
        local list = suppressed_inserts[row]
        if not list then
            list = {}
            suppressed_inserts[row] = list
        end
        list[#list + 1] = { s_col, e_col }
    end

    local buf_lines = vim.api.nvim_buf_get_lines(buf, start_row, end_row + 1, false)
    local function get_line(row)
        return buf_lines[row - start_row + 1] or ''
    end

    local function get_indent(row, max_col)
        return container.parse_prefix(get_line(row), max_col)
    end

    local function get_inline_width(row, s_col, e_col)
        return phase1.visual_width(row, s_col, e_col)
    end

    local function get_inline_segments(row, s_col, e_col)
        return phase1.segments(row, s_col, e_col)
    end

    local function get_inline_line(row)
        return phase1.lines[row]
    end

    local function resolve_icon(kind, key)
        return icons.resolve(config.icon_provider, kind, key)
    end

    -- Phase 2: single-pass block AST walk over top-level markdown trees overlapping [start_row, end_row].
    local function walk(node, lang)
        local sr, er = dirty.node_rows(node)
        if er < start_row or sr > end_row then
            return
        end
        local ntype = node:type()
        local renderers = registry.for_node_type(ntype)
        if #renderers > 0 and not node:has_error() then
            local node_lines = {}
            for r = sr, er do
                if r >= start_row and r <= end_row then
                    node_lines[#node_lines + 1] = get_line(r)
                else
                    node_lines[#node_lines + 1] = vim.api.nvim_buf_get_lines(buf, r, r + 1, false)[1] or ''
                end
            end
            ---@type mdlive.RenderContext
            local ctx = {
                buf = buf,
                win = args.win,
                node = node,
                lang = lang,
                lines = node_lines,
                start_row = sr,
                end_row = er,
                available_width = args.available_width,
                indent = get_indent,
                inline_width = get_inline_width,
                inline_segments = get_inline_segments,
                inline_line = get_inline_line,
                suppress_inline_inserts = suppress_inline_inserts,
                icon = resolve_icon,
                config = config,
                request_refresh = args.request_refresh,
            }
            for _, spec in ipairs(renderers) do
                if not spec.match or spec.match(ctx) then
                    local produced, fallthrough = spec.render(ctx)
                    if produced then
                        vim.list_extend(marks, produced)
                    end
                    if not fallthrough then
                        break
                    end
                end
            end
        end
        if leaf_blocks[ntype] then
            return
        end
        for child in node:iter_children() do
            walk(child, lang)
        end
    end

    parser:for_each_tree(function(tree, ltree)
        if ltree:lang() ~= 'markdown' then
            return
        end
        -- Skip nested markdown injections (e.g. ```markdown examples inside markdown documents).
        local parent = ltree:parent()
        while parent do
            if parent:lang() == 'markdown' then
                return
            end
            parent = parent:parent()
        end
        walk(tree:root(), 'markdown')
    end)

    -- Merge Phase 1 marks while skipping inline icon insertions inside concealed table cell tails
    -- (those icons render in the continuation virt_lines instead of ghosting on line 1).
    local combined = {}
    for _, m in ipairs(phase1.marks) do
        local drop = false
        if m.inline_insert then
            local ranges = suppressed_inserts[m.row]
            if ranges then
                for _, r in ipairs(ranges) do
                    if m.col >= r[1] and m.col <= r[2] then
                        drop = true
                        break
                    end
                end
            end
        end
        if not drop then
            combined[#combined + 1] = m
        end
    end
    vim.list_extend(combined, marks)
    return combined
end

return M
