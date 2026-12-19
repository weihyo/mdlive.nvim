-- Pure anti-conceal hidden-row set and symmetric-diff computation.
local M = {}

---@class mdlive.HideGroup
---@field id string
---@field start_row integer
---@field end_row integer

---Compute the set of 0-based rows that should currently be anti-concealed.
---@param cursor_rows integer[]               -- primary + multicursor 0-based rows
---@param visual_range? {[1]: integer, [2]: integer} -- inclusive {start_row, end_row}
---@param above integer
---@param below integer
---@param groups? mdlive.HideGroup[]          -- optional block-level groups
---@return table<integer, true>
function M.compute_rows(cursor_rows, visual_range, above, below, groups)
    local hidden = {}
    if visual_range then
        local lo = math.min(visual_range[1], visual_range[2])
        local hi = math.max(visual_range[1], visual_range[2])
        for row = lo, hi do
            hidden[row] = true
        end
    end
    for _, row in ipairs(cursor_rows) do
        local lo = math.max(0, row - above)
        local hi = row + below
        for r = lo, hi do
            hidden[r] = true
        end
    end
    if groups then
        for _, group in ipairs(groups) do
            local overlaps = false
            for row in pairs(hidden) do
                if row >= group.start_row and row <= group.end_row then
                    overlaps = true
                    break
                end
            end
            if overlaps then
                for r = group.start_row, group.end_row do
                    hidden[r] = true
                end
            end
        end
    end
    return hidden
end

---Compute symmetric difference between previous and next hidden-row sets.
---Returns sorted row lists: rows newly hidden (extmarks removed) and rows newly revealed (extmarks applied).
---@param prev_rows table<integer, true>
---@param next_rows table<integer, true>
---@return integer[] to_hide, integer[] to_show
function M.symmetric_diff(prev_rows, next_rows)
    local to_hide, to_show = {}, {}
    for row in pairs(next_rows) do
        if not prev_rows[row] then
            to_hide[#to_hide + 1] = row
        end
    end
    for row in pairs(prev_rows) do
        if not next_rows[row] then
            to_show[#to_show + 1] = row
        end
    end
    table.sort(to_hide)
    table.sort(to_show)
    return to_hide, to_show
end

return M
