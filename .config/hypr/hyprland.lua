---------------
---- DEBUG ----
---------------

hl.config({
  debug = {
    disable_logs  = false,
    error_position = 1,
    -- suppress_errors = true,
  },
})

------------------
---- MONITORS ----
------------------

hl.monitor({ output = "eDP-1", mode = "1920x1080@60", position = "auto", scale = 1 })
hl.monitor({ output = "HDMI-A-1", mirror = "eDP-1" })

----------------------
---- MY VARIABLES ----
----------------------

local mod = "SUPER"

local reset                = "hyprctl dispatch 'hl.dsp.submap(\"reset\")' && "
local SCRATCHPAD_WS        = "special:scratchpad"
local default_layout       = "master"
local scratchpad_window    = nil
local last_tiled_window    = {}
local last_floating_window = {}
local smart_gaps           = true
local SCROLL_REPEAT_MS     = 25
local scroll_timer

-------------------
---- AUTOSTART ----
-------------------

hl.on("hyprland.start", function()
  hl.exec_cmd("udiskie")
  hl.exec_cmd("hypridle")
  hl.exec_cmd("quickshell")
  hl.exec_cmd("xhost +si:localuser:$USER")
  hl.exec_cmd("~/Scripts/daily_backup.sh")
  hl.exec_cmd("wl-clip-persist --clipboard regular")
  hl.exec_cmd("wl-paste --type text --watch cliphist store")
  hl.exec_cmd("wl-paste --type image --watch cliphist store")
  hl.exec_cmd('pkill -x ydotoold; rm -f "$XDG_RUNTIME_DIR/.ydotool_socket"; ydotoold')
  hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP")
  hl.exec_cmd("brave-origin --test-type --remote-debugging-port=9999 --app=file:///home/muhammad/Projects/new-tab-page/index.html")
  hl.exec_cmd("aria2c -d '/home/muhammad/Downloads' --enable-rpc --rpc-listen-all --rpc-allow-origin-all --rpc-listen-port=6800")
end)

-------------------------------
---- ENVIRONMENT VARIABLES ----
-------------------------------

hl.env("XCURSOR_THEME",                "Dracula-cursors")
hl.env("XCURSOR_SIZE",                 "24")
hl.env("HYPRCURSOR_THEME",             "hyprcursor_Dracula")
hl.env("HYPRCURSOR_SIZE",              "24")

hl.env("QT_QPA_PLATFORM",                    "wayland")
hl.env("QT_QPA_PLATFORMTHEME",               "qt5ct:qt6ct")
hl.env("QT_FFMPEG_DECODING_HW_DEVICE_TYPES", "cuda,vaapi,vdpau,vulkan")
hl.env("QT_FFMPEG_ENCODING_HW_DEVICE_TYPES", "cuda,vaapi,vdpau,vulkan")
hl.env("GTK_THEME",                          "Tokyonight-Dark")

hl.env("LIBVA_DRIVER_NAME",            "nvidia")
hl.env("__GLX_VENDOR_LIBRARY_NAME",    "nvidia")
hl.env("NVD_BACKEND",                  "direct")
hl.env("XDG_SESSION_TYPE",             "wayland")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

------------------------
---- CUSTOM LAYOUTS ----
------------------------

local column_weights = {}
local COLUMN_MIN_WIDTH = 80

local function column_key(target)
  local win = target.window
  if win and win.address then return win.address end
  return "index:" .. tostring(target.index)
end

local function column_weight(key)
  local w = column_weights[key]
  if type(w) == "number" and w > 0 then return w end
  return 1
end

hl.layout.register("columns", {
  recalculate = function(ctx)
    local targets = ctx.targets
    local n = #targets
    if n == 0 then
      return
    end
    local area = ctx.area
    local total = 0
    for _, target in ipairs(targets) do
      total = total + column_weight(column_key(target))
    end
    if total <= 0 then total = n end
    local right = area.x + area.w
    for _, target in ipairs(targets) do
      local w = area.w * column_weight(column_key(target)) / total
      target:place({ x = right - w, y = area.y, w = w, h = area.h })
      right = right - w
    end
  end,
  layout_msg = function(ctx, msg)
    local args = {}
    for token in msg:gmatch("%S+") do
      args[#args + 1] = token
    end
    if args[1] ~= "colresize" or args[2] == nil then return true end
    local targets = ctx.targets
    local n = #targets
    local area = ctx.area
    if n < 2 or area.w <= 0 then return true end
    local active = hl.get_active_window()
    if active == nil then return true end

    local focused = nil
    for _, target in ipairs(targets) do
      local win = target.window
      if win and win.address == active.address then
        focused = target
        break
      end
    end
    if focused == nil then return true end
    local arg = args[2]
    local value = tonumber(arg)
    if value == nil then return true end
    local signed = arg:sub(1, 1) == "+" or arg:sub(1, 1) == "-"
    local focused_key = column_key(focused)
    local total, focused_w = 0, 0
    for _, target in ipairs(targets) do
      local weight = column_weight(column_key(target))
      total = total + weight
      if target == focused then focused_w = weight end
    end
    local others = total - focused_w
    if others <= 0 then return true end
    local min_frac = math.min(0.45, COLUMN_MIN_WIDTH / area.w)
    local max_frac = math.max(min_frac, 1 - (n - 1) * min_frac)
    local new_frac
    if signed then
      new_frac = focused_w / total + value / area.w
    else
      new_frac = value
    end
    new_frac = math.max(min_frac, math.min(max_frac, new_frac))
    column_weights[focused_key] = others * new_frac / (1 - new_frac)
    return true
  end,
})

-----------------------
---- LOOK AND FEEL ----
-----------------------

hl.config({
  general = {
    layout           = default_layout,
    gaps_in          = 4,
    gaps_out         = 8,
    border_size      = 2,
    resize_on_border = false,
    allow_tearing    = false,
    col = {
      active_border   = "rgba(E1E2E7EE)",
      inactive_border = "rgba(595959EE)",
    },
  },

  decoration = {
    rounding         = 4,
    active_opacity   = 1.0,
    inactive_opacity = 1.0,
    shadow = {
      enabled      = false,
      range        = 4,
      render_power = 3,
      color        = "rgba(1A1A1AEE)",
    },
    blur = {
      enabled = true,
    },
  },

  animations = {
    enabled = true,
  },

  dwindle = {
    force_split                  = 1,
    preserve_split               = true,
  },

  master = {
    mfact      = 0.5,
    new_on_top = true,
    new_status = "master",
  },

  scrolling = {
    direction = "left",
  },

  group = {
    col = {
      border_active           = "rgba(E1E2E7EE)",
      border_inactive         = "rgba(595959AA)",
      border_locked_active    = "rgba(E1E2E7EE)",
      border_locked_inactive  = "rgba(595959AA)",
    },
    groupbar = {
      enabled               = true,
      render_titles         = true,
      gradients             = true,
      gradient_rounding     = 4,
      rounding              = 4,
      height                = 16,
      indicator_height      = 0,
      indicator_gap         = 0,
      gaps_in               = 2,
      gaps_out              = 4,
      font_size             = 10,
      font_weight_active    = "bold",
      font_weight_inactive  = "normal",
      text_color                  = "rgba(1A1B26FF)",
      text_color_inactive         = "rgba(E1E2E7B3)",
      text_color_locked_active    = "rgba(1A1B26B3)",
      text_color_locked_inactive  = "rgba(7AA2F7B3)",
      col = {
        active          = "rgba(E1E2E7EE)",
        inactive        = "rgba(24273ACC)",
        locked_active   = "rgba(7AA2F7EE)",
        locked_inactive = "rgba(24273ACC)",
      },
    },
  },

  misc = {
    disable_hyprland_logo      = true,
    enable_anr_dialog          = false,
    initial_workspace_tracking = 0,
  },

  layers = {
    layers_hog_keyboard_focus = false
  },

  cursor = {
    no_hardware_cursors = 2,
    hotspot_padding     = 2,
    no_warps            = true,
    inactive_timeout    = 5,
  },

  input = {
    kb_layout                   = "us,eg",
    kb_options                  = "lv3:ralt_alt,grp:alt_shift_toggle",
    follow_mouse                = 2,
    float_switch_override_focus = 0,
    sensitivity                 = 0.6,
    repeat_delay                = 240,
    repeat_rate                 = 42,
    touchpad = {
      natural_scroll = true,
      scroll_factor  = 3,
    },
  },
})

-- Touchpad-only cursor sensitivity
hl.device({
  name        = "elan074b:00-04f3:3169-touchpad",
  sensitivity = 0.9,
})

-- Animations
hl.curve("easeOut",   { type = "bezier", points = { {0.46, 1.0}, {0.29, 1} } })
hl.curve("easeClose", { type = "bezier", points = { {0.08, 0.92}, {0, 1}   } })

hl.animation({ leaf = "windows",    enabled = true, speed = 3, bezier = "easeOut",   style = "slide" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 6, bezier = "easeClose", style = "slide" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 2, bezier = "default",   style = "fade" })
hl.animation({ leaf = "layers",     enabled = true, speed = 2, bezier = "default",   style = "fade" })
hl.animation({ leaf = "layersOut",  enabled = true, speed = 2, bezier = "default",   style = "fade" })
hl.animation({ leaf = "border",     enabled = true, speed = 2, bezier = "easeOut" })
hl.animation({ leaf = "fade",       enabled = true, speed = 2, bezier = "easeOut" })

-- Gesture
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })

------------------------------
---- WINDOWS & WORKSPACES ----
------------------------------

hl.window_rule({
  name  = "suppress-maximize-events",
  match = { class = ".*" },
  suppress_event = "maximize",
})

hl.window_rule({
  name  = "fix-xwayland-drags",
  match = {
    class      = "^$",
    title      = "^$",
    xwayland   = true,
    float      = true,
    fullscreen = false,
    pin        = false,
  },
  no_focus = true,
})

hl.window_rule({
  name  = "move-hyprland-run",
  match = { class = "hyprland-run" },
  move  = "20 monitor_h-120",
  float = true,
})

-- Smart gaps (ignoring special workspaces)
hl.workspace_rule({ workspace = "w[tv1]s[false]", gaps_out = 0, gaps_in = 0 })
hl.workspace_rule({ workspace = "f[1]s[false]", gaps_out = 0, gaps_in = 0 })
hl.window_rule({ match = { float = false, workspace = "w[tv1]s[false]" }, border_size = 0 })
hl.window_rule({ match = { float = false, workspace = "w[tv1]s[false]" }, rounding = 0 })
hl.window_rule({ match = { float = false, workspace = "f[1]s[false]" }, border_size = 0 })
hl.window_rule({ match = { float = false, workspace = "f[1]s[false]" }, rounding = 0 })

-- General window rules
hl.window_rule({ match = { class = ".*" }, no_blur = true })
hl.window_rule({ match = { float = true }, animation = "fade" })
hl.window_rule({ match = { class = "^$", title = "^$" }, float = true })

hl.window_rule({ match = { class = "^arandr$" }, float = true })
hl.window_rule({ match = { class = "^timeshift-gtk$" }, float = true })
hl.window_rule({ match = { class = "^nl%.hjdskes%.gcolor3$" }, float = true })
hl.window_rule({ match = { class = "^hyprland-share-picker$" }, float = true })
hl.window_rule({ match = { class = "^thunar$", title = "^Rename.*$" }, float = true })
hl.window_rule({ match = { class = "^print-pdf.py$", title = "^Print$" }, float = true })
hl.window_rule({ match = { class = "^thunar$", title = "^File Operation Progress$" }, float = true })
hl.window_rule({ match = { class = "^org.inkscape.Inkscape$", title = "^SVG Input$" }, float = true })

hl.window_rule({ match = { class = "^com-jetbrains-toolbox-entry-ToolboxEntry$" }, tile = true })
hl.window_rule({ match = { title = "^WhatsApp Web$" }, tile = true })

hl.window_rule({ match = { class = "^yt-dlp$" }, workspace = 9 })
hl.window_rule({ match = { class = "^autodlp$" }, workspace = 9 })
hl.window_rule({ match = { title = "^meet.google.com is sharing your screen.$" }, workspace = "9 silent" })
hl.window_rule({ match = { class = "^ultracopier$", title = "^Monitor$" }, workspace = "special:hidden silent" })
hl.window_rule({ match = { class = "^Emulator$", title = "^Emulator$", float = true }, workspace = "special:hidden silent" })
hl.window_rule({ match = { class = "^brave-__home_muhammad_Projects_new-tab-page_index.html-Default$" }, workspace = "special:hidden silent" })
hl.window_rule({ match = { class = "^chrome-__home_muhammad_Projects_new-tab-page_index.html-Default$" }, workspace = "special:hidden silent" })

hl.window_rule({ match = { title = "^(Copy|Move) - Ultracopier$" }, size = "680 210" })
hl.window_rule({ match = { class = "^ultracopier$" }, float = true, center = true })
hl.window_rule({ match = { class = "^flameshot$" }, float = true, border_size = 0 })
hl.window_rule({ match = { class = "^octave-cli.*$" }, float = true, size = "1600 900" })
hl.window_rule({ match = { class = "^xdg-desktop-portal-gtk$" }, float = true, size = "960 600" })
hl.window_rule({ match = { class = "^net%.sapples%.LiveCaptions$" }, float = true, move = "500 900" })
hl.window_rule({ match = { class = "^termfilechooser$" }, float = true, center = true, size = "1280 720" })
hl.window_rule({ match = { class = "^hiddenkitty.*$" }, float = true, no_initial_focus = true, move = "3000 3000" })
hl.window_rule({ match = { class = "^org%.telegram%.desktop$", title = "^Media viewer$" }, float = true, fullscreen = true })
hl.window_rule({ match = { class = "^explorer.exe$", title = "^WineDesktop - Wine Desktop$" }, float = true, center = true })
hl.window_rule({ match = { class = "^Waydroid$" }, float = true, size = "468 1036", move = "1444 34", no_initial_focus = true })
hl.window_rule({ match = { class = "^brave-translate.google.com.eg__-Default$" }, workspace = "special:minimized silent", no_initial_focus = true, float = true, size = "740 960", opacity = 0.85 })
hl.window_rule({ match = { class = "^chrome-translate.google.com.eg__-Default$" }, workspace = "special:minimized silent", no_initial_focus = true, float = true, size = "740 960", opacity = 0.85 })

-- Layer rules
hl.layer_rule({ match = { namespace = "logout_dialog" }, blur = true })

-------------------
---- FUNCTIONS ----
-------------------

local function is_hidden(win)
  local wsw = win.workspace
  if wsw == nil then return true end
  return wsw.special == true
end

local function is_marked(addr)
  return scratchpad_window ~= nil and scratchpad_window.address == addr
end

local function find_window(addr)
  if addr == nil then return nil end
  for _, win in ipairs(hl.get_windows()) do
    if win.address == addr then return win end
  end
  return nil
end

local function call_window(win, ws)
  hl.dispatch(hl.dsp.window.move({ workspace = ws.id, window = win, follow = false }))
  hl.dispatch(hl.dsp.focus({ window = win }))
  hl.dispatch(hl.dsp.window.bring_to_top())
end

local function current_layout()
  local ws = hl.get_active_workspace()
  if ws == nil then return default_layout end
  return ws.tiled_layout or default_layout
end

local function is_columns()
  local l = current_layout()
  return l == "lua:columns" or l:find("columns", 1, true) ~= nil
end

local function group_dir_for(dir)
  if dir == "left" or dir == "up" then return "prev" end
  return "next"
end

local function group_navigate_or_fallback(group_dir, fallback)
  local w = hl.get_active_window()
  if w and w.group and w.group.size > 1 then
    local idx = w.group.current_index
    local size = w.group.size
    local at_edge = (group_dir == "prev" and idx == 1) or (group_dir == "next" and idx == size)
    if not at_edge then
      hl.dispatch(group_dir == "prev" and hl.dsp.group.prev() or hl.dsp.group.next())
      return true
    end
  end
  if fallback then fallback() end
  return false
end

local function smart_focus(dir)
  local group_dir = group_dir_for(dir)
  group_navigate_or_fallback(group_dir, function()
    local layout = current_layout()
    if layout == "scrolling" then
      dir = ({ left = "r", right = "l", up = "u", down = "d" })[dir] or dir
      hl.dispatch(hl.dsp.layout("focus " .. dir))
    else
      hl.dispatch(hl.dsp.focus({ direction = dir }))
      hl.dispatch(hl.dsp.window.bring_to_top())
    end
  end)
end

local function pointer_move(dx, dy)
  return hl.dsp.exec_cmd(string.format("ydotool mousemove -- %d %d", dx, dy))
end

local function wheel_tick(dy)
  return hl.dispatch(hl.dsp.exec_cmd(string.format("ydotool mousemove -w -- 0 %d", dy)))
end

local function scroll_repeat(dy)
  return function()
    if not scroll_timer then
      scroll_timer = hl.timer(function()
        if hl.is_key_down("k") then
          wheel_tick(1)
        elseif hl.is_key_down("j") then
          wheel_tick(-1)
        else
          scroll_timer:set_enabled(false)
        end
      end, { timeout = SCROLL_REPEAT_MS, type = "repeat" })
      scroll_timer:set_enabled(false)
    end

    scroll_timer:set_enabled(true)
    return wheel_tick(dy)
  end
end

local function smart_cycle(cycle_dir)
  local group_dir = cycle_dir == "prev" and "prev" or "next"
  group_navigate_or_fallback(group_dir, function()
    local layout = current_layout()
    if layout == "scrolling" then
      local d = cycle_dir == "next" and "d" or "u"
      hl.dispatch(hl.dsp.layout("focus " .. d))
    elseif layout == "dwindle" then
      local dir = cycle_dir == "next" and "down" or "up"
      hl.dispatch(hl.dsp.focus({ direction = dir }))
      hl.dispatch(hl.dsp.window.bring_to_top())
    elseif is_columns() then
      local dir = cycle_dir == "next" and "down" or "up"
      hl.dispatch(hl.dsp.focus({ direction = dir }))
      hl.dispatch(hl.dsp.window.bring_to_top())
    else
      hl.dispatch(hl.dsp.layout(cycle_dir == "next" and "cyclenext" or "cycleprev"))
    end
  end)
end

local function move_window(direction)
  local w = hl.get_active_window()
  if w == nil then return end
  if w.floating then
    local dirs = {
      l = { x = -20, y = 0 },
      r = { x = 20,  y = 0 },
      u = { x = 0,   y = -20 },
      d = { x = 0,   y = 20 },
    }
    local d = dirs[direction]
    hl.dispatch(hl.dsp.window.move({ x = d.x, y = d.y, relative = true }))
    return
  end
  if w.group and w.group.size > 1 then
    local idx = w.group.current_index
    local size = w.group.size
    local group_dir = nil
    if direction == "l" or direction == "u" then group_dir = "prev"
    elseif direction == "r" or direction == "d" then group_dir = "next" end
    if group_dir then
      local at_edge = (group_dir == "prev" and idx == 1) or (group_dir == "next" and idx == size)
      if not at_edge then
        hl.dispatch(hl.dsp.group.move_window({ forward = group_dir == "next" }))
        return
      end
    end
  end
  local was_outside = not w.group or w.group.size <= 1
  local moved_addr = w.address
  if current_layout() == "scrolling" and (direction == "l" or direction == "r") then
    local scroll_dir = hl.get_config("scrolling.direction") or "right"
    local logical = nil
    if scroll_dir == "left" then
      logical = direction == "r" and "prev" or "next"
    elseif scroll_dir == "right" then
      logical = direction == "r" and "next" or "prev"
    end
    if logical then
      hl.dispatch(hl.dsp.layout("consume_or_expel " .. logical))
    else
      hl.dispatch(hl.dsp.window.move({ direction = direction, group_aware = true }))
    end
  else
    local move_direction = direction
    if is_columns() then
      move_direction = ({ l = "r", r = "l", u = "d", d = "u" })[direction] or direction
    end
    hl.dispatch(hl.dsp.window.move({ direction = move_direction, group_aware = true }))
  end
  if not was_outside then return end
  hl.timer(function()
    local aw = hl.get_active_window()
    if aw == nil or aw.address ~= moved_addr then
      for _, win in ipairs(hl.get_windows()) do
        if win.address == moved_addr then
          aw = win
          break
        end
      end
      if aw == nil then return end
    end
    if aw.group == nil or aw.group.size <= 1 then return end
    local size = aw.group.size
    local idx = aw.group.current_index
    local desired = (direction == "r" or direction == "d") and 1 or size
    if idx == desired then return end
    if desired == 1 then
      for _ = 1, idx - 1 do hl.dispatch(hl.dsp.group.move_window({ forward = false })) end
    else
      for _ = 1, size - idx do hl.dispatch(hl.dsp.group.move_window({ forward = true })) end
    end
  end, { timeout = 30, type = "oneshot" })
end

local function resize_window(direction)
  local w = hl.get_active_window()
  if w == nil then return end
  if not w.floating then
    if is_columns() then
      if direction == "l" then
        hl.dispatch(hl.dsp.layout("colresize -50"))
      elseif direction == "r" then
        hl.dispatch(hl.dsp.layout("colresize +50"))
      end
      return
    end
    if current_layout() == "scrolling" and (direction == "l" or direction == "r") then
      hl.dispatch(hl.dsp.layout(direction == "l" and "colresize -0.025" or "colresize +0.025"))
      return
    end
  end
  local dirs = {
    l = { x = -50, y = 0 },
    r = { x = 50,  y = 0 },
    u = { x = 0,   y = -50 },
    d = { x = 0,   y = 50 },
  }
  local d = dirs[direction]
  hl.dispatch(hl.dsp.window.resize({ x = d.x, y = d.y, relative = true }))
end

function SetGaps(delta)
  local gaps_out = hl.get_config("general.gaps_out")
  local current_out = gaps_out.top or gaps_out
  local new_out = math.max(0, current_out + delta)
  local new_in = math.max(0, math.floor(new_out / 2))
  hl.config({
    general = {
      gaps_in = new_in,
      gaps_out = new_out,
    }
  })
end

function ToggleGaps()
  local gaps_out = hl.get_config("general.gaps_out")
  local current_out = gaps_out.top or gaps_out
  local current_in = hl.get_config("general.gaps_in")
  local current_in_val = current_in.top or current_in
  if current_out > 0 or current_in_val > 0 then
    hl.config({
      general = {
        gaps_in = 0,
        gaps_out = 0,
      }
    })
  else
    hl.config({
      general = {
        gaps_in = 4,
        gaps_out = 8,
      }
    })
  end
end

function SetWorkspaceLayout(target)
  local ws = hl.get_active_workspace()
  if not ws then
    return
  end
  hl.workspace_rule({ workspace = tostring(ws.name), layout = target })
  local label = (target:gsub("^lua:", ""))
  hl.dispatch(hl.dsp.exec_cmd(
    "notify-send -t 2000 'Hyprland' 'Workspace " .. ws.name .. ": Layout changed to " .. label .. "'"
  ))
end

function ToggleSmartGaps()
  smart_gaps = not smart_gaps
  if smart_gaps then
    hl.workspace_rule({ workspace = "w[tv1]s[false]", gaps_out = 0, gaps_in = 0 })
    hl.workspace_rule({ workspace = "f[1]s[false]",   gaps_out = 0, gaps_in = 0 })
    hl.window_rule({ match = { float = false, workspace = "w[tv1]s[false]" }, border_size = 0, rounding = 0 })
    hl.window_rule({ match = { float = false, workspace = "f[1]s[false]"   }, border_size = 0, rounding = 0 })
  else
    hl.workspace_rule({ workspace = "w[tv1]s[false]", gaps_out = 8, gaps_in = 4 })
    hl.workspace_rule({ workspace = "f[1]s[false]",   gaps_out = 8, gaps_in = 4 })
    hl.window_rule({ match = { float = false, workspace = "w[tv1]s[false]" }, border_size = 2, rounding = 4 })
    hl.window_rule({ match = { float = false, workspace = "f[1]s[false]"   }, border_size = 2, rounding = 4 })
  end
end

function ToggleFloating()
  local before = hl.get_active_window()
  if before == nil then return end
  local addr = before.address
  local was_floating = before.floating
  hl.dispatch(hl.dsp.window.float({ action = "toggle", window = before }))
  local w = find_window(addr)
  if w == nil then return end
  if was_floating and not w.floating and not is_hidden(w) and is_marked(addr) then
    scratchpad_window = nil
  end
  if not w.floating then return end
  hl.dispatch(hl.dsp.window.center())
  hl.dispatch(hl.dsp.window.bring_to_top())
  local resizeClasses = { kitty = true, helium = true, ["brave-origin"] = true }
  if resizeClasses[w.class] then
    hl.dispatch(hl.dsp.window.resize({ x = 1600, y = 900, relative = false }))
    hl.dispatch(hl.dsp.window.center())
  end
end

function ToggleFocusFloat()
  local function is_window_valid(saved, floating)
    if saved == nil then return false end
    for _, win in ipairs(hl.get_windows()) do
      if win.address == saved.address then
        return win.floating == floating
      end
    end
    return false
  end
  local w = hl.get_active_window()
  if w == nil then return end
  local ws = hl.get_active_workspace()
  if ws == nil or ws.id < 0 then return end
  local id = ws.id
  if not id then return end
  if w.floating then
    last_floating_window[id] = w
    if is_window_valid(last_tiled_window[id], false) then
      hl.dispatch(hl.dsp.focus({ window = last_tiled_window[id] }))
    else
      last_tiled_window[id] = nil
      hl.dispatch(hl.dsp.focus({ window = "tiled" }))
    end
  else
    last_tiled_window[id] = w
    if is_window_valid(last_floating_window[id], true) then
      hl.dispatch(hl.dsp.focus({ window = last_floating_window[id] }))
    else
      last_floating_window[id] = nil
      hl.dispatch(hl.dsp.focus({ window = "floating" }))
    end
    hl.dispatch(hl.dsp.window.bring_to_top())
  end
end

function GroupAll()
  local directions = { "u", "r", "d", "l" }
  local workspace = hl.get_active_workspace()
  if not workspace then return end
  local windows = hl.get_windows({ workspace = workspace })
  if #windows < 2 then return end
  -- Skip if everything is already in one group
  local group = windows[1].group
  if group then
    local all_grouped = true
    for _, window in ipairs(windows) do
      if window.group ~= group then
        all_grouped = false
        break
      end
    end
    if all_grouped then return end
  end
  -- Focus master and make it the anchor
  hl.dispatch(hl.dsp.layout("focusmaster master"))
  local master = hl.get_active_window()
  if not master then return end
  if not master.group then
    hl.dispatch(hl.dsp.group.toggle({ window = master }))
  end
  local dissolved_groups = {}
  for _, window in ipairs(windows) do
    if window.address ~= master.address then
      if window.group and window.group ~= master.group
          and not dissolved_groups[window.group] then
        hl.dispatch(hl.dsp.group.toggle({ window = window }))
        dissolved_groups[window.group] = true
      end
      for _, direction in ipairs(directions) do
        hl.dispatch(hl.dsp.window.move({
          window = window,
          into_group = direction,
        }))
      end
    end
  end
end

function RestoreMinimized()
  local minimized = {}
  for _, win in ipairs(hl.get_windows()) do
    if win.workspace ~= nil and win.workspace.name == "special:minimized" then
      table.insert(minimized, win)
    end
  end
  if #minimized > 1 then
    hl.dispatch(hl.dsp.exec_cmd("hyprminimizer menu"))
  else
    hl.dispatch(hl.dsp.exec_cmd("hyprminimizer restore-last"))
  end
end

function Scratchpad()
  local SCRATCH_WIDTH = 1600
  local SCRATCH_HEIGHT = 900
  local ws = hl.get_active_workspace()
  if ws == nil or ws.id < 0 then return end
  local tracked = nil
  if scratchpad_window ~= nil then
    tracked = find_window(scratchpad_window.address)
    if tracked == nil then scratchpad_window = nil end
  end
  if tracked ~= nil then
    scratchpad_window = tracked
    if is_hidden(tracked) or tracked.workspace.id ~= ws.id then
      call_window(tracked, ws)
      scratchpad_window = tracked -- restoring never drops the marking
      return
    end
    hl.dispatch(hl.dsp.window.move({ workspace = SCRATCHPAD_WS, window = tracked, follow = false }))
    return
  end
  local w = hl.get_active_window()
  if w == nil then return end
  if not w.floating then
    hl.dispatch(hl.dsp.window.float({ action = "set" }))
    hl.dispatch(hl.dsp.window.resize({ x = SCRATCH_WIDTH, y = SCRATCH_HEIGHT, relative = false }))
    hl.dispatch(hl.dsp.window.center())
  end
  scratchpad_window = w
  hl.dispatch(hl.dsp.window.move({ workspace = SCRATCHPAD_WS, window = w, follow = false }))
end

-----------------
---- SUBMAPS ----
-----------------

-- Passthrough submap
hl.define_submap("passthrough", function()
  hl.bind(mod .. " + CTRL + v", hl.dsp.submap("reset"))
end)

-- Hyprsunset submap
hl.define_submap("hyprsunset", function()
  local temps = { ["1"]=5000, ["2"]=4000, ["3"]=3500, ["4"]=3000, ["5"]=2500,
                  ["6"]=2000, ["7"]=1750, ["8"]=1500, ["9"]=1250, ["0"]=1000 }
  for key, temp in pairs(temps) do
      hl.bind(key, hl.dsp.exec_cmd(reset .. "killall hyprsunset; sleep 0.1; hyprsunset -t " .. temp))
  end
  hl.bind("r", hl.dsp.exec_cmd(reset .. "killall hyprsunset"))

  hl.bind("ESCAPE",      hl.dsp.submap("reset"))
  hl.bind(mod .. " + n", hl.dsp.submap("reset"))
end)

-- Layouts submap
hl.define_submap("layouts", function()
  hl.bind("c", function() SetWorkspaceLayout("lua:columns") end) hl.bind("c", hl.dsp.submap("reset"))
  hl.bind("d", function() SetWorkspaceLayout("dwindle") end) hl.bind("d", hl.dsp.submap("reset"))
  hl.bind("m", function() SetWorkspaceLayout("master") end) hl.bind("m", hl.dsp.submap("reset"))
  hl.bind("s", function() SetWorkspaceLayout("scrolling") end) hl.bind("s", hl.dsp.submap("reset"))

  hl.bind("CTRL + f", hl.dsp.layout("colresize 1.0")) hl.bind("CTRL + f", hl.dsp.submap("reset"))
  hl.bind("CTRL + u", hl.dsp.layout("colresize 0.5")) hl.bind("CTRL + u", hl.dsp.submap("reset"))

  hl.bind("ESCAPE",      hl.dsp.submap("reset"))
  hl.bind(mod .. " + u", hl.dsp.submap("reset"))
end)

-- Apps submap
hl.define_submap("apps", function()
  hl.bind("a", hl.dsp.exec_cmd(reset .. "audacious"))
  hl.bind("b", hl.dsp.exec_cmd(reset .. "/usr/bin/brave-origin --test-type --incognito"))
  hl.bind("c", hl.dsp.exec_cmd(reset .. "qalculate-gtk"))
  hl.bind("f", hl.dsp.exec_cmd(reset .. "thunar"))
  hl.bind("g", ToggleSmartGaps) hl.bind("g", hl.dsp.submap("reset"))
  hl.bind("h", hl.dsp.exec_cmd(reset .. "kitty --hold -e nvim ~/.config/hypr/hyprland.lua"))
  hl.bind("k", hl.dsp.exec_cmd(reset .. "prime-run kdenlive"))
  hl.bind("l", hl.dsp.exec_cmd(reset .. "flatpak run net.sapples.LiveCaptions"))
  hl.bind("m", hl.dsp.exec_cmd(reset .. "mpv --player-operation-mode=pseudo-gui"))
  hl.bind("n", hl.dsp.exec_cmd(reset .. "kitty --class nvim --hold -e nvim"))
  hl.bind("o", hl.dsp.exec_cmd(reset .. "kitty -o font_size=18 --class octave-cli --hold -e octave-cli --silent"))
  hl.bind("q", hl.dsp.exec_cmd(reset .. "flatpak run io.github._0xzer0x.qurancompanion"))
  hl.bind("s", hl.dsp.exec_cmd(reset .. "libreoffice /mnt/Disk_D/Muhammad/swears.odt"))
  hl.bind("t", hl.dsp.exec_cmd(reset .. "telegram-desktop"))
  hl.bind("w", hl.dsp.exec_cmd(reset .. "/usr/bin/brave-origin --test-type --app-id=hnpfjngllnobngcgfapefoaidbinmjnm"))
  hl.bind("y", hl.dsp.exec_cmd(reset .. "kitty --class autodlp --hold -e sh -c 'cd /tmp && auto-ytdlp; cd -'"))
  hl.bind("SHIFT + b", hl.dsp.exec_cmd(reset .. "notify-send -t 5000 \"$(acpi)\""))
  hl.bind("SHIFT + c", hl.dsp.exec_cmd(reset .. "hyprpicker -a"))
  hl.bind("SHIFT + m", hl.dsp.exec_cmd(reset .. "kitty --class pulsemixer --hold -e pulsemixer"))
  hl.bind("SHIFT + s", hl.dsp.exec_cmd(reset .. "notify-send -t 30000 \"$(~/Scripts/bilal.sh -a)\""))
  hl.bind("SHIFT + t", hl.dsp.exec_cmd(reset .. "blanket"))
  hl.bind("SHIFT + y", hl.dsp.exec_cmd(reset .. "kitty --class yt-dlp -e ~/Scripts/yt-dlp_script.sh"))

  hl.bind("ESCAPE",      hl.dsp.submap("reset"))
  hl.bind(mod .. " + a", hl.dsp.submap("reset"))
end)

-- Shell submap
hl.define_submap("shell", function()
  hl.bind("a", hl.dsp.exec_cmd(reset .. "quickshell ipc call appgrid toggle"))
  hl.bind("b", hl.dsp.exec_cmd(reset .. "quickshell ipc call ambient toggle"))
  hl.bind("c", hl.dsp.exec_cmd(reset .. "quickshell ipc call corners toggle"))
  hl.bind("d", hl.dsp.exec_cmd(reset .. "quickshell ipc call systemd toggle"))
  hl.bind("e", hl.dsp.exec_cmd(reset .. "quickshell ipc call redroid toggle"))
  hl.bind("g", hl.dsp.exec_cmd(reset .. "quickshell ipc call glyphPicker toggle"))
  hl.bind("h", hl.dsp.exec_cmd(reset .. "quickshell ipc call braveHistory toggle"))
  hl.bind("k", hl.dsp.exec_cmd(reset .. "quickshell ipc call appkiller toggle"))
  hl.bind("l", hl.dsp.exec_cmd(reset .. "quickshell ipc call liveWall toggle"))
  hl.bind("m", hl.dsp.exec_cmd(reset .. "quickshell ipc call mpvHistory toggle"))
  hl.bind("p", hl.dsp.exec_cmd(reset .. "quickshell ipc call pass toggle"))
  hl.bind("r", hl.dsp.exec_cmd(reset .. "quickshell ipc call resize toggle"))
  hl.bind("s", hl.dsp.exec_cmd(reset .. "quickshell ipc call showkeys toggle"))
  hl.bind("t", hl.dsp.exec_cmd(reset .. "quickshell ipc call todo toggle"))
  hl.bind("u", hl.dsp.exec_cmd(reset .. "quickshell ipc call urlMpv toggle"))
  hl.bind("v", hl.dsp.exec_cmd(reset .. "quickshell ipc call virtManager toggle"))
  hl.bind("w", hl.dsp.exec_cmd(reset .. "quickshell ipc call wallpaper toggle"))
  hl.bind("z", hl.dsp.exec_cmd(reset .. "quickshell ipc call sioyekHistory toggle"))
  hl.bind("SHIFT + l", hl.dsp.exec_cmd(reset .. "quickshell ipc call liveWall toggleLive"))

  hl.bind("ESCAPE",      hl.dsp.submap("reset"))
  hl.bind(mod .. " + o", hl.dsp.submap("reset"))
end)

-- Mouse submap
hl.define_submap("mouse", function()
  hl.bind("a",         hl.dsp.exec_cmd(reset .. " wl-kbptr && hyprctl dispatch 'hl.dsp.submap(\"mouse\")'"))
  hl.bind("g",         hl.dsp.exec_cmd(reset .. " wl-kbptr -o modes=floating,click -o mode_floating.source=detect -o mode_floating.label_font_size='14 50% 100'"))
  hl.bind("SEMICOLON", hl.dsp.exec_cmd(reset .. " wl-kbptr -o modes=split && hyprctl dispatch 'hl.dsp.submap(\"mouse\")'"))

  hl.bind("h",           pointer_move(-30,  0), { repeating = true })
  hl.bind("j",           pointer_move( 0,  30), { repeating = true })
  hl.bind("k",           pointer_move( 0, -30), { repeating = true })
  hl.bind("l",           pointer_move( 30,  0), { repeating = true })
  hl.bind(mod .. " + h", pointer_move(-5,  0),  { repeating = true })
  hl.bind(mod .. " + j", pointer_move( 0,  5),  { repeating = true })
  hl.bind(mod .. " + k", pointer_move( 0, -5),  { repeating = true })
  hl.bind(mod .. " + l", pointer_move( 5,  0),  { repeating = true })
  hl.bind("SHIFT + h",   pointer_move(-60,  0), { repeating = true })
  hl.bind("SHIFT + j",   pointer_move( 0,  60), { repeating = true })
  hl.bind("SHIFT + k",   pointer_move( 0, -60), { repeating = true })
  hl.bind("SHIFT + l",   pointer_move( 60,  0), { repeating = true })

  hl.bind("f", hl.dsp.exec_cmd("ydotool click 0xC0"))
  hl.bind("d", hl.dsp.exec_cmd("ydotool click 0xC2"))
  hl.bind("s", hl.dsp.exec_cmd("ydotool click 0xC1"))

  hl.bind("ALT + k", scroll_repeat(1))  -- wheel up
  hl.bind("ALT + j", scroll_repeat(-1)) -- wheel down

  hl.bind("1", hl.dsp.cursor.move({ x = 0,    y = 0 }))
  hl.bind("2", hl.dsp.cursor.move({ x = 1920, y = 0 }))
  hl.bind("3", hl.dsp.cursor.move({ x = 0,    y = 1080 }))
  hl.bind("4", hl.dsp.cursor.move({ x = 1920, y = 1080 }))
  hl.bind("5", hl.dsp.cursor.move({ x = 960,  y = 540 }))
  hl.bind("6", hl.dsp.cursor.move({ x = 480,  y = 270 }))
  hl.bind("7", hl.dsp.cursor.move({ x = 1440, y = 270 }))
  hl.bind("8", hl.dsp.cursor.move({ x = 480,  y = 810 }))
  hl.bind("9", hl.dsp.cursor.move({ x = 1440, y = 810 }))

  hl.bind(mod .. " + m", hl.dsp.submap("reset"))
end)

---------------------
---- KEYBINDINGS ----
---------------------

-- General
hl.bind(mod .. " + RETURN",         hl.dsp.exec_cmd("kitty"))
hl.bind(mod .. " + SPACE",          ToggleFocusFloat)
hl.bind(mod .. " + a",              hl.dsp.submap("apps"))
hl.bind(mod .. " + b",              hl.dsp.exec_cmd("/usr/bin/brave-origin --test-type"))
hl.bind(mod .. " + c",              hl.dsp.exec_cmd("quickshell ipc call clipboard toggle"))
hl.bind(mod .. " + d",              hl.dsp.exec_cmd("hyprminimizer"))
hl.bind(mod .. " + e",              hl.dsp.group.lock())
hl.bind(mod .. " + f",              hl.dsp.window.fullscreen())
hl.bind(mod .. " + g",              function() SetGaps(10) end, { repeating = true })
hl.bind(mod .. " + m",              hl.dsp.submap("mouse"))
hl.bind(mod .. " + n",              hl.dsp.submap("hyprsunset"))
hl.bind(mod .. " + o",              hl.dsp.submap("shell"))
hl.bind(mod .. " + q",              hl.dsp.window.close())
hl.bind(mod .. " + r",              hl.dsp.exec_cmd("kitty -e sh -c 'f=$(mktemp); yazi --cwd-file=\"$f\"; cd -- \"$(cat \"$f\")\"; rm -f \"$f\"; exec zsh'"))
hl.bind(mod .. " + s",              Scratchpad)
hl.bind(mod .. " + t",              hl.dsp.exec_cmd("quickshell ipc call translate toggle"))
hl.bind(mod .. " + u",              hl.dsp.submap("layouts"))
hl.bind(mod .. " + w",              hl.dsp.group.toggle())

hl.bind(mod .. " + SHIFT + RETURN", hl.dsp.exec_cmd("quickshell ipc call launcher toggle"))
hl.bind(mod .. " + SHIFT + SPACE",  ToggleFloating)
hl.bind(mod .. " + SHIFT + a",      GroupAll)
hl.bind(mod .. " + SHIFT + c",      hl.dsp.exec_cmd("quickshell ipc call notifications dismissAll"))
hl.bind(mod .. " + SHIFT + d",      RestoreMinimized)
hl.bind(mod .. " + SHIFT + f",      ToggleGaps)
hl.bind(mod .. " + SHIFT + g",      function() SetGaps(-10) end, { repeating = true })
hl.bind(mod .. " + SHIFT + q",      hl.dsp.exec_cmd("quickshell ipc call powermenu toggle"))
hl.bind(mod .. " + SHIFT + r",      hl.dsp.exec_cmd("hyprctl reload && killall quickshell; quickshell"))
hl.bind(mod .. " + SHIFT + t",      hl.dsp.exec_cmd("confet"))
hl.bind(mod .. " + SHIFT + w",      hl.dsp.exec_cmd("quickshell ipc call wallpaper random"), { repeating = true })

hl.bind(mod .. " + CTRL + a",       hl.dsp.exec_cmd("~/Scripts/new_english.sh"))
hl.bind(mod .. " + CTRL + v",       hl.dsp.submap("passthrough"))

-- Switch workspaces with mod + [1-9]
for i = 1, 9 do
  hl.bind(mod .. " + " .. i,         hl.dsp.focus({ workspace = i }))
  hl.bind(mod .. " + CTRL + " .. i,  hl.dsp.window.move({ workspace = i, follow = false }))
  hl.bind(mod .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end

-- Move focus (group-aware: tabs first, fall back at edges)
hl.bind(mod .. " + h", function() smart_focus("left") end,  { repeating = true })
hl.bind(mod .. " + l", function() smart_focus("right") end, { repeating = true })
hl.bind(mod .. " + j", function() smart_cycle("next") end,  { repeating = true })
hl.bind(mod .. " + k", function() smart_cycle("prev") end,  { repeating = true })

-- Move windows
hl.bind(mod .. " + SHIFT + h", function() move_window("l") end, { repeating = true })
hl.bind(mod .. " + SHIFT + l", function() move_window("r") end, { repeating = true })
hl.bind(mod .. " + SHIFT + k", function() move_window("u") end, { repeating = true })
hl.bind(mod .. " + SHIFT + j", function() move_window("d") end, { repeating = true })

-- Resize windows
hl.bind(mod .. " + CTRL + h", function() resize_window("l") end, { repeating = true })
hl.bind(mod .. " + CTRL + l", function() resize_window("r") end, { repeating = true })
hl.bind(mod .. " + CTRL + k", function() resize_window("u") end, { repeating = true })
hl.bind(mod .. " + CTRL + j", function() resize_window("d") end, { repeating = true })

-- Volume controls
hl.bind("XF86AudioRaiseVolume",         hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+ -l 1.5"), { repeating = true })
hl.bind("XF86AudioLowerVolume",         hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),        { repeating = true })
hl.bind("SHIFT + XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%+ -l 1.5"), { repeating = true })
hl.bind("SHIFT + XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"),        { repeating = true })
hl.bind("XF86AudioMute",                hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),                                                { repeating = true })
hl.bind("XF86AudioMicMute",             hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"),                                              { repeating = true })

-- Brightness controls
hl.bind("XF86MonBrightnessUp",           hl.dsp.exec_cmd("brightnessctl set 5%+ && quickshell ipc call osd brightness \"$(brightnessctl -m | awk -F, '{gsub(/%/,\"\",$4);print $4}' | head -n1)\""), { repeating = true })
hl.bind("XF86MonBrightnessDown",         hl.dsp.exec_cmd("brightnessctl set 5%- && quickshell ipc call osd brightness \"$(brightnessctl -m | awk -F, '{gsub(/%/,\"\",$4);print $4}' | head -n1)\""), { repeating = true })
hl.bind("SHIFT + XF86MonBrightnessUp",   hl.dsp.exec_cmd("brightnessctl set 1%+ && quickshell ipc call osd brightness \"$(brightnessctl -m | awk -F, '{gsub(/%/,\"\",$4);print $4}' | head -n1)\""), { repeating = true })
hl.bind("SHIFT + XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl set 1%- && quickshell ipc call osd brightness \"$(brightnessctl -m | awk -F, '{gsub(/%/,\"\",$4);print $4}' | head -n1)\""), { repeating = true })

-- Media player controls
hl.bind("XF86AudioPlay",         hl.dsp.exec_cmd("playerctl play-pause"),  { repeating = true })
hl.bind("XF86AudioPause",        hl.dsp.exec_cmd("playerctl play-pause"),  { repeating = true })
hl.bind("XF86AudioNext",         hl.dsp.exec_cmd("playerctl position 5+"), { repeating = true })
hl.bind("XF86AudioPrev",         hl.dsp.exec_cmd("playerctl position 5-"), { repeating = true })
hl.bind("SHIFT + XF86AudioNext", hl.dsp.exec_cmd("playerctl next"),        { repeating = true })
hl.bind("SHIFT + XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"),    { repeating = true })

-- Screenshots
hl.bind("Print",         hl.dsp.exec_cmd("flameshot gui"))
hl.bind("SHIFT + Print", hl.dsp.exec_cmd("flameshot gui --region 1920x1080+0+0"))
hl.bind("CTRL + Print",  hl.dsp.exec_cmd("~/Scripts/flameshotwindows.sh"))

-- Mouse workspace scroll
hl.bind(mod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(mod .. " + mouse_up",   hl.dsp.focus({ workspace = "e-1" }))

-- Move/resize windows with mouse
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Lid switch
hl.bind("switch:on:Lid Switch", hl.dsp.exec_cmd("hyprlock --no-fade-in --immediate-render"), { locked = true })
