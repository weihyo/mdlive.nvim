local M = {}

local lang_aliases = {
    js = 'javascript',
    jsx = 'javascriptreact',
    ts = 'typescript',
    tsx = 'typescriptreact',
    py = 'python',
    rb = 'ruby',
    rs = 'rust',
    sh = 'sh',
    bash = 'sh',
    zsh = 'zsh',
    yml = 'yaml',
    md = 'markdown',
    ['c++'] = 'cpp',
    ['c#'] = 'cs',
    golang = 'go',
    dockerfile = 'dockerfile',
    shell = 'sh',
}

---@param lang string
---@return string
local function normalize_lang(lang)
    local lower = lang:lower()
    return lang_aliases[lower] or lower
end

---@param kind 'lang'|'link'|'file'
---@param key string
---@return string?, string?
local function auto_icon(kind, key)
    local ok_mini, mini = pcall(require, 'mini.icons')
    if ok_mini and type(mini.get) == 'function' then
        if kind == 'lang' then
            local ft = normalize_lang(key)
            local icon, hl, is_default = mini.get('filetype', ft)
            if not is_default and icon then
                return icon, hl
            end
            icon, hl, is_default = mini.get('extension', key:lower())
            if not is_default and icon then
                return icon, hl
            end
        elseif kind == 'file' then
            local icon, hl = mini.get('file', key)
            if icon then
                return icon, hl
            end
        end
    end
    local ok_dev, devicons = pcall(require, 'nvim-web-devicons')
    if ok_dev and type(devicons.get_icon_by_filetype) == 'function' then
        if kind == 'lang' then
            local ft = normalize_lang(key)
            local icon, hl = devicons.get_icon_by_filetype(ft)
            if icon then
                return icon, hl
            end
            icon, hl = devicons.get_icon(nil, key:lower(), { default = false })
            if icon then
                return icon, hl
            end
        elseif kind == 'file' then
            local icon, hl = devicons.get_icon(key, nil, { default = true })
            if icon then
                return icon, hl
            end
        end
    end
    return nil, nil
end

---@param provider 'auto'|false|fun(kind: 'lang'|'link'|'file', key: string): string?, string?
---@param kind 'lang'|'link'|'file'
---@param key string
---@return string?, string?
function M.resolve(provider, kind, key)
    if not provider or not key or key == '' then
        return nil, nil
    end
    if type(provider) == 'function' then
        return provider(kind, key)
    end
    if provider == 'auto' then
        return auto_icon(kind, key)
    end
    return nil, nil
end

return M
