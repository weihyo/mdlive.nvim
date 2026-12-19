-- Built-in optional Mermaid renderer registered through mdlive's public node-renderer protocol.
local Renderer = require('mdlive.mermaid.renderer')
local code_render = require('mdlive.render.code')
local native = require('mdlive.mermaid.native')

local M = {}

local engine = nil

---@param node TSNode
---@return boolean
local function is_top_level(node)
    local p = node:parent()
    while p do
        local t = p:type()
        if t == 'block_quote' or t == 'list_item' or t == 'fenced_code_block' then
            return false
        end
        p = p:parent()
    end
    return true
end

---@param ctx mdlive.RenderContext
---@return boolean
local function match_mermaid(ctx)
    if not is_top_level(ctx.node) then
        return false
    end
    local delimiters, info = code_render.parts(ctx.node, ctx.buf)
    if #delimiters ~= 2 then
        return false
    end
    local _, col = delimiters[1]:range()
    local _, last_col = delimiters[2]:range()
    if col ~= 0 or last_col ~= 0 then
        return false
    end
    local lang = info:match('^%S+')
    return lang ~= nil and lang:lower() == 'mermaid'
end

---@param cfg table
---@param registry table
function M.setup(cfg, registry)
    if engine then
        engine:dispose()
    end
    engine = Renderer.new(cfg)
    registry.register({
        name = 'mdlive.mermaid',
        node_types = { 'fenced_code_block' },
        priority = 100,
        builtin = true,
        match = match_mermaid,
        render = function(ctx)
            if not engine then
                return nil, true
            end
            local delimiters = code_render.parts(ctx.node, ctx.buf)
            local first = delimiters[1]:range()
            local last = delimiters[2]:range()
            local body = vim.api.nvim_buf_get_lines(ctx.buf, first + 1, last, false)
            local source = table.concat(body, '\n')
            if vim.trim(source) == '' then
                return nil, true
            end
            return engine:render_fence(ctx, first, last, source)
        end,
    })
end

function M.dispose()
    if engine then
        engine:dispose()
        engine = nil
    end
end

---@return string
function M.install()
    return native.install()
end

---@param buf? integer
---@return { diagrams: table[], installed: boolean, path?: string }
function M.info(buf)
    buf = buf or vim.api.nvim_get_current_buf()
    local installed, path = native.is_installed()
    local result = engine and engine:info(buf) or { diagrams = {} }
    result.installed = installed
    result.path = path
    return result
end

---@param info table
---@return string
function M.format_info(info)
    local lines = {}
    if not info.installed then
        lines[#lines + 1] = 'Mermaid (Meruni): not installed (run :MdLive mermaid install)'
    end
    if not info.diagrams or #info.diagrams == 0 then
        if #lines == 0 then
            lines[#lines + 1] = 'Mermaid (Meruni): ready (no diagrams parsed in buffer)'
        end
    else
        for _, d in ipairs(info.diagrams) do
            local line = ('Mermaid line %d: %s'):format(d.row, d.status)
            if d.width then
                line = ('%s (%d/%d cols)'):format(line, d.width, d.available_width)
            end
            if d.message then
                line = line .. ' - ' .. d.message
            end
            lines[#lines + 1] = line
        end
    end
    return table.concat(lines, '\n')
end

return M
