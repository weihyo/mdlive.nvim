vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('runtime plugin/mdlive.lua')
local path = require('mdlive').mermaid.install()
print('Installed Meruni LuaJIT module: ' .. path)
