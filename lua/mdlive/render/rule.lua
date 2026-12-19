-- Thematic breaks: Codex compact '———' or full-width subtle horizontal rule.
local M = {}

---@param ctx mdlive.RenderContext
---@return mdlive.MarkSpec[]?
local function render(ctx)
    local cfg = ctx.config.rule
    if not cfg.enabled then
        return nil
    end

    local row = ctx.start_row
    local line = ctx.lines[1] or ''
    local first_nonspace = line:find('[-*_]')
    if not first_nonspace then
        return nil
    end
    local start_col = first_nonspace - 1
    local ind = ctx.indent(row, start_col)

    local glyph_text
    if cfg.style == 'full' then
        local span = math.max(3, ctx.available_width - ind.width - 1)
        glyph_text = string.rep('─', span)
    else
        glyph_text = '———'
    end

    return {
        {
            row = row,
            col = start_col,
            end_row = row,
            end_col = #line,
            conceal = true,
            opts = {
                conceal = '',
                virt_text = { { glyph_text, 'MdLiveRule' } },
                virt_text_pos = 'inline',
            },
        },
    }
end

---@param registry table
function M.register(registry)
    registry.register({
        name = 'mdlive.rule',
        node_types = { 'thematic_break' },
        priority = 50,
        builtin = true,
        render = render,
    })
end

return M
