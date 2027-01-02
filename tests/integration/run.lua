vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('runtime plugin/mdlive.lua')

local Display = require('mdlive.engine.display')
local Scheduler = require('mdlive.engine.scheduler')
local inspect_mod = require('mdlive.render.inspect')
local manager = require('mdlive.engine.manager')
local mdlive = require('mdlive')
local native = require('mdlive.mermaid.native')

local failures, passed = {}, 0
local buffers = {}
local original_system = vim.system
local original_columns = vim.o.columns

local function eq(expected, actual, msg)
    assert(
        vim.deep_equal(expected, actual),
        (msg and (msg .. ': ') or '') .. 'expected ' .. vim.inspect(expected) .. ', got ' .. vim.inspect(actual)
    )
end

local function make_buf(lines, ft)
    local buf = vim.api.nvim_create_buf(true, false)
    buffers[#buffers + 1] = buf
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].filetype = ft or 'markdown'
    return buf
end

local function reset()
    inspect_mod.close()
    vim.cmd('silent! tabonly!')
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative ~= '' then
            pcall(vim.api.nvim_win_close, win, true)
        end
    end
    vim.cmd('silent! only!')
    for _, buf in ipairs(buffers) do
        if vim.api.nvim_buf_is_valid(buf) then
            manager.detach(buf)
            pcall(vim.api.nvim_buf_delete, buf, { force = true })
        end
    end
    buffers = {}
    vim.o.columns = original_columns
    vim.system = original_system
    vim.wo[0].conceallevel = 0
    vim.wo[0].diff = false
    mdlive.setup({ debounce_ms = 0, mermaid = { enabled = 'auto' } })
end

local function extmarks(buf, row)
    if row then
        return vim.api.nvim_buf_get_extmarks(buf, Display.ns, { row, 0 }, { row, -1 }, { details = true })
    end
    return vim.api.nvim_buf_get_extmarks(buf, Display.ns, 0, -1, { details = true })
end

local function has_virt_text(marks, needle)
    for _, m in ipairs(marks) do
        local d = m[4]
        if d and d.virt_text then
            for _, chunk in ipairs(d.virt_text) do
                if chunk[1]:find(needle, 1, true) then
                    return true
                end
            end
        end
        if d and d.virt_lines then
            for _, line in ipairs(d.virt_lines) do
                for _, chunk in ipairs(line) do
                    if chunk[1]:find(needle, 1, true) then
                        return true
                    end
                end
            end
        end
    end
    return false
end

local function test(name, fn)
    reset()
    local ok, err = xpcall(fn, debug.traceback)
    inspect_mod.close()
    vim.system = original_system
    if ok then
        passed = passed + 1
        print('PASS [integration] ' .. name)
    else
        failures[#failures + 1] = name .. '\n' .. err
        print('FAIL [integration] ' .. name)
    end
end

test('trailing-edge scheduler never drops the final burst edit', function()
    local sched = Scheduler.new()
    local seen = {}
    for i = 1, 5 do
        sched:schedule(30, function()
            seen[#seen + 1] = i
        end)
    end
    assert(vim.wait(500, function()
        return #seen > 0
    end, 10))
    eq({ 5 }, seen, 'only trailing edit runs and is never dropped')
    sched:close()
end)

test('renders Codex-style elements, OSC 8 hyperlinks, and zero conceal_lines tables', function()
    vim.o.columns = 120
    local buf = make_buf({
        '# Heading One',
        '',
        '- Bullet item',
        '- [ ] Pending task',
        '- [x] Done task',
        '1. [x] Ordered task',
        '',
        '> [!NOTE]',
        '> Quote body',
        '',
        '---',
        '',
        'Check `inline` and [Neovim](https://neovim.io).',
        '',
        '| Name | Status | Notes |',
        '| :--- | :---: | ---: |',
        '| engine | `ready` | [doc](https://example.com) |',
        '| table | `ok` | 中文 |',
        '',
        '```lua',
        'local x = 1',
        '```',
        '',
        'Bottom cursor parking line',
    })
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 24, 0 })
    manager.render(buf, 0, true)

    local all = extmarks(buf)
    assert(#all > 0, 'expected extmarks')
    -- Verify zero conceal_lines anywhere in the buffer.
    for _, m in ipairs(all) do
        assert(m[4].conceal_lines == nil, 'table must not use conceal_lines')
    end

    assert(has_virt_text(extmarks(buf, 2), '•'), 'bullet rendered')
    assert(has_virt_text(extmarks(buf, 3), '☐'), 'unchecked box rendered')
    assert(has_virt_text(extmarks(buf, 4), '☑'), 'checked box rendered')
    assert(has_virt_text(extmarks(buf, 5), '☑'), 'ordered checkbox rendered')
    assert(has_virt_text(extmarks(buf, 7), '▎'), 'quote bar rendered')
    assert(has_virt_text(extmarks(buf, 7), 'NOTE'), 'callout label rendered')
    assert(has_virt_text(extmarks(buf, 10), '———'), 'Codex rule rendered')
    assert(has_virt_text(extmarks(buf, 15), '━━━'), 'Codex table header rule rendered')
    assert(has_virt_text(extmarks(buf, 16), '───'), 'Codex table body separator rendered')
    assert(has_virt_text(extmarks(buf, 19), '┌'), 'code box top border rendered')
    assert(has_virt_text(extmarks(buf, 21), '└'), 'code box bottom border rendered')

    -- Verify Neovim 0.13 OSC 8 url extmark on link.
    local found_url = false
    for _, m in ipairs(extmarks(buf, 12)) do
        if m[4].url == 'https://neovim.io' then
            found_url = true
            break
        end
    end
    assert(found_url, 'expected OSC 8 url extmark on Markdown link')
end)

test('native Neovim 0.13 multicursor anti-conceals all cursor rows and restores on clear', function()
    local buf = make_buf({
        '- item one',
        '- item two',
        '- item three',
        'parking line',
    })
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    manager.render(buf, 0, true)

    assert(has_virt_text(extmarks(buf, 0), '•'))
    assert(has_virt_text(extmarks(buf, 1), '•'))
    assert(has_virt_text(extmarks(buf, 2), '•'))

    -- Primary cursor on row 0, multicursor on row 2 -> both row 0 and row 2 anti-concealed, row 1 still rendered.
    local mc_ns = vim.api.nvim_create_namespace('nvim.multicursor')
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_buf_set_extmark(buf, mc_ns, 2, 0, {})
    vim.api.nvim_exec_autocmds('CmdAtom', { buffer = buf })

    assert(not has_virt_text(extmarks(buf, 0), '•'), 'primary cursor row concealed marks hidden')
    assert(has_virt_text(extmarks(buf, 1), '•'), 'unselected row stays rendered')
    assert(not has_virt_text(extmarks(buf, 2), '•'), 'multicursor row concealed marks hidden')

    -- Clear multicursor -> row 2 immediately re-renders.
    vim.api.nvim_buf_clear_namespace(buf, mc_ns, 0, -1)
    vim.api.nvim_exec_autocmds('CmdAtom', { buffer = buf })
    assert(has_virt_text(extmarks(buf, 2), '•'), 'cleared multicursor row re-rendered')

    -- Re-calling setup() must not wipe buffer-local CursorMoved autocmds on already-attached buffers.
    mdlive.setup({ debounce_ms = 0, mermaid = { enabled = 'auto' } })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.api.nvim_exec_autocmds('CursorMoved', { buffer = buf })
    assert(not has_virt_text(extmarks(buf, 1), '•'), 'buffer-local anti-conceal survives repeated setup()')
end)

test('inserting lines shifts cached row indices cleanly without orphaned extmarks', function()
    local buf = make_buf({
        'Top line',
        '',
        '- item below',
        'parking',
    })
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    manager.render(buf, 0, true)
    assert(has_virt_text(extmarks(buf, 2), '•'))

    -- Insert 2 lines at the top -> '- item below' moves from row 2 to row 4.
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { 'Inserted 1', 'Inserted 2' })
    vim.api.nvim_win_set_cursor(0, { 6, 0 })
    manager.render(buf, 0, true)

    assert(not has_virt_text(extmarks(buf, 2), '•'), 'no stale bullet left on old row 2')
    assert(has_virt_text(extmarks(buf, 4), '•'), 'bullet tracked on shifted row 4')

    -- Cursor moves to shifted row 4 -> O(1) diff hides it cleanly.
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    vim.api.nvim_exec_autocmds('CursorMoved', { buffer = buf })
    assert(not has_virt_text(extmarks(buf, 4), '•'), 'shifted row anti-conceals on cursor enter')
end)

test('autoread keeps rendering after an external rewrite', function()
    local path = vim.fn.tempname() .. '.md'
    vim.fn.writefile({ 'intro', '- old' }, path)
    vim.cmd.edit(vim.fn.fnameescape(path))
    local buf = vim.api.nvim_get_current_buf()
    buffers[#buffers + 1] = buf
    vim.bo[buf].autoread = true
    vim.bo[buf].filetype = 'markdown'
    assert(has_virt_text(extmarks(buf, 1), '•'))

    vim.fn.writefile({ 'intro', 'plain', '- new item' }, path)
    vim.cmd.checktime()
    vim.fn.delete(path)
    eq('plain', vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1], 'file was reloaded')
    assert(
        vim.wait(500, function()
            return has_virt_text(extmarks(buf, 2), '•')
        end),
        'new list item rendered after reload'
    )
    assert(not has_virt_text(extmarks(buf, 1), '•'), 'old bullet removed')
    eq(2, vim.wo.conceallevel)
end)

test('window conceallevel is saved and restored per window without leaking to non-markdown buffers', function()
    local plain = make_buf({ 'plain text' }, 'text')
    local md = make_buf({ '- item', 'tail' }, 'markdown')
    vim.wo[0].conceallevel = 0
    vim.api.nvim_set_current_buf(md)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    manager.render(md, 0, true)
    eq(2, vim.wo[0].conceallevel, 'markdown window enables conceallevel=2')

    local win = vim.api.nvim_get_current_win()
    local sidebar = vim.api.nvim_open_win(plain, false, { split = 'left' })
    vim.api.nvim_set_current_win(sidebar)
    eq(2, vim.wo[win].conceallevel, 'visible markdown keeps conceal when another window gains focus')
    vim.wo[sidebar].conceallevel = 0
    vim.api.nvim_set_current_buf(md)
    eq(2, vim.wo[sidebar].conceallevel, 'second view renders the same markdown buffer')
    vim.api.nvim_set_current_buf(plain)
    eq(0, vim.wo[sidebar].conceallevel, 'replacing one view restores its window options')
    eq(2, vim.wo[win].conceallevel, 'the remaining view still conceals markdown')
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_win_close(sidebar, true)

    mdlive.disable(md)
    eq(0, vim.wo[0].conceallevel, 'disable restores original conceallevel')

    mdlive.enable(md)
    eq(2, vim.wo[0].conceallevel, 're-enable restores conceallevel=2')

    vim.wo[0].diff = true
    vim.api.nvim_exec_autocmds('DiffUpdated', { buffer = md })
    eq(0, vim.wo[0].conceallevel, 'diff restores original conceallevel')
    eq(0, #extmarks(md), 'diff suspends rendering')

    vim.wo[0].diff = false
    vim.api.nvim_exec_autocmds('DiffUpdated', { buffer = md })
    eq(2, vim.wo[0].conceallevel, 'leaving diff restores conceallevel=2')
    assert(has_virt_text(extmarks(md, 0), '•'), 'leaving diff rebuilds cleared marks without edits or resizing')

    vim.api.nvim_set_current_buf(plain)
    eq(0, vim.wo[0].conceallevel, 'leaving markdown restores conceallevel on window')
end)

test('custom mdlive.register overrides built-in nodes by priority and supports unregister', function()
    mdlive.register({
        name = 'test.custom_rule',
        node_types = { 'thematic_break' },
        priority = 90,
        render = function(ctx)
            return {
                {
                    row = ctx.start_row,
                    col = 0,
                    end_row = ctx.start_row,
                    end_col = #(ctx.lines[1] or ''),
                    conceal = true,
                    opts = {
                        conceal = '',
                        virt_text = { { '=== CUSTOM ===', 'MdLiveRule' } },
                        virt_text_pos = 'inline',
                    },
                },
            },
                false
        end,
    })

    local buf = make_buf({ '---', 'tail' })
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    manager.render(buf, 0, true)
    assert(has_virt_text(extmarks(buf, 0), '=== CUSTOM ==='))

    mdlive.unregister('test.custom_rule')
    assert(has_virt_text(extmarks(buf, 0), '———'), 'falls back to built-in rule after unregister')
end)

test('inspect opens Key/Value card for table row and Target card for links, and copy_code strips prefixes', function()
    local buf = make_buf({
        '| Key | Value |',
        '| --- | --- |',
        '| engine | incremental |',
        '',
        'See [Docs](https://neovim.io/doc).',
        '',
        '>   ```lua',
        '>   local a = 1',
        '>     local b = 2',
        '>   ```',
    })
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 3, 2 })
    local win = inspect_mod.open(mdlive.config())
    assert(win and vim.api.nvim_win_is_valid(win), 'table inspect float opened')
    local flines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
    local joined = table.concat(flines, '\n')
    assert(joined:find('Key', 1, true) and joined:find('engine', 1, true), joined)
    assert(joined:find('Value', 1, true) and joined:find('incremental', 1, true), joined)
    inspect_mod.close()

    vim.api.nvim_win_set_cursor(0, { 5, 6 })
    local lwin = inspect_mod.open(mdlive.config())
    assert(lwin and vim.api.nvim_win_is_valid(lwin), 'link inspect float opened')
    local ltext = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(lwin), 0, -1, false), '\n')
    assert(ltext:find('https://neovim.io/doc', 1, true), ltext)
    inspect_mod.close()

    vim.api.nvim_win_set_cursor(0, { 8, 4 })
    local copied = require('mdlive.render.code').copy_under_cursor()
    assert(copied, 'copy_code succeeded')
    local reg = vim.fn.has('clipboard') == 1 and '+' or '"'
    eq({ 'local a = 1', '  local b = 2' }, vim.fn.getreg(reg, 1, true))
end)

test('Meruni never downloads implicitly and rejects SHA-256 mismatch cleanly', function()
    local stdpath = vim.fn.stdpath
    local data = vim.fn.tempname()
    local downloaded = nil
    vim.fn.stdpath = function(kind)
        return kind == 'data' and data or stdpath(kind)
    end
    vim.system = function(command, ...)
        if command[1] ~= 'curl' and command[1] ~= 'curl.exe' then
            return original_system(command, ...)
        end
        for i, arg in ipairs(command) do
            if arg == '--output' then
                downloaded = command[i + 1]
                vim.fn.writefile({ 'corrupt payload' }, downloaded)
            end
        end
        return {
            wait = function()
                return { code = 0, stdout = '', stderr = '' }
            end,
        }
    end

    local ok, err = xpcall(function()
        native.reset_loaded()
        mdlive.setup({ debounce_ms = 0, mermaid = { enabled = true, notice = true } })
        local buf = make_buf({ '```mermaid', 'graph LR', 'A-->B', '```', 'tail' })
        vim.api.nvim_set_current_buf(buf)
        vim.api.nvim_win_set_cursor(0, { 5, 0 })
        manager.render(buf, 0, true)

        eq(nil, downloaded, 'render must never download Meruni')
        assert(has_virt_text(extmarks(buf, 0), ':MdLive mermaid install'), 'missing notice shown when enabled=true')
        local inst_ok, inst_err = pcall(mdlive.mermaid.install)
        assert(not inst_ok and tostring(inst_err):find('SHA-256 mismatch', 1, true), tostring(inst_err))
        assert(downloaded ~= nil)
        eq({}, vim.fn.readdir(vim.fs.dirname(downloaded)), 'temp download removed after mismatch')
    end, debug.traceback)

    vim.fn.stdpath = stdpath
    vim.fn.delete(data, 'rf')
    native.reset_loaded()
    assert(ok, err)
end)

test('Meruni renderer caches Diagrams by source, closes evicted handles, and refreshes fence range directly', function()
    local orig_installed = native.is_installed
    local orig_load = native.load
    local parses, closed = 0, {}
    native.is_installed = function()
        return true, '/fake/meruni.so'
    end
    native.load = function()
        return {
            parse = function(source)
                parses = parses + 1
                local id = parses
                return {
                    render = function(_, opts)
                        if opts.columns < 20 then
                            return { error = { code = 'no_fit', columns = opts.columns } }
                        end
                        return {
                            diagnostics = {},
                            lines = {
                                {
                                    text = '┌─ ' .. source .. ' ─┐',
                                    spans = { { 0, #('┌─ ' .. source .. ' ─┐'), 'border' } },
                                },
                            },
                        }
                    end,
                    close = function()
                        closed[#closed + 1] = id
                    end,
                }
            end,
        }
    end

    local ok, err = xpcall(function()
        vim.o.columns = 80
        mdlive.setup({ debounce_ms = 0, mermaid = { enabled = 'auto', cache_size = 1, notice = true } })
        local buf = make_buf({
            '```mermaid',
            'A-->B',
            '```',
            '',
            'parking',
        })
        vim.api.nvim_set_current_buf(buf)
        vim.api.nvim_win_set_cursor(0, { 5, 0 })
        manager.render(buf, 0, true)

        assert(
            vim.wait(1000, function()
                return has_virt_text(extmarks(buf, 0), '┌─ A-->B ─┐')
            end, 10),
            'mermaid diagram rendered via direct range refresh'
        )
        eq(1, parses)

        -- Second distinct diagram evicts first (cache_size = 1) and explicitly closes its handle.
        local buf2 = make_buf({ '```mermaid', 'C-->D', '```', 'tail' })
        vim.api.nvim_set_current_buf(buf2)
        vim.api.nvim_win_set_cursor(0, { 4, 0 })
        manager.render(buf2, 0, true)
        assert(vim.wait(1000, function()
            return has_virt_text(extmarks(buf2, 0), '┌─ C-->D ─┐')
        end, 10))
        eq({ 1 }, closed, 'evicted Meruni Diagram handle explicitly closed')
    end, debug.traceback)

    native.is_installed = orig_installed
    native.load = orig_load
    require('mdlive.mermaid').dispose()
    assert(ok, err)
end)

test('wide table wraps without conceal_lines, suppresses ghost icons, and scrolls 80 steps cleanly', function()
    vim.o.columns = 56
    vim.o.lines = 16
    vim.wo[0].smoothscroll = true
    vim.wo[0].scrolloff = 5
    mdlive.setup({
        debounce_ms = 0,
        table = { style = 'codex', overflow = 'wrap', row_separator = true },
        link = {
            icons = {
                local_file = { pattern = '^[^:#]+$', icon = '󰈙 ', priority = 0 },
            },
        },
        mermaid = { enabled = 'auto' },
    })

    local lines = {
        '| 名称 | 状态 | 说明 |',
        '| --- | --- | --- |',
    }
    for i = 1, 20 do
        lines[#lines + 1] = ('| item%02d | 等待外部 | 这是足够长的前缀说明文字用来占满第一行然后还有 [链接%02d](file.md) 末尾文字 |'):format(
            i,
            i
        )
    end
    lines[#lines + 1] = ''
    lines[#lines + 1] = 'parking'

    local buf = make_buf(lines)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { #lines, 0 })
    manager.render(buf, 0, true)

    -- 1. Zero conceal_lines anywhere and continuation virt_lines present on wrapped body rows.
    local all = extmarks(buf)
    for _, m in ipairs(all) do
        assert(m[4].conceal_lines == nil, 'wrapped table must never use conceal_lines')
    end
    local row2_marks = extmarks(buf, 2)
    assert(has_virt_text(row2_marks, '链接01'), 'overflowed link wrapped into continuation virt_lines')
    -- Verify link icon did NOT ghost on Line 1 (its only appearance should be in virt_lines, not inline virt_text).
    for _, m in ipairs(row2_marks) do
        if m[4].virt_text then
            for _, chunk in ipairs(m[4].virt_text) do
                assert(not chunk[1]:find('󰈙', 1, true), 'link icon must not ghost on Line 1')
            end
        end
    end

    -- 2. Truncate mode emits '…' and zero continuation virt_lines (only body rule separator).
    mdlive.setup({ debounce_ms = 0, table = { style = 'codex', overflow = 'truncate', row_separator = true } })
    manager.render(buf, 0, true)
    assert(has_virt_text(extmarks(buf, 2), '…'), 'truncate mode renders ellipsis')
    assert(not has_virt_text(extmarks(buf, 2), '末尾文字'), 'truncate mode emits no wrapped tail')

    -- 3. Switch back to wrap mode and stress-test 80 bidirectional scroll steps + redraw!.
    mdlive.setup({ debounce_ms = 0, table = { style = 'codex', overflow = 'wrap', row_separator = true } })
    manager.render(buf, 0, true)
    local function check_no_duplicates(step)
        vim.cmd('redraw!')
        local seen = {}
        for r = 1, vim.o.lines - 2 do
            local s = {}
            for c = 1, vim.o.columns do
                s[c] = vim.fn.screenstring(r, c)
            end
            local text = table.concat(s):gsub('%s+$', '')
            local id = text:match('item(%d%d)')
            if id then
                assert(not seen[id], ('duplicate row item%s at %s'):format(id, step))
                seen[id] = r
            end
        end
    end
    vim.cmd('normal! G')
    for i = 1, 40 do
        vim.cmd('normal! 2\25')
        check_no_duplicates('up-' .. i)
    end
    eq(1, vim.fn.winsaveview().topline, 'scroll up reaches top without bounce')
    for i = 1, 40 do
        vim.cmd('normal! 2\5')
        check_no_duplicates('down-' .. i)
    end
    vim.wo[0].smoothscroll = false
    vim.wo[0].scrolloff = 0
end)

test(
    'link icons stay cohesive across local files, anchors, web links, and images even with mini.icons loaded',
    function()
        local icons = require('mdlive.icons')
        local orig_mini = package.loaded['mini.icons']
        package.loaded['mini.icons'] = {
            get = function(category, key)
                if category == 'file' and key:match('%.md$') then
                    return '󰍔', 'MiniIconsGrey', false
                end
                return '󰈔', 'MiniIconsGrey', true
            end,
        }

        local ok, err = xpcall(function()
            -- Highlights: link text and link/image icons share link fg without underline.
            local link_hl = vim.api.nvim_get_hl(0, { name = 'MdLiveLink', link = false })
            local icon_hl = vim.api.nvim_get_hl(0, { name = 'MdLiveLinkIcon', link = false })
            local img_hl = vim.api.nvim_get_hl(0, { name = 'MdLiveImageIcon', link = false })
            assert(not link_hl.underline, 'MdLiveLink is not underlined by default')
            assert(not icon_hl.underline, 'MdLiveLinkIcon must not underline the icon')
            assert(not img_hl.underline, 'MdLiveImageIcon must not underline the icon')
            eq(link_hl.fg, icon_hl.fg, 'MdLiveLinkIcon matches MdLiveLink foreground')
            eq(icon_hl.fg, img_hl.fg, 'MdLiveImageIcon matches MdLiveLinkIcon foreground')

            -- icons.resolve('auto', 'file', ...) filters anchors & default fallbacks and strips #fragment.
            local a_icon, a_hl = icons.resolve('auto', 'file', '#1-系统全局')
            eq({ nil, nil }, { a_icon, a_hl }, 'anchor must not fall back to mini.icons default file icon')
            local f_icon, f_hl = icons.resolve('auto', 'file', 'README.md#section')
            eq({ '󰍔', 'MiniIconsGrey' }, { f_icon, f_hl }, 'file lookup strips #fragment before matching')

            local function collect_inline_icons(buf, row)
                local found = {}
                for _, m in ipairs(extmarks(buf, row)) do
                    local d = m[4]
                    if d and d.virt_text and d.virt_text_pos == 'inline' then
                        for _, chunk in ipairs(d.virt_text) do
                            found[#found + 1] = chunk
                        end
                    end
                end
                return found
            end

            local configs = {
                true,
                { local_file = { pattern = '^[^:#]+$', icon = '󰈙 ', priority = 0 } },
            }
            for _, icons_cfg in ipairs(configs) do
                mdlive.setup({ debounce_ms = 0, link = { icons = icons_cfg }, mermaid = { enabled = 'auto' } })
                local buf = make_buf({
                    '见 [GLOSSARY.md](GLOSSARY.md)',
                    '1. [系统全局](#1-系统全局)',
                    '见 [说明](./README.md#sec)',
                    '见 [Example](https://example.com)',
                    '见 [Neovim](https://neovim.io)',
                    '![架构](arch.png)',
                    '见 <https://github.com/weihyo/mdlive.nvim> 和 <hi@example.com>',
                    'parking',
                })
                vim.api.nvim_set_current_buf(buf)
                vim.api.nvim_win_set_cursor(0, { 8, 0 })
                manager.render(buf, 0, true)

                eq({ { '󰈙 ', 'MdLiveLinkIcon' } }, collect_inline_icons(buf, 0), 'local file icon')
                eq(
                    { { '󰐣 ', 'MdLiveLinkIcon' } },
                    collect_inline_icons(buf, 1),
                    'in-document anchor resolves built-in icon and never leaks mini.icons'
                )
                eq({ { '󰈙 ', 'MdLiveLinkIcon' } }, collect_inline_icons(buf, 2), 'local file with #fragment icon')
                eq({ { '󰖟 ', 'MdLiveLinkIcon' } }, collect_inline_icons(buf, 3), 'generic web link icon')
                eq({ { ' ', 'MdLiveLinkIcon' } }, collect_inline_icons(buf, 4), 'built-in site icon')
                eq({ { '󰥶 ', 'MdLiveImageIcon' } }, collect_inline_icons(buf, 5), 'image link icon')
                eq(
                    { { '󰊤 ', 'MdLiveLinkIcon' }, { '󰇮 ', 'MdLiveLinkIcon' } },
                    collect_inline_icons(buf, 6),
                    'uri and email autolinks resolve site and email icons'
                )

                local autolink_urls = {}
                local concealed_angles = 0
                for _, m in ipairs(extmarks(buf, 6)) do
                    local d = m[4]
                    if d and d.url then
                        autolink_urls[#autolink_urls + 1] = d.url
                    end
                    if d and d.conceal == '' then
                        concealed_angles = concealed_angles + 1
                    end
                end
                eq(
                    { 'https://github.com/weihyo/mdlive.nvim', 'mailto:hi@example.com' },
                    autolink_urls,
                    'autolinks emit OSC 8 urls'
                )
                eq(4, concealed_angles, 'autolink angle brackets are concealed')
            end

            -- Custom site highlight propagates to the rendered inline icon extmark.
            mdlive.setup({
                debounce_ms = 0,
                link = { icons = { github = { highlight = 'DiagnosticOk' } } },
                mermaid = { enabled = 'auto' },
            })
            local site_buf = make_buf({
                'See [repo](https://github.com/weihyo/mdlive.nvim)',
                'parking',
            })
            vim.api.nvim_set_current_buf(site_buf)
            vim.api.nvim_win_set_cursor(0, { 2, 0 })
            manager.render(site_buf, 0, true)
            eq({ { '󰊤 ', 'DiagnosticOk' } }, collect_inline_icons(site_buf, 0), 'custom site highlight')
        end, debug.traceback)

        package.loaded['mini.icons'] = orig_mini
        assert(ok, err)
    end
)

test('empty-alt images render fallback labels across prose, tables, icons, and anti-conceal', function()
    local function collect_inline_virt(buf, row)
        local found = {}
        for _, m in ipairs(extmarks(buf, row)) do
            local d = m[4]
            if d and d.virt_text and d.virt_text_pos == 'inline' then
                for _, chunk in ipairs(d.virt_text) do
                    found[#found + 1] = chunk
                end
            end
        end
        return found
    end

    -- Default config (icons = false) with active Treesitter highlighting.
    local buf = make_buf({
        '![](docs/arch.png)',
        '![  ](assets/hero.png?v=1)',
        '![]()',
        '![][ref]',
        '[ref]: docs/ref.png',
        'parking',
    })
    vim.treesitter.start(buf, 'markdown')
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 6, 0 })
    manager.invalidate_all()

    eq({ { 'arch.png', 'MdLiveLink' } }, collect_inline_virt(buf, 0), 'empty alt falls back to filename')
    eq({ { 'hero.png', 'MdLiveLink' } }, collect_inline_virt(buf, 1), 'whitespace alt falls back to filename')
    eq({ { 'image', 'MdLiveLink' } }, collect_inline_virt(buf, 2), 'empty image falls back to generic label')
    eq({}, collect_inline_virt(buf, 3), 'reference image keeps its visible [ref] label')

    local whitespace_concealed = false
    for _, m in ipairs(extmarks(buf, 1)) do
        local d = m[4]
        if d and d.conceal == '' and m[3] == 2 and d.end_col == 4 then
            whitespace_concealed = true
        end
        assert(not (d and d.url), 'images must not emit OSC 8 hyperlinks')
    end
    assert(whitespace_concealed, 'whitespace-only alt text is concealed under Treesitter highlighting')

    -- Anti-conceal removes fallback marks when cursor enters the image row.
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    manager.render(buf, 0, true)
    eq({}, collect_inline_virt(buf, 0), 'cursor anti-conceal hides fallback label')

    -- Inspect float treats whitespace-only alt as empty.
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local win = inspect_mod.open()
    assert(win and vim.api.nvim_win_is_valid(win), 'inspect opens on whitespace-alt image')
    local inspect_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
    assert(table.concat(inspect_lines, '\n'):find('(empty)', 1, true), vim.inspect(inspect_lines))
    inspect_mod.close()

    -- Icons enabled: icon precedes fallback label in both prose and narrow wrapped tables.
    mdlive.setup({ debounce_ms = 0, link = { icons = true }, mermaid = { enabled = 'auto' } })
    local icon_buf = make_buf({
        '![](docs/arch.png)',
        '| Key | Preview |',
        '| --- | --- |',
        '| shot | ![](very-long-diagram-name.png) |',
        'parking',
    })
    vim.treesitter.start(icon_buf, 'markdown')
    vim.api.nvim_set_current_buf(icon_buf)
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    manager.invalidate_all()
    eq(
        { { '󰥶 ', 'MdLiveImageIcon' }, { 'arch.png', 'MdLiveLink' } },
        collect_inline_virt(icon_buf, 0),
        'icon precedes fallback label'
    )
    assert(has_virt_text(extmarks(icon_buf, 3), 'very-long-diagram-name.png'), 'table cell renders fallback label')

    -- Narrow table with wrap must keep an oversize single-image cell visible on line 1.
    mdlive.setup({ debounce_ms = 0, link = { icons = false }, mermaid = { enabled = 'auto' } })
    vim.o.columns = 24
    manager.invalidate_all()
    assert(
        has_virt_text(extmarks(icon_buf, 3), 'very-long-diagram-name.png'),
        'narrow wrapped table preserves single empty-alt image fallback'
    )

    -- Without Treesitter highlighting: hide_destination controls fallback insertion.
    vim.o.columns = original_columns
    mdlive.setup({
        debounce_ms = 0,
        link = { icons = false, hide_destination = false },
        mermaid = { enabled = 'auto' },
    })
    local plain_buf = make_buf({ '![](docs/arch.png)', 'parking' })
    vim.api.nvim_set_current_buf(plain_buf)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    manager.render(plain_buf, 0, true)
    eq({}, collect_inline_virt(plain_buf, 0), 'raw image stays untouched when neither TS nor hide_destination conceals')

    mdlive.setup({
        debounce_ms = 0,
        link = { icons = false, hide_destination = true },
        mermaid = { enabled = 'auto' },
    })
    manager.render(plain_buf, 0, true)
    eq(
        { { 'arch.png', 'MdLiveLink' } },
        collect_inline_virt(plain_buf, 0),
        'fallback label renders when hide_destination conceals without TS'
    )
end)

test('Vimdoc builds helptags without changing the checkout', function()
    local dir = vim.fn.tempname()
    assert(vim.fn.mkdir(dir) == 1)
    for _, path in ipairs(vim.fn.glob('doc/*.txt', false, true)) do
        assert(vim.uv.fs_copyfile(path, vim.fs.joinpath(dir, vim.fs.basename(path))))
    end
    vim.cmd.helptags(vim.fn.fnameescape(dir))
    eq(1, vim.fn.filereadable(vim.fs.joinpath(dir, 'tags')))
end)

test('checkhealth mdlive passes on Neovim 0.13 without errors', function()
    local errs, oks = {}, {}
    local orig = vim.health
    vim.health = {
        start = function() end,
        ok = function(m)
            oks[#oks + 1] = m
        end,
        info = function() end,
        warn = function() end,
        error = function(m)
            errs[#errs + 1] = m
        end,
    }
    local ok, err = pcall(require('mdlive.health').check)
    vim.health = orig
    assert(ok, err)
    eq({}, errs)
    assert(#oks >= 3, vim.inspect(oks))
end)

if #failures > 0 then
    io.stderr:write(table.concat(failures, '\n\n') .. '\n')
    vim.cmd('cquit 1')
else
    print(('All %d integration tests passed'):format(passed))
    vim.cmd('qa!')
end
