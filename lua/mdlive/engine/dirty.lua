-- Dirty-range coalescing and expansion to enclosing Markdown block nodes.
local M = {}

---@alias mdlive.RowRange {[1]: integer, [2]: integer}

local atomic_blocks = {
    pipe_table = true,
    fenced_code_block = true,
    atx_heading = true,
    setext_heading = true,
    thematic_break = true,
    block_quote = true,
    list = true,
}

---Merge overlapping or adjacent inclusive 0-based row ranges.
---@param ranges mdlive.RowRange[]
---@return mdlive.RowRange[]
function M.coalesce(ranges)
    if #ranges <= 1 then
        return vim.deepcopy(ranges)
    end
    local sorted = {}
    for _, r in ipairs(ranges) do
        sorted[#sorted + 1] = { math.min(r[1], r[2]), math.max(r[1], r[2]) }
    end
    table.sort(sorted, function(a, b)
        if a[1] ~= b[1] then
            return a[1] < b[1]
        end
        return a[2] < b[2]
    end)
    local merged = { sorted[1] }
    for i = 2, #sorted do
        local curr = sorted[i]
        local prev = merged[#merged]
        if curr[1] <= prev[2] + 1 then
            if curr[2] > prev[2] then
                prev[2] = curr[2]
            end
        else
            merged[#merged + 1] = curr
        end
    end
    return merged
end

---Convert a TSNode range into an inclusive 0-based {start_row, end_row}.
---@param node TSNode
---@return integer start_row, integer end_row
function M.node_rows(node)
    local sr, _, er, ec = node:range()
    if er > sr and ec == 0 then
        er = er - 1
    end
    return sr, math.max(sr, er)
end

---@param node TSNode
---@param lo integer
---@param hi integer
---@return integer, integer
local function expand_node(node, lo, hi)
    local sr, er = M.node_rows(node)
    if er < lo or sr > hi then
        return lo, hi
    end
    local ntype = node:type()
    if atomic_blocks[ntype] then
        -- Include enclosing tables, fences, quotes, and lists atomically so partial edits
        -- never leave half-aligned marks behind.
        lo = math.min(lo, sr)
        hi = math.max(hi, er)
        return lo, hi
    end
    for child in node:iter_children() do
        lo, hi = expand_node(child, lo, hi)
    end
    return lo, hi
end

---Expand an inclusive 0-based row range to cover any overlapping block nodes cleanly.
---@param root TSNode
---@param start_row integer
---@param end_row integer
---@param line_count integer
---@return integer, integer
function M.expand_to_blocks(root, start_row, end_row, line_count)
    if line_count <= 0 then
        return 0, -1
    end
    local lo = math.max(0, math.min(start_row, line_count - 1))
    local hi = math.max(lo, math.min(end_row, line_count - 1))
    lo, hi = expand_node(root, lo, hi)
    return math.max(0, lo), math.min(line_count - 1, hi)
end

return M
