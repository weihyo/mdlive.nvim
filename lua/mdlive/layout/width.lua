-- Pure display-width, truncation, alignment, and inline conceal adjustment helpers.
local M = {}

---@param text string
---@param col? integer
---@return integer
function M.display_width(text, col)
    if text == '' then
        return 0
    end
    if col then
        return vim.fn.strdisplaywidth(text, col)
    end
    return vim.fn.strdisplaywidth(text)
end

---@param text string
---@param max_width integer
---@param suffix? string
---@return string
function M.truncate(text, max_width, suffix)
    if max_width <= 0 then
        return ''
    end
    if M.display_width(text) <= max_width then
        return text
    end
    suffix = suffix or ''
    local suffix_width = M.display_width(suffix)
    if suffix_width >= max_width then
        return M.truncate(suffix, max_width, '')
    end
    local limit = max_width - suffix_width
    local chars = vim.fn.strchars(text)
    -- Binary search character count so long UTF-8 strings truncate in O(log n).
    local lo, hi = 0, chars
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        local part = vim.fn.strcharpart(text, 0, mid)
        if M.display_width(part) <= limit then
            lo = mid
        else
            hi = mid - 1
        end
    end
    return vim.fn.strcharpart(text, 0, lo) .. suffix
end

---@class mdlive.WidthAdjustment
---@field start_col integer -- 0-based inclusive byte offset
---@field end_col integer   -- 0-based exclusive byte offset
---@field replace_width integer -- displayed width replacing [start_col, end_col)

---Compute displayed width of line slice [start_col, end_col) after applying non-overlapping
---conceal/inline-virt-text adjustments.
---@param line string
---@param start_col integer
---@param end_col integer
---@param adjustments? mdlive.WidthAdjustment[]
---@return integer
function M.visual_width(line, start_col, end_col, adjustments)
    local len = #line
    local s = math.max(0, math.min(start_col, len))
    local e = math.max(s, math.min(end_col, len))
    if s == e and (not adjustments or #adjustments == 0) then
        return 0
    end
    if not adjustments or #adjustments == 0 then
        return M.display_width(line:sub(s + 1, e))
    end

    -- Collect overlapping adjustments and sort by start_col.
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
        return M.display_width(line:sub(s + 1, e))
    end
    table.sort(active, function(a, b)
        if a.start_col ~= b.start_col then
            return a.start_col < b.start_col
        end
        return a.end_col < b.end_col
    end)

    local total = 0
    local cursor = s
    for _, adj in ipairs(active) do
        local a_s = math.max(s, adj.start_col)
        local a_e = math.min(e, adj.end_col)
        if a_s == a_e then
            -- Pure inline insertion (e.g. icon).
            if a_s > cursor then
                total = total + M.display_width(line:sub(cursor + 1, a_s))
                cursor = a_s
            end
            total = total + adj.replace_width
        elseif a_e > cursor then
            if a_s > cursor then
                total = total + M.display_width(line:sub(cursor + 1, a_s))
                cursor = a_s
            end
            total = total + adj.replace_width
            cursor = a_e
        end
    end
    if cursor < e then
        total = total + M.display_width(line:sub(cursor + 1, e))
    end
    return total
end

---@param content_width integer
---@param target_width integer
---@param align 'left'|'center'|'right'
---@return integer left_pad, integer right_pad
function M.pad_align(content_width, target_width, align)
    local extra = math.max(0, target_width - content_width)
    if align == 'right' then
        return extra, 0
    elseif align == 'center' then
        local left = math.floor(extra / 2)
        return left, extra - left
    end
    return 0, extra
end

---Wrap plain text to max_width display columns on word or character boundaries (CJK-aware).
---@param text string
---@param max_width integer
---@return string[]
function M.wrap_text(text, max_width)
    if max_width <= 0 then
        return { text }
    end
    local result = {}
    for _, raw in ipairs(vim.split(text, '\n', { plain = true })) do
        if M.display_width(raw) <= max_width then
            result[#result + 1] = raw
        else
            local remaining = raw
            while remaining ~= '' do
                if M.display_width(remaining) <= max_width then
                    result[#result + 1] = remaining
                    break
                end
                local chunk = M.truncate(remaining, max_width, '')
                if chunk == '' then
                    -- Single wide glyph exceeds max_width: consume 1 char to make progress.
                    chunk = vim.fn.strcharpart(remaining, 0, 1)
                else
                    -- Prefer breaking on the last ASCII space inside chunk when available.
                    local last_space = chunk:match('^.*() ')
                    if last_space and last_space > 1 then
                        local next_char = remaining:sub(#chunk + 1, #chunk + 1)
                        if next_char ~= '' and next_char ~= ' ' then
                            chunk = chunk:sub(1, last_space - 1)
                        end
                    end
                end
                result[#result + 1] = chunk:gsub('%s+$', '')
                remaining = remaining:sub(#chunk + 1):gsub('^%s+', '')
            end
        end
    end
    if #result == 0 then
        result[1] = ''
    end
    return result
end

return M
