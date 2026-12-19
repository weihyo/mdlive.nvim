-- Restrained Codex-style blockquotes and GitHub/Obsidian callouts.
local M = {}

local callout_defs = {
    NOTE = { label = 'NOTE', hl = 'MdLiveCalloutNote' },
    TIP = { label = 'TIP', hl = 'MdLiveCalloutTip' },
    IMPORTANT = { label = 'IMPORTANT', hl = 'MdLiveCalloutImportant' },
    WARNING = { label = 'WARNING', hl = 'MdLiveCalloutWarning' },
    CAUTION = { label = 'CAUTION', hl = 'MdLiveCalloutCaution' },
    INFO = { label = 'INFO', hl = 'MdLiveCalloutNote' },
    ABSTRACT = { label = 'ABSTRACT', hl = 'MdLiveCalloutNote' },
    TODO = { label = 'TODO', hl = 'MdLiveCalloutNote' },
    SUCCESS = { label = 'SUCCESS', hl = 'MdLiveCalloutTip' },
    QUESTION = { label = 'QUESTION', hl = 'MdLiveCalloutWarning' },
    FAILURE = { label = 'FAILURE', hl = 'MdLiveCalloutCaution' },
    DANGER = { label = 'DANGER', hl = 'MdLiveCalloutCaution' },
    BUG = { label = 'BUG', hl = 'MdLiveCalloutCaution' },
    EXAMPLE = { label = 'EXAMPLE', hl = 'MdLiveCalloutImportant' },
    QUOTE = { label = 'QUOTE', hl = 'MdLiveQuote' },
}

---@param ctx mdlive.RenderContext
---@return mdlive.MarkSpec[]?
local function render(ctx)
    local cfg = ctx.config.quote
    if not cfg.enabled then
        return nil
    end

    -- Detect callout header on the first line of the blockquote (e.g. `> [!NOTE] Optional title`).
    local first_line = ctx.lines[1] or ''
    local callout = nil
    local tag_start, tag_end, tag_kind = first_line:find('%[!([%a_-]+)%]')
    if cfg.callout and tag_kind then
        local before = first_line:sub(1, tag_start - 1)
        if before:match('^[%s>]*$') then
            callout = callout_defs[tag_kind:upper()]
        end
    end

    local bar_hl = callout and callout.hl or 'MdLiveQuote'
    local marks = {}

    -- Replace each direct '>' quote marker on lines belonging to this blockquote with a clean bar.
    -- Only render the outermost '>' owned by this quote depth (inner nested quotes render their own).
    local parent_quotes = 0
    local p = ctx.node:parent()
    while p do
        if p:type() == 'block_quote' then
            parent_quotes = parent_quotes + 1
        end
        p = p:parent()
    end

    local target_index = parent_quotes + 1
    for i, line in ipairs(ctx.lines) do
        local row = ctx.start_row + i - 1
        local seen, pos = 0, 1
        while pos <= #line do
            local gt = line:find('>', pos, true)
            if not gt then
                break
            end
            -- Stop once non-quote prefix characters appear.
            if line:sub(1, gt - 1):find('[^%s>]') then
                break
            end
            seen = seen + 1
            if seen == target_index then
                marks[#marks + 1] = {
                    row = row,
                    col = gt - 1,
                    end_row = row,
                    end_col = gt,
                    conceal = true,
                    opts = {
                        conceal = '',
                        virt_text = { { cfg.bar, bar_hl } },
                        virt_text_pos = 'inline',
                    },
                }
                break
            end
            pos = gt + 1
        end
    end

    if callout and tag_start and tag_end then
        marks[#marks + 1] = {
            row = ctx.start_row,
            col = tag_start - 1,
            end_row = ctx.start_row,
            end_col = tag_end,
            conceal = true,
            opts = {
                conceal = '',
                virt_text = { { callout.label, callout.hl } },
                virt_text_pos = 'inline',
            },
        }
    end

    return marks
end

---@param registry table
function M.register(registry)
    registry.register({
        name = 'mdlive.quote',
        node_types = { 'block_quote' },
        priority = 50,
        builtin = true,
        render = render,
    })
end

return M
