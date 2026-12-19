---@class mdlive.Config
---@field enabled boolean
---@field filetypes string[]
---@field max_file_size integer
---@field ignore? fun(buf: integer): boolean?
---@field debounce_ms integer
---@field anti_conceal { enabled: boolean, above: integer, below: integer, modes: string[] }
---@field heading { enabled: boolean, style: 'codex'|'block', keep_hashes: boolean }
---@field list { enabled: boolean, bullet: string, checkbox: { unchecked: string, checked: string } }
---@field quote { enabled: boolean, bar: string, callout: boolean }
---@field rule { enabled: boolean, style: 'codex'|'full' }
---@field code { enabled: boolean, style: 'box'|'minimal'|'block', icons: boolean }
---@field table { enabled: boolean, style: 'codex'|'grid', overflow: 'wrap'|'truncate'|'compact', min_column_width: integer, column_gap: integer, cell_padding: integer, row_separator: boolean }
---@field inline_code { enabled: boolean, background: boolean }
---@field link { enabled: boolean, hide_destination: boolean, url_hyperlink: boolean, icons: boolean|table<string, any> }
---@field mermaid { enabled: 'auto'|boolean, cache_size: integer, allow_warnings: boolean, notice: boolean, highlights?: table<string, string> }
---@field icon_provider 'auto'|false|fun(kind: 'lang'|'link'|'file', key: string): string?, string?

local M = {}

---@type mdlive.Config
M.defaults = {
    enabled = true,
    filetypes = { 'markdown' },
    max_file_size = 1024 * 1024,
    ignore = nil,
    debounce_ms = 80,
    anti_conceal = {
        enabled = true,
        above = 0,
        below = 0,
        modes = { 'n', 'c', 't' },
    },
    heading = {
        enabled = true,
        style = 'codex',
        keep_hashes = true,
    },
    list = {
        enabled = true,
        bullet = '•',
        checkbox = {
            unchecked = '☐',
            checked = '☑',
        },
    },
    quote = {
        enabled = true,
        bar = '▎',
        callout = true,
    },
    rule = {
        enabled = true,
        style = 'codex',
    },
    code = {
        enabled = true,
        style = 'box',
        icons = false,
    },
    table = {
        enabled = true,
        style = 'codex',
        overflow = 'wrap',
        min_column_width = 6,
        column_gap = 2,
        cell_padding = 1,
        row_separator = true,
    },
    inline_code = {
        enabled = true,
        background = false,
    },
    link = {
        enabled = true,
        hide_destination = true,
        url_hyperlink = true,
        icons = false,
    },
    mermaid = {
        enabled = 'auto',
        cache_size = 128,
        allow_warnings = false,
        notice = true,
    },
    icon_provider = 'auto',
}

---@param opts? table
---@return mdlive.Config
function M.resolve(opts)
    local cfg = vim.tbl_deep_extend('force', vim.deepcopy(M.defaults), opts or {})
    if cfg.heading.style ~= 'codex' and cfg.heading.style ~= 'block' then
        cfg.heading.style = 'codex'
    end
    if cfg.code.style ~= 'box' and cfg.code.style ~= 'minimal' and cfg.code.style ~= 'block' then
        cfg.code.style = 'box'
    end
    if cfg.table.style ~= 'codex' and cfg.table.style ~= 'grid' then
        cfg.table.style = 'codex'
    end
    if cfg.table.overflow ~= 'wrap' and cfg.table.overflow ~= 'truncate' and cfg.table.overflow ~= 'compact' then
        cfg.table.overflow = 'wrap'
    end
    cfg.table.min_column_width = math.max(3, tonumber(cfg.table.min_column_width) or 6)
    if cfg.rule.style ~= 'codex' and cfg.rule.style ~= 'full' then
        cfg.rule.style = 'codex'
    end
    cfg.debounce_ms = math.max(0, tonumber(cfg.debounce_ms) or 80)
    cfg.table.column_gap = math.max(1, tonumber(cfg.table.column_gap) or 2)
    cfg.table.cell_padding = math.max(0, tonumber(cfg.table.cell_padding) or 1)
    cfg.mermaid.cache_size = math.max(1, tonumber(cfg.mermaid.cache_size) or 128)
    return cfg
end

return M
