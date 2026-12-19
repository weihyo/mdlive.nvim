-- Phase 1: Inline analysis using Neovim 0.13 vim.treesitter.get_captures() and markdown_inline AST.
-- Produces immutable per-line display-width adjustments, styled visible segments, link metadata,
-- and inline extmark specs.
local icons = require('mdlive.icons')
local width = require('mdlive.layout.width')

local M = {}

---@class mdlive.InlineLinkInfo
---@field row integer
---@field col integer
---@field end_col integer
---@field text string
---@field destination string
---@field is_image boolean

---@class mdlive.InlineHighlight
---@field start_col integer
---@field end_col integer
---@field hl_group string
---@field priority integer

---@class mdlive.InlineSegment
---@field text string
---@field width integer
---@field hl? string
---@field byte_start integer
---@field byte_end integer
---@field is_virtual boolean

---@class mdlive.InlineLineData
---@field adjustments mdlive.WidthAdjustment[]
---@field highlights mdlive.InlineHighlight[]
---@field links mdlive.InlineLinkInfo[]

---@param list table<integer, mdlive.InlineLineData>
---@param row integer
---@return mdlive.InlineLineData
local function ensure_line(list, row)
    local entry = list[row]
    if not entry then
        entry = { adjustments = {}, highlights = {}, links = {} }
        list[row] = entry
    end
    return entry
end

---@param entry mdlive.InlineLineData
---@param start_col integer
---@param end_col integer
---@param replace_width integer
---@param text? string
---@param hl? string
local function add_adj(entry, start_col, end_col, replace_width, text, hl)
    entry.adjustments[#entry.adjustments + 1] = {
        start_col = start_col,
        end_col = end_col,
        replace_width = replace_width,
        text = text,
        hl = hl,
    }
end

---@param entry mdlive.InlineLineData
---@param start_col integer
---@param end_col integer
---@param hl_group string
---@param priority integer
local function add_hl(entry, start_col, end_col, hl_group, priority)
    if end_col > start_col then
        entry.highlights[#entry.highlights + 1] = {
            start_col = start_col,
            end_col = end_col,
            hl_group = hl_group,
            priority = priority,
        }
    end
end

---@param dest string
---@param link_cfg table
---@param icon_provider any
---@return string?, string?
local function resolve_link_icon(dest, link_cfg, icon_provider)
    if not link_cfg.icons then
        return nil, nil
    end
    if type(link_cfg.icons) == 'table' then
        local best_icon, best_hl, best_prio = nil, nil, -math.huge
        for _, rule in pairs(link_cfg.icons) do
            if type(rule) == 'table' and rule.pattern and dest:match(rule.pattern) then
                local prio = rule.priority or 0
                if prio > best_prio then
                    best_icon = rule.icon
                    best_hl = rule.highlight or 'MdLiveLinkIcon'
                    best_prio = prio
                end
            end
        end
        if best_icon then
            return best_icon, best_hl
        end
    end
    local kind = (dest:match('^https?://') or dest:match('^mailto:')) and 'link' or 'file'
    local icon, hl = icons.resolve(icon_provider, kind, dest)
    if icon then
        return icon .. ' ', hl or 'MdLiveLinkIcon'
    end
    return nil, nil
end

---@param dest string
---@return boolean
local function is_clickable_url(dest)
    return dest:match('^https?://') ~= nil or dest:match('^file://') ~= nil or dest:match('^mailto:') ~= nil
end

---@param highlights mdlive.InlineHighlight[]
---@param col integer
---@return string?
local function hl_at(highlights, col)
    local best_hl, best_prio = nil, -math.huge
    for _, h in ipairs(highlights) do
        if col >= h.start_col and col < h.end_col and h.priority >= best_prio then
            best_hl = h.hl_group
            best_prio = h.priority
        end
    end
    return best_hl
end

---Slice a visible buffer span [s, e) along inline highlight boundaries into styled segments.
---@param line string
---@param s integer
---@param e integer
---@param highlights mdlive.InlineHighlight[]
---@param out mdlive.InlineSegment[]
local function emit_styled_span(line, s, e, highlights, out)
    if e <= s then
        return
    end
    local cuts = { s, e }
    for _, h in ipairs(highlights) do
        if h.end_col > s and h.start_col < e then
            if h.start_col > s and h.start_col < e then
                cuts[#cuts + 1] = h.start_col
            end
            if h.end_col > s and h.end_col < e then
                cuts[#cuts + 1] = h.end_col
            end
        end
    end
    table.sort(cuts)
    for i = 1, #cuts - 1 do
        local a, b = cuts[i], cuts[i + 1]
        if b > a then
            local text = line:sub(a + 1, b)
            out[#out + 1] = {
                text = text,
                width = width.display_width(text),
                hl = hl_at(highlights, a),
                byte_start = a,
                byte_end = b,
                is_virtual = false,
            }
        end
    end
end

---Build ordered visible segments for [start_col, end_col), accounting for inline conceals,
---virtual icon insertions, and highlight groups. Pure helper usable by unit tests too.
---@param line string
---@param start_col integer
---@param end_col integer
---@param entry? mdlive.InlineLineData
---@return mdlive.InlineSegment[]
function M.build_segments(line, start_col, end_col, entry)
    local len = #line
    local s = math.max(0, math.min(start_col, len))
    local e = math.max(s, math.min(end_col, len))
    local out = {}
    local highlights = entry and entry.highlights or {}
    local adjustments = entry and entry.adjustments or nil
    if not adjustments or #adjustments == 0 then
        emit_styled_span(line, s, e, highlights, out)
        return out
    end

    local active = {}
    for _, adj in ipairs(adjustments) do
        local is_insert = adj.start_col == adj.end_col
        if is_insert then
            if adj.start_col >= s and adj.start_col <= e then
                active[#active + 1] = adj
            end
        elseif adj.end_col > s and adj.start_col < e then
            active[#active + 1] = adj
        end
    end
    if #active == 0 then
        emit_styled_span(line, s, e, highlights, out)
        return out
    end
    table.sort(active, function(a, b)
        if a.start_col ~= b.start_col then
            return a.start_col < b.start_col
        end
        return a.end_col < b.end_col
    end)

    local cursor = s
    for _, adj in ipairs(active) do
        local a_s = math.max(s, adj.start_col)
        local a_e = math.min(e, adj.end_col)
        if a_s == a_e then
            if a_s > cursor then
                emit_styled_span(line, cursor, a_s, highlights, out)
                cursor = a_s
            end
            if adj.text and adj.text ~= '' then
                out[#out + 1] = {
                    text = adj.text,
                    width = adj.replace_width,
                    hl = adj.hl,
                    byte_start = a_s,
                    byte_end = a_s,
                    is_virtual = true,
                }
            end
        elseif a_e > cursor then
            if a_s > cursor then
                emit_styled_span(line, cursor, a_s, highlights, out)
                cursor = a_s
            end
            if adj.text and adj.text ~= '' then
                out[#out + 1] = {
                    text = adj.text,
                    width = adj.replace_width,
                    hl = adj.hl or hl_at(highlights, a_s),
                    byte_start = a_s,
                    byte_end = a_e,
                    is_virtual = true,
                }
            end
            cursor = a_e
        end
    end
    if cursor < e then
        emit_styled_span(line, cursor, e, highlights, out)
    end
    return out
end

---@param buf integer
---@param parser vim.treesitter.LanguageTree
---@param start_row integer
---@param end_row integer
---@param config mdlive.Config
---@return { marks: mdlive.MarkSpec[], lines: table<integer, mdlive.InlineLineData>, visual_width: fun(row: integer, s: integer, e: integer): integer, segments: fun(row: integer, s: integer, e: integer): mdlive.InlineSegment[] }
function M.analyze(buf, parser, start_row, end_row, config)
    local lines_data = {}
    local marks = {}
    local buf_lines = vim.api.nvim_buf_get_lines(buf, start_row, end_row + 1, false)
    local function get_line(row)
        return buf_lines[row - start_row + 1] or ''
    end

    -- 1. Pull Neovim 0.13 Treesitter conceal & inline highlight captures when TS highlighting is active.
    local ts_active = vim.treesitter.highlighter.active[buf] ~= nil
    if ts_active then
        local captures = vim.treesitter.get_captures(buf, start_row, end_row + 1)
        for _, cap in ipairs(captures) do
            if cap.row == cap.end_row and cap.row >= start_row and cap.row <= end_row then
                local meta = cap.metadata
                if meta and meta.conceal ~= nil then
                    local rep = meta.conceal
                    local rep_w = width.display_width(rep)
                    add_adj(ensure_line(lines_data, cap.row), cap.col, cap.end_col, rep_w, rep ~= '' and rep or nil)
                elseif cap.lang == 'markdown_inline' and cap.capture ~= 'spell' and cap.capture ~= 'nospell' then
                    local prio = tonumber(meta and meta.priority) or 100
                    add_hl(ensure_line(lines_data, cap.row), cap.col, cap.end_col, '@' .. cap.capture, prio)
                end
            end
        end
    end

    -- 2. Walk markdown_inline trees for inline code styling, links (with OSC 8 URLs), images, and
    --    fallback conceals when TS highlighting is not active on the buffer.
    local function add_conceal_mark(row, sc, ec)
        marks[#marks + 1] = {
            row = row,
            col = sc,
            end_row = row,
            end_col = ec,
            conceal = true,
            opts = { conceal = '' },
        }
        add_adj(ensure_line(lines_data, row), sc, ec, 0)
    end

    local function walk_inline(node)
        local sr, sc, er, ec = node:range()
        if er < start_row or sr > end_row then
            return
        end
        local ntype = node:type()

        if ntype == 'code_span' and sr == er and config.inline_code.enabled then
            local inner_s, inner_e = sc, ec
            for child in node:iter_children() do
                if child:type() == 'code_span_delimiter' then
                    local cr, cs, _, ce = child:range()
                    if cr == sr then
                        if cs == sc then
                            inner_s = ce
                        elseif ce == ec then
                            inner_e = cs
                        end
                        if not ts_active then
                            add_conceal_mark(sr, cs, ce)
                        end
                    end
                end
            end
            if inner_e > inner_s then
                local hl = config.inline_code.background and 'MdLiveInlineCodeBg' or 'MdLiveInlineCode'
                marks[#marks + 1] = {
                    row = sr,
                    col = inner_s,
                    end_row = sr,
                    end_col = inner_e,
                    conceal = false,
                    opts = {
                        hl_group = hl,
                        priority = 110,
                    },
                }
                add_hl(ensure_line(lines_data, sr), inner_s, inner_e, hl, 110)
            end
            return
        end

        if (ntype == 'inline_link' or ntype == 'image') and sr == er and config.link.enabled then
            local is_image = ntype == 'image'
            local label_node, dest_node = nil, nil
            for child in node:iter_children() do
                local ctype = child:type()
                if ctype == 'link_text' or ctype == 'image_description' then
                    label_node = child
                elseif ctype == 'link_destination' then
                    dest_node = child
                end
            end
            local label_text = label_node and vim.treesitter.get_node_text(label_node, buf) or ''
            local dest_text = dest_node and vim.treesitter.get_node_text(dest_node, buf) or ''
            local entry = ensure_line(lines_data, sr)
            entry.links[#entry.links + 1] = {
                row = sr,
                col = sc,
                end_col = ec,
                text = label_text,
                destination = dest_text,
                is_image = is_image,
            }

            if label_node then
                local lr, ls, ler, le = label_node:range()
                if lr == ler then
                    if not ts_active and config.link.hide_destination then
                        if ls > sc then
                            add_conceal_mark(sr, sc, ls)
                        end
                        if ec > le then
                            add_conceal_mark(sr, le, ec)
                        end
                    end
                    local link_opts = {
                        hl_group = 'MdLiveLink',
                        priority = 115,
                    }
                    if config.link.url_hyperlink and not is_image and is_clickable_url(dest_text) then
                        link_opts.url = dest_text
                    end
                    marks[#marks + 1] = {
                        row = lr,
                        col = ls,
                        end_row = lr,
                        end_col = le,
                        conceal = false,
                        opts = link_opts,
                    }
                    add_hl(entry, ls, le, 'MdLiveLink', 115)
                    if is_image then
                        if config.link.icons then
                            local img_icon = '󰥶 '
                            marks[#marks + 1] = {
                                row = lr,
                                col = ls,
                                conceal = true,
                                inline_insert = true,
                                opts = {
                                    virt_text = { { img_icon, 'MdLiveImageIcon' } },
                                    virt_text_pos = 'inline',
                                },
                            }
                            add_adj(entry, ls, ls, width.display_width(img_icon), img_icon, 'MdLiveImageIcon')
                        end
                    else
                        local icon_text, icon_hl = resolve_link_icon(dest_text, config.link, config.icon_provider)
                        if icon_text then
                            marks[#marks + 1] = {
                                row = lr,
                                col = ls,
                                conceal = true,
                                inline_insert = true,
                                opts = {
                                    virt_text = { { icon_text, icon_hl } },
                                    virt_text_pos = 'inline',
                                },
                            }
                            add_adj(entry, ls, ls, width.display_width(icon_text), icon_text, icon_hl)
                        end
                    end
                end
            end
            return
        end

        if ntype == 'emphasis_delimiter' and sr == er and not ts_active then
            add_conceal_mark(sr, sc, ec)
            return
        end

        for child in node:iter_children() do
            walk_inline(child)
        end
    end

    parser:for_each_tree(function(tree, ltree)
        if ltree:lang() ~= 'markdown_inline' then
            return
        end
        local md_depth = 0
        local parent = ltree:parent()
        while parent do
            if parent:lang() == 'markdown' then
                md_depth = md_depth + 1
                if md_depth > 1 then
                    return
                end
            end
            parent = parent:parent()
        end
        walk_inline(tree:root())
    end)

    local function visual_width(row, s_col, e_col)
        local line = get_line(row)
        local entry = lines_data[row]
        return width.visual_width(line, s_col, e_col, entry and entry.adjustments or nil)
    end

    local function segments(row, s_col, e_col)
        local line = get_line(row)
        local entry = lines_data[row]
        return M.build_segments(line, s_col, e_col, entry)
    end

    return {
        marks = marks,
        lines = lines_data,
        visual_width = visual_width,
        segments = segments,
    }
end

return M
