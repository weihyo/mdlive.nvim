-- Pinned Meruni LuaJIT native module installer and verifier (Neovim 0.13+ native sha256/readblob).
-- Never search package.cpath and never download implicitly during parse or render.
local M = { version = 'v0.1.3' }

local max_bytes = 4 * 1024 * 1024
local digests = {
    ['aarch64-linux-gnu.so'] = 'fb63e1a9542f14c8dc2bf99469ad83ea0b0c82e723210bf84b7320d569751dda',
    ['x86_64-linux-gnu.so'] = '566ba22a1d2cea25c8d3cf36e463994d13001a00beee755455255322cb6a0ac6',
    ['aarch64-macos.so'] = 'df004c75edb30829419db6ecbc2798427d87afa3a88992dfe8a17a755f91f84a',
    ['x86_64-macos.so'] = '4008c2bc4c14d09a241c8de536ba0d0782264766bcd2b6f0105438cb637d001c',
    ['x86_64-windows-gnu.dll'] = '52859f99c15a077e5f96a8f9d386c8d53b9e81cb04c354eca3da7e1004902c87',
}

---@return string path, string digest, string name
local function asset()
    if not jit then
        error('Meruni requires Neovim with LuaJIT', 0)
    end
    local os_part = ({ OSX = 'macos.so', Linux = 'linux-gnu.so', Windows = 'windows-gnu.dll' })[jit.os]
    local arch_part = ({ arm64 = 'aarch64', x64 = 'x86_64' })[jit.arch]
    local target = arch_part and os_part and (arch_part .. '-' .. os_part)
    if not target or not digests[target] then
        error('No Meruni LuaJIT module for ' .. tostring(jit.os) .. '/' .. tostring(jit.arch), 0)
    end
    if jit.os == 'Linux' then
        local glibc = pcall(function()
            local ffi = require('ffi')
            ffi.cdef('const char *gnu_get_libc_version(void);')
            return ffi.C.gnu_get_libc_version()
        end)
        if not glibc then
            error('Meruni requires glibc on Linux', 0)
        end
    end
    local name = 'meruni-luajit-' .. M.version .. '-' .. target
    local path = vim.fs.joinpath(vim.fn.stdpath('data'), 'mdlive', 'meruni', M.version, name)
    return path, digests[target], name
end

---@param path string
---@param digest string
---@return boolean
local function verified(path, digest)
    local stat = vim.uv.fs_lstat(path)
    if not stat or stat.type ~= 'file' or stat.size == 0 or stat.size > max_bytes then
        return false
    end
    local ok, blob = pcall(vim.fn.readblob, path)
    if not ok or not blob then
        return false
    end
    return vim.fn.sha256(blob) == digest
end

---@param command string[]
---@param timeout integer
---@return string
local function run(command, timeout)
    local result = vim.system(command, { text = true, timeout = timeout }):wait()
    if result.code ~= 0 then
        error(('%s failed (%d): %s'):format(command[1], result.code, vim.trim(result.stderr or '')), 0)
    end
    return result.stdout or ''
end

---Return the resolved local path and whether a verified module is currently installed.
---@return boolean ok, string? path_or_err
function M.is_installed()
    local ok, path, digest = pcall(asset)
    if not ok then
        return false, tostring(path)
    end
    return verified(path, digest), path
end

---Explicitly download, SHA-256 verify, and atomically install the pinned Meruni LuaJIT module.
---@return string path
function M.install()
    local path, digest, name = asset()
    if verified(path, digest) then
        return path
    end
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    local fd, tmp = assert(vim.uv.fs_mkstemp(path .. '.XXXXXX'))
    vim.uv.fs_close(fd)
    local ok, err = pcall(function()
        run({
            jit.os == 'Windows' and 'curl.exe' or 'curl',
            '-q',
            '-fsSL',
            '--proto',
            '=https',
            '--connect-timeout',
            '15',
            '--max-time',
            '120',
            '--max-filesize',
            tostring(max_bytes),
            '--output',
            tmp,
            'https://github.com/weihyo/meruni/releases/download/' .. M.version .. '/' .. name,
        }, 125000)
        if not verified(tmp, digest) then
            error('Meruni SHA-256 mismatch: ' .. name, 0)
        end
    end)
    if not ok then
        pcall(vim.uv.fs_unlink, tmp)
        error(err, 0)
    end
    local moved, reason = vim.uv.fs_rename(tmp, path)
    if not moved then
        pcall(vim.uv.fs_unlink, tmp)
        if not verified(path, digest) then
            error(reason, 0)
        end
    end
    return path
end

local loaded = nil

function M.reset_loaded()
    loaded = nil
end

function M.load()
    if not loaded then
        local path, digest = asset()
        if not verified(path, digest) then
            error('Missing or invalid Meruni module. Run :MdLive mermaid install (' .. path .. ')', 0)
        end
        local open, err = package.loadlib(path, 'luaopen_meruni_native')
        if not open then
            error('Cannot load Meruni: ' .. tostring(err), 0)
        end
        loaded = open()
    end
    return loaded
end

function M.check()
    local frame = M.load().render('graph LR\nA-->B', { columns = 80 })
    if frame.error or #frame.lines == 0 then
        error('Meruni smoke test failed: ' .. (frame.error and frame.error.message or 'empty diagram'), 0)
    end
end

return M
