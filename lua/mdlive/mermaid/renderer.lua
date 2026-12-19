-- Meruni diagram rendering engine with shared Diagram LRU cache, explicit native handle
-- cleanup, and direct incremental refresh into mdlive's manager.
local native = require('mdlive.mermaid.native')
local width_mod = require('mdlive.layout.width')

local Renderer = {}
Renderer.__index = Renderer

local default_highlights = {
    border = 'MdLiveMermaidBorder',
    text = 'MdLiveMermaidText',
    edge = 'MdLiveMermaidEdge',
    edgeLabel = 'MdLiveMermaidEdgeLabel',
    title = 'MdLiveMermaidTitle',
    none = 'MdLiveMermaidNone',
}

local augroup = vim.api.nvim_create_augroup('MdLiveMermaid', { clear = true })

---@param err table
---@return table
local function failure_result(err)
    if err.code == 'no_fit' then
        return {
            status = 'too_wide',
            message = ('Mermaid diagram does not fit in %d columns'):format(err.columns or 0),
        }
    end
    local msg = ('%s: %s'):format(tostring(err.code), tostring(err.message))
    if err.expected then
        msg = msg .. ' (expected ' .. tostring(err.expected) .. ')'
    elseif err.resource then
        msg = ('%s (%s: %d)'):format(msg, tostring(err.resource), err.maximum or 0)
    end
    return { status = 'error', message = msg }
end

---@param source string
---@param columns integer
---@param diagram? any
---@param opts table
---@return table result, any diagram
local function render_meruni(source, columns, diagram, opts)
    diagram = diagram or native.load().parse(source)
    if diagram.error then
        return failure_result(diagram.error), nil
    end
    local frame = diagram:render({ columns = columns })
    if frame.error then
        return failure_result(frame.error), diagram
    end
    local warnings = nil
    if #frame.diagnostics > 0 then
        warnings = {}
        for i, diag in ipairs(frame.diagnostics) do
            warnings[i] = diag.message
        end
        if not opts.allow_warnings then
            return { status = 'error', message = 'Mermaid warnings: ' .. table.concat(warnings, '; ') }, diagram
        end
    end
    local hls = opts.highlights
    local virt_lines, max_w = {}, 0
    for i, line in ipairs(frame.lines) do
        local row = {}
        for j, span in ipairs(line.spans) do
            row[j] = { line.text:sub(span[1] + 1, span[2]), hls[span[3]] or hls.text }
        end
        virt_lines[i] = row
        max_w = math.max(max_w, width_mod.display_width(line.text))
    end
    return {
        status = 'ready',
        virt_lines = virt_lines,
        width = max_w,
        ambiwidth = vim.o.ambiwidth,
        warnings = warnings,
    },
        diagram
end

---@param result table
---@return integer
local function measure_result_width(result)
    if result.ambiwidth ~= vim.o.ambiwidth then
        local max_w = 0
        for _, row in ipairs(result.virt_lines) do
            local parts = {}
            for i, chunk in ipairs(row) do
                parts[i] = chunk[1]
            end
            max_w = math.max(max_w, width_mod.display_width(table.concat(parts)))
        end
        result.width = max_w
        result.ambiwidth = vim.o.ambiwidth
    end
    return result.width
end

---@param cfg table
---@return table
function Renderer.new(cfg)
    local hls = vim.tbl_extend('force', {}, default_highlights, cfg.highlights or {})
    local self = setmetatable({
        options = {
            enabled = cfg.enabled,
            cache_size = cfg.cache_size or 128,
            allow_warnings = cfg.allow_warnings == true,
            notice = cfg.notice ~= false,
            highlights = hls,
        },
        cache = {},
        clock = 0,
        buffers = {},
        in_flight = {},
        disposed = false,
    }, Renderer)

    self.leave_id = vim.api.nvim_create_autocmd('VimLeavePre', {
        group = augroup,
        callback = function()
            self:dispose()
        end,
    })
    return self
end

---@param source string
---@param columns integer
---@return table?
function Renderer:cached(source, columns)
    local entry = self.cache[source]
    if entry then
        self.clock = self.clock + 1
        entry.used = self.clock
        if not entry.diagram or entry.columns == columns then
            return entry.result
        end
    end
    return nil
end

---@param source string
---@param columns integer
---@return table
function Renderer:compute(source, columns)
    local hit = self:cached(source, columns)
    if hit then
        return hit
    end
    local entry = self.cache[source]
    local ok, result, diagram = pcall(render_meruni, source, columns, entry and entry.diagram, self.options)
    if not ok then
        result = { status = 'error', message = tostring(result) }
        diagram = entry and entry.diagram
    end
    if not entry then
        if vim.tbl_count(self.cache) >= self.options.cache_size then
            local oldest, age = nil, math.huge
            for key, item in pairs(self.cache) do
                if item.used < age then
                    oldest, age = key, item.used
                end
            end
            if oldest and self.cache[oldest].diagram then
                pcall(function()
                    self.cache[oldest].diagram:close()
                end)
            end
            if oldest then
                self.cache[oldest] = nil
            end
        end
        self.clock = self.clock + 1
        entry = { used = self.clock }
        self.cache[source] = entry
    end
    entry.diagram = diagram
    entry.columns = columns
    entry.result = result
    return result
end

---@param buf integer
---@param row integer
---@param columns integer
---@param result table
function Renderer:_record(buf, row, columns, result)
    local bstate = self.buffers[buf]
    if not bstate then
        bstate = { items = {} }
        self.buffers[buf] = bstate
        vim.api.nvim_create_autocmd('BufWipeout', {
            group = augroup,
            buffer = buf,
            once = true,
            callback = function()
                self.buffers[buf] = nil
            end,
        })
    end
    local diag = {
        row = row + 1,
        status = result.status,
        message = result.message,
        available_width = columns,
        warnings = result.warnings,
    }
    if result.status == 'ready' then
        local w = measure_result_width(result)
        diag.width = w
        if w > columns then
            diag.status = 'too_wide'
            diag.message = ('Mermaid diagram width (%d) exceeds available columns (%d)'):format(w, columns)
        end
    end
    bstate.items[row] = diag
end

---Render a single unindented top-level closed mermaid fence inside Pipeline Phase 2.
---Returns marks + fallthrough=true so the code block below remains framed and editable.
---@param ctx mdlive.RenderContext
---@param first_row integer
---@param last_row integer
---@param source string
---@return mdlive.MarkSpec[]?, boolean
function Renderer:render_fence(ctx, first_row, last_row, source)
    if self.disposed then
        return nil, true
    end
    local columns = math.max(1, ctx.available_width)
    local installed = native.is_installed()
    if not installed then
        if self.options.enabled == 'auto' then
            return nil, true
        end
        local missing = {
            status = 'error',
            message = 'Meruni module not installed (run :MdLive mermaid install)',
        }
        self:_record(ctx.buf, first_row, columns, missing)
        if self.options.notice then
            return {
                {
                    row = first_row,
                    col = 0,
                    conceal = true,
                    opts = {
                        virt_lines = { { { missing.message, 'MdLiveMermaidNotice' } } },
                        virt_lines_above = true,
                    },
                },
            },
                true
        end
        return nil, true
    end

    local result = self:cached(source, columns)
    if not result then
        -- Compute asynchronously on next event-loop turn so initial buffer open stays responsive,
        -- then invalidate only this fence range directly in mdlive's engine (no retry polling).
        local buf = ctx.buf
        local refresh = ctx.request_refresh
        local key = ('%d:%d:%d:%s'):format(buf, first_row, columns, source)
        self:_record(buf, first_row, columns, { status = 'queued' })
        if not self.in_flight[key] then
            self.in_flight[key] = true
            vim.schedule(function()
                self.in_flight[key] = nil
                if self.disposed or not vim.api.nvim_buf_is_valid(buf) then
                    return
                end
                local current_lines = vim.api.nvim_buf_get_lines(buf, first_row + 1, last_row, false)
                if table.concat(current_lines, '\n') ~= source then
                    return
                end
                local computed = self:compute(source, columns)
                self:_record(buf, first_row, columns, computed)
                refresh(first_row, last_row)
            end)
        end
        return nil, true
    end

    self:_record(ctx.buf, first_row, columns, result)

    if result.status == 'ready' then
        local w = measure_result_width(result)
        if w <= columns then
            return {
                {
                    row = first_row,
                    col = 0,
                    conceal = false,
                    opts = {
                        virt_lines = result.virt_lines,
                        virt_lines_above = true,
                    },
                },
            },
                true
        elseif self.options.notice then
            local msg = ('Mermaid diagram (%d cols) does not fit in %d columns'):format(w, columns)
            return {
                {
                    row = first_row,
                    col = 0,
                    conceal = true,
                    opts = {
                        virt_lines = { { { msg, 'MdLiveMermaidNotice' } } },
                        virt_lines_above = true,
                    },
                },
            },
                true
        end
        return nil, true
    end

    if self.options.notice and result.message then
        return {
            {
                row = first_row,
                col = 0,
                conceal = true,
                opts = {
                    virt_lines = { { { result.message, 'MdLiveMermaidNotice' } } },
                    virt_lines_above = true,
                },
            },
        },
            true
    end
    return nil, true
end

---@param buf integer
---@return { diagrams: table[] }
function Renderer:info(buf)
    local bstate = self.buffers[buf]
    if not bstate then
        return { diagrams = {} }
    end
    local rows = vim.tbl_keys(bstate.items)
    table.sort(rows)
    local list = {}
    for _, r in ipairs(rows) do
        list[#list + 1] = bstate.items[r]
    end
    return { diagrams = list }
end

function Renderer:dispose()
    if self.disposed then
        return
    end
    self.disposed = true
    pcall(vim.api.nvim_del_autocmd, self.leave_id)
    for _, entry in pairs(self.cache) do
        if entry.diagram then
            pcall(function()
                entry.diagram:close()
            end)
        end
    end
    self.cache = {}
    self.buffers = {}
    self.in_flight = {}
end

return Renderer
