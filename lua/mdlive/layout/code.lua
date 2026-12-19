-- Pure Lua fenced code block layout engine:
--   - 'box': subtle Unicode frame ('┌─ lua ─┐' / '│' / '└────┘'), degenerating to top/bottom rules on narrow splits
--   - 'minimal': Codex-inspired frameless top/bottom subtle rules with quiet language label
--   - 'block': subtle background fill + quiet top language label
local width = require('mdlive.layout.width')

local M = {}

---@class mdlive.CodePlanInput
---@field lines string[]          -- all lines from opening fence to closing fence inclusive
---@field first_row integer       -- 0-based opening fence row
---@field col integer             -- 0-based byte col of opening fence delimiter
---@field last_col integer        -- 0-based byte col of closing fence delimiter
---@field info string             -- fence info string (e.g. 'lua' or 'lua title=foo')
---@field icon? string            -- optional language icon
---@field icon_hl? string
---@field available_width integer
---@field style 'box'|'minimal'|'block'
---@field border_hl string
---@field label_hl string
---@field block_hl string

---@param label string
---@param size integer
---@param left string
---@param right string
---@param icon? string
---@param icon_hl? string
---@param border_hl string
---@param label_hl string
---@return {[1]: string, [2]: string}[]
local function build_title(label, size, left, right, icon, icon_hl, border_hl, label_hl)
    local text = width.truncate(label, size, '')
    local chunks = {}
    if left ~= '' then
        chunks[#chunks + 1] = { left, border_hl }
    end
    if text ~= '' then
        local icon_prefix = icon and ('─ ' .. icon) or nil
        if icon_prefix and text:sub(1, #icon_prefix) == icon_prefix then
            chunks[#chunks + 1] = { '─ ', border_hl }
            chunks[#chunks + 1] = { icon, icon_hl or label_hl }
            chunks[#chunks + 1] = { text:sub(#icon_prefix + 1), label_hl }
        elseif text:sub(1, #'─ ') == '─ ' then
            chunks[#chunks + 1] = { '─ ', border_hl }
            chunks[#chunks + 1] = { text:sub(#'─ ' + 1), label_hl }
        else
            chunks[#chunks + 1] = { text, label_hl }
        end
    end
    local fill = math.max(0, size - width.display_width(text))
    local tail = string.rep('─', fill) .. right
    if tail ~= '' then
        chunks[#chunks + 1] = { tail, border_hl }
    end
    return chunks
end

---Compute declarative MarkSpec list for a closed fenced code block.
---@param input mdlive.CodePlanInput
---@return mdlive.MarkSpec[]?
function M.plan(input)
    local lines = input.lines
    if #lines < 2 then
        return nil
    end
    local col = input.col
    local prefix = lines[1]:sub(1, col)
    if input.last_col ~= col or lines[#lines]:sub(1, col) ~= prefix then
        return nil
    end
    local indent = width.display_width(prefix)
    local first = input.first_row
    local last = first + #lines - 1
    local border_hl = input.border_hl
    local label_hl = input.label_hl
    local label = input.info ~= '' and ('─ ' .. (input.icon and (input.icon .. ' ') or '') .. input.info .. ' ') or ''

    local marks = {}
    local function add(row, c, virt, end_c, extra)
        local opts = {
            virt_text = type(virt) == 'table' and virt or { { virt, border_hl } },
            virt_text_pos = 'inline',
            end_col = end_c,
            conceal = end_c and '' or nil,
        }
        if extra then
            opts = vim.tbl_extend('force', opts, extra)
        end
        marks[#marks + 1] = {
            row = row,
            col = c,
            end_row = end_c and row or nil,
            end_col = end_c,
            conceal = true,
            opts = opts,
        }
    end

    if input.style == 'block' then
        local span = math.max(2, input.available_width - indent)
        local tag = input.info ~= '' and ((input.icon and (input.icon .. ' ') or '') .. input.info) or ''
        local top_chunks = {}
        if tag ~= '' then
            top_chunks[#top_chunks + 1] = { width.truncate(tag, span, ''), label_hl }
        else
            top_chunks[#top_chunks + 1] = { string.rep('─', math.min(span, 3)), border_hl }
        end
        add(first, col, top_chunks, #lines[1])
        for i = 2, #lines - 1 do
            local row = first + i - 1
            marks[#marks + 1] = {
                row = row,
                col = math.min(col, #lines[i]),
                end_row = row + 1,
                end_col = 0,
                conceal = false,
                opts = {
                    hl_group = input.block_hl,
                    hl_eol = true,
                    priority = 90,
                },
            }
        end
        add(last, col, { { string.rep('─', math.min(span, 3)), border_hl } }, #lines[#lines])
        return marks
    end

    -- Measure body lines and validate container prefix consistency.
    local inner_width = math.max(0, width.display_width(label) - 2)
    local body = {}
    for index = 2, #lines - 1 do
        local line = lines[index]
        local offset = math.min(col, #line)
        if line:find('%S') and line:sub(1, offset) ~= prefix then
            return nil
        end
        local padding = math.max(0, indent - width.display_width(line:sub(1, offset)))
        local size = width.display_width(line:sub(offset + 1), indent + 2)
        body[#body + 1] = {
            row = first + index - 1,
            col = offset,
            length = #line,
            width = size,
            padding = padding,
        }
        inner_width = math.max(inner_width, size)
    end

    if input.style == 'minimal' or (indent + inner_width + 4 > input.available_width) then
        local size = input.available_width - indent - 1
        if size < 2 then
            return nil
        end
        local rule_size = input.style == 'minimal'
                and math.min(size, math.max(inner_width + 2, width.display_width(label) + 2, 16))
            or size
        add(
            first,
            col,
            build_title(label, rule_size, '', '', input.icon, input.icon_hl, border_hl, label_hl),
            #lines[1]
        )
        add(last, col, string.rep('─', rule_size), #lines[#lines])
        return marks
    end

    -- Full Unicode box style.
    add(
        first,
        col,
        build_title(label, inner_width + 2, '┌', '┐', input.icon, input.icon_hl, border_hl, label_hl),
        #lines[1]
    )
    for _, item in ipairs(body) do
        local left = string.rep(' ', item.padding) .. '│ '
        local right = string.rep(' ', inner_width - item.width + 1) .. '│'
        if item.col == item.length then
            add(item.row, item.col, left .. right)
        else
            add(item.row, item.col, left)
            add(item.row, item.length, right)
        end
    end
    add(last, col, '└' .. string.rep('─', inner_width + 2) .. '┘', #lines[#lines])
    return marks
end

return M
