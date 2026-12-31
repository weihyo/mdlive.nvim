vim.opt.runtimepath:prepend(vim.fn.getcwd())

local code_layout = require('mdlive.layout.code')
local container = require('mdlive.layout.container')
local dirty = require('mdlive.engine.dirty')
local hidden = require('mdlive.layout.hidden')
local inline = require('mdlive.render.inline')
local table_layout = require('mdlive.layout.table')
local width = require('mdlive.layout.width')

local failures, passed = {}, 0

local function eq(expected, actual, msg)
    assert(
        vim.deep_equal(expected, actual),
        (msg and (msg .. ': ') or '') .. 'expected ' .. vim.inspect(expected) .. ', got ' .. vim.inspect(actual)
    )
end

local function test(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if ok then
        passed = passed + 1
        print('PASS [unit] ' .. name)
    else
        failures[#failures + 1] = name .. '\n' .. err
        print('FAIL [unit] ' .. name)
    end
end

test('visual_width accounts for CJK, inline conceals, and icon insertions', function()
    local line = '| **中文** | [文档](https://example.com/very/long/path) |'
    -- '**' at [2,4) and [10,12) concealed; '[' at [15,16), '](https://...)' at [22,55) concealed; icon '+2' at 16
    local adjs = {
        { start_col = 2, end_col = 4, replace_width = 0 },
        { start_col = 10, end_col = 12, replace_width = 0 },
        { start_col = 15, end_col = 16, replace_width = 0 },
        { start_col = 16, end_col = 16, replace_width = 2 },
        { start_col = 22, end_col = 55, replace_width = 0 },
    }
    -- Cell 1: '**中文**' -> '中文' = 4 display cells
    eq(4, width.visual_width(line, 2, 12, adjs))
    -- Cell 2: '[文档](https://...)' + 2-cell icon -> 2 + 4 = 6 display cells
    eq(6, width.visual_width(line, 15, 55, adjs))
end)

test('truncate and wrap_text respect CJK display columns without splitting UTF-8', function()
    eq('中文…', width.truncate('中文测试文本', 5, '…'))
    local wrapped = width.wrap_text('hello world 中文测试段落', 10)
    assert(#wrapped >= 3, vim.inspect(wrapped))
    for _, line in ipairs(wrapped) do
        assert(width.display_width(line) <= 10, 'exceeded width: ' .. line)
    end
end)

test('table codex and grid layouts match rule widths to the exact cell', function()
    local model = {
        alignments = { 'left', 'center', 'right' },
        header = {
            row = 0,
            start_col = 0,
            end_col = 24,
            prefix = '',
            cells = {
                { raw_start = 1, raw_end = 7, content_start = 2, content_end = 6, text = 'Name', visual_width = 4 },
                { raw_start = 8, raw_end = 16, content_start = 9, content_end = 15, text = 'Status', visual_width = 6 },
                {
                    raw_start = 17,
                    raw_end = 23,
                    content_start = 18,
                    content_end = 22,
                    text = '数量',
                    visual_width = 4,
                },
            },
        },
        delimiter = { row = 1, start_col = 0, end_col = 23, prefix = '' },
        rows = {
            {
                row = 2,
                start_col = 0,
                end_col = 20,
                prefix = '',
                cells = {
                    { raw_start = 1, raw_end = 4, content_start = 2, content_end = 3, text = 'a', visual_width = 1 },
                    { raw_start = 5, raw_end = 6, content_start = 5, content_end = 5, text = '', visual_width = 0 },
                    {
                        raw_start = 7,
                        raw_end = 12,
                        content_start = 8,
                        content_end = 11,
                        text = '123',
                        visual_width = 3,
                    },
                },
            },
            -- Ragged row with only 1 cell
            {
                row = 3,
                start_col = 0,
                end_col = 6,
                prefix = '',
                cells = {
                    { raw_start = 1, raw_end = 5, content_start = 2, content_end = 4, text = 'ok', visual_width = 2 },
                },
            },
        },
    }

    local function rendered_row_width(row, plan)
        local reps = table_layout.row_replacements(row, plan, 'Border')
        local total = 0
        for _, rep in ipairs(reps) do
            for _, chunk in ipairs(rep.chunks) do
                total = total + width.display_width(chunk[1])
            end
        end
        for _, cell in ipairs(row.cells) do
            total = total + cell.visual_width
        end
        return total
    end

    local codex_plan = table_layout.plan(model, {
        style = 'codex',
        column_gap = 2,
        cell_padding = 1,
        available_width = 80,
    })
    eq(false, codex_plan.overflow)
    local codex_rule = table_layout.codex_rule(codex_plan.col_widths, 1, 2, '━')
    eq(codex_plan.total_width, width.display_width(codex_rule), 'codex rule width')
    eq(codex_plan.total_width, rendered_row_width(model.header, codex_plan), 'codex header width')
    eq(codex_plan.total_width, rendered_row_width(model.rows[1], codex_plan), 'codex empty-cell row width')
    eq(codex_plan.total_width, rendered_row_width(model.rows[2], codex_plan), 'codex ragged row width')

    local grid_plan = table_layout.plan(model, {
        style = 'grid',
        column_gap = 2,
        cell_padding = 1,
        available_width = 80,
    })
    eq(false, grid_plan.overflow)
    local top_rule = table_layout.grid_rule(grid_plan.col_widths, 1, '┌', '┬', '┐', '─')
    eq(grid_plan.total_width, width.display_width(top_rule), 'grid top border width')
    eq(grid_plan.total_width, rendered_row_width(model.header, grid_plan), 'grid header width')
    eq(grid_plan.total_width, rendered_row_width(model.rows[1], grid_plan), 'grid empty-cell row width')
    eq(grid_plan.total_width, rendered_row_width(model.rows[2], grid_plan), 'grid ragged row width')

    local narrow_plan = table_layout.plan(model, {
        style = 'codex',
        overflow = 'compact',
        column_gap = 2,
        cell_padding = 1,
        available_width = 12,
    })
    eq(true, narrow_plan.overflow)
end)

test('table allocate_widths protects compact columns before water-filling narrative columns', function()
    -- Natural: [26, 8, 10, 56], budget=82 -> compact cols (8, 10) stay full, 26 stays full, 56 shrinks to 38
    eq({ 26, 8, 10, 38 }, table_layout.allocate_widths({ 26, 8, 10, 56 }, 82, 6))
    -- Extreme narrow: 4 cols * min 6 = 24 > budget 18 -> nil (compact fallback)
    eq(nil, table_layout.allocate_widths({ 20, 20, 20, 20 }, 18, 6))
end)

test('table plan_row wraps and truncates wide cells with exact single-cell width alignment', function()
    local long_text = '第一段很长的说明文字第二段继续说明'
    local line = '| alpha | ' .. long_text .. ' | ready |'
    local d_start = line:find('第一段') - 1
    local d_end = d_start + #long_text
    local s_start = line:find('ready') - 1
    local row = {
        row = 2,
        start_col = 0,
        end_col = #line,
        prefix = '',
        cells = {
            { raw_start = 1, raw_end = 8, content_start = 2, content_end = 7, text = 'alpha', visual_width = 5 },
            {
                raw_start = 9,
                raw_end = d_end + 1,
                content_start = d_start,
                content_end = d_end,
                text = long_text,
                visual_width = width.display_width(long_text),
            },
            {
                raw_start = s_start - 1,
                raw_end = s_start + 6,
                content_start = s_start,
                content_end = s_start + 5,
                text = 'ready',
                visual_width = 5,
            },
        },
    }
    local model = {
        alignments = { 'left', 'left', 'left' },
        header = {
            row = 0,
            start_col = 0,
            end_col = 20,
            prefix = '',
            cells = {
                { raw_start = 1, raw_end = 6, content_start = 2, content_end = 5, text = 'Col', visual_width = 3 },
                { raw_start = 7, raw_end = 13, content_start = 8, content_end = 12, text = 'Desc', visual_width = 4 },
                { raw_start = 14, raw_end = 19, content_start = 15, content_end = 18, text = 'Sts', visual_width = 3 },
            },
        },
        delimiter = { row = 1, start_col = 0, end_col = 19, prefix = '' },
        rows = { row },
    }

    -- Wrap mode at available_width=36 -> col widths = [5, 16, 5], total_width = 36
    local wrap_plan = table_layout.plan(model, {
        style = 'codex',
        overflow = 'wrap',
        min_column_width = 6,
        column_gap = 2,
        cell_padding = 1,
        available_width = 36,
    })
    eq(false, wrap_plan.overflow)
    eq('wrap', wrap_plan.overflow_mode)
    eq({ 5, 16, 5 }, wrap_plan.col_widths)

    local cps = table_layout.plan_row(row, wrap_plan)
    assert(cps[2].line1_end < d_end and cps[2].line1_width <= 16, vim.inspect(cps[2]))
    assert(#cps[2].extra_lines >= 2, 'long cell wrapped onto continuation lines')
    local virt = table_layout.continuation_virt_lines(cps, wrap_plan, 'Border', {})
    eq(#cps[2].extra_lines, #virt)
    for _, vline in ipairs(virt) do
        local w = 0
        for _, chunk in ipairs(vline) do
            w = w + width.display_width(chunk[1])
        end
        assert(w <= wrap_plan.total_width, 'continuation line exceeds total_width: ' .. w)
    end

    -- Truncate mode at available_width=36 -> strictly 0 extra lines, '…' emitted in gap
    local trunc_plan = table_layout.plan(model, {
        style = 'codex',
        overflow = 'truncate',
        min_column_width = 6,
        column_gap = 2,
        cell_padding = 1,
        available_width = 36,
    })
    local tcps = table_layout.plan_row(row, trunc_plan)
    eq(true, tcps[2].truncated)
    eq(0, #tcps[2].extra_lines)
    local treps = table_layout.row_replacements(row, trunc_plan, 'Border', tcps)
    eq('…', treps[3].chunks[1][1], 'ellipsis emitted right after truncated cell')

    -- Kinsoku: closing CJK punctuation should not start a wrapped continuation line.
    local kin_text = '公开测试或发布，核实入口。'
    local kin_cell = {
        raw_start = 0,
        raw_end = #kin_text,
        content_start = 0,
        content_end = #kin_text,
        text = kin_text,
        visual_width = width.display_width(kin_text),
    }
    local kcp = table_layout.plan_cell(kin_cell, 14, 'wrap')
    assert(#kcp.extra_lines >= 1)
    assert(not vim.startswith(kcp.extra_lines[1].chunks[1][1], '，'), vim.inspect(kcp.extra_lines))
end)

test('table format_record_card switches between inline and stacked modes cleanly', function()
    local wide = table_layout.format_record_card({ 'Name', 'Notes' }, { 'mdlive', 'In-place renderer' }, 60)
    assert(wide[1].text:find('Name', 1, true) and wide[1].text:find('mdlive', 1, true), wide[1].text)
    local narrow = table_layout.format_record_card({ 'VeryLongHeaderName' }, { 'Some value text' }, 24)
    assert(narrow[1].text:find('VeryLongHeaderName', 1, true), narrow[1].text)
    assert(narrow[2].text:find('Some value', 1, true), narrow[2].text)
end)

test('code layout frames box, degrades on narrow viewport, and supports minimal/block styles', function()
    local base = {
        lines = { '```lua', 'local x = 1', '```' },
        first_row = 0,
        col = 0,
        last_col = 0,
        info = 'lua',
        available_width = 60,
        style = 'box',
        border_hl = 'MdLiveCodeBorder',
        label_hl = 'MdLiveCodeLabel',
        block_hl = 'MdLiveCodeBlock',
    }
    local box_marks = code_layout.plan(base)
    assert(box_marks and #box_marks == 4, 'top + left + right + bottom')
    eq('┌', box_marks[1].opts.virt_text[1][1])
    assert(box_marks[4].opts.virt_text[1][1]:find('└', 1, true))

    -- Narrow viewport degenerates box into top + bottom rules only (2 marks).
    local narrow = vim.tbl_extend('force', {}, base, { available_width = 12 })
    local narrow_marks = code_layout.plan(narrow)
    assert(narrow_marks and #narrow_marks == 2, 'narrow box degrades to top/bottom rules')
    assert(not narrow_marks[1].opts.virt_text[1][1]:find('┌', 1, true))

    -- Minimal style never emits left/right vertical bars.
    local minimal = vim.tbl_extend('force', {}, base, { style = 'minimal' })
    local min_marks = code_layout.plan(minimal)
    assert(min_marks and #min_marks == 2)

    -- Block style applies hl_eol background across body lines.
    local block = vim.tbl_extend('force', {}, base, { style = 'block' })
    local blk_marks = code_layout.plan(block)
    assert(blk_marks and #blk_marks == 3 and blk_marks[2].opts.hl_eol == true)
end)

test('container strip_code_lines removes blockquote and fence indentation while preserving code indent', function()
    local stripped = container.strip_code_lines(
        { '>   local a = 1', '>     local b = 2', '>' },
        10,
        { [11] = 2, [12] = 2, [13] = 1 },
        2
    )
    eq({ 'local a = 1', '  local b = 2', '' }, stripped)
end)

test('hidden rows and symmetric_diff handle multicursor, visual range, and block groups', function()
    local groups = { { id = 'g1', start_row = 10, end_row = 14 } }
    local h1 = hidden.compute_rows({ 2, 11 }, nil, 0, 0, groups)
    eq({ [2] = true, [10] = true, [11] = true, [12] = true, [13] = true, [14] = true }, h1)

    local h2 = hidden.compute_rows({ 3 }, { 5, 6 }, 0, 0, groups)
    eq({ [3] = true, [5] = true, [6] = true }, h2)

    local to_hide, to_show = hidden.symmetric_diff(h1, h2)
    eq({ 3, 5, 6 }, to_hide)
    eq({ 2, 10, 11, 12, 13, 14 }, to_show)
end)

test('dirty.coalesce merges overlapping and adjacent row intervals', function()
    eq({ { 0, 5 }, { 8, 12 } }, dirty.coalesce({ { 3, 5 }, { 0, 2 }, { 10, 12 }, { 8, 10 } }))
end)

test('inline.classify_link and resolve_link_icon use one cohesive system without misclassifying anchors', function()
    local function classify(dest, is_image)
        local kind, target = inline.classify_link(dest, is_image)
        return { kind, target }
    end
    eq({ 'anchor', '#1-系统全局' }, classify('#1-系统全局'))
    eq({ 'file', 'GLOSSARY.md' }, classify('GLOSSARY.md'))
    eq({ 'file', './README.md' }, classify('./README.md#usage'))
    eq({ 'file', '/tmp/a.md' }, classify('file:///tmp/a.md#top'))
    eq({ 'file', 'C:/docs/a.md' }, classify('C:/docs/a.md#sec'))
    eq({ 'file', './my notes.md' }, classify('<./my notes.md#sec>'))
    eq({ 'web', 'https://neovim.io' }, classify('https://neovim.io'))
    eq({ 'email', 'mailto:hi@example.com' }, classify('mailto:hi@example.com'))
    eq({ 'uri', 'obsidian://open?vault=x' }, classify('obsidian://open?vault=x'))
    eq({ 'image', 'arch.png' }, classify('arch.png', true))
    eq({ 'none', '' }, classify(''))
    eq({ 'none', '' }, classify('file://'))

    local function resolve(dest, is_image, icons_cfg, provider)
        local icon, hl = inline.resolve_link_icon(dest, is_image, { icons = icons_cfg }, provider or 'auto')
        return { icon, hl }
    end

    eq({ nil, nil }, resolve('GLOSSARY.md', false, false))
    eq({ '󰐣 ', 'MdLiveLinkIcon' }, resolve('#1-系统全局', false, true))
    eq({ '󰈙 ', 'MdLiveLinkIcon' }, resolve('GLOSSARY.md', false, true))
    eq({ '󰈙 ', 'MdLiveLinkIcon' }, resolve('./README.md#usage', false, true))
    eq({ '󰖟 ', 'MdLiveLinkIcon' }, resolve('https://example.com', false, true))
    eq({ ' ', 'MdLiveLinkIcon' }, resolve('https://neovim.io', false, true))
    eq({ '󰇮 ', 'MdLiveLinkIcon' }, resolve('mailto:hi@example.com', false, true))
    eq({ '󰌹 ', 'MdLiveLinkIcon' }, resolve('obsidian://open', false, true))
    eq({ '󰥶 ', 'MdLiveImageIcon' }, resolve('arch.png', true, true))

    -- Pattern rules must not leak anchors or hijack images.
    local rule_cfg = {
        local_file = { pattern = '^[^:#]+$', icon = '󰈙 ', priority = 0 },
        skip_internal = { pattern = '^https://internal%.local', icon = false, priority = 10 },
    }
    eq({ '󰈙 ', 'MdLiveLinkIcon' }, resolve('GLOSSARY.md', false, rule_cfg))
    eq({ '󰐣 ', 'MdLiveLinkIcon' }, resolve('#1-系统全局', false, rule_cfg))
    eq({ '󰈙 ', 'MdLiveLinkIcon' }, resolve('./README.md#sec', false, rule_cfg))
    eq({ '󰥶 ', 'MdLiveImageIcon' }, resolve('arch.png', true, rule_cfg))
    eq({ nil, nil }, resolve('https://internal.local/doc', false, rule_cfg))

    -- Semantic overrides work for replacing or disabling specific kinds.
    eq({ '§ ', 'MdLiveLinkIcon' }, resolve('#1-系统全局', false, { anchor = '§ ' }))
    eq({ nil, nil }, resolve('#1-系统全局', false, { anchor = false }))
    eq({ nil, nil }, resolve('https://neovim.io', false, { web = false }))
    eq({ nil, nil }, resolve('arch.png', true, { image = false }))

    -- Custom icon_provider function receives cleaned file path / link target and is skipped for anchors.
    local calls = {}
    local function custom_provider(kind, key)
        calls[#calls + 1] = { kind, key }
        if kind == 'file' then
            return 'F', 'CustomFileHl'
        end
        return 'L', nil
    end
    eq({ 'F ', 'CustomFileHl' }, resolve('./README.md#sec', false, true, custom_provider))
    eq({ 'L ', 'MdLiveLinkIcon' }, resolve('https://neovim.io', false, true, custom_provider))
    eq({ '󰐣 ', 'MdLiveLinkIcon' }, resolve('#1-系统全局', false, true, custom_provider))
    eq({ { 'file', './README.md' }, { 'link', 'https://neovim.io' } }, calls)
end)

test('inline.resolve_link_icon matches built-in sites, rule kinds, overrides, and URL boundaries', function()
    local function resolve(dest, is_image, icons_cfg)
        local icon, hl = inline.resolve_link_icon(dest, is_image or false, { icons = icons_cfg }, 'auto')
        return { icon, hl }
    end

    -- Built-in websites match domains, subdomains, ports, and uppercase hosts.
    eq({ '󰊤 ', 'MdLiveLinkIcon' }, resolve('https://github.com/weihyo/mdlive.nvim', false, true))
    eq({ '󰊤 ', 'MdLiveLinkIcon' }, resolve('https://docs.github.com:443/en', false, true))
    eq({ '󰊤 ', 'MdLiveLinkIcon' }, resolve('HTTPS://WWW.GitHub.COM/org/repo', false, true))
    eq({ '󰗃 ', 'MdLiveLinkIcon' }, resolve('https://youtu.be/abc', false, true))
    eq({ '󰗃 ', 'MdLiveLinkIcon' }, resolve('https://music.youtube.com/watch?v=1', false, true))
    eq({ '󰖬 ', 'MdLiveLinkIcon' }, resolve('https://en.wikipedia.org/wiki/Lua', false, true))

    -- Host-boundary matching avoids false positives and never hijacks images.
    eq({ '󰖟 ', 'MdLiveLinkIcon' }, resolve('https://evilgithub.com/repo', false, true))
    eq({ '󰖟 ', 'MdLiveLinkIcon' }, resolve('https://github.com.evil.com/repo', false, true))
    eq({ '󰖟 ', 'MdLiveLinkIcon' }, resolve('https://example.com/foo.github.com', false, true))
    eq({ '󰖟 ', 'MdLiveLinkIcon' }, resolve('https://matrix.com/room', false, true))
    eq({ '󰥶 ', 'MdLiveImageIcon' }, resolve('https://github.com/logo.png', true, true))

    -- Site overrides, fallback disabling, suppression, and generic web fallback.
    eq({ 'GH ', 'MdLiveLinkIcon' }, resolve('https://github.com/a/b', false, { github = 'GH ' }))
    eq(
        { '󰊤 ', 'DiagnosticOk' },
        resolve('https://github.com/a/b', false, { github = { highlight = 'DiagnosticOk' } })
    )
    eq({ '󰖟 ', 'MdLiveLinkIcon' }, resolve('https://github.com/a/b', false, { github = false }))
    eq({ nil, nil }, resolve('https://github.com/a/b', false, { github = { icon = false } }))
    eq({ '󰊤 ', 'MdLiveLinkIcon' }, resolve('https://github.com/a/b', false, { web = 'W ' }))
    eq({ 'W ', 'MdLiveLinkIcon' }, resolve('https://example.com', false, { web = 'W ' }))
    eq({ 'GH ', 'MdLiveLinkIcon' }, resolve('https://github.com/a/b', false, { web = false, github = 'GH ' }))
    eq({ nil, nil }, resolve('https://neovim.io', false, { web = false, github = 'GH ' }))

    -- Rule kinds ('url', 'prefix', 'suffix', 'pattern') and default #pattern priority.
    local custom = {
        corp = { pattern = 'corp%.example', kind = 'url', icon = 'C ' },
        corp_docs = { pattern = 'corp%.example/docs', kind = 'url', icon = 'D ', highlight = 'DiagnosticInfo' },
        local_docs = { pattern = 'docs/', kind = 'prefix', icon = 'B ' },
        pdf = { pattern = '.pdf', kind = 'suffix', icon = 'P ' },
        short_gh = { pattern = 'github', icon = 'G ' },
    }
    eq({ 'C ', 'MdLiveLinkIcon' }, resolve('https://corp.example/app', false, custom))
    eq({ 'D ', 'DiagnosticInfo' }, resolve('https://corp.example/docs/guide', false, custom))
    eq({ 'B ', 'MdLiveLinkIcon' }, resolve('docs/api.md', false, custom))
    eq({ '󰈙 ', 'MdLiveLinkIcon' }, resolve('src/docs/api.md', false, custom))
    eq({ 'P ', 'MdLiveLinkIcon' }, resolve('paper.pdf', false, custom))
    eq({ '󰈙 ', 'MdLiveLinkIcon' }, resolve('paper.pdf.md', false, custom))
    eq({ 'G ', 'MdLiveLinkIcon' }, resolve('https://github.com/a/b', false, custom))
end)

test('YouTube presets match only supported domains and preserve overrides', function()
    local function resolve(dest, icons_cfg)
        local icon, hl = inline.resolve_link_icon(dest, false, { icons = icons_cfg or true }, 'auto')
        return { icon, hl }
    end
    local youtube = { '󰗃 ', 'MdLiveLinkIcon' }
    local web = { '󰖟 ', 'MdLiveLinkIcon' }
    local embed = 'https://www.youtube-nocookie.com/embed/abc'
    eq(youtube, resolve('HTTPS://MUSIC.YouTube.COM:443/watch?v=abc'))
    eq(youtube, resolve(embed))
    eq(youtube, resolve('https://www.youtubekids.com/watch'))
    eq(youtube, resolve('https://youtu.be/abc'))
    for _, dest in ipairs({
        'https://youtube-example.com/watch',
        'https://www.youtubeexample.com/watch',
        'https://notyoutube.com/watch',
        'https://youtube.com.example.test/watch',
        'https://youtube-nocookie.com.example.test/embed/abc',
        'https://example.test/?site=youtube.com',
    }) do
        eq(web, resolve(dest), dest)
    end

    eq(web, resolve(embed, { youtube = false }))
    eq({ 'YT ', 'MdLiveLinkIcon' }, resolve(embed, { youtube = 'YT ' }))
    eq({ '󰗃 ', 'DiagnosticOk' }, resolve(embed, { youtube = { highlight = 'DiagnosticOk' } }))
    eq({}, resolve(embed, { youtube = { icon = false } }))
    eq(
        { 'YT ', 'MdLiveLinkIcon' },
        resolve(embed, {
            youtube = 'YT ',
            other = { pattern = 'https://', kind = 'prefix', icon = 'Other ', priority = 16 },
        })
    )
    local custom = { youtube = { pattern = 'video%.example%.test', kind = 'url', icon = 'Custom ' } }
    eq(web, resolve(embed, custom))
    eq({ 'Custom ', 'MdLiveLinkIcon' }, resolve('https://video.example.test/watch', custom))
end)

test('inline.fallback_image_label derives a readable filename or image fallback', function()
    eq('arch.png', inline.fallback_image_label('arch.png'))
    eq('arch.png', inline.fallback_image_label('docs/images/arch.png'))
    eq('hero.png', inline.fallback_image_label('./assets/hero.png?raw=true#light'))
    eq('hero.png', inline.fallback_image_label('https://cdn.example.com/mdlive/hero.png'))
    eq('shot 1.png', inline.fallback_image_label('<./my images/shot 1.png>'))
    eq('shot.png', inline.fallback_image_label('C:\\images\\shot.png'))
    eq('photo.webp', inline.fallback_image_label('file:///tmp/photo.webp#frag'))
    eq('example.com', inline.fallback_image_label('https://example.com/'))
    eq('b', inline.fallback_image_label('https://example.com/a/b/'))
    eq('image', inline.fallback_image_label('data:image/png;base64,abc'))
    eq('image', inline.fallback_image_label(''))
    eq('image', inline.fallback_image_label('   '))
    eq('image', inline.fallback_image_label('file:///'))
    eq('image', inline.fallback_image_label('C:\\'))
    eq('image', inline.fallback_image_label('#frag'))
end)

test('table_layout.plan_cell preserves content_end when an oversize virtual segment stays on line 1', function()
    local cell = {
        raw_start = 1,
        raw_end = 31,
        content_start = 2,
        content_end = 30,
        text = '![](very-long-screenshot.png)',
        visual_width = 24,
        segments = {
            {
                text = 'very-long-screenshot.png',
                width = 24,
                hl = 'MdLiveLink',
                byte_start = 4,
                byte_end = 4,
                is_virtual = true,
            },
        },
    }
    local plan = table_layout.plan_cell(cell, 10, 'wrap')
    eq(30, plan.line1_end, 'keeping all virtual segments on line 1 must not trim trailing concealed bytes')
    eq(24, plan.line1_width)
    eq({}, plan.extra_lines)
end)

if #failures > 0 then
    io.stderr:write(table.concat(failures, '\n\n') .. '\n')
    vim.cmd('cquit 1')
else
    print(('All %d unit tests passed'):format(passed))
    vim.cmd('qa!')
end
