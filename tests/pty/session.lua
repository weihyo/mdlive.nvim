vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.opt.swapfile = false
vim.opt.number = false
vim.opt.signcolumn = 'no'
vim.opt.cmdheight = 1

vim.cmd('runtime plugin/mdlive.lua')
require('mdlive').setup({
    debounce_ms = 0,
    mermaid = { enabled = 'auto' },
})

_G.MdLiveReport = {}

function _G.MdLiveCapture(name)
    vim.cmd('redraw!')
    local rows = {}
    for r = 1, vim.o.lines - 1 do
        local cells = {}
        for c = 1, vim.o.columns do
            cells[c] = vim.fn.screenstring(r, c)
        end
        rows[r] = table.concat(cells)
    end
    _G.MdLiveReport[name] = table.concat(rows, '\n')
end

function _G.MdLiveSave(path)
    _G.MdLiveReport.source = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.fn.writefile({ vim.json.encode(_G.MdLiveReport) }, path)
end
