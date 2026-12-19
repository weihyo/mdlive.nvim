---@class mdlive.RendererSpec
---@field name string
---@field node_types string[]
---@field priority? integer
---@field builtin? boolean
---@field match? fun(ctx: mdlive.RenderContext): boolean
---@field render fun(ctx: mdlive.RenderContext): mdlive.MarkSpec[]?, boolean?

local M = {}

---@type table<string, { spec: mdlive.RendererSpec, order: integer }>
local entries = {}
---@type table<string, mdlive.RendererSpec[]>
local by_type = {}
local next_order = 0

local function rebuild()
    by_type = {}
    local ordered = {}
    for _, item in pairs(entries) do
        ordered[#ordered + 1] = item
    end
    table.sort(ordered, function(a, b)
        local pa = a.spec.priority or 50
        local pb = b.spec.priority or 50
        if pa ~= pb then
            return pa > pb
        end
        return a.order < b.order
    end)
    for _, item in ipairs(ordered) do
        for _, node_type in ipairs(item.spec.node_types) do
            local list = by_type[node_type]
            if not list then
                list = {}
                by_type[node_type] = list
            end
            list[#list + 1] = item.spec
        end
    end
end

---@param spec mdlive.RendererSpec
function M.register(spec)
    assert(type(spec) == 'table', 'mdlive.register: spec must be a table')
    assert(type(spec.name) == 'string' and spec.name ~= '', 'mdlive.register: spec.name must be a non-empty string')
    assert(type(spec.node_types) == 'table' and #spec.node_types > 0, 'mdlive.register: spec.node_types required')
    assert(type(spec.render) == 'function', 'mdlive.register: spec.render must be a function')
    local existing = entries[spec.name]
    local order = existing and existing.order or (next_order + 1)
    if not existing then
        next_order = order
    end
    entries[spec.name] = { spec = spec, order = order }
    rebuild()
end

---@param name string
---@return boolean
function M.unregister(name)
    if not entries[name] then
        return false
    end
    entries[name] = nil
    rebuild()
    return true
end

---@param node_type string
---@return mdlive.RendererSpec[]
function M.for_node_type(node_type)
    return by_type[node_type] or {}
end

---@return string[]
function M.names()
    local result = vim.tbl_keys(entries)
    table.sort(result)
    return result
end

function M.clear_builtins()
    for name, item in pairs(entries) do
        if item.spec.builtin then
            entries[name] = nil
        end
    end
    rebuild()
end

return M
