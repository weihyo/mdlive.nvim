-- Pure helpers for Markdown container prefixes (blockquotes and list indentation).
local width = require('mdlive.layout.width')

local M = {}

---@class mdlive.ContainerIndent
---@field prefix string       -- literal prefix slice on this line
---@field col integer         -- 0-based byte offset where content begins
---@field width integer       -- displayed width of prefix
---@field quote_depth integer -- number of enclosing '>' markers

---Parse the leading Markdown container prefix (spaces/tabs + '>' quote markers) up to max_col.
---@param line string
---@param max_col? integer
---@return mdlive.ContainerIndent
function M.parse_prefix(line, max_col)
    local limit = max_col and math.min(max_col, #line) or #line
    local slice = line:sub(1, limit)
    local quote_depth = 0
    for _ in slice:gmatch('>') do
        quote_depth = quote_depth + 1
    end
    return {
        prefix = slice,
        col = #slice,
        width = width.display_width(slice),
        quote_depth = quote_depth,
    }
end

---Render a visual prefix matching a container prefix (turning '>' into vertical quote bars).
---@param prefix string
---@param bar string
---@param quote_hl string
---@return {[1]: string, [2]?: string}[]
function M.virtual_prefix(prefix, bar, quote_hl)
    if prefix == '' then
        return {}
    end
    local chunks = {}
    local idx = 1
    while idx <= #prefix do
        local gt = prefix:find('>', idx, true)
        if not gt then
            local tail = prefix:sub(idx)
            if tail ~= '' then
                chunks[#chunks + 1] = { tail }
            end
            break
        end
        if gt > idx then
            chunks[#chunks + 1] = { prefix:sub(idx, gt - 1) }
        end
        chunks[#chunks + 1] = { bar, quote_hl }
        idx = gt + 1
    end
    return chunks
end

---Strip container continuation prefixes and fence indentation from code lines for copying.
---@param lines string[]
---@param first_row integer
---@param offsets table<integer, integer> -- 0-based row -> byte offset of block_continuation
---@param fence_leading integer           -- leading space count on opening fence delimiter
---@return string[]
function M.strip_code_lines(lines, first_row, offsets, fence_leading)
    local out = {}
    for index, line in ipairs(lines) do
        local offset = offsets[first_row + index] or 0
        local stripped = line:sub(offset + 1)
        local leading = #(stripped:match('^ *') or '')
        out[index] = stripped:sub(math.min(fence_leading, leading) + 1)
    end
    return out
end

return M
