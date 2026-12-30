local ns = vim.api.nvim_create_namespace('kitty_scrollback_ansi')
local hl_cache = {}
local hl_count = 0

local fallback16 = {
  '#000000', '#cd0000', '#00cd00', '#cdcd00',
  '#0000ee', '#cd00cd', '#00cdcd', '#e5e5e5',
  '#7f7f7f', '#ff0000', '#00ff00', '#ffff00',
  '#5c5cff', '#ff00ff', '#00ffff', '#ffffff',
}

local function load_kitty_colors()
  local colors = {}
  local seen = {}
  local home = vim.env.HOME or ''

  local function parse(path)
    if seen[path] then
      return
    end
    seen[path] = true
    local fh = io.open(path, 'r')
    if not fh then
      return
    end
    local base = path:match('^(.*)/[^/]*$') or '.'
    for line in fh:lines() do
      local key, rest = line:match('^%s*([%w_]+)%s+(.-)%s*$')
      if key == 'include' then
        local inc = rest:gsub('^["\']', ''):gsub('["\']$', '')
        if inc:sub(1, 1) == '~' then
          inc = home .. inc:sub(2)
        elseif inc:sub(1, 1) ~= '/' then
          inc = base .. '/' .. inc
        end
        parse(inc)
      elseif key == 'foreground' or key == 'background' or (key and key:match('^color%d+$')) then
        local hex = rest:match('^(#%x%x%x%x%x%x)')
        if hex then
          colors[key] = hex
        end
      end
    end
    fh:close()
  end

  parse(home .. '/.config/kitty/kitty.conf')
  return colors
end

local kitty_colors = load_kitty_colors()

local base16 = {}
for i = 0, 15 do
  base16[i + 1] = kitty_colors['color' .. i] or fallback16[i + 1]
end

local function xterm_rgb(n)
  if not n or n < 0 or n > 255 then
    return nil
  end
  local kitty = kitty_colors['color' .. n]
  if kitty then
    return kitty
  end
  if n < 16 then
    return base16[n + 1]
  end
  if n < 232 then
    n = n - 16
    local vals = { 0, 95, 135, 175, 215, 255 }
    local r = math.floor(n / 36)
    local g = math.floor((n % 36) / 6)
    local b = n % 6
    return string.format('#%02x%02x%02x', vals[r + 1], vals[g + 1], vals[b + 1])
  end
  local v = 8 + (n - 232) * 10
  return string.format('#%02x%02x%02x', v, v, v)
end

local function clamp(n)
  return math.max(0, math.min(255, n))
end

local function rgb_hex(r, g, b)
  r, g, b = tonumber(r), tonumber(g), tonumber(b)
  if not (r and g and b) then return nil end
  return string.format('#%02x%02x%02x', clamp(r), clamp(g), clamp(b))
end

local function new_style()
  return { bold = false, dim = false, italic = false, underline = false, reverse = false, strike = false }
end

local function copy_style(s)
  return {
    fg = s.fg, bg = s.bg, bold = s.bold, dim = s.dim,
    italic = s.italic, underline = s.underline, reverse = s.reverse, strike = s.strike,
  }
end

local function style_key(s)
  return table.concat({
    s.fg or '', s.bg or '',
    s.bold and '1' or '0', s.dim and '1' or '0', s.italic and '1' or '0',
    s.underline and '1' or '0', s.reverse and '1' or '0', s.strike and '1' or '0',
  }, '|')
end

local function has_style(s)
  return s.fg or s.bg or s.bold or s.dim or s.italic or s.underline or s.reverse or s.strike
end

local hl_attrs = {
  bold = 'bold', dim = 'dim', italic = 'italic',
  underline = 'underline', reverse = 'reverse', strike = 'strikethrough',
}

local function hl(s)
  if not has_style(s) then
    return nil
  end
  local key = style_key(s)
  local name = hl_cache[key]
  if name then
    return name
  end
  hl_count = hl_count + 1
  name = 'KittyScrollbackAnsi' .. hl_count
  local opts = {}
  if s.fg then opts.fg = s.fg end
  if s.bg then opts.bg = s.bg end
  for attr, opt in pairs(hl_attrs) do
    if s[attr] then opts[opt] = true end
  end
  vim.api.nvim_set_hl(0, name, opts)
  hl_cache[key] = name
  return name
end

local function reset_style(s)
  s.fg, s.bg = nil, nil
  s.bold, s.dim, s.italic, s.underline, s.reverse, s.strike = false, false, false, false, false, false
end

local function apply_extended(target, style, mode, a, b, c)
  if mode == 2 then
    local hex = rgb_hex(a, b, c)
    if hex then
      style[target] = hex
    end
  elseif mode == 5 then
    local hex = xterm_rgb(tonumber(a))
    if hex then
      style[target] = hex
    end
  end
end

local attr_on = {
  [1] = 'bold', [2] = 'dim', [3] = 'italic',
  [4] = 'underline', [7] = 'reverse', [9] = 'strike',
}
local attr_off = {
  [22] = { 'bold', 'dim' }, [23] = { 'italic' }, [24] = { 'underline' },
  [27] = { 'reverse' }, [29] = { 'strike' },
}

local function apply_sgr_code(code, style)
  if code == 0 then
    reset_style(style)
  elseif attr_on[code] then
    style[attr_on[code]] = true
  elseif attr_off[code] then
    for _, attr in ipairs(attr_off[code]) do style[attr] = false end
  elseif code >= 30 and code <= 37 then
    style.fg = base16[code - 29]
  elseif code == 39 then
    style.fg = nil
  elseif code >= 40 and code <= 47 then
    style.bg = base16[code - 39]
  elseif code == 49 then
    style.bg = nil
  elseif code >= 90 and code <= 97 then
    style.fg = base16[code - 81]
  elseif code >= 100 and code <= 107 then
    style.bg = base16[code - 91]
  end
end

local function split(s, sep)
  local out = {}
  for part in (s .. sep):gmatch('([^' .. sep .. ']*)' .. sep) do
    out[#out + 1] = part
  end
  return out
end

local function apply_sgr(params, style)
  if params == '' then
    reset_style(style)
    return
  end
  local parts = split(params, ';')
  local i = 1
  while i <= #parts do
    local part = parts[i]
    local fields = part:find(':', 1, true) and split(part, ':') or nil
    local code = tonumber(fields and fields[1] or part) or 0
    if code == 38 or code == 48 or code == 58 then
      local target = code == 38 and 'fg' or (code == 48 and 'bg' or nil)
      if fields then
        local mode = tonumber(fields[2])
        if target and mode == 2 then
          local offset = (#fields >= 6) and 4 or 3
          apply_extended(target, style, 2, fields[offset], fields[offset + 1], fields[offset + 2])
        elseif target and mode == 5 then
          apply_extended(target, style, 5, fields[3])
        end
      else
        local mode = tonumber(parts[i + 1])
        if mode == 2 then
          if target then
            apply_extended(target, style, 2, parts[i + 2], parts[i + 3], parts[i + 4])
          end
          i = i + 4
        elseif mode == 5 then
          if target then
            apply_extended(target, style, 5, parts[i + 2])
          end
          i = i + 2
        end
      end
    else
      apply_sgr_code(code, style)
    end
    i = i + 1
  end
end

local function parse_line(line, style, lines)
  line = line:gsub('\r', '')
  local segs = {}
  local current_key = style_key(style)

  local function append(text)
    if text == '' then
      return
    end
    text = text:gsub('%z', '')
    if text == '' then
      return
    end
    local last = segs[#segs]
    if last and last.key == current_key then
      last.text = last.text .. text
    else
      segs[#segs + 1] = { text = text, style = copy_style(style), key = current_key }
    end
  end

  local i = 1
  while i <= #line do
    local esc = line:find('\27', i, true)
    if not esc then
      append(line:sub(i))
      break
    end
    if esc > i then
      append(line:sub(i, esc - 1))
    end

    local params = line:match('^\27%[([0-9;:]*)m', esc)
    if params then
      apply_sgr(params, style)
      current_key = style_key(style)
      i = esc + #params + 3
    else
      local body, after = line:match('^\27%]66;[^;]*;([^\7]*)\7()', esc)
      if body then
        append(body)
        i = after
      else
        body, after = line:match('^\27%]66;[^;]*;([^\27]*)\27\\()', esc)
        if body then
          append(body)
          i = after
        else
          local _, ce = line:find('^\27%[[0-?]*[ -/]*[@-~]', esc)
          if ce then
            i = ce + 1
          else
            local oe = line:match('^\27%][^\7]*\7()', esc)
              or line:match('^\27%][^\27]*\27\\()', esc)
            i = oe or (esc + 1)
          end
        end
      end
    end
  end

  while #segs > 0 do
    local last = segs[#segs]
    local trimmed = last.text:gsub('[ \t]+$', '')
    if trimmed == '' then
      segs[#segs] = nil
    else
      if trimmed ~= last.text then
        last.text = trimmed
      end
      break
    end
  end

  local parts = {}
  for idx, seg in ipairs(segs) do
    parts[idx] = seg.text
  end
  lines[#lines + 1] = { text = table.concat(parts), segs = segs }
end

local source = vim.env.KITTY_SCROLLBACK_FILE
local input = {}
if source and source ~= '' then
  local fh = io.open(source, 'r')
  if fh then
    input = vim.split(fh:read('*a'), '\n', { plain = true })
    fh:close()
  end
else
  input = vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local style = new_style()
local lines = {}
for _, line in ipairs(input) do
  parse_line(line, style, lines)
end

while #lines > 0 and #lines[#lines].segs == 0 do
  lines[#lines] = nil
end

local buf_lines = {}
for i, line in ipairs(lines) do
  buf_lines[i] = line.text
end

vim.o.termguicolors = true
for k, v in pairs({ modifiable = true, buftype = 'nofile', swapfile = false, filetype = '' }) do
  vim.bo[k] = v
end
for k, v in pairs({
  number = false, relativenumber = false, signcolumn = 'no', foldcolumn = '0',
  foldenable = false, list = false, spell = false, conceallevel = 0,
}) do
  vim.wo[k] = v
end

local normal = {}
if kitty_colors.foreground then
  normal.fg = kitty_colors.foreground
end
if kitty_colors.background then
  normal.bg = kitty_colors.background
end
if normal.fg or normal.bg then
  vim.api.nvim_set_hl(0, 'Normal', normal)
end

vim.api.nvim_buf_set_lines(0, 0, -1, false, buf_lines)
vim.api.nvim_buf_clear_namespace(0, ns, 0, -1)

for row, line in ipairs(lines) do
  local r = row - 1
  local col = 0
  for _, seg in ipairs(line.segs) do
    local group = hl(seg.style)
    local len = #seg.text
    if group and len > 0 then
      vim.api.nvim_buf_set_extmark(0, ns, r, col, {
        end_col = col + len,
        hl_group = group,
        priority = 200,
      })
    end
    col = col + len
  end
end

vim.bo.modified = false
if #buf_lines > 0 then
  vim.api.nvim_win_set_cursor(0, { #buf_lines, 0 })
end
vim.cmd('silent! normal! zb')
