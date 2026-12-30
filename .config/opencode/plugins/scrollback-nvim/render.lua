vim.o.termguicolors = true

local path = os.getenv('OPENCODE_SCROLLBACK_PAYLOAD') or vim.api.nvim_buf_get_name(0)
local fh = io.open(path, 'r')
if not fh then
  vim.notify('scrollback: cannot read payload', vim.log.levels.ERROR)
  return
end
local content = fh:read('*a')
fh:close()

local ok, payload = pcall(vim.json.decode, content)
if not ok or type(payload) ~= 'table' then
  vim.notify('scrollback: invalid payload', vim.log.levels.ERROR)
  return
end

local cols = math.max(20, vim.api.nvim_win_get_width(0))
local hls = {}
local hl_count = 0

local function hl(style)
  local fg = style.fg or ''
  local bg = style.bg or ''
  local flags = (style.bold and 'b' or '')
    .. (style.italic and 'i' or '')
    .. (style.underline and 'u' or '')
  if fg == '' and bg == '' and flags == '' then
    return nil
  end

  local key = fg .. '|' .. bg .. '|' .. flags
  local cached = hls[key]
  if cached then
    return cached
  end

  hl_count = hl_count + 1
  local name = 'OpencodeScrollback' .. tostring(hl_count)
  local opts = {}
  if fg ~= '' then
    opts.fg = '#' .. fg
  end
  if bg ~= '' then
    opts.bg = '#' .. bg
  end
  if style.bold then
    opts.bold = true
  end
  if style.italic then
    opts.italic = true
  end
  if style.underline then
    opts.underline = true
  end
  vim.api.nvim_set_hl(0, name, opts)
  hls[key] = name
  return name
end

local function clean_text(value)
  if type(value) ~= 'string' then
    return ''
  end
  value = value:gsub('\27%[[0-?]*[ -/]*[@-~]', '')
  value = value:gsub('\27%][^\7]*\7', '')
  value = value:gsub('\t', '  ')
  value = value:gsub('\n', ' ')
  value = value:gsub('\r', '')
  value = value:gsub('%z', '')
  value = value:gsub('%c', '')
  return value
end

local function display_width(text)
  if type(text) ~= 'string' then
    return 0
  end
  if text == '' then
    return 0
  end
  return vim.fn.strdisplaywidth(text)
end

local function split_by_width(text, avail)
  if avail <= 0 then
    return '', text
  end
  if display_width(text) <= avail then
    return text, ''
  end

  local total = vim.fn.strchars(text)
  local lo, hi = 1, total
  local best = 0
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    local sub = vim.fn.strcharpart(text, 0, mid)
    if display_width(sub) <= avail then
      best = mid
      lo = mid + 1
    else
      hi = mid - 1
    end
  end

  if best <= 0 then
    return '', text
  end
  return vim.fn.strcharpart(text, 0, best), vim.fn.strcharpart(text, best)
end

local function copy_style(seg)
  return {
    text = seg.text,
    fg = seg.fg,
    bg = seg.bg,
    bold = seg.bold,
    italic = seg.italic,
    underline = seg.underline,
  }
end

local function append_segment(line, seg, text)
  if text == '' then
    return
  end
  local copy = copy_style(seg)
  copy.text = text
  line.segs[#line.segs + 1] = copy
  line.width = line.width + display_width(text)
end

local function new_line(bg, cont)
  local line = { segs = {}, width = 0, bg = bg }
  if cont then
    for _, seg in ipairs(cont) do
      local text = clean_text(seg.text)
      if text ~= '' then
        append_segment(line, seg, text)
      end
    end
  end
  line.prefix_width = line.width
  return line
end

local function last_space_byte(text)
  for i = #text, 1, -1 do
    local byte = text:byte(i)
    if byte == 32 or byte == 9 then
      return i
    end
  end
  return nil
end

local visual = {}

for _, logical in ipairs(payload.lines or {}) do
  local cont = logical.cont or {}
  local bg = logical.bg
  local current = new_line(bg)
  local strip_leading = false

  local function wrap_line()
    visual[#visual + 1] = current
    current = new_line(bg, cont)
    strip_leading = true
  end

  for _, seg in ipairs(logical.segments or {}) do
    local remaining = clean_text(seg.text)
    while remaining ~= '' do
      if strip_leading then
        remaining = remaining:gsub('^ +', '')
        strip_leading = false
      end

      if remaining ~= '' then
        local avail = cols - current.width
        if avail <= 0 then
          wrap_line()
          avail = cols - current.width
        end

        if avail <= 0 then
          local ch = vim.fn.strcharpart(remaining, 0, 1)
          append_segment(current, seg, ch)
          remaining = vim.fn.strcharpart(remaining, 1)
          if remaining ~= '' then
            wrap_line()
          end
        else
          local head, tail = split_by_width(remaining, avail)
          if head == '' then
            wrap_line()
            avail = cols - current.width
            if avail <= 0 then
              head = vim.fn.strcharpart(remaining, 0, 1)
              tail = vim.fn.strcharpart(remaining, 1)
            else
              head, tail = split_by_width(remaining, avail)
              if head == '' then
                head = vim.fn.strcharpart(remaining, 0, 1)
                tail = vim.fn.strcharpart(remaining, 1)
              end
            end
          end

          local moved = false
          if tail ~= '' then
            local cut = last_space_byte(head)
            if cut then
              local before = head:sub(1, cut - 1)
              local after = head:sub(cut + 1)
              if before ~= '' or current.width > current.prefix_width then
                head = before
                tail = after .. tail
              end
            elseif current.width > current.prefix_width then
              wrap_line()
              moved = true
            end
          end

          if not moved then
            append_segment(current, seg, head)
            remaining = tail
            if remaining ~= '' then
              wrap_line()
            end
          end
        end
      end
    end
  end

  visual[#visual + 1] = current
end

while #visual > 0 and #visual[#visual].segs == 0 do
  visual[#visual] = nil
end

local buf_lines = {}
for i, line in ipairs(visual) do
  local parts = {}
  for _, seg in ipairs(line.segs) do
    parts[#parts + 1] = seg.text
  end
  buf_lines[i] = table.concat(parts)
end

vim.bo.modifiable = true
vim.bo.buftype = 'nofile'
vim.bo.swapfile = false
vim.bo.filetype = ''
vim.api.nvim_buf_set_name(0, 'opencode-scrollback')
vim.wo.number = false
vim.wo.relativenumber = false
vim.wo.statuscolumn = ''
vim.wo.signcolumn = 'no'
vim.wo.foldcolumn = '0'
vim.wo.foldenable = false
vim.wo.list = false
vim.wo.wrap = false
vim.wo.cursorline = false
vim.wo.colorcolumn = ''
vim.wo.spell = false
vim.wo.conceallevel = 0

vim.api.nvim_buf_set_lines(0, 0, -1, false, buf_lines)

local ns = vim.api.nvim_create_namespace('opencode_scrollback')
vim.api.nvim_buf_clear_namespace(0, ns, 0, -1)

for row, line in ipairs(visual) do
  local r = row - 1
  if line.bg and line.bg ~= '' then
    local group = hl({ bg = line.bg })
    if group then
      vim.api.nvim_buf_set_extmark(0, ns, r, 0, { line_hl_group = group, priority = 100 })
    end
  end

  local col = 0
  for _, seg in ipairs(line.segs) do
    local byte_len = #seg.text
    if byte_len > 0 then
      local style = seg
      if line.bg and line.bg ~= '' and (not seg.bg or seg.bg == '') then
        style = copy_style(seg)
        style.bg = line.bg
      end
      local group = hl(style)
      if group then
        vim.api.nvim_buf_set_extmark(0, ns, r, col, {
          end_col = col + byte_len,
          hl_group = group,
          priority = 200,
        })
      end
      col = col + byte_len
    end
  end
end

vim.bo.modified = false
if #buf_lines > 0 then
  vim.api.nvim_win_set_cursor(0, { #buf_lines, 0 })
end
vim.cmd('silent! normal! zb')
