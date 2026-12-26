-- Floating inspector (:MdLive inspect):
--   - On a pipe_table row: opens a Codex-style Key/Value record card for the row under cursor.
--   - On an inline_link or image: opens a compact float showing the full link label and destination.
local table_layout = require('mdlive.layout.table')
local table_render = require('mdlive.render.table')
local width = require('mdlive.layout.width')

local M = {}

local ns = vim.api.nvim_create_namespace('mdlive.inspect')
local active_win = nil

local function close_active()
    if active_win and vim.api.nvim_win_is_valid(active_win) then
        pcall(vim.api.nvim_win_close, active_win, true)
    end
    active_win = nil
end

---@param title string
---@param record_lines mdlive.RecordLine[]
---@return integer win
local function open_float(title, record_lines)
    close_active()
    local text_lines = {}
    local max_w = width.display_width(title) + 4
    for i, item in ipairs(record_lines) do
        text_lines[i] = item.text
        max_w = math.max(max_w, width.display_width(item.text) + 1)
    end
    local max_cols = math.max(24, math.min(vim.o.columns - 6, 84))
    local win_w = math.min(max_cols, max_w)
    local win_h = math.min(math.max(1, #text_lines), math.max(4, math.floor(vim.o.lines * 0.6)))

    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = 'wipe'
    vim.bo[buf].buftype = 'nofile'
    vim.bo[buf].swapfile = false
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, text_lines)
    for idx, item in ipairs(record_lines) do
        for _, hl in ipairs(item.highlights) do
            vim.api.nvim_buf_set_extmark(buf, ns, idx - 1, hl.col, {
                end_row = idx - 1,
                end_col = hl.end_col,
                hl_group = hl.hl_group,
                strict = false,
            })
        end
    end
    vim.bo[buf].modifiable = false

    local win = vim.api.nvim_open_win(buf, false, {
        relative = 'cursor',
        row = 1,
        col = 0,
        width = win_w,
        height = win_h,
        style = 'minimal',
        border = 'rounded',
        title = ' ' .. title .. ' ',
        title_pos = 'left',
        focusable = true,
        zindex = 50,
    })
    vim.wo[win].wrap = false
    active_win = win

    local parent_buf = vim.api.nvim_get_current_buf()
    vim.keymap.set('n', 'q', close_active, { buf = buf, silent = true })
    vim.keymap.set('n', '<Esc>', close_active, { buf = buf, silent = true })
    vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'BufLeave', 'InsertEnter' }, {
        buffer = parent_buf,
        once = true,
        callback = function()
            if vim.api.nvim_get_current_win() ~= win then
                close_active()
            end
        end,
    })
    return win
end

---@param buf integer
---@param row integer
---@param col integer
---@return mdlive.InlineLinkInfo?
local function find_link_at(buf, row, col)
    local ok, parser = pcall(vim.treesitter.get_parser, buf, 'markdown')
    if not ok or not parser then
        return nil
    end
    parser:parse({ row, row + 1 })
    local found = nil
    parser:for_each_tree(function(tree, ltree)
        if found or ltree:lang() ~= 'markdown_inline' then
            return
        end
        local function walk(node)
            if found then
                return
            end
            local sr, sc, er, ec = node:range()
            if sr > row or er < row then
                return
            end
            local t = node:type()
            if (t == 'inline_link' or t == 'image') and sr == er and col >= sc and col < ec then
                local label_node, dest_node = nil, nil
                for child in node:iter_children() do
                    if child:type() == 'link_text' or child:type() == 'image_description' then
                        label_node = child
                    elseif child:type() == 'link_destination' then
                        dest_node = child
                    end
                end
                found = {
                    row = sr,
                    col = sc,
                    end_col = ec,
                    text = label_node and vim.treesitter.get_node_text(label_node, buf) or '',
                    destination = dest_node and vim.treesitter.get_node_text(dest_node, buf) or '',
                    is_image = t == 'image',
                }
                return
            end
            if (t == 'uri_autolink' or t == 'email_autolink') and sr == er and col >= sc and col < ec then
                local raw = vim.treesitter.get_node_text(node, buf)
                if #raw >= 3 and raw:sub(1, 1) == '<' and raw:sub(-1) == '>' then
                    local inner = raw:sub(2, -2)
                    found = {
                        row = sr,
                        col = sc,
                        end_col = ec,
                        text = inner,
                        destination = t == 'email_autolink' and ('mailto:' .. inner) or inner,
                        is_image = false,
                    }
                end
                return
            end
            for child in node:iter_children() do
                walk(child)
            end
        end
        walk(tree:root())
    end)
    return found
end

---@param buf integer
---@param row integer
---@return TSNode?
local function find_table_at(buf, row)
    local ok, parser = pcall(vim.treesitter.get_parser, buf, 'markdown')
    if not ok or not parser then
        return nil
    end
    local trees = parser:parse({ row, row + 1 })
    local root = trees and trees[1] and trees[1]:root()
    if not root then
        return nil
    end
    local node = root:named_descendant_for_range(row, 0, row, 0)
    while node do
        if node:type() == 'pipe_table' then
            return node
        end
        node = node:parent()
    end
    return nil
end

---@param _config? mdlive.Config
---@return integer?
function M.open(_config)
    local buf = vim.api.nvim_get_current_buf()
    local cursor = vim.api.nvim_win_get_cursor(0)
    local row, col = cursor[1] - 1, cursor[2]
    local max_w = math.max(24, math.min(vim.o.columns - 8, 80))

    -- 1. Link under cursor takes precedence (works both in prose and inside a table cell).
    local link = find_link_at(buf, row, col)
    if link and link.destination ~= '' then
        local title = link.is_image and 'Image' or 'Link'
        local card = table_layout.format_record_card(
            { 'Text', 'Target' },
            { link.text:match('%S') and link.text or '(empty)', link.destination },
            max_w
        )
        return open_float(title, card)
    end

    -- 2. Pipe table row under cursor -> Codex-style Key/Value record card.
    local table_node = find_table_at(buf, row)
    if table_node then
        local model = table_render.extract_model(table_node, buf, function(r, s, e)
            local line = vim.api.nvim_buf_get_lines(buf, r, r + 1, false)[1] or ''
            return width.display_width(line:sub(s + 1, e))
        end)
        if model then
            local target_row = nil
            local row_label = 'Table Row'
            for idx, r in ipairs(model.rows) do
                if r.row == row then
                    target_row = r
                    row_label = ('Table Row %d / %d'):format(idx, #model.rows)
                    break
                end
            end
            if not target_row then
                target_row = model.header
                row_label = 'Table Header'
            end
            local headers, values = {}, {}
            for i, cell in ipairs(model.header.cells) do
                headers[i] = cell.text
            end
            for i, cell in ipairs(target_row.cells) do
                values[i] = cell.text
            end
            local card = table_layout.format_record_card(headers, values, max_w)
            return open_float(row_label, card)
        end
    end

    vim.notify('mdlive: cursor is not on a Markdown table row or link', vim.log.levels.INFO)
    return nil
end

function M.close()
    close_active()
end

return M
