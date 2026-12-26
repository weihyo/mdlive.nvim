-- Pure Lua table layout engine:
--   - Codex booktabs style (no vertical pipes, dashed '━━━' header rule and '───' row rules)
--   - Classic Unicode grid style ('┌┬┐' / '├┼┤' / '└┴┘' / '│')
--   - Content-aware column width budgeting + zero-conceal_lines cell wrapping & truncation
--   - Extreme narrow fallback + Codex Key/Value record cards for floating inspection.
local width = require('mdlive.layout.width')

local M = {}

local COMPACT_COL_LIMIT = 12
-- CJK closing/sentence punctuation that should not appear at the start of a wrapped line (避头点).
local NO_LINE_START = {
    ['，'] = true,
    ['。'] = true,
    ['、'] = true,
    ['；'] = true,
    ['：'] = true,
    ['！'] = true,
    ['？'] = true,
    ['）'] = true,
    ['》'] = true,
    ['】'] = true,
    ['」'] = true,
    ['』'] = true,
    [','] = true,
    ['.'] = true,
    [';'] = true,
    [':'] = true,
    ['!'] = true,
    ['?'] = true,
    [')'] = true,
    [']'] = true,
}

---@class mdlive.TableCell
---@field raw_start integer
---@field raw_end integer
---@field content_start integer
---@field content_end integer
---@field text string
---@field visual_width integer
---@field segments? mdlive.InlineSegment[]

---@class mdlive.TableRow
---@field row integer
---@field start_col integer
---@field end_col integer
---@field prefix string
---@field cells mdlive.TableCell[]

---@class mdlive.TableModel
---@field alignments ('left'|'center'|'right')[]
---@field header mdlive.TableRow
---@field delimiter { row: integer, start_col: integer, end_col: integer, prefix: string }
---@field rows mdlive.TableRow[]

---@class mdlive.WrappedLine
---@field chunks {[1]: string, [2]?: string}[]
---@field width integer

---@class mdlive.CellPlan
---@field line1_end integer
---@field line1_width integer
---@field truncated boolean
---@field extra_lines mdlive.WrappedLine[]

---Trim ASCII spaces/tabs inside line[raw_start+1 .. raw_end] and return trimmed 0-based byte range.
---@param line string
---@param raw_start integer
---@param raw_end integer
---@return integer content_start, integer content_end, string trimmed
function M.trim_cell(line, raw_start, raw_end)
    local slice = line:sub(raw_start + 1, raw_end)
    local lead = #(slice:match('^[ \t]*') or '')
    local trimmed = slice:sub(lead + 1)
    local trail = #(trimmed:match('[ \t]*$') or '')
    local content_start = raw_start + lead
    local content_end = math.max(content_start, raw_end - trail)
    return content_start, content_end, line:sub(content_start + 1, content_end)
end

---Allocate column widths within total content budget, preserving Compact columns (<= 12 cols)
---before water-filling remaining budget across wider columns. Returns nil if even minimum widths
---exceed budget (extreme narrow viewport).
---@param natural integer[]
---@param budget integer
---@param min_col_width integer
---@return integer[]?
function M.allocate_widths(natural, budget, min_col_width)
    local n = #natural
    if n == 0 then
        return {}
    end
    local alloc = {}
    local min_sum = 0
    for i = 1, n do
        local floor_w = math.min(natural[i], min_col_width)
        alloc[i] = floor_w
        min_sum = min_sum + floor_w
    end
    if min_sum > budget then
        return nil
    end

    local rem = budget - min_sum
    if rem == 0 then
        return alloc
    end

    local function water_fill(indices)
        while rem > 0 do
            local active = {}
            for _, idx in ipairs(indices) do
                if alloc[idx] < natural[idx] then
                    active[#active + 1] = idx
                end
            end
            if #active == 0 then
                break
            end
            local share = math.floor(rem / #active)
            if share == 0 then
                -- Hand out remaining single columns to the columns still furthest from natural width.
                table.sort(active, function(a, b)
                    local da, db = natural[a] - alloc[a], natural[b] - alloc[b]
                    if da ~= db then
                        return da > db
                    end
                    return a < b
                end)
                for _, idx in ipairs(active) do
                    if rem <= 0 then
                        break
                    end
                    alloc[idx] = alloc[idx] + 1
                    rem = rem - 1
                end
                break
            end
            for _, idx in ipairs(active) do
                local give = math.min(share, natural[idx] - alloc[idx])
                alloc[idx] = alloc[idx] + give
                rem = rem - give
            end
        end
    end

    -- Phase A: protect Compact columns (labels, statuses, dates) so wide prose doesn't crush them.
    local compact, wide = {}, {}
    for i = 1, n do
        if natural[i] <= COMPACT_COL_LIMIT then
            compact[#compact + 1] = i
        else
            wide[#wide + 1] = i
        end
    end
    if #compact > 0 then
        water_fill(compact)
    end
    -- Phase B: distribute remaining budget evenly across wider columns.
    if rem > 0 and #wide > 0 then
        water_fill(wide)
    end
    return alloc
end

---@class mdlive.TablePlan
---@field style 'codex'|'grid'
---@field overflow boolean
---@field overflow_mode 'none'|'wrap'|'truncate'|'compact'
---@field col_widths integer[]
---@field total_width integer
---@field indent_width integer
---@field column_gap integer
---@field cell_padding integer
---@field alignments ('left'|'center'|'right')[]

---Compute column widths and overflow mode for a table model.
---@param model mdlive.TableModel
---@param opts { style: 'codex'|'grid', overflow?: 'wrap'|'truncate'|'compact', min_column_width?: integer, column_gap: integer, cell_padding: integer, available_width: integer }
---@return mdlive.TablePlan
function M.plan(model, opts)
    local num_cols = math.max(#model.alignments, #model.header.cells)
    for _, row in ipairs(model.rows) do
        num_cols = math.max(num_cols, #row.cells)
    end
    local natural = {}
    local alignments = {}
    for col = 1, num_cols do
        natural[col] = 3
        alignments[col] = model.alignments[col] or 'left'
    end

    local function measure_row(row)
        for col = 1, num_cols do
            local cell = row.cells[col]
            if cell then
                natural[col] = math.max(natural[col], cell.visual_width)
            end
        end
    end
    measure_row(model.header)
    for _, row in ipairs(model.rows) do
        measure_row(row)
    end

    local pad = opts.cell_padding
    local gap = opts.column_gap
    local style = opts.style
    local indent_width = width.display_width(model.header.prefix)

    local function compute_total(widths)
        local total = 0
        if style == 'grid' then
            total = num_cols + 1
            for col = 1, num_cols do
                total = total + widths[col] + (pad * 2)
            end
        else
            for col = 1, num_cols do
                total = total + widths[col] + (pad * 2)
            end
            if num_cols > 1 then
                total = total + (num_cols - 1) * gap
            end
        end
        return total
    end

    local natural_total = compute_total(natural)
    local max_table_width = math.max(0, opts.available_width - indent_width)
    if natural_total <= max_table_width then
        return {
            style = style,
            overflow = false,
            overflow_mode = 'none',
            col_widths = natural,
            total_width = natural_total,
            indent_width = indent_width,
            column_gap = gap,
            cell_padding = pad,
            alignments = alignments,
        }
    end

    local requested = opts.overflow or 'wrap'
    if requested ~= 'compact' and num_cols > 0 then
        local overhead = style == 'grid' and ((num_cols * pad * 2) + num_cols + 1)
            or ((num_cols * pad * 2) + math.max(0, num_cols - 1) * gap)
        local budget = max_table_width - overhead
        local allocated = M.allocate_widths(natural, budget, opts.min_column_width or 6)
        if allocated then
            return {
                style = style,
                overflow = false,
                overflow_mode = requested,
                col_widths = allocated,
                total_width = compute_total(allocated),
                indent_width = indent_width,
                column_gap = gap,
                cell_padding = pad,
                alignments = alignments,
            }
        end
    end

    return {
        style = style,
        overflow = true,
        overflow_mode = 'compact',
        col_widths = natural,
        total_width = natural_total,
        indent_width = indent_width,
        column_gap = gap,
        cell_padding = pad,
        alignments = alignments,
    }
end

---Split a UTF-8 string into a prefix fitting within max_w display columns (preferring ASCII word
---boundaries when sensible) and the remaining suffix. When force_one is true, consumes at least
---1 character so layout always makes forward progress.
---@param text string
---@param max_w integer
---@param force_one boolean
---@return string head, string tail, integer head_w
local function split_text(text, max_w, force_one)
    if text == '' then
        return '', '', 0
    end
    local full_w = width.display_width(text)
    if full_w <= max_w then
        return text, '', full_w
    end
    if max_w <= 0 then
        if not force_one then
            return '', text, 0
        end
        local first = vim.fn.strcharpart(text, 0, 1)
        return first, text:sub(#first + 1), width.display_width(first)
    end

    local head = width.truncate(text, max_w, '')
    if head == '' then
        if not force_one then
            return '', text, 0
        end
        head = vim.fn.strcharpart(text, 0, 1)
    else
        -- Prefer breaking at an ASCII space if we would otherwise split an ASCII word mid-token.
        local next_byte = text:sub(#head + 1, #head + 1)
        if next_byte ~= '' and next_byte ~= ' ' and next_byte:match('[%w%p]') then
            local last_space = head:match('^.*() ')
            if last_space and last_space > 1 then
                head = head:sub(1, last_space - 1)
            end
        end
    end
    local tail = text:sub(#head + 1)
    -- Kinsoku: avoid stranding CJK/ASCII closing punctuation at the start of the next wrapped line.
    if tail ~= '' then
        local first_tail = vim.fn.strcharpart(tail, 0, 1)
        if NO_LINE_START[first_tail] then
            local head_chars = vim.fn.strchars(head)
            if head_chars > 1 then
                local pulled = vim.fn.strcharpart(head, 0, head_chars - 1)
                if pulled ~= '' then
                    head = pulled
                    tail = text:sub(#head + 1)
                end
            end
        end
    end
    return head, tail, width.display_width(head)
end

---Wrap styled segments into continuation lines of at most target_width display columns each.
---@param segments mdlive.InlineSegment[]
---@param target_width integer
---@param default_hl? string
---@return mdlive.WrappedLine[]
local function wrap_segments(segments, target_width, default_hl)
    local lines = {}
    local chunks = {}
    local line_w = 0

    local function flush()
        -- Trim trailing ASCII space on wrapped line end.
        while #chunks > 0 do
            local last = chunks[#chunks]
            local trimmed = last[1]:gsub(' +$', '')
            if trimmed == '' then
                line_w = line_w - width.display_width(last[1])
                chunks[#chunks] = nil
            else
                if trimmed ~= last[1] then
                    line_w = line_w - width.display_width(last[1]) + width.display_width(trimmed)
                    last[1] = trimmed
                end
                break
            end
        end
        lines[#lines + 1] = { chunks = chunks, width = math.max(0, line_w) }
        chunks = {}
        line_w = 0
    end

    local function push_chunk(text, hl)
        if text == '' then
            return
        end
        local resolved_hl = hl or default_hl
        local last = chunks[#chunks]
        if last and last[2] == resolved_hl then
            last[1] = last[1] .. text
        else
            chunks[#chunks + 1] = resolved_hl and { text, resolved_hl } or { text }
        end
        line_w = line_w + width.display_width(text)
    end

    for _, seg in ipairs(segments) do
        local text = seg.text
        local hl = seg.hl
        if seg.is_virtual then
            if line_w > 0 and line_w + seg.width > target_width then
                flush()
            end
            push_chunk(text, hl)
        else
            local remaining = text
            while remaining ~= '' do
                if line_w == 0 then
                    remaining = remaining:gsub('^ +', '')
                    if remaining == '' then
                        break
                    end
                end
                local avail = target_width - line_w
                local head, tail = split_text(remaining, avail, line_w == 0)
                if head == '' then
                    flush()
                else
                    push_chunk(head, hl)
                    remaining = tail
                    if remaining ~= '' then
                        flush()
                    end
                end
            end
        end
    end

    if #chunks > 0 then
        flush()
    end
    return lines
end

---Plan how a single cell splits across Line 1 (real buffer text) and optional continuation lines
---(virt_lines below, zero conceal_lines) or single-line '…' truncation.
---@param cell mdlive.TableCell
---@param target_width integer
---@param mode 'none'|'wrap'|'truncate'|'compact'
---@param default_hl? string
---@return mdlive.CellPlan
function M.plan_cell(cell, target_width, mode, default_hl)
    if mode == 'none' or mode == 'compact' or cell.visual_width <= target_width then
        return {
            line1_end = cell.content_end,
            line1_width = cell.visual_width,
            truncated = false,
            extra_lines = {},
        }
    end

    local segments = cell.segments
    if not segments or #segments == 0 then
        segments = {
            {
                text = cell.text,
                width = cell.visual_width,
                hl = nil,
                byte_start = cell.content_start,
                byte_end = cell.content_end,
                is_virtual = false,
            },
        }
    end

    local is_truncate = mode == 'truncate'
    local line1_limit = is_truncate and math.max(1, target_width - 1) or target_width
    local used = 0
    local cut_byte = cell.content_start
    local rest = {}
    local all_consumed = true

    for idx, seg in ipairs(segments) do
        if used + seg.width <= line1_limit then
            used = used + seg.width
            cut_byte = seg.byte_end
        else
            if seg.is_virtual then
                if used == 0 and not is_truncate then
                    used = used + seg.width
                    cut_byte = seg.byte_end
                else
                    all_consumed = false
                    cut_byte = seg.byte_start
                    for j = idx, #segments do
                        rest[#rest + 1] = segments[j]
                    end
                    break
                end
            else
                all_consumed = false
                local avail = line1_limit - used
                local head, tail, head_w = split_text(seg.text, avail, used == 0)
                if head ~= '' then
                    used = used + head_w
                    cut_byte = seg.byte_start + #head
                else
                    cut_byte = seg.byte_start
                end
                if not is_truncate then
                    local clean_tail = tail:gsub('^ +', '')
                    if clean_tail ~= '' then
                        rest[#rest + 1] = {
                            text = clean_tail,
                            width = width.display_width(clean_tail),
                            hl = seg.hl,
                            byte_start = cut_byte,
                            byte_end = seg.byte_end,
                            is_virtual = false,
                        }
                    end
                    for j = idx + 1, #segments do
                        rest[#rest + 1] = segments[j]
                    end
                end
                break
            end
        end
    end

    cut_byte = math.max(cell.content_start, math.min(cut_byte, cell.content_end))
    if is_truncate then
        return {
            line1_end = cut_byte,
            line1_width = used + 1,
            truncated = true,
            extra_lines = {},
        }
    end

    if all_consumed then
        cut_byte = cell.content_end
    end

    return {
        line1_end = cut_byte,
        line1_width = used,
        truncated = false,
        extra_lines = #rest > 0 and wrap_segments(rest, target_width, default_hl) or {},
    }
end

---Plan all cells in a table row for Line 1 + continuation virt_lines.
---@param row mdlive.TableRow
---@param plan mdlive.TablePlan
---@param default_hl? string
---@return mdlive.CellPlan[]
function M.plan_row(row, plan, default_hl)
    local out = {}
    for col = 1, #row.cells do
        local col_w = plan.col_widths[col] or row.cells[col].visual_width
        out[col] = M.plan_cell(row.cells[col], col_w, plan.overflow_mode, default_hl)
    end
    return out
end

---Build aligned continuation virt_lines for a wrapped table row (lines 2..N).
---@param cell_plans mdlive.CellPlan[]
---@param plan mdlive.TablePlan
---@param border_hl string
---@param prefix_chunks {[1]: string, [2]?: string}[]
---@return {[1]: string, [2]?: string}[][]
function M.continuation_virt_lines(cell_plans, plan, border_hl, prefix_chunks)
    local max_extra = 0
    for _, cp in ipairs(cell_plans) do
        if #cp.extra_lines > max_extra then
            max_extra = #cp.extra_lines
        end
    end
    if max_extra == 0 then
        return {}
    end

    local num_cols = #plan.col_widths
    local pad = plan.cell_padding
    local gap = plan.column_gap
    local is_grid = plan.style == 'grid'
    local virt_lines = {}

    for line_idx = 1, max_extra do
        local chunks = {}
        for _, pc in ipairs(prefix_chunks) do
            chunks[#chunks + 1] = pc
        end
        for col = 1, num_cols do
            if is_grid then
                chunks[#chunks + 1] = { '│', border_hl }
            elseif col > 1 then
                chunks[#chunks + 1] = { string.rep(' ', gap) }
            end
            local cp = cell_plans[col]
            local wline = cp and cp.extra_lines[line_idx] or nil
            local content_w = wline and wline.width or 0
            local lp, rp = width.pad_align(content_w, plan.col_widths[col], plan.alignments[col])
            local lead_s = pad + lp
            if lead_s > 0 then
                chunks[#chunks + 1] = { string.rep(' ', lead_s) }
            end
            if wline then
                for _, c in ipairs(wline.chunks) do
                    chunks[#chunks + 1] = c
                end
            end
            local trail_s = rp + pad
            if trail_s > 0 and (is_grid or col < num_cols) then
                chunks[#chunks + 1] = { string.rep(' ', trail_s) }
            end
        end
        if is_grid then
            chunks[#chunks + 1] = { '│', border_hl }
        end
        virt_lines[line_idx] = chunks
    end

    return virt_lines
end

---Build Codex booktabs segmented horizontal rule (e.g. '━━━  ━━━  ━━━' or '───  ───  ───').
---@param col_widths integer[]
---@param cell_padding integer
---@param column_gap integer
---@param char string
---@return string
function M.codex_rule(col_widths, cell_padding, column_gap, char)
    local parts = {}
    for i, w in ipairs(col_widths) do
        parts[i] = string.rep(char, w + (cell_padding * 2))
    end
    return table.concat(parts, string.rep(' ', column_gap))
end

---Build Unicode grid horizontal border line ('┌───┬───┐', '├───┼───┤', '└───┴───┘').
---@param col_widths integer[]
---@param cell_padding integer
---@param left string
---@param mid string
---@param right string
---@param fill string
---@return string
function M.grid_rule(col_widths, cell_padding, left, mid, right, fill)
    local parts = {}
    for i, w in ipairs(col_widths) do
        parts[i] = string.rep(fill, w + (cell_padding * 2))
    end
    return left .. table.concat(parts, mid) .. right
end

---@class mdlive.RowGapReplacement
---@field start_col integer
---@field end_col integer
---@field chunks {[1]: string, [2]?: string}[]

---Compute exact non-overlapping boundary-gap replacements for Line 1 of a table row.
---When a cell wraps or truncates, its concealed tail [line1_end, content_end) merges into the
---following boundary gap so zero extra extmarks and zero conceal_lines are needed.
---@param row mdlive.TableRow
---@param plan mdlive.TablePlan
---@param border_hl string
---@param cell_plans? mdlive.CellPlan[]
---@return mdlive.RowGapReplacement[]
function M.row_replacements(row, plan, border_hl, cell_plans)
    local num_cols = #plan.col_widths
    if num_cols == 0 then
        return {}
    end
    local pad = plan.cell_padding
    local gap = plan.column_gap
    local is_grid = plan.style == 'grid'
    local present = math.min(#row.cells, num_cols)

    local left_pads, right_pads = {}, {}
    for col = 1, num_cols do
        local cell = row.cells[col]
        local cp = cell_plans and cell_plans[col] or nil
        local cw = cp and cp.line1_width or (cell and cell.visual_width or 0)
        left_pads[col], right_pads[col] = width.pad_align(cw, plan.col_widths[col], plan.alignments[col])
    end

    local out = {}
    if present == 0 then
        return out
    end

    -- 1. Leading boundary: [row.start_col, cell[1].content_start)
    local first_cell = row.cells[1]
    local lead_chunks = {}
    if is_grid then
        lead_chunks[#lead_chunks + 1] = { '│', border_hl }
    end
    local lead_spaces = pad + left_pads[1]
    if lead_spaces > 0 then
        lead_chunks[#lead_chunks + 1] = { string.rep(' ', lead_spaces) }
    end
    out[#out + 1] = {
        start_col = row.start_col,
        end_col = first_cell.content_start,
        chunks = lead_chunks,
    }

    -- 2. Inter-column boundaries between present adjacent cells.
    for col = 2, present do
        local prev_cell = row.cells[col - 1]
        local prev_cp = cell_plans and cell_plans[col - 1] or nil
        local prev_end = prev_cp and prev_cp.line1_end or prev_cell.content_end
        local curr_cell = row.cells[col]
        local chunks = {}
        if prev_cp and prev_cp.truncated then
            chunks[#chunks + 1] = { '…', 'MdLiveTableRule' }
        end
        if is_grid then
            local left_s = right_pads[col - 1] + pad
            if left_s > 0 then
                chunks[#chunks + 1] = { string.rep(' ', left_s) }
            end
            chunks[#chunks + 1] = { '│', border_hl }
            local right_s = pad + left_pads[col]
            if right_s > 0 then
                chunks[#chunks + 1] = { string.rep(' ', right_s) }
            end
        else
            local spaces = right_pads[col - 1] + pad + gap + pad + left_pads[col]
            chunks[#chunks + 1] = { string.rep(' ', spaces) }
        end
        out[#out + 1] = {
            start_col = prev_end,
            end_col = curr_cell.content_start,
            chunks = chunks,
        }
    end

    -- 3. Trailing boundary (+ synthesize any missing trailing cells for ragged rows).
    local last_cell = row.cells[present]
    local last_cp = cell_plans and cell_plans[present] or nil
    local last_end = last_cp and last_cp.line1_end or last_cell.content_end
    local trail_chunks = {}
    if last_cp and last_cp.truncated then
        trail_chunks[#trail_chunks + 1] = { '…', 'MdLiveTableRule' }
    end
    if is_grid then
        local last_s = right_pads[present] + pad
        if last_s > 0 then
            trail_chunks[#trail_chunks + 1] = { string.rep(' ', last_s) }
        end
        trail_chunks[#trail_chunks + 1] = { '│', border_hl }
        for col = present + 1, num_cols do
            trail_chunks[#trail_chunks + 1] = { string.rep(' ', plan.col_widths[col] + (pad * 2)) }
            trail_chunks[#trail_chunks + 1] = { '│', border_hl }
        end
    else
        local last_s = right_pads[present] + pad
        if present < num_cols then
            for col = present + 1, num_cols do
                last_s = last_s + gap + plan.col_widths[col] + (pad * 2)
            end
        end
        if last_s > 0 then
            trail_chunks[#trail_chunks + 1] = { string.rep(' ', last_s) }
        end
    end
    out[#out + 1] = {
        start_col = last_end,
        end_col = row.end_col,
        chunks = trail_chunks,
    }

    return out
end

---@class mdlive.RecordLine
---@field text string
---@field highlights { col: integer, end_col: integer, hl_group: string }[]

---Format a single table row into a Codex-style Key/Value record card for floating inspection.
---@param headers string[]
---@param values string[]
---@param max_width integer
---@return mdlive.RecordLine[]
function M.format_record_card(headers, values, max_width)
    local count = math.max(#headers, #values)
    local keys = {}
    local max_key_w = 0
    for i = 1, count do
        local key = headers[i] and headers[i] ~= '' and headers[i] or ('Column ' .. i)
        keys[i] = key
        max_key_w = math.max(max_key_w, width.display_width(key))
    end

    local inline_mode = (max_key_w + 3 + 16) <= max_width
    local lines = {}
    local rule_w = math.max(10, math.min(max_width, 60))

    for i = 1, count do
        local key = keys[i]
        local val = values[i] or ''
        if inline_mode then
            local val_w = math.max(8, max_width - max_key_w - 3)
            local wrapped = width.wrap_text(val, val_w)
            local pad = string.rep(' ', max_key_w - width.display_width(key))
            local prefix = ' ' .. key .. pad .. '  '
            local cont_prefix = string.rep(' ', max_key_w + 3)
            for idx, part in ipairs(wrapped) do
                if idx == 1 then
                    lines[#lines + 1] = {
                        text = prefix .. part,
                        highlights = { { col = 1, end_col = 1 + #key, hl_group = 'MdLiveInspectKey' } },
                    }
                else
                    lines[#lines + 1] = {
                        text = cont_prefix .. part,
                        highlights = {},
                    }
                end
            end
        else
            lines[#lines + 1] = {
                text = ' ' .. key,
                highlights = { { col = 1, end_col = 1 + #key, hl_group = 'MdLiveInspectKey' } },
            }
            local wrapped = width.wrap_text(val, math.max(8, max_width - 3))
            for _, part in ipairs(wrapped) do
                lines[#lines + 1] = {
                    text = '   ' .. part,
                    highlights = {},
                }
            end
        end
        if i < count then
            lines[#lines + 1] = {
                text = ' ' .. string.rep('─', math.max(3, rule_w - 2)),
                highlights = {
                    { col = 1, end_col = 1 + (#'─' * math.max(3, rule_w - 2)), hl_group = 'MdLiveInspectRule' },
                },
            }
        end
    end

    return lines
end

return M
