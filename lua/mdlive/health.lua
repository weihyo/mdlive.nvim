-- :checkhealth mdlive
local native = require('mdlive.mermaid.native')

local M = {}

function M.check()
    vim.health.start('mdlive.nvim')

    if vim.fn.has('nvim-0.13') == 1 then
        vim.health.ok('Neovim >= 0.13.0 (' .. tostring(vim.version()) .. ')')
    else
        vim.health.error('Neovim >= 0.13.0 is required')
    end

    for _, lang in ipairs({ 'markdown', 'markdown_inline' }) do
        local ok = pcall(vim.treesitter.language.inspect, lang)
        if ok then
            vim.health.ok('Tree-sitter parser available: ' .. lang)
        else
            vim.health.error('Missing Tree-sitter parser: ' .. lang)
        end
    end

    local mdlive = require('mdlive')
    local cfg = mdlive.config()
    if cfg.mermaid.enabled == false then
        vim.health.info('Mermaid (Meruni): disabled by config')
    else
        local installed, path = native.is_installed()
        if installed then
            local ok, err = pcall(native.check)
            if ok then
                vim.health.ok('Mermaid (Meruni ' .. native.version .. '): LuaJIT smoke test passed (' .. path .. ')')
            else
                vim.health.error('Mermaid (Meruni): ' .. tostring(err))
            end
        elseif cfg.mermaid.enabled == true then
            vim.health.warn('Mermaid (Meruni) enabled but not installed; run :MdLive mermaid install')
        else
            vim.health.info('Mermaid (Meruni): optional module not installed (run :MdLive mermaid install to enable)')
        end
    end

    local ok_mini = pcall(require, 'mini.icons')
    local ok_dev = pcall(require, 'nvim-web-devicons')
    if ok_mini then
        vim.health.info('Optional icon provider detected: mini.icons')
    elseif ok_dev then
        vim.health.info('Optional icon provider detected: nvim-web-devicons')
    else
        vim.health.info('No optional icon provider detected (pure Unicode mode active)')
    end
end

return M
