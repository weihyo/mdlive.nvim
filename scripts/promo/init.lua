vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('set termguicolors noswapfile noshowmode noruler laststatus=2 cmdheight=0 fillchars=eob:\\ ')
vim.cmd('runtime plugin/mdlive.lua')
require('mdlive').setup({
    debounce_ms = 0,
    link = { icons = true },
    mermaid = { enabled = 'auto' },
})

function _G.Promo(dark)
    vim.o.background = dark and 'dark' or 'light'
    -- The status line is drawn by Neovim as part of the PTY frame.
    local bar = dark and '#202733' or '#e9edf2'
    vim.api.nvim_set_hl(0, 'StatusLine', { fg = dark and '#c5d2e4' or '#364969', bg = bar, bold = true })
    vim.api.nvim_set_hl(
        0,
        'PromoMode',
        { fg = dark and '#101925' or '#ffffff', bg = dark and '#90c4fa' or '#365984', bold = true }
    )
    vim.api.nvim_set_hl(0, 'PromoState', { fg = dark and '#90dac2' or '#256452', bg = bar })
    vim.o.statusline = '%#PromoMode# %{v:lua.PromoMode()} %*  %t'
        .. (not dark and '%=' or '   ')
        .. '%#PromoState#%{v:lua.PromoState()}%*'
        .. (not dark and '  ' or '%=')
        .. '%l:%c '
    local function color(name, light, night, bold)
        vim.api.nvim_set_hl(0, name, { fg = dark and night or light, bold = bold })
    end
    vim.api.nvim_set_hl(0, 'Normal', {
        fg = dark and '#dbe1ee' or '#202d42',
        bg = dark and '#12151b' or '#fcfaf6',
    })
    color('Title', '#152d44', '#87c2ff', true)
    color('MdLiveInlineCode', '#186966', '#86daca')
    color('MdLiveInlineCodeBg', '#186966', '#86daca')
    color('MdLiveH1', '#152d44', '#a4ceff', true)
    color('DiagnosticInfo', '#295ab5', '#91bafe')
    color('Function', '#28528c', '#8dc4ff')
    color('Statement', '#28528c', '#c3a4ff')
    color('Delimiter', '#53677e', '#b3c4df')
    color('MdLiveLinkIcon', '#16645f', '#90dac2')
    color('MdLiveInspectKey', '#152d44', '#efc881', true)
    vim.api.nvim_set_hl(0, 'MdLiveLink', { fg = dark and '#86c3ff' or '#295ab5', underline = true })
    vim.api.nvim_set_hl(0, 'NormalFloat', { fg = '#25344d', bg = '#eef1f5' })
    color('MdLiveH2', '#152d44', '#87c2ff', true)
    color('MdLiveTableHeader', '#152d44', '#efc881', true)
    color('MdLiveQuote', '#63728a', '#8897ad')
    color('MdLiveCalloutNote', '#295ab5', '#87c2ff')
    color('FloatBorder', '#63728a', '#8897ad')
    color('Comment', '#697689', '#8897ad')
    color('Special', '#275fbd', '#83d8ca')
    color('Identifier', '#28528c', '#ebc580')
    color('String', '#27735b', '#87d9aa')
    color('Underlined', '#225fc3', '#8bc5ff')
    local pattern = vim.fn.expand('%:t') == 'pipeline.md' and '^| Diagram' or 'Reveal the current line'
    local row = vim.fn.search(pattern, 'nw')
    assert(row > 0, 'Promo cursor target missing')
    vim.api.nvim_win_set_cursor(0, { row, 2 })
    vim.cmd('redraw!')
end

function _G.PromoMode()
    local mode = vim.fn.mode()
    return ({ n = 'NORMAL', i = 'INSERT', v = 'VISUAL', c = 'COMMAND' })[mode] or mode
end

function _G.PromoState()
    local st = require('mdlive').status()
    return st.attached and st.enabled and 'mdlive: on' or 'mdlive: off'
end

-- Keep the raw copy in a separate scratch buffer without renderer extmarks.
function _G.Compare(dark)
    Promo(dark)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local rendered = vim.api.nvim_get_current_win()
    vim.cmd('leftabove vnew')
    vim.bo.buftype = 'nofile'
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.wo.statusline = '%#PromoMode# SOURCE %*  example.md'
    vim.api.nvim_set_hl(0, 'StatusLineNC', { link = 'StatusLine' })
    vim.api.nvim_set_hl(0, 'WinSeparator', { fg = dark and '#354152' or '#ccd4df' })
    vim.api.nvim_set_current_win(rendered)
    vim.cmd('redraw!')
end
