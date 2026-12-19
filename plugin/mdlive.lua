if vim.g.loaded_mdlive then
    return
end
vim.g.loaded_mdlive = true

if vim.fn.has('nvim-0.13') ~= 1 then
    vim.notify('mdlive.nvim requires Neovim >= 0.13.0', vim.log.levels.ERROR)
    return
end

local subcommands = { 'toggle', 'enable', 'disable', 'inspect', 'status', 'copy_code', 'mermaid' }
local mermaid_subcommands = { 'install', 'status' }

local function complete(arg_lead, cmd_line)
    local parts = vim.split(cmd_line, '%s+', { trimempty = true })
    local trailing_space = cmd_line:match('%s$') ~= nil
    if #parts == 1 or (#parts == 2 and not trailing_space) then
        return vim.tbl_filter(function(item)
            return vim.startswith(item, arg_lead)
        end, subcommands)
    end
    if parts[2] == 'mermaid' and (#parts == 2 or (#parts == 3 and not trailing_space)) then
        return vim.tbl_filter(function(item)
            return vim.startswith(item, arg_lead)
        end, mermaid_subcommands)
    end
    return {}
end

vim.api.nvim_create_user_command('MdLive', function(cmd)
    local mdlive = require('mdlive')
    local args = cmd.fargs
    local action = args[1] or 'toggle'
    local global = cmd.bang
    if action == 'toggle' then
        mdlive.toggle(global and 'all' or nil)
    elseif action == 'enable' then
        mdlive.enable(global and 'all' or nil)
    elseif action == 'disable' then
        mdlive.disable(global and 'all' or nil)
    elseif action == 'inspect' then
        mdlive.inspect()
    elseif action == 'copy_code' then
        mdlive.copy_code()
    elseif action == 'status' then
        vim.notify(mdlive.format_status(mdlive.status()), vim.log.levels.INFO)
    elseif action == 'mermaid' then
        local sub = args[2] or 'status'
        if sub == 'install' then
            local ok, res = pcall(mdlive.mermaid.install)
            if ok then
                vim.notify('Meruni installed: ' .. res, vim.log.levels.INFO)
            else
                vim.notify('Meruni install failed: ' .. tostring(res), vim.log.levels.ERROR)
            end
        elseif sub == 'status' then
            vim.notify(mdlive.mermaid.format_info(mdlive.mermaid.info()), vim.log.levels.INFO)
        else
            vim.notify('Unknown :MdLive mermaid subcommand: ' .. sub, vim.log.levels.WARN)
        end
    else
        vim.notify('Unknown :MdLive subcommand: ' .. action, vim.log.levels.WARN)
    end
end, {
    bang = true,
    nargs = '*',
    complete = complete,
    desc = 'Control mdlive.nvim in-place Markdown rendering',
})

vim.keymap.set('n', '<Plug>(mdlive-toggle)', function()
    require('mdlive').toggle()
end, { silent = true, desc = 'Toggle mdlive rendering' })

vim.keymap.set('n', '<Plug>(mdlive-inspect)', function()
    require('mdlive').inspect()
end, { silent = true, desc = 'Inspect Markdown table row or link' })

vim.keymap.set('n', '<Plug>(mdlive-copy-code)', function()
    require('mdlive').copy_code()
end, { silent = true, desc = 'Copy fenced code block under cursor' })

vim.api.nvim_create_autocmd('FileType', {
    group = vim.api.nvim_create_augroup('MdLiveBootstrap', { clear = true }),
    pattern = 'markdown',
    callback = function(args)
        local mdlive = require('mdlive')
        if not mdlive._configured then
            mdlive.setup()
        end
        mdlive._attach(args.buf, args.win)
    end,
})
