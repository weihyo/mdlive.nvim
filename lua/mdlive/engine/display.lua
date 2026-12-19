-- Row-indexed persistent extmark manager with O(1) cursor anti-conceal symmetric diff.
local hidden_mod = require('mdlive.layout.hidden')

local Display = {}
Display.__index = Display

Display.ns = vim.api.nvim_create_namespace('mdlive.nvim')

---@class mdlive.MarkSpec
---@field row integer
---@field col integer
---@field end_row? integer
---@field end_col? integer
---@field opts table
---@field conceal? boolean
---@field group? mdlive.HideGroup
---@field modes? string[]

---@class mdlive.MarkEntry
---@field spec mdlive.MarkSpec
---@field id? integer

---@param buf integer
---@param render_modes? string[]
---@return table
function Display.new(buf, render_modes)
    return setmetatable({
        buf = buf,
        rows = {},
        groups = {},
        hidden = {},
        mode = 'n',
        render_modes = render_modes,
        rendered_ranges = {},
    }, Display)
end

---@param render_modes? string[]
function Display:set_render_modes(render_modes)
    self.render_modes = render_modes
end

---@param mode string
---@param allowed? string[]
---@return boolean
local function mode_allowed(mode, allowed)
    if not allowed then
        return true
    end
    for _, item in ipairs(allowed) do
        if item == mode then
            return true
        end
    end
    return false
end

---@param entry mdlive.MarkEntry
---@param is_hidden boolean
---@param mode string
---@param render_modes? string[]
---@return boolean
local function should_show(entry, is_hidden, mode, render_modes)
    if entry.spec.modes then
        if not mode_allowed(mode, entry.spec.modes) then
            return false
        end
    elseif entry.spec.conceal ~= false and render_modes then
        if not mode_allowed(mode, render_modes) then
            return false
        end
    end
    if is_hidden and entry.spec.conceal ~= false then
        return false
    end
    return true
end

---@param entry mdlive.MarkEntry
function Display:_show_entry(entry)
    if entry.id then
        return
    end
    local spec = entry.spec
    local opts = vim.tbl_extend('force', {}, spec.opts)
    opts.strict = false
    if spec.end_row ~= nil and opts.end_row == nil then
        opts.end_row = spec.end_row
    end
    if spec.end_col ~= nil and opts.end_col == nil then
        opts.end_col = spec.end_col
    end
    local ok, id = pcall(vim.api.nvim_buf_set_extmark, self.buf, Display.ns, spec.row, spec.col, opts)
    if ok then
        entry.id = id
    end
end

---@param entry mdlive.MarkEntry
function Display:_hide_entry(entry)
    if not entry.id then
        return
    end
    pcall(vim.api.nvim_buf_del_extmark, self.buf, Display.ns, entry.id)
    entry.id = nil
end

---@param row integer
---@param is_hidden boolean
---@param mode string
function Display:_sync_row(row, is_hidden, mode)
    local list = self.rows[row]
    if not list then
        return
    end
    for _, entry in ipairs(list) do
        if should_show(entry, is_hidden, mode, self.render_modes) then
            self:_show_entry(entry)
        else
            self:_hide_entry(entry)
        end
    end
end

---Keep cached row indices synchronized when buffer lines are inserted or deleted outside
---re-rendered blocks. Neovim shifts extmarks automatically; we shift our lookup keys to match.
---@param first integer    -- 0-based start row of edit
---@param old_last integer -- 0-based exclusive old end row
---@param new_last integer -- 0-based exclusive new end row
function Display:shift_lines(first, old_last, new_last)
    local delta = new_last - old_last
    if delta == 0 then
        return
    end
    local shifted_rows = {}
    for row, list in pairs(self.rows) do
        if row < first then
            shifted_rows[row] = list
        elseif row >= old_last then
            local target = row + delta
            if target >= 0 then
                for _, entry in ipairs(list) do
                    entry.spec.row = target
                    if entry.spec.end_row then
                        entry.spec.end_row = math.max(target, entry.spec.end_row + delta)
                    end
                    if entry.spec.group then
                        entry.spec.group = {
                            id = entry.spec.group.id,
                            start_row = math.max(0, entry.spec.group.start_row + delta),
                            end_row = math.max(0, entry.spec.group.end_row + delta),
                        }
                    end
                end
                shifted_rows[target] = list
            else
                for _, entry in ipairs(list) do
                    self:_hide_entry(entry)
                end
            end
        else
            -- Deleted/replaced rows: remove extmarks immediately; dirty pass will rebuild.
            for _, entry in ipairs(list) do
                self:_hide_entry(entry)
            end
        end
    end
    self.rows = shifted_rows

    local shifted_groups = {}
    for id, group in pairs(self.groups) do
        if group.end_row < first then
            shifted_groups[id] = group
        elseif group.start_row >= old_last then
            shifted_groups[id] = {
                id = id,
                start_row = math.max(0, group.start_row + delta),
                end_row = math.max(0, group.end_row + delta),
            }
        end
    end
    self.groups = shifted_groups

    local shifted_hidden = {}
    for row in pairs(self.hidden) do
        if row < first then
            shifted_hidden[row] = true
        elseif row >= old_last and row + delta >= 0 then
            shifted_hidden[row + delta] = true
        end
    end
    self.hidden = shifted_hidden
end

---@return mdlive.HideGroup[]
function Display:get_groups()
    local list = {}
    for _, group in pairs(self.groups) do
        list[#list + 1] = group
    end
    return list
end

---Replace all marks within inclusive [start_row, end_row], leaving untouched rows intact.
---@param start_row integer
---@param end_row integer
---@param marks mdlive.MarkSpec[]
---@param next_hidden table<integer, true>
---@param mode string
function Display:replace_range(start_row, end_row, marks, next_hidden, mode)
    -- Clear old marks strictly within [start_row, end_row].
    for row = start_row, end_row do
        local old_list = self.rows[row]
        if old_list then
            for _, entry in ipairs(old_list) do
                self:_hide_entry(entry)
            end
            self.rows[row] = nil
        end
    end
    -- Remove groups overlapping replaced range.
    for id, group in pairs(self.groups) do
        if group.end_row >= start_row and group.start_row <= end_row then
            self.groups[id] = nil
        end
    end

    -- Index new marks by row.
    for _, spec in ipairs(marks) do
        if spec.row >= start_row and spec.row <= end_row then
            local list = self.rows[spec.row]
            if not list then
                list = {}
                self.rows[spec.row] = list
            end
            local entry = { spec = spec, id = nil }
            list[#list + 1] = entry
            if spec.group then
                self.groups[spec.group.id] = spec.group
            end
        end
    end

    -- Re-apply visible marks in replaced range.
    for row = start_row, end_row do
        self:_sync_row(row, next_hidden[row] == true, mode)
    end

    -- Sync any anti-conceal changes outside the replaced range.
    self:update_hidden(next_hidden, mode)
end

---O(1) incremental anti-conceal update on cursor/mode movement.
---@param next_hidden table<integer, true>
---@param mode string
function Display:update_hidden(next_hidden, mode)
    if mode ~= self.mode then
        self.mode = mode
        self.hidden = next_hidden
        for row in pairs(self.rows) do
            self:_sync_row(row, next_hidden[row] == true, mode)
        end
        return
    end
    local to_hide, to_show = hidden_mod.symmetric_diff(self.hidden, next_hidden)
    self.hidden = next_hidden
    for _, row in ipairs(to_hide) do
        self:_sync_row(row, true, mode)
    end
    for _, row in ipairs(to_show) do
        self:_sync_row(row, false, mode)
    end
end

function Display:clear()
    if vim.api.nvim_buf_is_valid(self.buf) then
        vim.api.nvim_buf_clear_namespace(self.buf, Display.ns, 0, -1)
    end
    self.rows = {}
    self.groups = {}
    self.hidden = {}
end

return Display
