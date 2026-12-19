-- Codex-style lists and task checkboxes:
--   - Unordered bullets render as pure Unicode '•' (no Nerd Font required).
--   - Task list checkboxes replace unordered bullets ('☐ ' / '☑ ') and retain ordered numbering.
local M = {}

local unordered_markers = {
    list_marker_minus = true,
    list_marker_plus = true,
    list_marker_star = true,
}

local ordered_markers = {
    list_marker_dot = true,
    list_marker_parenthesis = true,
}

---@param ctx mdlive.RenderContext
---@return mdlive.MarkSpec[]?
local function render(ctx)
    local cfg = ctx.config.list
    if not cfg.enabled then
        return nil
    end

    local marker_node, task_node, is_unordered, is_checked = nil, nil, false, false
    for child in ctx.node:iter_children() do
        local ctype = child:type()
        if unordered_markers[ctype] then
            marker_node = child
            is_unordered = true
        elseif ordered_markers[ctype] then
            marker_node = child
            is_unordered = false
        elseif ctype == 'task_list_marker_unchecked' then
            task_node = child
            is_checked = false
        elseif ctype == 'task_list_marker_checked' then
            task_node = child
            is_checked = true
        end
    end
    if not marker_node then
        return nil
    end

    local marks = {}
    local mr, mc, _, me = marker_node:range()
    local line = ctx.lines[mr - ctx.start_row + 1] or ''
    local marker_text = line:sub(mc + 1, me)
    local lead_spaces = #(marker_text:match('^ *') or '')
    local trail_spaces = #(marker_text:match(' *$') or '')
    local sym_start = mc + lead_spaces
    local sym_end = math.max(sym_start, me - trail_spaces)

    if task_node then
        local tr, tc, _, te = task_node:range()
        local glyph = is_checked and cfg.checkbox.checked or cfg.checkbox.unchecked
        local hl = is_checked and 'MdLiveCheckboxChecked' or 'MdLiveCheckboxUnchecked'
        if is_unordered and tr == mr then
            -- Match Codex task_lists.rs: replace both unordered '- ' and '[ ]' with '☐'.
            marks[#marks + 1] = {
                row = mr,
                col = sym_start,
                end_row = mr,
                end_col = te,
                conceal = true,
                opts = {
                    conceal = '',
                    virt_text = { { glyph, hl } },
                    virt_text_pos = 'inline',
                },
            }
        else
            -- Ordered task item: retain '1. ' numbering and replace '[ ]' with '☐'.
            marks[#marks + 1] = {
                row = mr,
                col = sym_start,
                end_row = mr,
                end_col = sym_end,
                conceal = false,
                opts = { hl_group = 'MdLiveOrderedMarker', priority = 110 },
            }
            marks[#marks + 1] = {
                row = tr,
                col = tc,
                end_row = tr,
                end_col = te,
                conceal = true,
                opts = {
                    conceal = '',
                    virt_text = { { glyph, hl } },
                    virt_text_pos = 'inline',
                },
            }
        end
        return marks
    end

    if is_unordered and sym_end > sym_start then
        marks[#marks + 1] = {
            row = mr,
            col = sym_start,
            end_row = mr,
            end_col = sym_end,
            conceal = true,
            opts = {
                conceal = '',
                virt_text = { { cfg.bullet, 'MdLiveBullet' } },
                virt_text_pos = 'inline',
            },
        }
    elseif not is_unordered and sym_end > sym_start then
        marks[#marks + 1] = {
            row = mr,
            col = sym_start,
            end_row = mr,
            end_col = sym_end,
            conceal = false,
            opts = { hl_group = 'MdLiveOrderedMarker', priority = 110 },
        }
    end

    return marks
end

---@param registry table
function M.register(registry)
    registry.register({
        name = 'mdlive.list',
        node_types = { 'list_item' },
        priority = 50,
        builtin = true,
        render = render,
    })
end

return M
