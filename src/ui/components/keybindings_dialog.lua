local keybindings_dialog = {}
local keybindings_service_module = require "src.services.keybindings_service"

local MAX_ROW_SLOTS = 24
local FILTER_CATEGORIES = {
  "All",
  "Playback",
  "Seeking",
  "Speed",
  "Audio & Subs",
  "Window & UI",
  "Video",
  "Other"
}

local MODIFIER_ONLY_KEYS = {
  SHIFT = true, SHIFT_L = true, SHIFT_R = true,
  CTRL = true, CTRL_L = true, CTRL_R = true, CONTROL = true,
  ALT = true, ALT_L = true, ALT_R = true,
  META = true, META_L = true, META_R = true,
  SUPER = true, SUPER_L = true, SUPER_R = true,
  CAPS_LOCK = true, NUM_LOCK = true, SCROLL_LOCK = true
}

local function utf8_pop(text)
  text = tostring(text or "")
  if text == "" then return "" end
  local len = #text
  local i = len
  while i > 1 do
    local b = text:byte(i)
    if b < 128 or b >= 192 then break end
    i = i - 1
  end
  return text:sub(1, i - 1)
end

local function scale_alpha(opacity, base_opacity)
  local clamped = math.max(0, math.min(1, opacity * (base_opacity or 1)))
  return string.format("%02X", math.floor(255 - 255 * clamped + 0.5))
end

local function ease_out_cubic(t)
  local inv = 1 - math.max(0, math.min(1, t))
  return 1 - inv * inv * inv
end

local function key_from_event(event)
  if type(event) ~= "table" then return nil end
  local key_name = event.key_name or event.key
  if type(key_name) ~= "string" then return nil end
  return key_name
end

local function is_mouse_key(key)
  local upper = tostring(key or ""):upper()
  return upper:find("MOUSE_", 1, true) ~= nil or
    upper:find("MBTN_", 1, true) ~= nil or
    upper:find("WHEEL_", 1, true) ~= nil
end

function keybindings_dialog.new(services)
  local ui = services.ui
  local config = services.config or {}
  local opts = config.opts or {}
  local effects = services.effects or {}
  local dp, clamp = ui.dp, ui.clamp
  local Modifier, Rect = ui.Modifier, ui.Rect
  local draw_box, draw_text, draw_icon = ui.draw_box, ui.draw_text, ui.draw_icon
  local mouse_in = ui.mouse_in
  local push_clip, pop_clip = ui.push_clip, ui.pop_clip
  local text_width = ui.text_width
  local truncate = ui.truncate_to_width or function(s) return tostring(s or "") end
  local default_font = ui.default_text_font or "Google Sans Flex"
  local now_fn = ui.now or function()
    if mp and mp.get_time then return mp.get_time() end
    return os.clock()
  end

  local kb_service = services.keybindings or keybindings_service_module.new({
    mp = mp,
    filesystem = services.platform and services.platform.filesystem or nil,
    toast = services.toast
  })

  local state = {
    open = false,
    anim = 0,
    anim_from = 0,
    anim_to = 0,
    anim_start = 0,
    anim_duration = 0.18,
    query = "",
    category = "All",
    scroll_index = 0,
    max_scroll = 0,
    visible_rows = 6,
    dragging_scroll = false,
    search_focused = false,
    rebind_entry = nil,
    reset_confirm_until = 0,
    feedback_text = nil,
    feedback_kind = nil,
    feedback_until = 0,
    filtered = {},
    dirty_filter = true,
    list_bounds = nil,
    scrollbar_bounds = nil
  }

  local ass_color_cache = {}
  local function ass_color(hex)
    hex = tostring(hex or "#FFFFFF")
    local cached = ass_color_cache[hex]
    if cached then return cached end
    local r, g, b = hex:match("#?(%x%x)(%x%x)(%x%x)")
    if not r then return "FFFFFF" end
    local converted = b .. g .. r
    ass_color_cache[hex] = converted
    return converted
  end

  local function is_light_theme()
    local t = ui.theme
    if t and type(t.is_light) == "function" then
      local ok, val = pcall(t.is_light, t)
      if ok then return val == true end
    end
    return tostring(opts.theme or "light"):lower() == "light"
  end

  local function tcolor(key, light_fallback, dark_fallback)
    local t = ui.theme
    if t and type(t.color) == "function" then
      local ok, value = pcall(t.color, t, key)
      if ok and type(value) == "string" and value ~= "" then
        return value
      end
    end
    if is_light_theme() then return light_fallback end
    return dark_fallback or light_fallback
  end

  local function accent_color()
    local value = opts.accent_color
    if type(value) == "string" and value:match("^#?%x%x%x%x%x%x$") then
      return value:sub(1, 1) == "#" and value or ("#" .. value)
    end
    return tcolor("accent", "#0078D4", "#4CC2FF")
  end

  local function palette()
    local light = is_light_theme()
    return {
      is_light = light,
      accent = accent_color(),
      on_accent = tcolor("on_accent", "#FFFFFF", "#0A0D12"),
      surface_dialog = tcolor("surface_dialog", "#F9FAFC", "#1E222B"),
      surface_container = tcolor("surface_container", "#FFFFFF", "#151820"),
      surface_chip = tcolor("surface_chip", "#ECEFF4", "#282D38"),
      border = tcolor("border", "#D5DAE3", "#363C4A"),
      border_subtle = tcolor("border_subtle", "#E4E8EF", "#2A2F3A"),
      on_surface = tcolor("on_surface", "#1A1D24", "#F2F4F8"),
      on_surface_variant = tcolor("on_surface_variant", "#4B5262", "#C0C6D4"),
      on_surface_muted = tcolor("on_surface_muted", "#6E7687", "#8B93A5"),
      hover = tcolor("hover", "#E6EAF2", "#2D3340"),
      divider = tcolor("divider", "#E2E6ED", "#2C313D"),
      scrim = tcolor("scrim", "#000000", "#000000"),
      keycap_bg = tcolor("keycap_bg", "#FFFFFF", "#2A2F3B"),
      keycap_fg = tcolor("keycap_fg", "#1F232B", "#EEF1F6"),
      keycap_border = tcolor("keycap_border", "#CBD2DE", "#404756"),
      error = tcolor("error", "#C42B1C", "#FF6B6B"),
      success = tcolor("success", "#0F7B0F", "#5AD469")
    }
  end

  local function draw_outline(ass, x1, y1, x2, y2, radius, color, alpha_hex, width, clip_bounds)
    if x2 <= x1 or y2 <= y1 then return end
    ass:new_event(); ass:pos(x1, y1); ass:an(7)
    local line_w = width or math.max(0.75, dp(1))
    ass:append(string.format("{\\1a&HFF&\\3c&H%s&\\3a&H%s&\\bord%.2f\\shad0}",
      ass_color(color), alpha_hex or "00", line_w))
    if clip_bounds then
      ass:append(string.format("{\\clip(%d,%d,%d,%d)}",
        math.floor(clip_bounds.x1), math.floor(clip_bounds.y1),
        math.ceil(clip_bounds.x2), math.ceil(clip_bounds.y2)))
    end
    ass:draw_start()
    ass:round_rect_cw(0, 0, x2 - x1, y2 - y1, radius or 0)
    ass:draw_stop()
  end

  local function request_render()
    if effects.render_all then effects.render_all()
    elseif effects.render then effects.render() end
  end

  local function set_feedback(text, kind, duration)
    state.feedback_text = text
    state.feedback_kind = kind or "info"
    state.feedback_until = now_fn() + (duration or 2.6)
    request_render()
  end

  local function ensure_filtered()
    if state.dirty_filter then
      state.filtered = kb_service:filter(state.query, state.category)
      state.dirty_filter = false
      state.max_scroll = math.max(0, #state.filtered - state.visible_rows)
      state.scroll_index = clamp(state.scroll_index, 0, state.max_scroll)
    end
    return state.filtered
  end

  local function animate_to(target, duration)
    local t = now_fn()
    local elapsed = t - state.anim_start
    local current = state.anim_from
    if state.anim_duration > 0 then
      local p = ease_out_cubic(elapsed / state.anim_duration)
      current = state.anim_from + (state.anim_to - state.anim_from) * p
    else
      current = state.anim_to
    end
    state.anim = current
    state.anim_from = current
    state.anim_to = target
    state.anim_start = t
    state.anim_duration = duration or 0.16
  end

  local function current_anim()
    if state.anim_duration <= 0 then
      state.anim = state.anim_to
      return state.anim
    end
    local progress = (now_fn() - state.anim_start) / state.anim_duration
    if progress >= 1 then
      state.anim = state.anim_to
      return state.anim
    end
    state.anim = state.anim_from +
      (state.anim_to - state.anim_from) * ease_out_cubic(progress)
    return state.anim
  end

  local function register_box(modifier, bounds)
    local placeholder = {modifier = modifier}
    function placeholder:measure() return {w = bounds.w, h = bounds.h} end
    function placeholder:draw() end
    ui.draw_node(placeholder, nil, bounds)
  end

  local function scroll_by(delta)
    local entries = ensure_filtered()
    state.max_scroll = math.max(0, #entries - state.visible_rows)
    local next_idx = clamp(state.scroll_index + delta, 0, state.max_scroll)
    if next_idx ~= state.scroll_index then
      state.scroll_index = next_idx
      request_render()
    end
  end

  local function draw_keycaps(ass, entry, right_x, center_y, pal, opacity, clip_bounds)
    local chips = entry.keycaps or {entry.key_label or entry.key or ""}
    local font_size = 15
    local chip_h = dp(24)
    local pad_x = dp(8)
    local plus_w = dp(12)
    local total_w = 0
    local widths = {}

    for i, chip in ipairs(chips) do
      local w = math.max(dp(24), text_width(chip, font_size) + pad_x * 2)
      widths[i] = w
      total_w = total_w + w
      if i > 1 then total_w = total_w + plus_w end
    end

    local x = right_x - total_w
    local y = center_y - chip_h / 2
    local bg = entry.custom and pal.accent or pal.keycap_bg
    local bg_opacity = entry.custom and (pal.is_light and 0.14 or 0.22) or 1.0
    local border_col = entry.custom and pal.accent or pal.keycap_border
    local border_opacity = entry.custom and 0.55 or 0.85
    local fg = entry.custom and pal.accent or pal.keycap_fg

    for i, chip in ipairs(chips) do
      if i > 1 then
        draw_text(ass, x + plus_w / 2, center_y, "+", 14,
          pal.on_surface_muted, scale_alpha(opacity, 0.85),
          default_font, 5, false, true, clip_bounds)
        x = x + plus_w
      end
      local cw = widths[i]
      -- subtle bottom edge depth for tactile keycap feel
      draw_box(ass, x, y + dp(1), x + cw, y + chip_h + dp(1), dp(6),
        border_col, scale_alpha(opacity, entry.custom and 0.20 or 0.35),
        true, clip_bounds)
      draw_box(ass, x, y, x + cw, y + chip_h, dp(6),
        bg, scale_alpha(opacity, bg_opacity), true, clip_bounds)
      draw_outline(ass, x, y, x + cw, y + chip_h, dp(6),
        border_col, scale_alpha(opacity, border_opacity), dp(0.9), clip_bounds)
      draw_text(ass, x + cw / 2, center_y, chip, font_size,
        fg, scale_alpha(opacity, 1), default_font, 5, true, true, clip_bounds)
      x = x + cw
    end
    return total_w
  end

  local node = {
    service = kb_service,
    modifier = Modifier():fillMaxWidth():fillMaxHeight()
  }

  -- Static / reusable modifiers
  local backdrop_mod = Modifier():fillMaxWidth():fillMaxHeight():clickable({
    name = "kb-backdrop",
    on_click = function()
      if state.rebind_entry then
        state.rebind_entry = nil
        set_feedback("Rebind cancelled", "info", 1.8)
      elseif state.search_focused then
        state.search_focused = false
        request_render()
      else
        node:close()
      end
    end
  })
  local surface_mod = Modifier():fillMaxWidth():fillMaxHeight():clickable({
    name = "kb-surface",
    on_click = function()
      if state.rebind_entry then
        state.rebind_entry = nil
        request_render()
      elseif state.search_focused then
        state.search_focused = false
        request_render()
      end
    end
  })
  local edit_btn_mod = Modifier():clickable({
    name = "kb-edit-conf",
    on_click = function()
      state.rebind_entry = nil
      kb_service:open_input_conf()
    end
  })
  local reset_btn_mod = Modifier():clickable({
    name = "kb-reset-defaults",
    on_click = function()
      state.rebind_entry = nil
      local t = now_fn()
      if state.reset_confirm_until > t then
        state.reset_confirm_until = 0
        local ok, err = kb_service:restore_defaults()
        if ok then
          state.dirty_filter = true
          state.scroll_index = 0
          set_feedback("Restored FluentMPV default bindings", "success", 2.5)
        else
          set_feedback(err or "Failed to restore defaults", "error", 3.0)
        end
      else
        state.reset_confirm_until = t + 4.0
        set_feedback("Click Reset again to restore default FluentMPV bindings", "info", 4.0)
      end
    end
  })
  local close_btn_mod = Modifier():clickable({
    name = "kb-close",
    on_click = function() node:close() end
  })
  local search_mod = Modifier():fillMaxWidth():clickable({
    name = "kb-search",
    on_click = function()
      state.rebind_entry = nil
      state.search_focused = true
      request_render()
    end
  })
  local search_clear_mod = Modifier():clickable({
    name = "kb-search-clear",
    on_click = function()
      state.query = ""
      state.dirty_filter = true
      state.scroll_index = 0
      state.search_focused = true
      request_render()
    end
  })
  local empty_clear_mod = Modifier():clickable({
    name = "kb-empty-clear",
    on_click = function()
      state.query = ""
      state.category = "All"
      state.dirty_filter = true
      state.scroll_index = 0
      request_render()
    end
  })
  local list_area_mod = Modifier():fillMaxWidth():fillMaxHeight():pointerArea({
    name = "kb-list-area",
    on_scroll_up = function() scroll_by(-3) end,
    on_scroll_down = function() scroll_by(3) end
  })

  local chip_mods = {}
  for _, cat in ipairs(FILTER_CATEGORIES) do
    local category_name = cat
    chip_mods[cat] = Modifier():clickable({
      name = "kb-chip-" .. category_name:lower():gsub("[^%w]+", "-"),
      on_click = function()
        state.rebind_entry = nil
        state.category = category_name
        state.dirty_filter = true
        state.scroll_index = 0
        request_render()
      end
    })
  end

  local row_slots = {}
  for slot = 1, MAX_ROW_SLOTS do
    local slot_data = {entry = nil}
    slot_data.row_mod = Modifier():fillMaxWidth():pointerArea({
      name = "kb-row-" .. tostring(slot),
      on_scroll_up = function() scroll_by(-3) end,
      on_scroll_down = function() scroll_by(3) end,
      on_click = function()
        if state.rebind_entry and state.rebind_entry ~= slot_data.entry then
          state.rebind_entry = nil
          request_render()
        end
      end
    })
    slot_data.rebind_mod = Modifier():clickable({
      name = "kb-row-rebind-" .. tostring(slot),
      on_scroll_up = function() scroll_by(-3) end,
      on_scroll_down = function() scroll_by(3) end,
      on_click = function()
        if not slot_data.entry then return end
        state.search_focused = false
        if state.rebind_entry and state.rebind_entry.key_id == slot_data.entry.key_id then
          state.rebind_entry = nil
          set_feedback("Rebind cancelled", "info", 1.8)
        else
          state.rebind_entry = slot_data.entry
          request_render()
        end
      end
    })
    slot_data.run_mod = Modifier():clickable({
      name = "kb-row-run-" .. tostring(slot),
      on_scroll_up = function() scroll_by(-3) end,
      on_scroll_down = function() scroll_by(3) end,
      on_click = function()
        if not slot_data.entry then return end
        state.rebind_entry = nil
        local ok, err = kb_service:run(slot_data.entry)
        if ok then
          set_feedback("Ran: " .. slot_data.entry.label, "success", 1.8)
        else
          set_feedback(tostring(err or "Command failed"), "error", 2.5)
        end
      end
    })
    slot_data.reset_mod = Modifier():clickable({
      name = "kb-row-reset-" .. tostring(slot),
      on_scroll_up = function() scroll_by(-3) end,
      on_scroll_down = function() scroll_by(3) end,
      on_click = function()
        if not slot_data.entry or not slot_data.entry.custom then return end
        state.rebind_entry = nil
        local ok, err = kb_service:remove(slot_data.entry)
        if ok then
          state.dirty_filter = true
          set_feedback("Reset custom binding", "success", 2.0)
        else
          set_feedback(err or "Could not reset binding", "error", 2.5)
        end
      end
    })
    row_slots[slot] = slot_data
  end

  local function update_scrollbar_from_y(pointer_y)
    local sb = state.scrollbar_bounds
    if not sb or state.max_scroll <= 0 then return end
    local entries = ensure_filtered()
    local thumb_h = math.max(dp(28), sb.h * state.visible_rows / math.max(1, #entries))
    local travel = math.max(1, sb.h - thumb_h)
    local ratio = clamp((pointer_y - sb.y - thumb_h / 2) / travel, 0, 1)
    local next_idx = math.floor(ratio * state.max_scroll + 0.5)
    if next_idx ~= state.scroll_index then
      state.scroll_index = next_idx
      request_render()
    end
  end

  local scrollbar_mod = Modifier():fillMaxWidth():fillMaxHeight():pointerArea({
    name = "kb-scrollbar",
    on_press = function()
      state.dragging_scroll = true
      local p = services.state and services.state.pointer
      if p then update_scrollbar_from_y(p.y) end
    end,
    on_move = function()
      if state.dragging_scroll then
        local p = services.state and services.state.pointer
        if p then update_scrollbar_from_y(p.y) end
      end
    end,
    on_release = function()
      local p = services.state and services.state.pointer
      if p then update_scrollbar_from_y(p.y) end
      state.dragging_scroll = false
    end,
    on_cancel = function()
      state.dragging_scroll = false
    end
  })

  -- Public API ---------------------------------------------------------------

  function node:is_open()
    return state.open
  end

  function node:is_capturing()
    return state.open and (state.search_focused or state.rebind_entry ~= nil)
  end

  function node:needs_continuous_render()
    local t = now_fn()
    local animating = state.anim_duration > 0 and (t - state.anim_start) < state.anim_duration
    local blink = state.open and state.search_focused
    local has_timer = (state.feedback_text ~= nil and state.feedback_until > t) or
      state.reset_confirm_until > t
    return animating or blink or has_timer
  end

  function node:open()
    if state.open then return end
    state.open = true
    state.rebind_entry = nil
    state.search_focused = false
    state.reset_confirm_until = 0
    state.dragging_scroll = false
    kb_service:refresh()
    state.dirty_filter = true
    animate_to(1, 0.18)
    request_render()
  end

  function node:close()
    if not state.open then return end
    state.open = false
    state.rebind_entry = nil
    state.search_focused = false
    state.reset_confirm_until = 0
    state.dragging_scroll = false
    animate_to(0, 0.14)
    request_render()
  end

  function node:toggle()
    if state.open then self:close() else self:open() end
  end

  function node:update()
    -- Keeps compatibility with material-osc dialog update(snapshot) contract
  end

  function node:measure(parent)
    return {w = parent and parent.w or 0, h = parent and parent.h or 0}
  end

  function node:handle_key_event(event)
    if not state.open or type(event) ~= "table" then return false end
    if event.canceled then return true end
    if event.event == "up" then return true end
    if event.is_mouse then return false end

    local key_name = key_from_event(event)
    if not key_name or key_name == "" or is_mouse_key(key_name) then
      return false
    end
    local upper = key_name:upper()

    -- 1. Rebind capture mode takes highest priority
    if state.rebind_entry then
      if MODIFIER_ONLY_KEYS[upper] then
        return true
      end
      if upper == "ESC" or upper == "ESCAPE" then
        state.rebind_entry = nil
        set_feedback("Rebind cancelled", "info", 1.8)
        return true
      end
      local target = state.rebind_entry
      state.rebind_entry = nil
      local ok, res = kb_service:rebind(target, key_name)
      if ok then
        state.dirty_filter = true
        local label = type(res) == "table" and res.key_label or key_name
        set_feedback("Bound \"" .. target.label .. "\" to " .. label, "success", 2.8)
      else
        set_feedback(tostring(res or "Could not bind key"), "error", 2.8)
      end
      return true
    end

    -- 2. List navigation works in both browse and search modes
    if upper == "UP" then scroll_by(-1); return true end
    if upper == "DOWN" then scroll_by(1); return true end
    if upper == "PGUP" then scroll_by(-math.max(1, state.visible_rows - 1)); return true end
    if upper == "PGDWN" then scroll_by(math.max(1, state.visible_rows - 1)); return true end
    if upper == "HOME" and not state.search_focused then
      state.scroll_index = 0; request_render(); return true
    end
    if upper == "END" and not state.search_focused then
      scroll_by(100000); return true
    end

    -- 3. Search input mode
    if state.search_focused then
      if upper == "ESC" or upper == "ESCAPE" then
        state.search_focused = false
        request_render()
        return true
      end
      if upper == "ENTER" or upper == "KP_ENTER" then
        state.search_focused = false
        request_render()
        return true
      end
      if upper == "BS" then
        state.query = utf8_pop(state.query)
        state.dirty_filter = true
        state.scroll_index = 0
        request_render()
        return true
      end
      if upper == "CTRL+BS" or upper == "CTRL+U" then
        state.query = ""
        state.dirty_filter = true
        state.scroll_index = 0
        request_render()
        return true
      end
      local text = event.key_text
      if type(text) == "string" and text ~= "" and text:byte(1) >= 32 and text:byte(1) ~= 127 then
        state.query = state.query .. text
        state.dirty_filter = true
        state.scroll_index = 0
        request_render()
        return true
      end
      if upper == "SPACE" then
        state.query = state.query .. " "
        state.dirty_filter = true
        state.scroll_index = 0
        request_render()
        return true
      end
      if #key_name == 1 and key_name:byte(1) >= 32 and key_name:byte(1) <= 126 then
        state.query = state.query .. key_name
        state.dirty_filter = true
        state.scroll_index = 0
        request_render()
        return true
      end
      return true
    end

    -- 4. Browse mode shortcuts
    if upper == "ESC" or upper == "ESCAPE" then
      self:close()
      return true
    end
    if upper == "/" or upper == "CTRL+F" or upper == "CTRL+K" then
      state.search_focused = true
      request_render()
      return true
    end
    if #key_name == 1 and key_name:match("^[%w]$") then
      state.search_focused = true
      state.query = state.query .. key_name
      state.dirty_filter = true
      state.scroll_index = 0
      request_render()
      return true
    end
    return true
  end

  local function draw_pill_button(ass, rect, mod, icon, label, bg_color, bg_op,
      fg_color, border_col, border_op, opacity, icon_only, font_size)
    register_box(mod, rect)
    local hovered = mouse_in(rect)
    local rad = math.min(dp(8), rect.h / 2)
    if bg_op > 0 or hovered then
      local draw_op = hovered and math.min(1, bg_op + 0.14) or bg_op
      draw_box(ass, rect.x, rect.y, rect.x2, rect.y2, rad,
        bg_color, scale_alpha(opacity, draw_op), true)
    end
    if border_col and (border_op or 0) > 0 then
      draw_outline(ass, rect.x, rect.y, rect.x2, rect.y2, rad,
        border_col, scale_alpha(opacity, hovered and math.min(1, border_op + 0.2) or border_op), dp(0.9))
    end
    local cy = rect.y + rect.h / 2
    if icon_only or not label or label == "" then
      draw_icon(ass, rect.x + rect.w / 2, cy, icon, fg_color, font_size or 19,
        scale_alpha(opacity, 1), true)
    else
      local fs = font_size or 15
      local gap = dp(5)
      local icon_w = icon and dp(17) or 0
      local label_w = text_width(label, fs)
      local total_w = icon_w + (icon and gap or 0) + label_w
      local sx = rect.x + (rect.w - total_w) / 2
      if icon then
        draw_icon(ass, sx + icon_w / 2, cy, icon, fg_color, 17,
          scale_alpha(opacity, 1), true)
        sx = sx + icon_w + gap
      end
      draw_text(ass, sx, cy, label, fs, fg_color,
        scale_alpha(opacity, 1), default_font, 4, false, true)
    end
  end

  function node:draw(ass, bounds)
    local opacity = current_anim()
    if not state.open and opacity <= 0.005 then
      state.list_bounds = nil
      state.scrollbar_bounds = nil
      return
    end

    local t = now_fn()
    if state.feedback_text and state.feedback_until <= t then
      state.feedback_text = nil
      state.feedback_kind = nil
    end
    if state.reset_confirm_until > 0 and state.reset_confirm_until <= t then
      state.reset_confirm_until = 0
    end

    local pal = palette()
    local entries = ensure_filtered()
    local total_bindings = kb_service:count()
    local custom_count = kb_service.custom_count or 0

    -- Scrim backdrop
    register_box(backdrop_mod, bounds)
    draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2, 0,
      pal.scrim, scale_alpha(opacity, pal.is_light and 0.32 or 0.56), true)

    -- Centered Fluent modal card with subtle scale/slide animation
    local margin = dp(24)
    local target_w = math.max(dp(360), math.min(dp(780), bounds.w - margin * 2))
    local target_h = math.max(dp(340), math.min(dp(610), bounds.h - margin * 2))
    local scale = 0.96 + 0.04 * opacity
    local slide_y = (1 - opacity) * dp(12)
    local card_w = target_w * scale
    local card_h = target_h * scale
    local panel = Rect({
      x = bounds.x + (bounds.w - card_w) / 2,
      y = bounds.y + (bounds.h - card_h) / 2 + slide_y,
      w = card_w,
      h = card_h
    })
    local card_radius = dp(18)

    -- Subtle soft drop shadow ring for Windows 11 depth
    draw_box(ass, panel.x - dp(2), panel.y + dp(3),
      panel.x2 + dp(2), panel.y2 + dp(7), card_radius + dp(2),
      "#000000", scale_alpha(opacity, pal.is_light and 0.14 or 0.36), true)

    -- Main rounded surface + crisp 1px Fluent hairline border
    register_box(surface_mod, panel)
    draw_box(ass, panel.x, panel.y, panel.x2, panel.y2, card_radius,
      pal.surface_dialog, scale_alpha(opacity, pal.is_light and 0.98 or 0.97), true)
    draw_outline(ass, panel.x, panel.y, panel.x2, panel.y2, card_radius,
      pal.border, scale_alpha(opacity, 0.9), dp(1))

    local pad_x = dp(20)
    local inner_w = panel.w - pad_x * 2

    -- 1. Header bar ---------------------------------------------------------
    local header_h = dp(60)
    local header_cy = panel.y + header_h / 2
    local hx = panel.x + pad_x

    -- Accent icon badge
    local badge_sz = dp(34)
    local badge = Rect({x = hx, y = header_cy - badge_sz / 2, w = badge_sz, h = badge_sz})
    draw_box(ass, badge.x, badge.y, badge.x2, badge.y2, dp(9),
      pal.accent, scale_alpha(opacity, pal.is_light and 0.12 or 0.20), true)
    draw_icon(ass, badge.x + badge.w / 2, header_cy, "keyboard",
      pal.accent, 20, scale_alpha(opacity, 1), true)
    hx = badge.x2 + dp(12)

    -- Title + count pill
    local title = "Keybindings"
    draw_text(ass, hx, header_cy, title, 22, pal.on_surface,
      scale_alpha(opacity, 1), default_font, 4, true, true)
    hx = hx + text_width(title, 22) + dp(10)

    local count_label = tostring(total_bindings) .. (total_bindings == 1 and " bind" or " binds")
    local pill_w = text_width(count_label, 14) + dp(14)
    local pill_h = dp(22)
    draw_box(ass, hx, header_cy - pill_h / 2, hx + pill_w, header_cy + pill_h / 2,
      pill_h / 2, pal.surface_chip, scale_alpha(opacity, 1), true)
    draw_text(ass, hx + pill_w / 2, header_cy, count_label, 14,
      pal.on_surface_muted, scale_alpha(opacity, 1), default_font, 5, false, true)

    -- Header right action buttons: Edit input.conf | Reset | Close (X)
    local btn_h = dp(32)
    local btn_y = header_cy - btn_h / 2
    local close_sz = dp(32)
    local close_rect = Rect({x = panel.x2 - pad_x - close_sz, y = btn_y, w = close_sz, h = close_sz})
    draw_pill_button(ass, close_rect, close_btn_mod, "close", nil,
      pal.hover, 0, mouse_in(close_rect) and pal.on_surface or pal.on_surface_variant,
      nil, 0, opacity, true, 19)

    local confirming_reset = state.reset_confirm_until > t
    local reset_label = confirming_reset and "Confirm?" or "Reset"
    local reset_w = math.max(dp(74), text_width(reset_label, 15) + dp(34))
    local reset_rect = Rect({x = close_rect.x - dp(8) - reset_w, y = btn_y, w = reset_w, h = btn_h})
    draw_pill_button(ass, reset_rect, reset_btn_mod, "restart_alt", reset_label,
      confirming_reset and pal.error or pal.surface_chip,
      confirming_reset and 0.16 or 0.9,
      confirming_reset and pal.error or pal.on_surface_variant,
      confirming_reset and pal.error or pal.border_subtle,
      confirming_reset and 0.6 or 0.85,
      opacity, false, 15)

    local edit_label = panel.w >= dp(560) and "Edit input.conf" or "input.conf"
    local edit_w = math.max(dp(96), text_width(edit_label, 15) + dp(34))
    local edit_rect = Rect({x = reset_rect.x - dp(8) - edit_w, y = btn_y, w = edit_w, h = btn_h})
    draw_pill_button(ass, edit_rect, edit_btn_mod, "edit_note", edit_label,
      pal.surface_chip, 0.9, pal.on_surface_variant,
      pal.border_subtle, 0.85, opacity, false, 15)

    local header_bottom = panel.y + header_h
    draw_box(ass, panel.x, header_bottom, panel.x2, header_bottom + dp(1), 0,
      pal.divider, scale_alpha(opacity, 1), true)

    -- 2. Search bar pill ----------------------------------------------------
    local cursor_y = header_bottom + dp(14)
    local search_h = dp(40)
    local search_rect = Rect({x = panel.x + pad_x, y = cursor_y, w = inner_w, h = search_h})
    local search_hovered = mouse_in(search_rect)
    register_box(search_mod, search_rect)
    draw_box(ass, search_rect.x, search_rect.y, search_rect.x2, search_rect.y2,
      search_h / 2, pal.surface_container, scale_alpha(opacity, 1), true)
    draw_outline(ass, search_rect.x, search_rect.y, search_rect.x2, search_rect.y2,
      search_h / 2,
      state.search_focused and pal.accent or (search_hovered and pal.border or pal.border_subtle),
      scale_alpha(opacity, state.search_focused and 0.95 or 1),
      state.search_focused and dp(1.5) or dp(1))

    local search_cy = search_rect.y + search_h / 2
    draw_icon(ass, search_rect.x + dp(20), search_cy, "search",
      state.search_focused and pal.accent or pal.on_surface_muted,
      19, scale_alpha(opacity, 1), true)

    local text_x = search_rect.x + dp(38)
    local clear_space = state.query ~= "" and dp(34) or dp(14)
    local text_max_w = math.max(0, search_rect.x2 - clear_space - text_x)
    if state.query ~= "" then
      local shown = truncate(state.query, text_max_w, 17)
      draw_text(ass, text_x, search_cy, shown, 17, pal.on_surface,
        scale_alpha(opacity, 1), default_font, 4, false, true)
      if state.search_focused and math.floor(t * 2) % 2 == 0 then
        local caret_x = math.min(search_rect.x2 - clear_space - dp(2),
          text_x + text_width(shown, 17) + dp(2))
        draw_box(ass, caret_x, search_cy - dp(9), caret_x + dp(1.6), search_cy + dp(9),
          0, pal.accent, scale_alpha(opacity, 1), true)
      end
      local clear_rect = Rect({
        x = search_rect.x2 - dp(32), y = search_cy - dp(13),
        w = dp(26), h = dp(26)
      })
      draw_pill_button(ass, clear_rect, search_clear_mod, "close", nil,
        pal.hover, 0, pal.on_surface_muted, nil, 0, opacity, true, 16)
    else
      local placeholder = state.search_focused and "Type to filter bindings…" or
        "Search actions, keys, or commands…  (Ctrl+K)"
      draw_text(ass, text_x, search_cy, truncate(placeholder, text_max_w, 16), 16,
        pal.on_surface_muted, scale_alpha(opacity, 0.85), default_font, 4, false, true)
      if state.search_focused and math.floor(t * 2) % 2 == 0 then
        draw_box(ass, text_x, search_cy - dp(9), text_x + dp(1.6), search_cy + dp(9),
          0, pal.accent, scale_alpha(opacity, 1), true)
      end
    end

    cursor_y = search_rect.y2 + dp(12)

    -- 3. Category filter chips (auto-wrap gracefully) -----------------------
    local chip_h = dp(28)
    local chip_gap = dp(6)
    local chip_row_gap = dp(6)
    local chip_x = panel.x + pad_x
    local chip_y = cursor_y
    local max_chip_x = panel.x2 - pad_x

    for _, cat in ipairs(FILTER_CATEGORIES) do
      local cw = text_width(cat, 14.5) + dp(22)
      if chip_x > panel.x + pad_x and chip_x + cw > max_chip_x then
        chip_x = panel.x + pad_x
        chip_y = chip_y + chip_h + chip_row_gap
      end
      local chip_rect = Rect({x = chip_x, y = chip_y, w = cw, h = chip_h})
      local active = state.category == cat
      local hovered = mouse_in(chip_rect)
      register_box(chip_mods[cat], chip_rect)
      draw_box(ass, chip_rect.x, chip_rect.y, chip_rect.x2, chip_rect.y2,
        chip_h / 2,
        active and pal.accent or (hovered and pal.hover or pal.surface_chip),
        scale_alpha(opacity, 1), true)
      if not active then
        draw_outline(ass, chip_rect.x, chip_rect.y, chip_rect.x2, chip_rect.y2,
          chip_h / 2, pal.border_subtle, scale_alpha(opacity, 0.9), dp(0.9))
      end
      draw_text(ass, chip_rect.x + chip_rect.w / 2, chip_rect.y + chip_h / 2,
        cat, 14.5, active and pal.on_accent or pal.on_surface_variant,
        scale_alpha(opacity, 1), default_font, 5, active, true)
      chip_x = chip_x + cw + chip_gap
    end

    cursor_y = chip_y + chip_h + dp(10)

    -- 4. Optional status / rebind capture banner ----------------------------
    if state.rebind_entry then
      local banner_h = dp(34)
      local br = Rect({x = panel.x + pad_x, y = cursor_y, w = inner_w, h = banner_h})
      draw_box(ass, br.x, br.y, br.x2, br.y2, dp(9),
        pal.accent, scale_alpha(opacity, pal.is_light and 0.10 or 0.18), true)
      draw_outline(ass, br.x, br.y, br.x2, br.y2, dp(9),
        pal.accent, scale_alpha(opacity, 0.45), dp(1))
      local msg = "Press any key combination for \"" ..
        tostring(state.rebind_entry.label or state.rebind_entry.key) ..
        "\"  ·  Esc to cancel"
      draw_icon(ass, br.x + dp(18), br.y + banner_h / 2, "radio_button_checked",
        pal.accent, 16, scale_alpha(opacity, 1), true)
      draw_text(ass, br.x + dp(32), br.y + banner_h / 2,
        truncate(msg, br.w - dp(44), 14.5), 14.5, pal.accent,
        scale_alpha(opacity, 1), default_font, 4, true, true)
      cursor_y = br.y2 + dp(8)
    elseif state.feedback_text then
      local banner_h = dp(30)
      local br = Rect({x = panel.x + pad_x, y = cursor_y, w = inner_w, h = banner_h})
      local color = state.feedback_kind == "error" and pal.error or
        (state.feedback_kind == "success" and pal.success or pal.accent)
      local icon_name = state.feedback_kind == "error" and "error_outline" or
        (state.feedback_kind == "success" and "check_circle" or "info")
      draw_box(ass, br.x, br.y, br.x2, br.y2, dp(8),
        color, scale_alpha(opacity, pal.is_light and 0.10 or 0.16), true)
      draw_icon(ass, br.x + dp(16), br.y + banner_h / 2, icon_name,
        color, 16, scale_alpha(opacity, 1), true)
      draw_text(ass, br.x + dp(30), br.y + banner_h / 2,
        truncate(state.feedback_text, br.w - dp(40), 14), 14, color,
        scale_alpha(opacity, 1), default_font, 4, false, true)
      cursor_y = br.y2 + dp(8)
    end

    -- 5. Footer reserve -----------------------------------------------------
    local footer_h = dp(36)
    local footer_y = panel.y2 - footer_h
    local list_top = cursor_y
    local list_bottom = footer_y - dp(8)
    local list_h = math.max(dp(60), list_bottom - list_top)

    -- 6. Scrollable bindings list -------------------------------------------
    local row_h = dp(54)
    local visible_rows = clamp(math.floor(list_h / row_h), 1, MAX_ROW_SLOTS)
    state.visible_rows = visible_rows
    state.max_scroll = math.max(0, #entries - visible_rows)
    state.scroll_index = clamp(state.scroll_index, 0, state.max_scroll)

    local has_scrollbar = #entries > visible_rows
    local scrollbar_w = has_scrollbar and dp(14) or 0
    local list_container = Rect({
      x = panel.x + pad_x,
      y = list_top,
      w = inner_w,
      h = list_h
    })
    local rows_area = Rect({
      x = list_container.x,
      y = list_container.y,
      w = math.max(0, list_container.w - scrollbar_w),
      h = list_container.h
    })
    state.list_bounds = list_container
    register_box(list_area_mod, list_container)

    if #entries == 0 then
      local cx = rows_area.x + rows_area.w / 2
      local cy = rows_area.y + rows_area.h / 2
      draw_icon(ass, cx, cy - dp(26), "search_off", pal.on_surface_muted,
        34, scale_alpha(opacity, 0.7), true)
      draw_text(ass, cx, cy + dp(6), "No matching keybindings", 18,
        pal.on_surface_variant, scale_alpha(opacity, 1), default_font, 5, true, true)
      local clear_btn = Rect({x = cx - dp(62), y = cy + dp(26), w = dp(124), h = dp(32)})
      draw_pill_button(ass, clear_btn, empty_clear_mod, "filter_alt_off",
        "Clear filters", pal.surface_chip, 1, pal.on_surface,
        pal.border, 0.85, opacity, false, 15)
    else
      push_clip(rows_area)
      for slot = 1, visible_rows do
        local index = state.scroll_index + slot
        local entry = entries[index]
        local slot_data = row_slots[slot]
        slot_data.entry = entry
        if entry then
          local row_rect = Rect({
            x = rows_area.x,
            y = rows_area.y + (slot - 1) * row_h,
            w = rows_area.w,
            h = row_h
          })
          register_box(slot_data.row_mod, row_rect)
          local is_rebinding = state.rebind_entry ~= nil and
            state.rebind_entry.key_id == entry.key_id
          local hovered = mouse_in(row_rect)

          -- Row background highlight on hover or active rebind capture
          if is_rebinding then
            draw_box(ass, row_rect.x, row_rect.y + dp(2),
              row_rect.x2, row_rect.y2 - dp(2), dp(10),
              pal.accent, scale_alpha(opacity, pal.is_light and 0.10 or 0.18),
              true, rows_area)
            draw_outline(ass, row_rect.x, row_rect.y + dp(2),
              row_rect.x2, row_rect.y2 - dp(2), dp(10),
              pal.accent, scale_alpha(opacity, 0.65), dp(1.2), rows_area)
          elseif hovered then
            draw_box(ass, row_rect.x, row_rect.y + dp(2),
              row_rect.x2, row_rect.y2 - dp(2), dp(10),
              pal.hover, scale_alpha(opacity, 0.92), true, rows_area)
          elseif slot < visible_rows and index < #entries then
            draw_box(ass, row_rect.x + dp(10), row_rect.y2 - dp(1),
              row_rect.x2 - dp(10), row_rect.y2, 0,
              pal.divider, scale_alpha(opacity, 0.75), true, rows_area)
          end

          local cy = row_rect.y + row_h / 2
          local right_cursor = row_rect.x2 - dp(12)

          if is_rebinding then
            local prompt = "Press a key… (Esc to cancel)"
            local pw = text_width(prompt, 14.5) + dp(22)
            local ph = dp(28)
            local pr = Rect({x = right_cursor - pw, y = cy - ph / 2, w = pw, h = ph})
            draw_box(ass, pr.x, pr.y, pr.x2, pr.y2, ph / 2,
              pal.accent, scale_alpha(opacity, 0.95), true, rows_area)
            draw_text(ass, pr.x + pr.w / 2, cy, prompt, 14.5,
              pal.on_accent, scale_alpha(opacity, 1), default_font, 5, true, true, rows_area)
            right_cursor = pr.x - dp(12)
          else
            -- Hover action buttons on right
            if hovered then
              local ab_h = dp(26)
              local ab_y = cy - ab_h / 2
              if entry.custom then
                local undo_rect = Rect({x = right_cursor - ab_h, y = ab_y, w = ab_h, h = ab_h})
                register_box(slot_data.reset_mod, undo_rect)
                local uh = mouse_in(undo_rect)
                draw_box(ass, undo_rect.x, undo_rect.y, undo_rect.x2, undo_rect.y2,
                  dp(7), uh and pal.error or pal.surface_chip,
                  scale_alpha(opacity, uh and 0.16 or 0.95), true, rows_area)
                draw_icon(ass, undo_rect.x + undo_rect.w / 2, cy, "undo",
                  uh and pal.error or pal.on_surface_variant, 16,
                  scale_alpha(opacity, 1), true, rows_area)
                right_cursor = undo_rect.x - dp(6)
              end

              local rebind_w = text_width("Rebind", 13.5) + dp(28)
              local rebind_rect = Rect({x = right_cursor - rebind_w, y = ab_y, w = rebind_w, h = ab_h})
              register_box(slot_data.rebind_mod, rebind_rect)
              local rbh = mouse_in(rebind_rect)
              draw_box(ass, rebind_rect.x, rebind_rect.y, rebind_rect.x2, rebind_rect.y2,
                dp(7), rbh and pal.accent or pal.surface_chip,
                scale_alpha(opacity, rbh and 1 or 0.95), true, rows_area)
              if not rbh then
                draw_outline(ass, rebind_rect.x, rebind_rect.y, rebind_rect.x2, rebind_rect.y2,
                  dp(7), pal.border, scale_alpha(opacity, 0.85), dp(0.8), rows_area)
              end
              draw_icon(ass, rebind_rect.x + dp(12), cy, "edit",
                rbh and pal.on_accent or pal.on_surface_variant, 14,
                scale_alpha(opacity, 1), true, rows_area)
              draw_text(ass, rebind_rect.x + dp(22), cy, "Rebind", 13.5,
                rbh and pal.on_accent or pal.on_surface,
                scale_alpha(opacity, 1), default_font, 4, true, true, rows_area)
              right_cursor = rebind_rect.x - dp(6)

              local run_w = text_width("Run", 13.5) + dp(28)
              local run_rect = Rect({x = right_cursor - run_w, y = ab_y, w = run_w, h = ab_h})
              register_box(slot_data.run_mod, run_rect)
              local rnh = mouse_in(run_rect)
              draw_box(ass, run_rect.x, run_rect.y, run_rect.x2, run_rect.y2,
                dp(7), rnh and pal.accent or pal.surface_chip,
                scale_alpha(opacity, rnh and 0.16 or 0.95), true, rows_area)
              draw_outline(ass, run_rect.x, run_rect.y, run_rect.x2, run_rect.y2,
                dp(7), rnh and pal.accent or pal.border,
                scale_alpha(opacity, 0.85), dp(0.8), rows_area)
              draw_icon(ass, run_rect.x + dp(12), cy, "play_arrow",
                rnh and pal.accent or pal.on_surface_variant, 15,
                scale_alpha(opacity, 1), true, rows_area)
              draw_text(ass, run_rect.x + dp(21), cy, "Run", 13.5,
                rnh and pal.accent or pal.on_surface,
                scale_alpha(opacity, 1), default_font, 4, false, true, rows_area)
              right_cursor = run_rect.x - dp(10)
            end

            -- Keycap chip(s)
            local kc_w = draw_keycaps(ass, entry, right_cursor, cy, pal, opacity, rows_area)
            right_cursor = right_cursor - kc_w - dp(12)
          end

          -- Left column: human label + optional Custom badge + category · cmd
          local left_x = row_rect.x + dp(12)
          local left_max_w = math.max(0, right_cursor - left_x)
          local label_y = row_rect.y + row_h * 0.36
          local sub_y = row_rect.y + row_h * 0.70

          local badge_reserve = entry.custom and dp(58) or 0
          local label_text = truncate(entry.label or entry.cmd,
            math.max(0, left_max_w - badge_reserve), 16.5)
          draw_text(ass, left_x, label_y, label_text, 16.5, pal.on_surface,
            scale_alpha(opacity, 1), default_font, 4, true, true, rows_area)

          if entry.custom then
            local lw = text_width(label_text, 16.5)
            local cb_x = left_x + lw + dp(8)
            if cb_x + dp(46) <= right_cursor then
              local cb_w = text_width("Custom", 11.5) + dp(10)
              local cb_h = dp(17)
              draw_box(ass, cb_x, label_y - cb_h / 2, cb_x + cb_w, label_y + cb_h / 2,
                cb_h / 2, pal.accent, scale_alpha(opacity, pal.is_light and 0.14 or 0.22),
                true, rows_area)
              draw_text(ass, cb_x + cb_w / 2, label_y, "Custom", 11.5,
                pal.accent, scale_alpha(opacity, 1), default_font, 5, true, true, rows_area)
            end
          end

          local subtitle = tostring(entry.category or "Other") .. "  ·  " ..
            tostring(entry.cmd or "")
          draw_text(ass, left_x, sub_y, truncate(subtitle, left_max_w, 13.5), 13.5,
            pal.on_surface_muted, scale_alpha(opacity, 0.92),
            default_font, 4, false, true, rows_area)
        end
      end
      for slot = visible_rows + 1, MAX_ROW_SLOTS do
        row_slots[slot].entry = nil
      end
      pop_clip()

      -- Draggable scrollbar
      if has_scrollbar then
        local sb = Rect({
          x = list_container.x2 - scrollbar_w + dp(3),
          y = list_container.y + dp(2),
          w = math.max(dp(6), scrollbar_w - dp(4)),
          h = math.max(dp(20), list_container.h - dp(4))
        })
        state.scrollbar_bounds = sb
        register_box(scrollbar_mod, sb)
        local sb_hover = mouse_in(sb) or state.dragging_scroll
        local track_w = dp(4)
        local thumb_w = sb_hover and dp(7) or dp(5)
        local center_x = sb.x + sb.w / 2
        local thumb_h = math.max(dp(28), sb.h * visible_rows / math.max(1, #entries))
        local travel = math.max(0, sb.h - thumb_h)
        local thumb_y = sb.y + (state.max_scroll > 0 and
          (travel * state.scroll_index / state.max_scroll) or 0)
        draw_box(ass, center_x - track_w / 2, sb.y,
          center_x + track_w / 2, sb.y2, track_w / 2,
          pal.border, scale_alpha(opacity, 0.35), true)
        draw_box(ass, center_x - thumb_w / 2, thumb_y,
          center_x + thumb_w / 2, thumb_y + thumb_h, thumb_w / 2,
          sb_hover and pal.accent or pal.on_surface_muted,
          scale_alpha(opacity, sb_hover and 0.95 or 0.55), true)
      else
        state.scrollbar_bounds = nil
      end
    end

    -- 7. Footer bar ---------------------------------------------------------
    draw_box(ass, panel.x, footer_y, panel.x2, footer_y + dp(1), 0,
      pal.divider, scale_alpha(opacity, 1), true)
    local footer_cy = footer_y + footer_h / 2
    local footer_hint = "↑/↓ Scroll  ·  Type to search  ·  Hover a row to Rebind or Run  ·  Esc Close"
    local right_stat = custom_count > 0 and
      (tostring(custom_count) .. " custom in input.conf") or "Using defaults"
    local right_w = text_width(right_stat, 13.5)
    draw_text(ass, panel.x + pad_x, footer_cy,
      truncate(footer_hint, math.max(0, inner_w - right_w - dp(16)), 13), 13,
      pal.on_surface_muted, scale_alpha(opacity, 0.92), default_font, 4, false, true)
    draw_text(ass, panel.x2 - pad_x, footer_cy, right_stat, 13.5,
      custom_count > 0 and pal.accent or pal.on_surface_muted,
      scale_alpha(opacity, 1), default_font, 6, custom_count > 0, true)
  end

  return node
end

return keybindings_dialog
