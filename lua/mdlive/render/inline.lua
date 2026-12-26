-- Phase 1: Inline analysis using Neovim 0.13 vim.treesitter.get_captures() and markdown_inline AST.
-- Produces immutable per-line display-width adjustments, styled visible segments, link metadata,
-- and inline extmark specs.
local icons = require('mdlive.icons')
local width = require('mdlive.layout.width')

local M = {}

---@class mdlive.InlineLinkInfo
---@field row integer
---@field col integer
---@field end_col integer
---@field text string
---@field destination string
---@field is_image boolean

---@class mdlive.InlineHighlight
---@field start_col integer
---@field end_col integer
---@field hl_group string
---@field priority integer

---@class mdlive.InlineSegment
---@field text string
---@field width integer
---@field hl? string
---@field byte_start integer
---@field byte_end integer
---@field is_virtual boolean

---@class mdlive.InlineLineData
---@field adjustments mdlive.WidthAdjustment[]
---@field highlights mdlive.InlineHighlight[]
---@field links mdlive.InlineLinkInfo[]

---@param list table<integer, mdlive.InlineLineData>
---@param row integer
---@return mdlive.InlineLineData
local function ensure_line(list, row)
    local entry = list[row]
    if not entry then
        entry = { adjustments = {}, highlights = {}, links = {} }
        list[row] = entry
    end
    return entry
end

---@param entry mdlive.InlineLineData
---@param start_col integer
---@param end_col integer
---@param replace_width integer
---@param text? string
---@param hl? string
local function add_adj(entry, start_col, end_col, replace_width, text, hl)
    entry.adjustments[#entry.adjustments + 1] = {
        start_col = start_col,
        end_col = end_col,
        replace_width = replace_width,
        text = text,
        hl = hl,
    }
end

---@param entry mdlive.InlineLineData
---@param start_col integer
---@param end_col integer
---@param hl_group string
---@param priority integer
local function add_hl(entry, start_col, end_col, hl_group, priority)
    if end_col > start_col then
        entry.highlights[#entry.highlights + 1] = {
            start_col = start_col,
            end_col = end_col,
            hl_group = hl_group,
            priority = priority,
        }
    end
end

-- Built-in unified Material Design Nerd Font link icons (all share MdLiveLinkIcon / MdLiveImageIcon).
-- In-document anchors (#heading) default to false so TOC lists stay clean and visually distinct.
local default_link_icons = {
    web = '󰖟 ',
    file = '󰈙 ',
    anchor = false,
    email = '󰇮 ',
    image = '󰥶 ',
    uri = '󰌹 ',
}

-- Built-in website icons matched on URL host boundaries for HTTP(S) links.
local default_site_icons = {
    apple = { icon = ' ', pattern = 'apple%.com', kind = 'url' },
    discord = { icon = '󰙯 ', pattern = 'discord%.com', kind = 'url' },
    github = { icon = '󰊤 ', pattern = 'github%.com', kind = 'url' },
    gitlab = { icon = '󰮠 ', pattern = 'gitlab%.com', kind = 'url' },
    google = { icon = '󰊭 ', pattern = 'google%.com', kind = 'url' },
    hackernews = { icon = ' ', pattern = 'ycombinator%.com', kind = 'url' },
    linkedin = { icon = '󰌻 ', pattern = 'linkedin%.com', kind = 'url' },
    microsoft = { icon = ' ', pattern = 'microsoft%.com', kind = 'url' },
    neovim = { icon = ' ', pattern = 'neovim%.io', kind = 'url' },
    reddit = { icon = '󰑍 ', pattern = 'reddit%.com', kind = 'url' },
    slack = { icon = '󰒱 ', pattern = 'slack%.com', kind = 'url' },
    stackoverflow = { icon = '󰓌 ', pattern = 'stackoverflow%.com', kind = 'url' },
    steam = { icon = ' ', pattern = 'steampowered%.com', kind = 'url' },
    twitter = { icon = ' ', pattern = 'twitter%.com', kind = 'url' },
    wikipedia = { icon = '󰖬 ', pattern = 'wikipedia%.org', kind = 'url' },
    x = { icon = ' ', pattern = 'x%.com', kind = 'url' },
    youtube = {
        icon = '󰗃 ',
        pattern = 'youtube%.com',
        alternate_url_patterns = { 'youtube%-nocookie%.com', 'youtubekids%.com' },
        kind = 'url',
        priority = 17, -- Preserve the old pattern-length priority for preset overrides.
    },
    youtube_short = { icon = '󰗃 ', pattern = 'youtu%.be', kind = 'url' },
}

---@param dest string?
---@return string
local function normalize_dest(dest)
    local trimmed = (dest or ''):match('^%s*(.-)%s*$') or ''
    if trimmed:sub(1, 1) == '<' and trimmed:sub(-1) == '>' and #trimmed >= 2 then
        trimmed = trimmed:sub(2, -2)
    end
    return trimmed
end

---Derive a short readable fallback label for an image with empty alt text.
---@param dest string?
---@return string
function M.fallback_image_label(dest)
    local trimmed = normalize_dest(dest)
    if trimmed == '' or trimmed:lower():match('^data:') then
        return 'image'
    end
    local cleaned = trimmed:gsub('[#?].*$', ''):gsub('[/\\]+$', '')
    if cleaned == '' or cleaned:match('^[%a][%w+.-]*:$') then
        return 'image'
    end
    local base = cleaned:match('([^/\\]+)$')
    if not base or base == '' then
        return 'image'
    end
    return base
end

---@alias mdlive.LinkKind 'image'|'anchor'|'web'|'email'|'file'|'uri'|'none'

---Classify a Markdown link destination into a semantic kind and normalized target path/URI.
---@param dest string?
---@param is_image? boolean
---@return mdlive.LinkKind, string
function M.classify_link(dest, is_image)
    local trimmed = normalize_dest(dest)
    if is_image then
        return 'image', trimmed
    end
    if trimmed == '' then
        return 'none', ''
    end
    if trimmed:sub(1, 1) == '#' then
        return 'anchor', trimmed
    end
    local scheme = trimmed:match('^([%a][%w+.-]*):')
    if scheme then
        local lower = scheme:lower()
        if (lower == 'http' or lower == 'https') and trimmed:match('^[^:]+://') then
            return 'web', trimmed
        end
        if lower == 'mailto' then
            return 'email', trimmed
        end
        if lower == 'file' then
            local path = trimmed:gsub('^[^:]+://', ''):gsub('[#?].*$', '')
            if path == '' then
                return 'none', ''
            end
            return 'file', path
        end
        -- Windows drive paths (e.g. C:/docs/a.md) are local files, not URI schemes.
        if #scheme == 1 and trimmed:match('^[%a]:[/\\]') then
            local path = trimmed:gsub('[#?].*$', '')
            return 'file', path
        end
        return 'uri', trimmed
    end
    if trimmed:sub(1, 1) == '?' then
        return 'uri', trimmed
    end
    local path = trimmed:gsub('[#?].*$', '')
    if path == '' then
        return 'none', ''
    end
    return 'file', path
end

---@param dest string
---@param pattern string
---@return boolean
local function match_url_pattern(dest, pattern)
    local rest = dest:match('^[hH][tT][tT][pP][sS]?://(.*)$')
    if not rest or rest == '' then
        return false
    end
    local authority = rest:match('^([^/?#]+)')
    if not authority or authority == '' then
        return false
    end
    local suffix = rest:sub(#authority + 1)
    local host = authority:gsub('^[^@]+@', ''):gsub(':%d+$', ''):lower()
    if host == '' then
        return false
    end
    local target = host .. suffix
    local anchored_start = pattern:sub(1, 1) == '^'
    local pat = anchored_start and pattern or ('^' .. pattern)
    local pos = 1
    while pos <= #host do
        local _, me = target:sub(pos):find(pat)
        if me and (pos + me - 1) >= #host then
            return true
        end
        if anchored_start then
            return false
        end
        local dot = host:find('.', pos, true)
        if not dot then
            break
        end
        pos = dot + 1
    end
    return false
end

---@param dest string
---@param rule table
---@param alternate_url_patterns? string[]
---@return boolean
local function match_rule(dest, rule, alternate_url_patterns)
    local pattern = rule.pattern
    if type(pattern) ~= 'string' or pattern == '' then
        return false
    end
    local rkind = rule.kind
    if rkind == 'url' then
        if match_url_pattern(dest, pattern) then
            return true
        end
        if alternate_url_patterns then
            for _, alternate in ipairs(alternate_url_patterns) do
                if match_url_pattern(dest, alternate) then
                    return true
                end
            end
        end
        return false
    end
    if rkind == 'prefix' then
        return dest:sub(1, #pattern) == pattern
    end
    if rkind == 'suffix' then
        return #dest >= #pattern and dest:sub(-#pattern) == pattern
    end
    return dest:find(pattern) ~= nil
end

---@param dest string
---@param rules table<string, table>
---@return table?
local function pick_matching_rule(dest, rules)
    local best_rule, best_prio, best_key = nil, -math.huge, nil
    for key, rule in pairs(rules) do
        if match_rule(dest, rule, rule.alternate_url_patterns) then
            local prio = rule.priority ~= nil and rule.priority or #rule.pattern
            local kname = tostring(key)
            if prio > best_prio or (prio == best_prio and (best_key == nil or kname < best_key)) then
                best_rule = rule
                best_prio = prio
                best_key = kname
            end
        end
    end
    return best_rule
end

---@param spec any
---@return boolean
local function is_suppressed_spec(spec)
    if spec == false or spec == '' then
        return true
    end
    return type(spec) == 'table' and (spec.icon == false or spec.icon == '')
end

---@param spec any
---@param default_hl string
---@param fallback_icon? string|false
---@return boolean handled, string?, string?
local function resolve_icon_spec(spec, default_hl, fallback_icon)
    if spec == nil then
        return false, nil, nil
    end
    if spec == false or spec == '' then
        return true, nil, nil
    end
    if type(spec) == 'string' then
        return true, spec, default_hl
    end
    if type(spec) == 'table' then
        if spec.icon == false or spec.icon == '' then
            return true, nil, nil
        end
        local icon = type(spec.icon) == 'string' and spec.icon or fallback_icon
        if type(icon) == 'string' and icon ~= '' then
            return true, icon, spec.highlight or default_hl
        end
    end
    return false, nil, nil
end

---@param dest string
---@param is_image boolean
---@param link_cfg table
---@param icon_provider any
---@return string?, string?
function M.resolve_link_icon(dest, is_image, link_cfg, icon_provider)
    if not link_cfg.icons then
        return nil, nil
    end
    local trimmed = normalize_dest(dest)
    local kind, target = M.classify_link(trimmed, is_image)
    if kind == 'none' then
        return nil, nil
    end
    local default_hl = kind == 'image' and 'MdLiveImageIcon' or 'MdLiveLinkIcon'
    local cfg_table = type(link_cfg.icons) == 'table' and link_cfg.icons or nil

    if kind == 'image' then
        if cfg_table and cfg_table.image ~= nil then
            local spec = cfg_table.image
            if not (type(spec) == 'table' and type(spec.pattern) == 'string') or match_rule(trimmed, spec) then
                local handled, icon, hl = resolve_icon_spec(spec, default_hl, default_link_icons.image)
                if handled then
                    return icon, hl
                end
            end
        end
        local _, icon, hl = resolve_icon_spec(default_link_icons.image, default_hl)
        return icon, hl
    end

    if cfg_table then
        -- 1. User pattern rules and overrides of built-in site presets take highest precedence.
        local user_rules = {}
        for key, spec in pairs(cfg_table) do
            local preset = default_site_icons[key]
            if type(spec) == 'table' and type(spec.pattern) == 'string' then
                local icon = spec.icon
                if icon == nil and preset then
                    icon = preset.icon
                end
                if icon == false or type(icon) == 'string' then
                    user_rules[key] = {
                        pattern = spec.pattern,
                        kind = spec.kind,
                        priority = spec.priority,
                        icon = icon,
                        highlight = spec.highlight,
                    }
                end
            elseif preset and spec ~= false then
                if type(spec) == 'string' then
                    user_rules[key] = {
                        pattern = preset.pattern,
                        alternate_url_patterns = preset.alternate_url_patterns,
                        kind = preset.kind,
                        priority = preset.priority,
                        icon = spec,
                    }
                elseif type(spec) == 'table' then
                    local icon = spec.icon
                    if icon == nil then
                        icon = preset.icon
                    end
                    if icon == false or type(icon) == 'string' then
                        user_rules[key] = {
                            pattern = preset.pattern,
                            alternate_url_patterns = preset.alternate_url_patterns,
                            kind = spec.kind ~= nil and spec.kind or preset.kind,
                            priority = spec.priority ~= nil and spec.priority or preset.priority,
                            icon = icon,
                            highlight = spec.highlight,
                        }
                    end
                end
            end
        end
        local best_user = pick_matching_rule(trimmed, user_rules)
        if best_user then
            local handled, icon, hl = resolve_icon_spec(best_user, default_hl)
            if handled then
                return icon, hl
            end
        end

        -- 2. Explicit semantic overrides (web, file, anchor, email, uri) when not a pattern rule.
        --    For `web`, suppression disables all web & site icons; a custom icon replaces only
        --    the generic `web` fallback so built-in site icons continue to match specific domains.
        local kind_override = cfg_table[kind]
        if
            kind_override ~= nil and not (type(kind_override) == 'table' and type(kind_override.pattern) == 'string')
        then
            if kind ~= 'web' or is_suppressed_spec(kind_override) then
                local handled, icon, hl = resolve_icon_spec(kind_override, default_hl, default_link_icons[kind])
                if handled then
                    return icon, hl
                end
            end
        end
    end

    -- 3. Custom icon_provider function (never implicitly fall through to mini.icons / devicons).
    if type(icon_provider) == 'function' and kind ~= 'anchor' then
        local provider_kind = kind == 'file' and 'file' or 'link'
        local icon, hl = icons.resolve(icon_provider, provider_kind, target)
        if type(icon) == 'string' and icon ~= '' then
            local text = icon:match('%s$') and icon or (icon .. ' ')
            return text, hl or default_hl
        end
    end

    -- 4. Built-in website presets for HTTP(S) links (unless overridden or disabled in link.icons).
    if kind == 'web' then
        local active_sites = default_site_icons
        if cfg_table then
            active_sites = {}
            for key, preset in pairs(default_site_icons) do
                if cfg_table[key] == nil then
                    active_sites[key] = preset
                end
            end
        end
        local best_site = pick_matching_rule(trimmed, active_sites)
        if best_site then
            local _, icon, hl = resolve_icon_spec(best_site, default_hl)
            return icon, hl
        end

        -- 5. Non-suppressed generic `web` semantic override (e.g. `web = 'W '`).
        local web_override = cfg_table and cfg_table.web or nil
        if web_override ~= nil and not (type(web_override) == 'table' and type(web_override.pattern) == 'string') then
            local handled, icon, hl = resolve_icon_spec(web_override, default_hl, default_link_icons.web)
            if handled then
                return icon, hl
            end
        end
    end

    -- 6. Unified built-in semantic icon fallback.
    local _, icon, hl = resolve_icon_spec(default_link_icons[kind], default_hl)
    return icon, hl
end

---@param dest string
---@return boolean
local function is_clickable_url(dest)
    local lower = dest:lower()
    return lower:match('^https?://') ~= nil or lower:match('^file://') ~= nil or lower:match('^mailto:') ~= nil
end

---@param highlights mdlive.InlineHighlight[]
---@param col integer
---@return string?
local function hl_at(highlights, col)
    local best_hl, best_prio = nil, -math.huge
    for _, h in ipairs(highlights) do
        if col >= h.start_col and col < h.end_col and h.priority >= best_prio then
            best_hl = h.hl_group
            best_prio = h.priority
        end
    end
    return best_hl
end

---Slice a visible buffer span [s, e) along inline highlight boundaries into styled segments.
---@param line string
---@param s integer
---@param e integer
---@param highlights mdlive.InlineHighlight[]
---@param out mdlive.InlineSegment[]
local function emit_styled_span(line, s, e, highlights, out)
    if e <= s then
        return
    end
    local cuts = { s, e }
    for _, h in ipairs(highlights) do
        if h.end_col > s and h.start_col < e then
            if h.start_col > s and h.start_col < e then
                cuts[#cuts + 1] = h.start_col
            end
            if h.end_col > s and h.end_col < e then
                cuts[#cuts + 1] = h.end_col
            end
        end
    end
    table.sort(cuts)
    for i = 1, #cuts - 1 do
        local a, b = cuts[i], cuts[i + 1]
        if b > a then
            local text = line:sub(a + 1, b)
            out[#out + 1] = {
                text = text,
                width = width.display_width(text),
                hl = hl_at(highlights, a),
                byte_start = a,
                byte_end = b,
                is_virtual = false,
            }
        end
    end
end

---Build ordered visible segments for [start_col, end_col), accounting for inline conceals,
---virtual icon insertions, and highlight groups. Pure helper usable by unit tests too.
---@param line string
---@param start_col integer
---@param end_col integer
---@param entry? mdlive.InlineLineData
---@return mdlive.InlineSegment[]
function M.build_segments(line, start_col, end_col, entry)
    local len = #line
    local s = math.max(0, math.min(start_col, len))
    local e = math.max(s, math.min(end_col, len))
    local out = {}
    local highlights = entry and entry.highlights or {}
    local adjustments = entry and entry.adjustments or nil
    if not adjustments or #adjustments == 0 then
        emit_styled_span(line, s, e, highlights, out)
        return out
    end

    local active = {}
    for _, adj in ipairs(adjustments) do
        local is_insert = adj.start_col == adj.end_col
        if is_insert then
            if adj.start_col >= s and adj.start_col <= e then
                active[#active + 1] = adj
            end
        elseif adj.end_col > s and adj.start_col < e then
            active[#active + 1] = adj
        end
    end
    if #active == 0 then
        emit_styled_span(line, s, e, highlights, out)
        return out
    end
    table.sort(active, function(a, b)
        if a.start_col ~= b.start_col then
            return a.start_col < b.start_col
        end
        return a.end_col < b.end_col
    end)

    local cursor = s
    for _, adj in ipairs(active) do
        local a_s = math.max(s, adj.start_col)
        local a_e = math.min(e, adj.end_col)
        if a_s == a_e then
            if a_s > cursor then
                emit_styled_span(line, cursor, a_s, highlights, out)
                cursor = a_s
            end
            if adj.text and adj.text ~= '' then
                out[#out + 1] = {
                    text = adj.text,
                    width = adj.replace_width,
                    hl = adj.hl,
                    byte_start = a_s,
                    byte_end = a_s,
                    is_virtual = true,
                }
            end
        elseif a_e > cursor then
            if a_s > cursor then
                emit_styled_span(line, cursor, a_s, highlights, out)
                cursor = a_s
            end
            if adj.text and adj.text ~= '' then
                out[#out + 1] = {
                    text = adj.text,
                    width = adj.replace_width,
                    hl = adj.hl or hl_at(highlights, a_s),
                    byte_start = a_s,
                    byte_end = a_e,
                    is_virtual = true,
                }
            end
            cursor = a_e
        end
    end
    if cursor < e then
        emit_styled_span(line, cursor, e, highlights, out)
    end
    return out
end

---@param buf integer
---@param parser vim.treesitter.LanguageTree
---@param start_row integer
---@param end_row integer
---@param config mdlive.Config
---@return { marks: mdlive.MarkSpec[], lines: table<integer, mdlive.InlineLineData>, visual_width: fun(row: integer, s: integer, e: integer): integer, segments: fun(row: integer, s: integer, e: integer): mdlive.InlineSegment[] }
function M.analyze(buf, parser, start_row, end_row, config)
    local lines_data = {}
    local marks = {}
    local buf_lines = vim.api.nvim_buf_get_lines(buf, start_row, end_row + 1, false)
    local function get_line(row)
        return buf_lines[row - start_row + 1] or ''
    end

    -- 1. Pull Neovim 0.13 Treesitter conceal & inline highlight captures when TS highlighting is active.
    local ts_active = vim.treesitter.highlighter.active[buf] ~= nil
    if ts_active then
        local captures = vim.treesitter.get_captures(buf, start_row, end_row + 1)
        for _, cap in ipairs(captures) do
            if cap.row == cap.end_row and cap.row >= start_row and cap.row <= end_row then
                local meta = cap.metadata
                if meta and meta.conceal ~= nil then
                    local rep = meta.conceal
                    local rep_w = width.display_width(rep)
                    add_adj(ensure_line(lines_data, cap.row), cap.col, cap.end_col, rep_w, rep ~= '' and rep or nil)
                elseif cap.lang == 'markdown_inline' and cap.capture ~= 'spell' and cap.capture ~= 'nospell' then
                    local prio = tonumber(meta and meta.priority) or 100
                    add_hl(ensure_line(lines_data, cap.row), cap.col, cap.end_col, '@' .. cap.capture, prio)
                end
            end
        end
    end

    -- 2. Walk markdown_inline trees for inline code styling, links (with OSC 8 URLs), images, and
    --    fallback conceals when TS highlighting is not active on the buffer.
    local function add_conceal_mark(row, sc, ec)
        marks[#marks + 1] = {
            row = row,
            col = sc,
            end_row = row,
            end_col = ec,
            conceal = true,
            opts = { conceal = '' },
        }
        add_adj(ensure_line(lines_data, row), sc, ec, 0)
    end

    local function walk_inline(node)
        local sr, sc, er, ec = node:range()
        if er < start_row or sr > end_row then
            return
        end
        local ntype = node:type()

        if ntype == 'code_span' and sr == er and config.inline_code.enabled then
            local inner_s, inner_e = sc, ec
            for child in node:iter_children() do
                if child:type() == 'code_span_delimiter' then
                    local cr, cs, _, ce = child:range()
                    if cr == sr then
                        if cs == sc then
                            inner_s = ce
                        elseif ce == ec then
                            inner_e = cs
                        end
                        if not ts_active then
                            add_conceal_mark(sr, cs, ce)
                        end
                    end
                end
            end
            if inner_e > inner_s then
                local hl = config.inline_code.background and 'MdLiveInlineCodeBg' or 'MdLiveInlineCode'
                marks[#marks + 1] = {
                    row = sr,
                    col = inner_s,
                    end_row = sr,
                    end_col = inner_e,
                    conceal = false,
                    opts = {
                        hl_group = hl,
                        priority = 110,
                    },
                }
                add_hl(ensure_line(lines_data, sr), inner_s, inner_e, hl, 110)
            end
            return
        end

        if (ntype == 'inline_link' or ntype == 'image') and sr == er and config.link.enabled then
            local is_image = ntype == 'image'
            local label_node, dest_node, ref_label_node = nil, nil, nil
            for child in node:iter_children() do
                local ctype = child:type()
                if ctype == 'link_text' or ctype == 'image_description' then
                    label_node = child
                elseif ctype == 'link_destination' then
                    dest_node = child
                elseif ctype == 'link_label' then
                    ref_label_node = child
                end
            end
            local label_text = label_node and vim.treesitter.get_node_text(label_node, buf) or ''
            local dest_text = dest_node and vim.treesitter.get_node_text(dest_node, buf) or ''
            local entry = ensure_line(lines_data, sr)
            entry.links[#entry.links + 1] = {
                row = sr,
                col = sc,
                end_col = ec,
                text = label_text,
                destination = dest_text,
                is_image = is_image,
            }

            local has_label = label_node ~= nil and (not is_image or label_text:match('%S') ~= nil)
            if has_label then
                local lr, ls, ler, le = label_node:range()
                if lr == ler then
                    if not ts_active and config.link.hide_destination then
                        if ls > sc then
                            add_conceal_mark(sr, sc, ls)
                        end
                        if ec > le then
                            add_conceal_mark(sr, le, ec)
                        end
                    end
                    local link_opts = {
                        hl_group = 'MdLiveLink',
                        priority = 115,
                    }
                    local url_target = normalize_dest(dest_text)
                    if config.link.url_hyperlink and not is_image and is_clickable_url(url_target) then
                        link_opts.url = url_target
                    end
                    marks[#marks + 1] = {
                        row = lr,
                        col = ls,
                        end_row = lr,
                        end_col = le,
                        conceal = false,
                        opts = link_opts,
                    }
                    add_hl(entry, ls, le, 'MdLiveLink', 115)
                    local icon_text, icon_hl =
                        M.resolve_link_icon(dest_text, is_image, config.link, config.icon_provider)
                    if icon_text then
                        marks[#marks + 1] = {
                            row = lr,
                            col = ls,
                            conceal = true,
                            inline_insert = true,
                            opts = {
                                virt_text = { { icon_text, icon_hl } },
                                virt_text_pos = 'inline',
                            },
                        }
                        add_adj(entry, ls, ls, width.display_width(icon_text), icon_text, icon_hl)
                    end
                end
            elseif is_image and not ref_label_node and (ts_active or config.link.hide_destination) then
                local icon_col = math.min(sc + 1, ec)
                local label_col = math.min(sc + 2, ec)
                if not ts_active then
                    if icon_col > sc then
                        add_conceal_mark(sr, sc, icon_col)
                    end
                    if label_col > icon_col then
                        add_conceal_mark(sr, icon_col, label_col)
                    end
                    if ec > label_col then
                        add_conceal_mark(sr, label_col, ec)
                    end
                elseif label_node then
                    local lr, ls, ler, le = label_node:range()
                    if lr == ler and le > ls then
                        add_conceal_mark(sr, ls, le)
                    end
                end
                local fallback = M.fallback_image_label(dest_text)
                local icon_text, icon_hl = M.resolve_link_icon(dest_text, true, config.link, config.icon_provider)
                if icon_text then
                    marks[#marks + 1] = {
                        row = sr,
                        col = icon_col,
                        conceal = true,
                        inline_insert = true,
                        opts = {
                            virt_text = { { icon_text, icon_hl } },
                            virt_text_pos = 'inline',
                        },
                    }
                    add_adj(entry, icon_col, icon_col, width.display_width(icon_text), icon_text, icon_hl)
                end
                marks[#marks + 1] = {
                    row = sr,
                    col = label_col,
                    conceal = true,
                    inline_insert = true,
                    opts = {
                        virt_text = { { fallback, 'MdLiveLink' } },
                        virt_text_pos = 'inline',
                    },
                }
                add_adj(entry, label_col, label_col, width.display_width(fallback), fallback, 'MdLiveLink')
            end
            return
        end

        if (ntype == 'uri_autolink' or ntype == 'email_autolink') and sr == er and config.link.enabled then
            local raw = vim.treesitter.get_node_text(node, buf)
            if #raw >= 3 and raw:sub(1, 1) == '<' and raw:sub(-1) == '>' then
                local inner = raw:sub(2, -2)
                local ls, le = sc + 1, ec - 1
                local dest = ntype == 'email_autolink' and ('mailto:' .. inner) or inner
                local entry = ensure_line(lines_data, sr)
                entry.links[#entry.links + 1] = {
                    row = sr,
                    col = sc,
                    end_col = ec,
                    text = inner,
                    destination = dest,
                    is_image = false,
                }
                if config.link.hide_destination then
                    add_conceal_mark(sr, sc, ls)
                    add_conceal_mark(sr, le, ec)
                end
                local link_opts = {
                    hl_group = 'MdLiveLink',
                    priority = 115,
                }
                if config.link.url_hyperlink and is_clickable_url(dest) then
                    link_opts.url = dest
                end
                marks[#marks + 1] = {
                    row = sr,
                    col = ls,
                    end_row = sr,
                    end_col = le,
                    conceal = false,
                    opts = link_opts,
                }
                add_hl(entry, ls, le, 'MdLiveLink', 115)
                local icon_text, icon_hl = M.resolve_link_icon(dest, false, config.link, config.icon_provider)
                if icon_text then
                    marks[#marks + 1] = {
                        row = sr,
                        col = ls,
                        conceal = true,
                        inline_insert = true,
                        opts = {
                            virt_text = { { icon_text, icon_hl } },
                            virt_text_pos = 'inline',
                        },
                    }
                    add_adj(entry, ls, ls, width.display_width(icon_text), icon_text, icon_hl)
                end
            end
            return
        end

        if ntype == 'emphasis_delimiter' and sr == er and not ts_active then
            add_conceal_mark(sr, sc, ec)
            return
        end

        for child in node:iter_children() do
            walk_inline(child)
        end
    end

    parser:for_each_tree(function(tree, ltree)
        if ltree:lang() ~= 'markdown_inline' then
            return
        end
        local md_depth = 0
        local parent = ltree:parent()
        while parent do
            if parent:lang() == 'markdown' then
                md_depth = md_depth + 1
                if md_depth > 1 then
                    return
                end
            end
            parent = parent:parent()
        end
        walk_inline(tree:root())
    end)

    local function visual_width(row, s_col, e_col)
        local line = get_line(row)
        local entry = lines_data[row]
        return width.visual_width(line, s_col, e_col, entry and entry.adjustments or nil)
    end

    local function segments(row, s_col, e_col)
        local line = get_line(row)
        local entry = lines_data[row]
        return M.build_segments(line, s_col, e_col, entry)
    end

    return {
        marks = marks,
        lines = lines_data,
        visual_width = visual_width,
        segments = segments,
    }
end

return M
