-- Codex-style headings: preserve '#' markers (zero horizontal shift on edit) and differentiate
-- levels via bold / underline / italic typography and theme foregrounds. Optional compact block style.
local M = {}

local marker_levels = {
    atx_h1_marker = 1,
    atx_h2_marker = 2,
    atx_h3_marker = 3,
    atx_h4_marker = 4,
    atx_h5_marker = 5,
    atx_h6_marker = 6,
    setext_h1_underline = 1,
    setext_h2_underline = 2,
}

---@param ctx mdlive.RenderContext
---@return mdlive.MarkSpec[]?
local function render(ctx)
    local cfg = ctx.config.heading
    if not cfg.enabled then
        return nil
    end

    local level, marker_node = nil, nil
    for child in ctx.node:iter_children() do
        local l = marker_levels[child:type()]
        if l then
            level = l
            marker_node = child
            break
        end
    end
    if not level then
        return nil
    end

    local marks = {}
    local is_block = cfg.style == 'block'
    local hl_group = (is_block and 'MdLiveH%dBlock' or 'MdLiveH%d'):format(level)
    local is_setext = ctx.node:type() == 'setext_heading'

    if is_setext then
        local underline_row = marker_node and marker_node:range() or ctx.end_row
        for row = ctx.start_row, underline_row - 1 do
            local line = ctx.lines[row - ctx.start_row + 1] or ''
            local ind = ctx.indent(row)
            marks[#marks + 1] = {
                row = row,
                col = ind.col,
                end_row = row,
                end_col = #line,
                conceal = false,
                opts = { hl_group = hl_group, priority = 120 },
            }
        end
        if marker_node then
            local mr, mc, _, me = marker_node:range()
            local char = level == 1 and '━' or '─'
            local text_w = math.max(3, ctx.inline_width(ctx.start_row, 0, #(ctx.lines[1] or '')))
            marks[#marks + 1] = {
                row = mr,
                col = mc,
                end_row = mr,
                end_col = me,
                conceal = true,
                opts = {
                    conceal = '',
                    virt_text = { { string.rep(char, math.min(text_w, ctx.available_width)), 'MdLiveRule' } },
                    virt_text_pos = 'inline',
                },
            }
        end
        return marks
    end

    local row = ctx.start_row
    local line = ctx.lines[1] or ''
    local mr, mc, _, me = marker_node:range()
    local start_col = mc
    if not cfg.keep_hashes then
        local hide_end = me
        if line:sub(me + 1, me + 1) == ' ' then
            hide_end = me + 1
        end
        marks[#marks + 1] = {
            row = mr,
            col = mc,
            end_row = mr,
            end_col = hide_end,
            conceal = true,
            opts = { conceal = '' },
        }
        start_col = hide_end
    end

    marks[#marks + 1] = {
        row = row,
        col = start_col,
        end_row = row,
        end_col = #line,
        conceal = false,
        opts = {
            hl_group = hl_group,
            priority = 120,
        },
    }

    if is_block then
        marks[#marks + 1] = {
            row = row,
            col = #line,
            conceal = true,
            opts = {
                virt_text = { { ' ', hl_group } },
                virt_text_pos = 'inline',
            },
        }
    end

    return marks
end

---@param registry table
function M.register(registry)
    registry.register({
        name = 'mdlive.heading',
        node_types = { 'atx_heading', 'setext_heading' },
        priority = 50,
        builtin = true,
        render = render,
    })
end

return M
