local M = {}

local augroup = vim.api.nvim_create_augroup('MdLiveHighlights', { clear = true })

---@param names string[]
---@return integer?
local function first_fg(names)
    for _, name in ipairs(names) do
        local hl = vim.api.nvim_get_hl(0, { name = name, link = false })
        if hl and hl.fg then
            return hl.fg
        end
    end
    return nil
end

---@param names string[]
---@return integer?
local function first_bg(names)
    for _, name in ipairs(names) do
        local hl = vim.api.nvim_get_hl(0, { name = name, link = false })
        if hl and hl.bg then
            return hl.bg
        end
    end
    return nil
end

local function set_default(name, spec)
    spec.default = true
    vim.api.nvim_set_hl(0, name, spec)
end

function M.define()
    local heading_modifiers = {
        { bold = true, underline = true },
        { bold = true },
        { bold = true, italic = true },
        { italic = true },
        { italic = true },
        { italic = true },
    }
    local block_bg = first_bg({ 'CursorLine', 'ColorColumn', 'Pmenu' })
    for level = 1, 6 do
        local fg = first_fg({
            ('@markup.heading.%d.markdown'):format(level),
            '@markup.heading.markdown',
            '@markup.heading',
            'Title',
        })
        local spec = vim.tbl_extend('force', { fg = fg }, heading_modifiers[level])
        set_default(('MdLiveH%d'):format(level), spec)
        local block_spec = vim.tbl_extend('force', { fg = fg, bg = block_bg }, heading_modifiers[level])
        set_default(('MdLiveH%dBlock'):format(level), block_spec)
    end

    local table_header_fg = first_fg({ '@type', 'Type', '@markup.heading', 'Title' })
    set_default('MdLiveTableHeader', { fg = table_header_fg, bold = true })
    set_default('MdLiveTableHeaderRule', { link = 'Delimiter' })
    set_default('MdLiveTableRule', { link = 'Comment' })
    set_default('MdLiveTableBorder', { link = 'Comment' })

    set_default('MdLiveBullet', { link = '@markup.list.markdown' })
    set_default('MdLiveOrderedMarker', { link = '@markup.list.markdown' })
    set_default('MdLiveCheckboxUnchecked', { link = 'Comment' })
    set_default('MdLiveCheckboxChecked', { link = 'DiagnosticOk' })

    set_default('MdLiveQuote', { link = '@markup.quote.markdown' })
    set_default('MdLiveCalloutNote', { link = 'DiagnosticInfo' })
    set_default('MdLiveCalloutTip', { link = 'DiagnosticHint' })
    set_default('MdLiveCalloutImportant', { link = 'DiagnosticOk' })
    set_default('MdLiveCalloutWarning', { link = 'DiagnosticWarn' })
    set_default('MdLiveCalloutCaution', { link = 'DiagnosticError' })

    set_default('MdLiveRule', { link = 'Comment' })

    set_default('MdLiveCodeBorder', { link = 'Comment' })
    set_default('MdLiveCodeLabel', { link = 'Comment' })
    set_default('MdLiveCodeBlock', { link = 'CursorLine' })

    local inline_code_fg = first_fg({ '@markup.raw.markdown_inline', '@markup.raw', 'String' })
    set_default('MdLiveInlineCode', { fg = inline_code_fg })
    set_default('MdLiveInlineCodeBg', { fg = inline_code_fg, bg = block_bg })

    local link_fg = first_fg({ '@markup.link.label.markdown_inline', '@markup.link', 'Underlined', 'Special' })
    set_default('MdLiveLink', { fg = link_fg, underline = true })
    set_default('MdLiveLinkIcon', { link = 'MdLiveLink' })
    set_default('MdLiveImageIcon', { link = 'Special' })

    set_default('MdLiveInspectKey', { fg = table_header_fg, bold = true })
    set_default('MdLiveInspectRule', { link = 'Comment' })

    set_default('MdLiveMermaidBorder', { link = 'Comment' })
    set_default('MdLiveMermaidText', { link = 'Normal' })
    set_default('MdLiveMermaidEdge', { link = 'Operator' })
    set_default('MdLiveMermaidEdgeLabel', { link = 'Special' })
    set_default('MdLiveMermaidTitle', { link = 'Title' })
    set_default('MdLiveMermaidNone', { link = 'Normal' })
    set_default('MdLiveMermaidNotice', { link = 'Comment' })
end

function M.setup()
    M.define()
    vim.api.nvim_create_autocmd('ColorScheme', {
        group = augroup,
        callback = function()
            M.define()
        end,
    })
end

return M
