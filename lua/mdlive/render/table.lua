-- Pipe table renderer:
--   - Codex booktabs style (default): clean whitespace columns, '━━━' header rule, '───' body rules.
--   - Unicode grid style: full box borders with '┌┬┐' / '├┼┤' / '└┴┘' / '│'.
--   - Zero-conceal_lines overflow handling: 'wrap' (line 1 in-place + continuation virt_lines below),
--     'truncate' (single-line '…'), or 'compact' (plus extreme-narrow fallback + :MdLive inspect).
local container = require('mdlive.layout.container')
local layout = require('mdlive.layout.table')

local M = {}

---@param row_node TSNode
---@param line string
---@param inline_width fun(row: integer, s: integer, e: integer): integer
---@param inline_segments? fun(row: integer, s: integer, e: integer): mdlive.InlineSegment[]
---@return mdlive.TableRow?
local function extract_row(row_node, line, inline_width, inline_segments)
    local sr, sc, er, ec = row_node:range()
    if sr ~= er then
        return nil
    end
    local pipes = {}
    local cell_nodes = {}
    for child in row_node:iter_children() do
        local ctype = child:type()
        if ctype == '|' then
            local _, ps, _, pe = child:range()
            pipes[#pipes + 1] = { start_col = ps, end_col = pe }
        elseif ctype == 'pipe_table_cell' then
            cell_nodes[#cell_nodes + 1] = child
        end
    end

    local cells = {}
    local function add_cell(raw_s, raw_e)
        local cs, ce, text = layout.trim_cell(line, raw_s, raw_e)
        cells[#cells + 1] = {
            raw_start = raw_s,
            raw_end = raw_e,
            content_start = cs,
            content_end = ce,
            text = text,
            visual_width = inline_width(sr, cs, ce),
            segments = inline_segments and inline_segments(sr, cs, ce) or nil,
        }
    end

    if #pipes >= 2 then
        for i = 1, #pipes - 1 do
            local raw_s = pipes[i].end_col
            local raw_e = pipes[i + 1].start_col
            if raw_e >= raw_s then
                add_cell(raw_s, raw_e)
            end
        end
    elseif #cell_nodes > 0 then
        local boundaries = { sc }
        for _, p in ipairs(pipes) do
            boundaries[#boundaries + 1] = p.start_col
            boundaries[#boundaries + 1] = p.end_col
        end
        boundaries[#boundaries + 1] = ec
        for i = 1, #boundaries - 1, 2 do
            add_cell(boundaries[i], boundaries[i + 1])
        end
    else
        return nil
    end

    return {
        row = sr,
        start_col = sc,
        end_col = ec,
        prefix = line:sub(1, sc),
        cells = cells,
    }
end

---@param delim_node TSNode
---@return ('left'|'center'|'right')[]
local function extract_alignments(delim_node)
    local alignments = {}
    for child in delim_node:iter_children() do
        if child:type() == 'pipe_table_delimiter_cell' then
            local has_left, has_right = false, false
            for sub in child:iter_children() do
                if sub:type() == 'pipe_table_align_left' then
                    has_left = true
                elseif sub:type() == 'pipe_table_align_right' then
                    has_right = true
                end
            end
            if has_left and has_right then
                alignments[#alignments + 1] = 'center'
            elseif has_right then
                alignments[#alignments + 1] = 'right'
            else
                alignments[#alignments + 1] = 'left'
            end
        end
    end
    return alignments
end

---Extract a structured TableModel from a pipe_table TSNode. Exported for inspect.lua reuse.
---@param node TSNode
---@param buf integer
---@param inline_width fun(row: integer, s: integer, e: integer): integer
---@param inline_segments? fun(row: integer, s: integer, e: integer): mdlive.InlineSegment[]
---@return mdlive.TableModel?
function M.extract_model(node, buf, inline_width, inline_segments)
    local header, delimiter, alignments = nil, nil, {}
    local rows = {}
    for child in node:iter_children() do
        local ctype = child:type()
        if ctype == 'pipe_table_header' then
            local sr = child:range()
            local line = vim.api.nvim_buf_get_lines(buf, sr, sr + 1, false)[1] or ''
            header = extract_row(child, line, inline_width, inline_segments)
        elseif ctype == 'pipe_table_delimiter_row' then
            local sr, sc, er, ec = child:range()
            if sr == er then
                local line = vim.api.nvim_buf_get_lines(buf, sr, sr + 1, false)[1] or ''
                delimiter = { row = sr, start_col = sc, end_col = ec, prefix = line:sub(1, sc) }
                alignments = extract_alignments(child)
            end
        elseif ctype == 'pipe_table_row' then
            local sr = child:range()
            local line = vim.api.nvim_buf_get_lines(buf, sr, sr + 1, false)[1] or ''
            local row = extract_row(child, line, inline_width, inline_segments)
            if row then
                rows[#rows + 1] = row
            end
        end
    end
    if not header or not delimiter then
        return nil
    end
    return {
        alignments = alignments,
        header = header,
        delimiter = delimiter,
        rows = rows,
    }
end

---@param prefix string
---@param quote_bar string
---@param rule_text string
---@param rule_hl string
---@return {[1]: string, [2]?: string}[]
local function make_virt_line(prefix, quote_bar, rule_text, rule_hl)
    local chunks = container.virtual_prefix(prefix, quote_bar, 'MdLiveQuote')
    chunks[#chunks + 1] = { rule_text, rule_hl }
    return chunks
end

---@param ctx mdlive.RenderContext
---@return mdlive.MarkSpec[]?
local function render(ctx)
    local cfg = ctx.config.table
    if not cfg.enabled then
        return nil
    end

    local model = M.extract_model(ctx.node, ctx.buf, ctx.inline_width, ctx.inline_segments)
    if not model then
        return nil
    end

    local plan = layout.plan(model, {
        style = cfg.style,
        overflow = cfg.overflow,
        min_column_width = cfg.min_column_width,
        column_gap = cfg.column_gap,
        cell_padding = cfg.cell_padding,
        available_width = ctx.available_width,
    })

    local marks = {}
    local quote_bar = ctx.config.quote.bar

    -- Style header cell content with MdLiveTableHeader (bold theme type/heading fg).
    for _, cell in ipairs(model.header.cells) do
        if cell.content_end > cell.content_start then
            marks[#marks + 1] = {
                row = model.header.row,
                col = cell.content_start,
                end_row = model.header.row,
                end_col = cell.content_end,
                conceal = false,
                opts = { hl_group = 'MdLiveTableHeader', priority = 105 },
            }
        end
    end

    if plan.overflow then
        -- Extreme narrow viewport or overflow='compact': bounded rule + dimmed pipes.
        local span = math.max(3, ctx.available_width - plan.indent_width - 1)
        marks[#marks + 1] = {
            row = model.delimiter.row,
            col = model.delimiter.start_col,
            end_row = model.delimiter.row,
            end_col = model.delimiter.end_col,
            conceal = true,
            opts = {
                conceal = '',
                virt_text = { { string.rep('━', span), 'MdLiveTableHeaderRule' } },
                virt_text_pos = 'inline',
            },
        }
        local all_rows = { model.header }
        vim.list_extend(all_rows, model.rows)
        for _, r in ipairs(all_rows) do
            local line = ctx.lines[r.row - ctx.start_row + 1] or ''
            local pos = r.start_col + 1
            while pos <= r.end_col do
                local p = line:find('|', pos, true)
                if not p or p > r.end_col then
                    break
                end
                marks[#marks + 1] = {
                    row = r.row,
                    col = p - 1,
                    end_row = r.row,
                    end_col = p,
                    conceal = false,
                    opts = { hl_group = 'MdLiveTableRule', priority = 105 },
                }
                pos = p + 1
            end
        end
        return marks
    end

    local is_grid = plan.style == 'grid'
    local border_hl = is_grid and 'MdLiveTableBorder' or 'MdLiveTableRule'

    -- Emit Line 1 boundary-gap replacements and suppress Phase 1 inline icons inside concealed tails.
    local function emit_row(r, default_hl)
        local cell_plans = layout.plan_row(r, plan, default_hl)
        if ctx.suppress_inline_inserts then
            for col, cp in ipairs(cell_plans) do
                local cell = r.cells[col]
                if cell and cp.line1_end < cell.content_end then
                    ctx.suppress_inline_inserts(r.row, cp.line1_end, cell.content_end)
                end
            end
        end
        local gaps = layout.row_replacements(r, plan, border_hl, cell_plans)
        for _, rep in ipairs(gaps) do
            local opts = {
                virt_text = #rep.chunks > 0 and rep.chunks or nil,
                virt_text_pos = #rep.chunks > 0 and 'inline' or nil,
                conceal = rep.end_col > rep.start_col and '' or nil,
            }
            if opts.virt_text or opts.conceal then
                marks[#marks + 1] = {
                    row = r.row,
                    col = rep.start_col,
                    end_row = r.row,
                    end_col = rep.end_col > rep.start_col and rep.end_col or nil,
                    conceal = true,
                    opts = opts,
                }
            end
        end
        return cell_plans
    end

    local header_plans = emit_row(model.header, 'MdLiveTableHeader')
    local header_cont = layout.continuation_virt_lines(
        header_plans,
        plan,
        border_hl,
        container.virtual_prefix(model.header.prefix, quote_bar, 'MdLiveQuote')
    )
    if #header_cont > 0 then
        marks[#marks + 1] = {
            row = model.header.row,
            col = 0,
            conceal = true,
            opts = { virt_lines = header_cont },
        }
    end

    local body_plans = {}
    for i, r in ipairs(model.rows) do
        body_plans[i] = emit_row(r, nil)
    end

    if is_grid then
        local top_rule = layout.grid_rule(plan.col_widths, plan.cell_padding, '┌', '┬', '┐', '─')
        marks[#marks + 1] = {
            row = model.header.row,
            col = 0,
            conceal = true,
            opts = {
                virt_lines = { make_virt_line(model.header.prefix, quote_bar, top_rule, 'MdLiveTableBorder') },
                virt_lines_above = true,
            },
        }
        local mid_rule = layout.grid_rule(plan.col_widths, plan.cell_padding, '├', '┼', '┤', '─')
        marks[#marks + 1] = {
            row = model.delimiter.row,
            col = model.delimiter.start_col,
            end_row = model.delimiter.row,
            end_col = model.delimiter.end_col,
            conceal = true,
            opts = {
                conceal = '',
                virt_text = { { mid_rule, 'MdLiveTableBorder' } },
                virt_text_pos = 'inline',
            },
        }
        local bot_rule = layout.grid_rule(plan.col_widths, plan.cell_padding, '└', '┴', '┘', '─')
        if #model.rows == 0 then
            marks[#marks + 1] = {
                row = model.delimiter.row,
                col = 0,
                conceal = true,
                opts = {
                    virt_lines = { make_virt_line(model.delimiter.prefix, quote_bar, bot_rule, 'MdLiveTableBorder') },
                },
            }
        else
            for i, r in ipairs(model.rows) do
                local virt = layout.continuation_virt_lines(
                    body_plans[i],
                    plan,
                    border_hl,
                    container.virtual_prefix(r.prefix, quote_bar, 'MdLiveQuote')
                )
                if i < #model.rows and cfg.row_separator then
                    virt[#virt + 1] = make_virt_line(r.prefix, quote_bar, mid_rule, 'MdLiveTableBorder')
                elseif i == #model.rows then
                    virt[#virt + 1] = make_virt_line(r.prefix, quote_bar, bot_rule, 'MdLiveTableBorder')
                end
                if #virt > 0 then
                    marks[#marks + 1] = {
                        row = r.row,
                        col = 0,
                        conceal = true,
                        opts = { virt_lines = virt },
                    }
                end
            end
        end
    else
        -- Codex booktabs style: bold segmented '━━━' header rule + continuation virt_lines + '───' row rules.
        local header_rule = layout.codex_rule(plan.col_widths, plan.cell_padding, plan.column_gap, '━')
        marks[#marks + 1] = {
            row = model.delimiter.row,
            col = model.delimiter.start_col,
            end_row = model.delimiter.row,
            end_col = model.delimiter.end_col,
            conceal = true,
            opts = {
                conceal = '',
                virt_text = { { header_rule, 'MdLiveTableHeaderRule' } },
                virt_text_pos = 'inline',
            },
        }
        local body_rule = layout.codex_rule(plan.col_widths, plan.cell_padding, plan.column_gap, '─')
        for i, r in ipairs(model.rows) do
            local virt = layout.continuation_virt_lines(
                body_plans[i],
                plan,
                border_hl,
                container.virtual_prefix(r.prefix, quote_bar, 'MdLiveQuote')
            )
            if i < #model.rows and cfg.row_separator then
                virt[#virt + 1] = make_virt_line(r.prefix, quote_bar, body_rule, 'MdLiveTableRule')
            end
            if #virt > 0 then
                marks[#marks + 1] = {
                    row = r.row,
                    col = 0,
                    conceal = true,
                    opts = { virt_lines = virt },
                }
            end
        end
    end

    return marks
end

---@param registry table
function M.register(registry)
    registry.register({
        name = 'mdlive.table',
        node_types = { 'pipe_table' },
        priority = 50,
        builtin = true,
        render = render,
    })
end

return M
