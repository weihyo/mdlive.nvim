-- Fenced code block renderer + copy_under_cursor helper.
local container = require('mdlive.layout.container')
local layout = require('mdlive.layout.code')

local M = {}

---@param node TSNode
---@param buf integer
---@return TSNode[] delimiters, string info, table<integer, integer> offsets
function M.parts(node, buf)
    local delimiters, info, offsets = {}, '', {}
    for child in node:iter_children() do
        local ctype = child:type()
        if ctype == 'fenced_code_block_delimiter' then
            delimiters[#delimiters + 1] = child
        elseif ctype == 'info_string' then
            info = vim.treesitter.get_node_text(child, buf)
        elseif ctype == 'block_continuation' then
            local row, _, _, col = child:range()
            offsets[row] = col
        elseif ctype == 'code_fence_content' then
            for cont in child:iter_children() do
                if cont:type() == 'block_continuation' then
                    local row, _, _, col = cont:range()
                    offsets[row] = col
                end
            end
        end
    end
    return delimiters, info, offsets
end

---@param ctx mdlive.RenderContext
---@return mdlive.MarkSpec[]?
local function render(ctx)
    local cfg = ctx.config.code
    if not cfg.enabled then
        return nil
    end

    local delimiters, info = M.parts(ctx.node, ctx.buf)
    if #delimiters ~= 2 then
        return nil
    end
    local first, col = delimiters[1]:range()
    local last, last_col = delimiters[2]:range()
    local lines = vim.api.nvim_buf_get_lines(ctx.buf, first, last + 1, false)

    local icon, icon_hl = nil, nil
    local lang = info:match('^%S+')
    if cfg.icons and lang then
        icon, icon_hl = ctx.icon('lang', lang)
    end

    return layout.plan({
        lines = lines,
        first_row = first,
        col = col,
        last_col = last_col,
        info = info,
        icon = icon,
        icon_hl = icon_hl,
        available_width = ctx.available_width,
        style = cfg.style,
        border_hl = 'MdLiveCodeBorder',
        label_hl = 'MdLiveCodeLabel',
        block_hl = 'MdLiveCodeBlock',
    })
end

---Copy the fenced code block under the cursor with container and fence indentation stripped.
---@return boolean
function M.copy_under_cursor()
    local buf = vim.api.nvim_get_current_buf()
    local function warn(msg)
        vim.notify('mdlive: ' .. msg, vim.log.levels.WARN)
        return false
    end
    local ok, parser = pcall(vim.treesitter.get_parser, buf, 'markdown')
    if not ok or not parser then
        return warn('Markdown Tree-sitter parser is unavailable')
    end
    local trees = parser:parse()
    if not trees or #trees == 0 then
        return warn('Failed to parse Markdown buffer')
    end
    local row = vim.api.nvim_win_get_cursor(0)[1] - 1
    local query_ok, query = pcall(vim.treesitter.query.parse, 'markdown', '(fenced_code_block) @code')
    if not query_ok or not query then
        return warn('Failed to compile fenced_code_block query')
    end

    for _, tree in ipairs(trees) do
        for _, node in query:iter_captures(tree:root(), buf) do
            local first, _, stop = node:range()
            local delimiters, _, offsets = M.parts(node, buf)
            local last = #delimiters == 2 and delimiters[2]:range() or (stop - 1)
            if row >= first and row <= last then
                if #delimiters ~= 2 then
                    return warn('Code fence is not closed')
                end
                first, last = delimiters[1]:range(), delimiters[2]:range()
                local raw_lines = vim.api.nvim_buf_get_lines(buf, first + 1, last, false)
                if #raw_lines == 0 then
                    return warn('Code block is empty')
                end
                local delim_text = vim.treesitter.get_node_text(delimiters[1], buf)
                local fence_leading = #(delim_text:match('^ *') or '')
                local lines = container.strip_code_lines(raw_lines, first, offsets, fence_leading)
                local reg = vim.fn.has('clipboard') == 1 and '+' or '"'
                local copied, res = pcall(vim.fn.setreg, reg, lines, 'V')
                if not copied or res ~= 0 then
                    return warn('Copy failed: ' .. tostring(res))
                end
                vim.notify(('Copied %d code lines'):format(#lines), vim.log.levels.INFO)
                return true
            end
        end
    end
    return warn('Cursor is not inside a fenced code block')
end

---@param registry table
function M.register(registry)
    registry.register({
        name = 'mdlive.code',
        node_types = { 'fenced_code_block' },
        priority = 50,
        builtin = true,
        render = render,
    })
end

return M
