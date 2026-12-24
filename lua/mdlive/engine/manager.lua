-- Buffer lifecycle, per-window option restoration (via Neovim 0.13 args.win),
-- Tree-sitter dirty tracking, and native multicursor anti-conceal management.
local Display = require('mdlive.engine.display')
local Scheduler = require('mdlive.engine.scheduler')
local dirty = require('mdlive.engine.dirty')
local hidden_mod = require('mdlive.layout.hidden')
local pipeline = require('mdlive.engine.pipeline')

local M = {}

local global_augroup = vim.api.nvim_create_augroup('MdLiveManagerGlobal', { clear = true })
local buf_augroup = vim.api.nvim_create_augroup('MdLiveManagerBuffer', { clear = true })
local mc_ns = vim.api.nvim_create_namespace('nvim.multicursor')
local mc_visual_ns = vim.api.nvim_create_namespace('nvim.multicursor.visual')
local conceal_lines_disabled = false

---Disable Neovim's bundled markdown `conceal_lines` highlight patterns dynamically by directive
---inspection (never hardcoded pattern IDs) so code fence borders render cleanly without being hidden.
local function disable_markdown_conceal_lines()
    if conceal_lines_disabled then
        return
    end
    local ok, query = pcall(vim.treesitter.query.get, 'markdown', 'highlights')
    if not ok or not query or not query.info or not query.query or not query.query.disable_pattern then
        return
    end
    for pattern_id, directives in pairs(query.info.patterns) do
        for _, directive in ipairs(directives) do
            if directive[1] == 'set!' and directive[2] == 'conceal_lines' then
                query.query:disable_pattern(pattern_id)
                break
            end
        end
    end
    conceal_lines_disabled = true
end

---@type mdlive.Config
local global_config
local global_enabled = true

---@class mdlive.WinState
---@field buf integer
---@field conceallevel integer
---@field concealcursor string
---@field active boolean

---@type table<integer, mdlive.WinState>
local win_states = {}

---@class mdlive.BufState
---@field buf integer
---@field enabled boolean
---@field display table
---@field scheduler table
---@field dirty_ranges mdlive.RowRange[]
---@field full_dirty boolean
---@field last_width? integer
---@field rendered_bounds? {[1]: integer, [2]: integer}
---@field unregister_ts? fun()
---@field attached_lines boolean
---@field autocmds integer[]
---@field parsing boolean

---@type table<integer, mdlive.BufState>
local buffers = {}

---@param buf integer
---@return boolean
local function filetype_matches(buf)
    local ft = vim.bo[buf].filetype
    for _, allowed in ipairs(global_config.filetypes) do
        if ft == allowed then
            return true
        end
        for _, part in ipairs(vim.split(ft, '.', { plain = true, trimempty = true })) do
            if part == allowed then
                return true
            end
        end
    end
    return false
end

---@param buf integer
---@return boolean
local function is_large_buffer(buf)
    local max_bytes = global_config.max_file_size
    if not max_bytes or max_bytes <= 0 then
        return false
    end
    local name = vim.api.nvim_buf_get_name(buf)
    if name ~= '' then
        local stat = vim.uv.fs_stat(name)
        if stat and stat.size > max_bytes then
            return true
        end
    end
    local count = vim.api.nvim_buf_line_count(buf)
    if count > 0 then
        local offset = vim.api.nvim_buf_get_offset(buf, count)
        if offset > max_bytes then
            return true
        end
    end
    return false
end

---@param win integer
---@return boolean
local function is_floating(win)
    return vim.api.nvim_win_get_config(win).relative ~= ''
end

---@param win integer
---@return integer
local function win_text_width(win)
    local info = vim.fn.getwininfo(win)[1]
    local textoff = info and info.textoff or 0
    return math.max(0, vim.api.nvim_win_get_width(win) - textoff)
end

---Compute effective layout width across visible non-diff windows in the current tabpage.
---@param buf integer
---@param fallback_win? integer
---@return integer
function M.available_width(buf, fallback_win)
    local tab = vim.api.nvim_get_current_tabpage()
    local normal_width, float_width = nil, nil
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_tabpage(win) == tab then
            if not vim.wo[win].diff then
                local w = win_text_width(win)
                if is_floating(win) then
                    float_width = float_width and math.min(float_width, w) or w
                else
                    normal_width = normal_width and math.min(normal_width, w) or w
                end
            end
        end
    end
    if normal_width then
        return normal_width
    end
    if float_width then
        return float_width
    end
    if fallback_win and vim.api.nvim_win_is_valid(fallback_win) then
        return win_text_width(fallback_win)
    end
    return vim.o.columns
end

---@param win integer
---@param buf integer
---@return boolean
local function window_can_render(win, buf)
    return vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf and not vim.wo[win].diff
end

---@param win integer
---@param buf integer
local function apply_win_options(win, buf)
    if not vim.api.nvim_win_is_valid(win) then
        return
    end
    local state = win_states[win]
    if not state or state.buf ~= buf then
        state = {
            buf = buf,
            conceallevel = vim.wo[win].conceallevel,
            concealcursor = vim.wo[win].concealcursor,
            active = false,
        }
        win_states[win] = state
    end
    if not state.active then
        if vim.wo[win].conceallevel < 2 then
            -- Keep the window's defaults intact for other buffers opened here.
            vim.wo[win][0].conceallevel = 2
        end
        state.active = true
    end
end

---@param win integer
local function restore_win_options(win)
    local state = win_states[win]
    if not state then
        return
    end
    win_states[win] = nil
    if vim.api.nvim_win_is_valid(win) and state.active then
        vim.wo[win][0].conceallevel = state.conceallevel
        vim.wo[win][0].concealcursor = state.concealcursor
    end
end

---@param buf integer
local function restore_all_windows(buf)
    for win, state in pairs(win_states) do
        if state.buf == buf then
            restore_win_options(win)
        end
    end
end

---@param buf integer
---@param win? integer
---@return integer, integer
local function visible_bounds(buf, win)
    local line_count = vim.api.nvim_buf_line_count(buf)
    if line_count <= 0 then
        return 0, -1
    end
    local overscan = 20
    local tab = vim.api.nvim_get_current_tabpage()
    local top, bot = nil, nil
    for _, w in ipairs(vim.fn.win_findbuf(buf)) do
        if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_tabpage(w) == tab then
            local info = vim.fn.getwininfo(w)[1]
            if info then
                local t = math.max(0, info.topline - 1 - overscan)
                local b = math.min(line_count - 1, info.botline - 1 + overscan)
                top = top and math.min(top, t) or t
                bot = bot and math.max(bot, b) or b
            end
        end
    end
    if not top and win and vim.api.nvim_win_is_valid(win) then
        local info = vim.fn.getwininfo(win)[1]
        if info then
            top = math.max(0, info.topline - 1 - overscan)
            bot = math.min(line_count - 1, info.botline - 1 + overscan)
        end
    end
    if not top then
        return 0, line_count - 1
    end
    return top, bot
end

---Collect primary cursor, visual selection, and Neovim 0.13 native multicursor rows.
---@param buf integer
---@param win? integer
---@param mode string
---@param groups mdlive.HideGroup[]
---@return table<integer, true>
local function collect_hidden_rows(buf, win, mode, groups)
    local ac = global_config.anti_conceal
    if not ac.enabled then
        return {}
    end
    local cursor_rows = {}
    local active_win = win
    if not active_win or not vim.api.nvim_win_is_valid(active_win) or vim.api.nvim_win_get_buf(active_win) ~= buf then
        local cur = vim.api.nvim_get_current_win()
        if vim.api.nvim_win_is_valid(cur) and vim.api.nvim_win_get_buf(cur) == buf then
            active_win = cur
        end
    end
    local primary_row = nil
    if active_win and vim.api.nvim_win_is_valid(active_win) then
        primary_row = vim.api.nvim_win_get_cursor(active_win)[1] - 1
        cursor_rows[#cursor_rows + 1] = primary_row
    end

    -- Include Neovim 0.13 native multicursor positions.
    local mc_marks = vim.api.nvim_buf_get_extmarks(buf, mc_ns, 0, -1, {})
    for _, mark in ipairs(mc_marks) do
        cursor_rows[#cursor_rows + 1] = mark[2]
    end

    local visual_range = nil
    if primary_row and (mode == 'v' or mode == 'V' or mode == '\22') then
        local vpos = vim.fn.getpos('v')
        if vpos and vpos[2] and vpos[2] > 0 then
            visual_range = { primary_row, vpos[2] - 1 }
        end
    end

    local hidden = hidden_mod.compute_rows(cursor_rows, visual_range, ac.above, ac.below, groups)

    -- Include multicursor visual selection ranges when present.
    local mcv_marks = vim.api.nvim_buf_get_extmarks(buf, mc_visual_ns, 0, -1, { details = true })
    for _, mark in ipairs(mcv_marks) do
        local sr = mark[2]
        local er = (mark[4] and mark[4].end_row) or sr
        for r = sr, er do
            hidden[r] = true
        end
    end
    return hidden
end

---@param buf integer
---@return boolean
local function has_renderable_window(buf)
    local wins = vim.fn.win_findbuf(buf)
    if #wins == 0 then
        -- Headless/offscreen render path (tests or pre-display).
        return true
    end
    local any_ok = false
    for _, w in ipairs(wins) do
        if window_can_render(w, buf) then
            apply_win_options(w, buf)
            any_ok = true
        else
            restore_win_options(w)
        end
    end
    return any_ok
end

---@param state mdlive.BufState
---@param win? integer
local function execute_render(state, win)
    local buf = state.buf
    if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
        return
    end
    if not global_enabled or not state.enabled or not has_renderable_window(buf) then
        state.display:clear()
        -- Rebuild even if the same viewport becomes renderable again without an edit.
        state.rendered_bounds = nil
        restore_all_windows(buf)
        return
    end

    local ok, parser = pcall(vim.treesitter.get_parser, buf, 'markdown')
    if not ok or not parser then
        return
    end

    local line_count = vim.api.nvim_buf_line_count(buf)
    if line_count <= 0 then
        state.display:clear()
        return
    end

    local width = M.available_width(buf, win)
    local top, bot = visible_bounds(buf, win)

    if state.last_width ~= width then
        state.full_dirty = true
        state.last_width = width
    end
    if not state.rendered_bounds or top < state.rendered_bounds[1] or bot > state.rendered_bounds[2] then
        state.dirty_ranges[#state.dirty_ranges + 1] = { top, bot }
        state.rendered_bounds = { top, bot }
    end

    local targets = {}
    if state.full_dirty then
        targets = { { top, bot } }
        state.full_dirty = false
        state.dirty_ranges = {}
        state.rendered_bounds = { top, bot }
    elseif #state.dirty_ranges > 0 then
        targets = dirty.coalesce(state.dirty_ranges)
        state.dirty_ranges = {}
    end

    local mode = vim.api.nvim_get_mode().mode
    if #targets == 0 then
        local next_hidden = collect_hidden_rows(buf, win, mode, state.display:get_groups())
        state.display:update_hidden(next_hidden, mode)
        return
    end

    state.parsing = true
    local trees = parser:parse({ top, bot + 1 })
    state.parsing = false
    local root = trees and trees[1] and trees[1]:root()
    if not root then
        return
    end

    local expanded = {}
    for _, range in ipairs(targets) do
        local lo, hi = dirty.expand_to_blocks(root, range[1], range[2], line_count)
        if lo <= hi then
            expanded[#expanded + 1] = { lo, hi }
        end
    end
    expanded = dirty.coalesce(expanded)

    local function request_refresh(sr, er)
        M.refresh_range(buf, sr, er)
    end

    for _, range in ipairs(expanded) do
        state.parsing = true
        local marks = pipeline.run({
            buf = buf,
            win = win or vim.api.nvim_get_current_win(),
            parser = parser,
            start_row = range[1],
            end_row = range[2],
            available_width = width,
            config = global_config,
            request_refresh = request_refresh,
        })
        state.parsing = false
        -- Compute hidden rows using newly produced groups as well as existing untouched groups.
        local groups = state.display:get_groups()
        for _, m in ipairs(marks) do
            if m.group then
                groups[#groups + 1] = m.group
            end
        end
        local next_hidden = collect_hidden_rows(buf, win, mode, groups)
        state.display:replace_range(range[1], range[2], marks, next_hidden, mode)
    end
end

---@param buf integer
---@param win? integer
local function update_cursor_only(buf, win)
    local state = buffers[buf]
    if not state or not global_enabled or not state.enabled then
        return
    end
    if not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    local mode = vim.api.nvim_get_mode().mode
    local next_hidden = collect_hidden_rows(buf, win, mode, state.display:get_groups())
    state.display:update_hidden(next_hidden, mode)
end

---@param buf integer
---@param start_row integer
---@param end_row integer
function M.refresh_range(buf, start_row, end_row)
    local state = buffers[buf]
    if not state or not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    state.dirty_ranges[#state.dirty_ranges + 1] = { start_row, end_row }
    state.scheduler:schedule(0, function()
        execute_render(state, vim.api.nvim_get_current_win())
    end)
end

---@param buf integer
---@param win? integer
---@param immediate? boolean
function M.render(buf, win, immediate)
    local state = buffers[buf]
    if not state or not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    if immediate then
        state.scheduler:run_now(function()
            execute_render(state, win)
        end)
    else
        state.scheduler:schedule(global_config.debounce_ms, function()
            execute_render(state, win)
        end)
    end
end

---@param buf integer
function M.detach(buf)
    local state = buffers[buf]
    if not state then
        return
    end
    buffers[buf] = nil
    state.scheduler:close()
    if state.unregister_ts then
        pcall(state.unregister_ts)
    end
    for _, id in ipairs(state.autocmds) do
        pcall(vim.api.nvim_del_autocmd, id)
    end
    state.display:clear()
    restore_all_windows(buf)
end

---@param buf integer
---@return boolean, string?
function M.should_attach(buf)
    if not vim.api.nvim_buf_is_valid(buf) then
        return false, 'invalid buffer'
    end
    if not filetype_matches(buf) then
        return false, 'filetype not enabled'
    end
    if is_large_buffer(buf) then
        return false, 'exceeds max_file_size'
    end
    if type(global_config.ignore) == 'function' and global_config.ignore(buf) then
        return false, 'ignored by user callback'
    end
    return true, nil
end

---@param buf integer
---@param win? integer
---@return boolean
function M.attach(buf, win)
    if buffers[buf] then
        M.render(buf, win, true)
        return true
    end
    disable_markdown_conceal_lines()
    local ok = M.should_attach(buf)
    if not ok then
        return false
    end

    local state = {
        buf = buf,
        enabled = global_enabled,
        display = Display.new(buf, global_config.anti_conceal.modes),
        scheduler = Scheduler.new(),
        dirty_ranges = {},
        full_dirty = true,
        last_width = nil,
        rendered_bounds = nil,
        unregister_ts = nil,
        attached_lines = false,
        autocmds = {},
        parsing = false,
    }
    buffers[buf] = state

    -- Track raw line insertions/deletions to keep cached row indices aligned without full re-render.
    state.attached_lines = vim.api.nvim_buf_attach(buf, false, {
        on_lines = function(_, target, _, first, old_last, new_last)
            if buffers[target] ~= state then
                return true
            end
            state.display:shift_lines(first, old_last, new_last)
            local hi = math.max(first, new_last - 1)
            state.dirty_ranges[#state.dirty_ranges + 1] = { first, hi }
        end,
        -- A reload replaces the text and extmarks, but keeps the buffer and its listeners.
        on_reload = vim.schedule_wrap(function(_, target)
            if buffers[target] ~= state then
                return
            end
            if not M.should_attach(target) then
                M.detach(target)
                return
            end
            state.display:clear()
            state.full_dirty = true
            M.render(target, nil, true)
        end),
        on_detach = function(_, target)
            if buffers[target] == state then
                M.detach(target)
            end
        end,
    })

    -- Register Tree-sitter change callback (Neovim 0.13 returns an unregister function).
    local ts_ok, parser = pcall(vim.treesitter.get_parser, buf, 'markdown')
    if ts_ok and parser then
        state.unregister_ts = parser:register_cbs({
            on_changedtree = function(changes)
                if buffers[buf] ~= state or state.parsing or not changes then
                    return
                end
                for _, change in ipairs(changes) do
                    local sr = change[1] or 0
                    local er = change[3] or sr
                    state.dirty_ranges[#state.dirty_ranges + 1] = { sr, er }
                end
            end,
        })
    end

    local function on(events, cb)
        state.autocmds[#state.autocmds + 1] = vim.api.nvim_create_autocmd(events, {
            group = buf_augroup,
            buffer = buf,
            callback = cb,
        })
    end

    on({ 'TextChanged', 'TextChangedI' }, function(args)
        M.render(buf, args.win, false)
    end)

    on({ 'CursorMoved', 'CursorMovedI', 'ModeChanged', 'CmdAtom' }, function(args)
        update_cursor_only(buf, args.win)
    end)

    on({ 'BufWinEnter', 'WinEnter', 'WinScrolled', 'DiffUpdated' }, function(args)
        M.render(buf, args.win, true)
    end)

    -- BufLeave also fires when focus moves to a sidebar while this window stays visible.
    on({ 'BufWinLeave' }, function(args)
        if win_states[args.win] and win_states[args.win].buf == buf then
            restore_win_options(args.win)
        end
    end)

    on({ 'BufWipeout' }, function()
        M.detach(buf)
    end)

    M.render(buf, win, true)
    return true
end

---@param target? integer|'all'
---@param value? boolean
function M.set_enabled(target, value)
    if target == 'all' then
        global_enabled = value ~= nil and value or not global_enabled
        for buf, state in pairs(buffers) do
            state.enabled = global_enabled
            state.full_dirty = true
            M.render(buf, nil, true)
        end
        return
    end
    local buf = target or vim.api.nvim_get_current_buf()
    local state = buffers[buf]
    if not state then
        if value ~= false and M.attach(buf, vim.api.nvim_get_current_win()) then
            state = buffers[buf]
        else
            return
        end
    end
    state.enabled = value ~= nil and value or not state.enabled
    state.full_dirty = true
    M.render(buf, vim.api.nvim_get_current_win(), true)
end

---@param buf? integer
---@return table
function M.status(buf)
    buf = buf or vim.api.nvim_get_current_buf()
    local state = buffers[buf]
    if not state then
        local ok, reason = M.should_attach(buf)
        return {
            buf = buf,
            attached = false,
            enabled = false,
            reason = ok and 'not attached yet' or reason,
        }
    end
    local row_count = 0
    for _ in pairs(state.display.rows) do
        row_count = row_count + 1
    end
    return {
        buf = buf,
        attached = true,
        enabled = global_enabled and state.enabled,
        available_width = M.available_width(buf),
        rendered_rows = row_count,
    }
end

---@param buf integer
---@return table?
function M.get_state(buf)
    return buffers[buf]
end

function M.invalidate_all()
    for buf, state in pairs(buffers) do
        state.full_dirty = true
        M.render(buf, nil, true)
    end
end

---@param config mdlive.Config
function M.setup(config)
    global_config = config
    global_enabled = config.enabled
    disable_markdown_conceal_lines()
    vim.api.nvim_clear_autocmds({ group = global_augroup })

    -- Global window/tab/filetype listeners.
    -- BufWinLeave is skipped when another split still displays the old buffer.
    vim.api.nvim_create_autocmd('BufWinEnter', {
        group = global_augroup,
        callback = function(args)
            local state = win_states[args.win]
            if state and state.buf ~= args.buf then
                -- Neovim has already loaded the new buffer's window-local options.
                win_states[args.win] = nil
            end
        end,
    })

    vim.api.nvim_create_autocmd('FileType', {
        group = global_augroup,
        callback = function(args)
            M.attach(args.buf, args.win)
        end,
    })

    vim.api.nvim_create_autocmd('WinResized', {
        group = global_augroup,
        callback = function()
            local seen = {}
            for _, win in ipairs(vim.v.event.windows or {}) do
                if vim.api.nvim_win_is_valid(win) then
                    local buf = vim.api.nvim_win_get_buf(win)
                    if buffers[buf] and not seen[buf] then
                        seen[buf] = true
                        buffers[buf].full_dirty = true
                        M.render(buf, win, true)
                    end
                end
            end
        end,
    })

    vim.api.nvim_create_autocmd('TabEnter', {
        group = global_augroup,
        callback = function()
            local tab = vim.api.nvim_get_current_tabpage()
            local seen = {}
            for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
                local buf = vim.api.nvim_win_get_buf(win)
                if buffers[buf] and not seen[buf] then
                    seen[buf] = true
                    buffers[buf].full_dirty = true
                    M.render(buf, win, true)
                end
            end
        end,
    })

    vim.api.nvim_create_autocmd('WinClosed', {
        group = global_augroup,
        callback = function(args)
            local win = tonumber(args.match)
            if win then
                win_states[win] = nil
            end
        end,
    })

    -- Re-render already attached buffers with new config; attach matching visible buffers.
    for buf, state in pairs(buffers) do
        state.enabled = global_enabled
        state.display:set_render_modes(global_config.anti_conceal.modes)
        state.full_dirty = true
        M.render(buf, nil, true)
    end
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) and not buffers[buf] then
            M.attach(buf)
        end
    end
end

function M.dispose()
    for _, buf in ipairs(vim.tbl_keys(buffers)) do
        M.detach(buf)
    end
    for win in pairs(win_states) do
        restore_win_options(win)
    end
    vim.api.nvim_clear_autocmds({ group = global_augroup })
    vim.api.nvim_clear_autocmds({ group = buf_augroup })
end

return M
