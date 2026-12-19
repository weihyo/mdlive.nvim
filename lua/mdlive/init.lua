local config_mod = require('mdlive.config')
local highlights = require('mdlive.highlights')
local manager = require('mdlive.engine.manager')
local registry = require('mdlive.engine.registry')

local M = {
    _configured = false,
}

---@type mdlive.Config
local active_config = config_mod.resolve()

local function register_builtins(cfg)
    registry.clear_builtins()
    if cfg.heading.enabled then
        require('mdlive.render.heading').register(registry)
    end
    if cfg.list.enabled then
        require('mdlive.render.list').register(registry)
    end
    if cfg.quote.enabled then
        require('mdlive.render.quote').register(registry)
    end
    if cfg.rule.enabled then
        require('mdlive.render.rule').register(registry)
    end
    if cfg.code.enabled then
        require('mdlive.render.code').register(registry)
    end
    if cfg.table.enabled then
        require('mdlive.render.table').register(registry)
    end
    if cfg.mermaid.enabled ~= false then
        require('mdlive.mermaid').setup(cfg.mermaid, registry)
    else
        require('mdlive.mermaid').dispose()
    end
end

---@param opts? table
function M.setup(opts)
    active_config = config_mod.resolve(opts)
    M._configured = true
    highlights.setup()
    register_builtins(active_config)
    manager.setup(active_config)
end

---@return mdlive.Config
function M.config()
    return active_config
end

---@param buf integer
---@param win? integer
function M._attach(buf, win)
    manager.attach(buf, win)
end

---@param target? integer|'all'
function M.toggle(target)
    if not M._configured then
        M.setup()
    end
    manager.set_enabled(target, nil)
end

---@param target? integer|'all'
function M.enable(target)
    if not M._configured then
        M.setup()
    end
    manager.set_enabled(target, true)
end

---@param target? integer|'all'
function M.disable(target)
    if not M._configured then
        M.setup()
    end
    manager.set_enabled(target, false)
end

---@param spec mdlive.RendererSpec
function M.register(spec)
    registry.register(spec)
    if M._configured then
        manager.invalidate_all()
    end
end

---@param name string
---@return boolean
function M.unregister(name)
    local removed = registry.unregister(name)
    if removed and M._configured then
        manager.invalidate_all()
    end
    return removed
end

function M.inspect()
    require('mdlive.render.inspect').open(active_config)
end

function M.copy_code()
    require('mdlive.render.code').copy_under_cursor()
end

---@param buf? integer
---@return table
function M.status(buf)
    buf = buf or vim.api.nvim_get_current_buf()
    local st = manager.status(buf)
    st.mermaid = require('mdlive.mermaid').info(buf)
    return st
end

---@param st table
---@return string
function M.format_status(st)
    local lines = {}
    if not st.attached then
        lines[#lines + 1] = ('mdlive: not attached (%s)'):format(st.reason or 'unknown')
    else
        lines[#lines + 1] = ('mdlive: %s | width=%d | rendered_rows=%d'):format(
            st.enabled and 'enabled' or 'disabled',
            st.available_width or 0,
            st.rendered_rows or 0
        )
    end
    if st.mermaid and st.mermaid.diagrams and #st.mermaid.diagrams > 0 then
        lines[#lines + 1] = require('mdlive.mermaid').format_info(st.mermaid)
    end
    return table.concat(lines, '\n')
end

M.mermaid = {
    install = function()
        return require('mdlive.mermaid').install()
    end,
    info = function(buf)
        return require('mdlive.mermaid').info(buf)
    end,
    format_info = function(info)
        return require('mdlive.mermaid').format_info(info)
    end,
}

return M
