local popups = {}
local theme = require "src.config.theme"
local popup_factories = require "src.ui.components.popup_factories"

local function normalize_aspect_override(value)
  value = tostring(value or "no"):lower():match("^%s*(.-)%s*$")
  if value == "" or value == "no" then return "no" end
  local numeric = tonumber(value)
  return numeric and numeric <= 0 and "no" or value
end

popups.normalize_aspect_override = normalize_aspect_override

local ACCENT_PRESETS = {
  {id = "system", label = "System (Windows)", swatch = nil},
  {id = "#0078D4", label = "Fluent Blue", swatch = "#0078D4"},
  {id = "#00BBFF", label = "Cyan", swatch = "#00BBFF"},
  {id = "#6750A4", label = "Violet", swatch = "#6750A4"},
  {id = "#10B981", label = "Emerald", swatch = "#10B981"},
  {id = "#F97316", label = "Coral", swatch = "#F97316"},
  {id = "#EC4899", label = "Rose", swatch = "#EC4899"}
}

local QUALITY_PRESETS = {
  {id = "auto", label = "Auto (Best available)"},
  {id = "2160", label = "2160p (4K)"},
  {id = "1440", label = "1440p (2K)"},
  {id = "1080", label = "1080p (HD)"},
  {id = "720", label = "720p"},
  {id = "480", label = "480p"}
}

local DPI_STEPS = {"auto", "0.85", "1", "1.25", "1.5", "1.75", "2"}
local TIMEOUT_STEPS = {0, 1, 2, 3, 5}
local SEEK_STEPS = {2, 5, 10, 15, 30}
local TEMP_SPEED_STEPS = {1.5, 2, 2.5, 3}
local EDGE_ZONE_STEPS = {0, 10, 15, 20, 25}
local MAX_VOL_STEPS = {0, 100, 130, 150, 200, 300}

local function cycle_option(items, current, direction, value_of)
  local index = 1
  for i, item in ipairs(items) do
    if value_of(item) == current then index = i break end
  end
  return items[((index - 1 + direction) % #items) + 1]
end

local function update_fields(target, props)
  for key, value in pairs(props) do target[key] = value end
end

local function selected_track_label(items, active_id, fallback)
  for _, item in ipairs(items or {}) do
    if item.id == active_id then return item.label end
  end
  return fallback
end

function popups.new(services)
  local state, ui = services.state, services.ui
  local player, navigation = services.player, services.navigation
  local pointer, input, viewport = state.pointer, state.input, state.viewport
  local chapter_state, subtitle_state = state.chapter, state.subtitle
  local audio_state, settings_state, ytdl_state = state.audio, state.settings, state.ytdl
  local opts, msg = services.config.opts, services.platform.msg
  local filesystem, process = services.platform.filesystem, services.platform.process
  local timers = services.timers
  local dp, clamp, smooth_step = ui.dp, ui.clamp, ui.smooth_step
  local ass_alpha_for_opacity = ui.alpha
  local truncate_to_width, text_width = ui.truncate_to_width, ui.text_width
  local draw_box, draw_rect, draw_icon = ui.draw_box, ui.draw_rect, ui.draw_icon
  local draw_text, draw_loading_shape_morph = ui.draw_text, ui.draw_loading
  local default_text_font, render = ui.default_text_font, services.effects.render
  local Modifier, Rect = ui.Modifier, ui.Rect
  local apply_modifier_size, measure_node = ui.apply_modifier_size, ui.measure_node
  local draw_node, mouse_in = ui.draw_node, ui.mouse_in
  local push_clip, pop_clip = ui.push_clip, ui.pop_clip
  local set_settings_page = navigation.set_settings_page
  local set_settings_dialog_open = navigation.set_settings_open

  -- Theme helpers (read ui.theme dynamically so live Light/Dark switching works everywhere)
  local pal = {}
  function pal.color(key, fallback)
    if ui.theme and ui.theme.color then
      local v = ui.theme:color(key)
      if v ~= nil then return v end
    end
    return fallback
  end
  function pal.is_light()
    return ui.theme and ui.theme.is_light and ui.theme:is_light() == true
  end
  function pal.accent()
    return (theme and theme.colors and theme.colors.accent) or
      (opts and opts.accent_color) or "#0078D4"
  end
  function pal.on_accent() return pal.color("on_accent", "#FFFFFF") end
  function pal.surface() return pal.color("surface_dialog", pal.color("surface", theme.colors.surface)) end
  function pal.surface_sub() return pal.color("surface_container", pal.color("surface_chip", theme.colors.surface_1)) end
  function pal.border() return pal.color("border", pal.color("border_subtle", "#282828")) end
  function pal.text() return pal.color("on_surface", theme.colors.text) end
  function pal.muted() return pal.color("on_surface_variant", theme.colors.secondary_text) end
  function pal.subtle() return pal.color("on_surface_muted", pal.muted()) end
  function pal.hover() return pal.color("hover", pal.text()) end
  function pal.divider() return pal.color("divider", pal.text()) end
  function pal.track() return pal.color("track", theme.colors.track) end
  function pal.panel(ass, bounds, radius, panel_alpha)
    draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2,
      radius, pal.surface(), panel_alpha)
    if ui.draw_border_box then
      local border_alpha = pal.is_light() and "C8" or "B8"
      ui.draw_border_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2,
        radius, pal.border(), border_alpha, math.max(1, dp(1)))
    end
  end
  function pal.set_opt(name, value)
    if ui.persist_option then
      ui.persist_option(name, value)
    else
      opts[name] = value
      if services.effects and services.effects.render_all then
        services.effects.render_all()
      end
    end
  end

  local function PointerLayer(args)
    local node = {modifier = Modifier():fillMaxWidth():fillMaxHeight()}
    node.modifier:clickable({
      name = args.name, enabled = args.enabled, on_click = args.on_click
    })
    function node:set_enabled(enabled) self.modifier.pointer_enabled = enabled end
    function node:measure(parent)
      return apply_modifier_size(self.modifier, {w = 0, h = 0}, parent)
    end
    function node:draw() end
    return node
  end

  local function PopupHost(args)
    local node = {modifier = Modifier():fillMaxWidth():fillMaxHeight()}
    node.backdrop = PointerLayer({
      name = args.name .. "-backdrop", enabled = false, on_click = args.on_close
    })
    node.popup = args.popup
    local function popup_opacity()
      local source = args.opacity_animation or args.state.animation
      local value = clamp(source.value, 0, 1)
      return args.opacity_animation and value or smooth_step(value)
    end
    local function morph_progress()
      if not args.morph then return 1 end
      local source = args.morph_animation or args.state.animation
      return clamp(source.value, 0, 1.05)
    end
    function node:update(snapshot)
      local opacity = popup_opacity()
      if not args.state.open and opacity <= 0 then
        self.backdrop:set_enabled(false)
        return
      end
      local progress = morph_progress()
      local interactive = args.state.open and
        (not args.morph or progress >= 0.9)
      self.backdrop:set_enabled(args.state.open or opacity > 0)
      args.update_popup(self.popup, snapshot, opacity, interactive,
        progress, input.hitboxes[args.anchor_name])
    end
    function node:measure(parent)
      return apply_modifier_size(self.modifier, {w = 0, h = 0}, parent)
    end
    function node:draw(ass, bounds)
      local opacity = popup_opacity()
      if opacity <= 0 and not args.state.open then return end
      draw_node(self.backdrop, ass, bounds)
      local anchor = input.hitboxes[args.anchor_name]
      local popup_size = measure_node(self.popup, bounds)
      local margin = dp(12)
      local desired_x = bounds.x + (bounds.w - popup_size.w) / 2
      if anchor then
        if args.anchor_start then
          desired_x = anchor.x1 + (args.anchor_offset_x or 0)
        elseif args.end_at_edge then
          local right = anchor.x2 + (bounds.x2 - margin - anchor.x2) *
            clamp(morph_progress(), 0, 1)
          desired_x = right - popup_size.w
        else
          desired_x = anchor.x2 - popup_size.w + (args.anchor_offset_x or 0)
        end
      end
      local desired_y = anchor and
        (anchor.y1 - popup_size.h - dp(8)) or
        (bounds.y + (bounds.h - popup_size.h) / 2)
      local x = clamp(desired_x, bounds.x + margin,
        bounds.x2 - margin - popup_size.w)
      local y = clamp(desired_y, bounds.y + margin,
        bounds.y2 - margin - popup_size.h)
      local popup_bounds = Rect({x = x, y = y, w = popup_size.w, h = popup_size.h})
      args.state.bounds = popup_bounds
      draw_node(self.popup, ass, popup_bounds)
    end
    return node
  end

  local function popup_visual_props(opacity, interactive)
    local hover_scale = pal.color("hover_alpha_scale", pal.is_light() and 0.45 or 1.0)
    return {
      opacity = opacity, interactive = interactive,
      alpha = ass_alpha_for_opacity(opacity),
      text_alpha = ass_alpha_for_opacity(opacity),
      secondary_alpha = ass_alpha_for_opacity(opacity * 0.78),
      hover_alpha = ass_alpha_for_opacity(opacity * 0.16 * hover_scale),
      selected_alpha = ass_alpha_for_opacity(opacity * (pal.is_light() and 0.18 or 0.30))
    }
  end

  local function morph_size(anchor_size, target_size, progress, fallback)
    local origin = anchor_size or fallback
    return origin + (target_size - origin) * progress
  end

  local function morph_content_opacity(progress)
    return smooth_step(clamp((progress - 0.62) / 0.38, 0, 1))
  end

  local function morph_shell_opacity(open, fade)
    local target = pal.is_light() and 0.97 or 0.95
    return open and (0.56 + clamp(fade, 0, 1) * (target - 0.56)) or
      clamp(fade, 0, 1) * target
  end

  local function ChapterCloseButton(args)
    local node = {
      alpha = "00", hover_alpha = "E6", enabled = false,
      on_click = args.on_click, icon = args.icon or "close",
      tooltip = args.tooltip or (args.icon == "arrow_back" and "Back" or "Close"),
      shortcut = args.shortcut,
      modifier = Modifier():width(dp(34)):height(dp(34))
    }
    if args.on_press or args.on_release then
      node.modifier:pointerArea({
        name = args.name or "chapter-dialog-close", enabled = false,
        on_press = function() if node.enabled and args.on_press then args.on_press() end end,
        on_release = function() if args.on_release then args.on_release() end end
      })
    else
      node.modifier:clickable({
        name = args.name or "chapter-dialog-close", enabled = false,
        on_click = function() if node.enabled and node.on_click then node.on_click() end end
      })
    end
    function node:update(props)
      self.alpha = props.alpha
      self.hover_alpha = props.hover_alpha
      self.enabled = props.enabled
      self.modifier.pointer_enabled = props.enabled
    end
    function node:measure(parent)
      return apply_modifier_size(self.modifier, {w = 0, h = 0}, parent)
    end
    function node:draw(ass, bounds)
      if self.enabled and mouse_in(bounds) then
        draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2,
          bounds.h / 2, pal.hover(), self.hover_alpha)
      end
      draw_icon(ass, bounds.x + bounds.w / 2, bounds.y + bounds.h / 2,
        self.icon, pal.text(), 22, self.alpha)
      local tooltip = type(self.tooltip) == "function" and self.tooltip() or self.tooltip
      local visible = (tonumber(self.alpha or "FF", 16) or 255) < 250
      if visible and tooltip and mouse_in(bounds) then
        ui.request_tooltip(tooltip, bounds, true, self.shortcut)
      end
    end
    return node
  end

  local function ChapterHeader(on_close, title, action_icon, right_action, close_name)
    local title_key = tostring(title or "chapters"):lower()
      :gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
    local node = {
      alpha = "00", title_alpha = "00", hover_alpha = "E6", interactive = false,
      title = title or "Chapters",
      action_on_left = action_icon == "arrow_back",
      actions = {},
      modifier = Modifier():fillMaxWidth():height(dp(52))
    }
    node.close = ChapterCloseButton({
      name = close_name or (title_key .. "-header-close"),
      on_click = on_close, icon = action_icon
    })
    if right_action then
      local actions = right_action[1] and right_action or {right_action}
      for _, action in ipairs(actions) do
        node.actions[#node.actions + 1] = ChapterCloseButton({
          name = action.name, on_click = action.on_click, icon = action.icon,
          tooltip = action.tooltip, shortcut = action.shortcut,
          on_press = action.on_press, on_release = action.on_release
        })
      end
    end
    function node:update(props)
      self.alpha = props.alpha
      self.title_alpha = props.title_alpha or props.alpha
      self.hover_alpha = props.hover_alpha
      self.interactive = props.interactive
      self.close:update({alpha = props.alpha, hover_alpha = props.hover_alpha,
        enabled = props.interactive})
      for _, action in ipairs(self.actions) do
        action:update({alpha = props.alpha, hover_alpha = props.hover_alpha,
          enabled = props.interactive})
      end
    end
    function node:measure(parent)
      return apply_modifier_size(self.modifier, {w = 0, h = dp(52)}, parent)
    end
    function node:draw(ass, bounds)
      local title_x = bounds.x + dp(self.action_on_left and 48 or 20)
      draw_text(ass, title_x, bounds.y + bounds.h / 2,
        self.title, 22, pal.text(), self.title_alpha, default_text_font, 4)
      local close_size = dp(34)
      draw_node(self.close, ass, Rect({
        x = self.action_on_left and (bounds.x + dp(8)) or
          (bounds.x2 - dp(10) - close_size),
        y = bounds.y + (bounds.h - close_size) / 2,
        w = close_size, h = close_size
      }))
      for index, action in ipairs(self.actions) do
        local slots_from_right = #self.actions - index
        if not self.action_on_left then slots_from_right = slots_from_right + 1 end
        draw_node(action, ass, Rect({
          x = bounds.x2 - dp(10) - close_size -
            slots_from_right * (close_size + dp(4)),
          y = bounds.y + (bounds.h - close_size) / 2,
          w = close_size, h = close_size
        }))
      end
      local header_opacity = 1 - (tonumber(self.alpha, 16) or 255) / 255
      local div_scale = pal.color("divider_alpha_scale", pal.is_light() and 0.6 or 1.0)
      draw_rect(ass, bounds.x + dp(12), bounds.y2 - dp(1), bounds.x2 - dp(12), bounds.y2,
        pal.divider(), ass_alpha_for_opacity(header_opacity * 0.14 * div_scale))
    end
    return node
  end

  local chapter_widgets = popup_factories.new_chapter_popup({
    pointer = pointer, state = chapter_state, opts = opts, dp = dp, clamp = clamp,
    ass_alpha_for_opacity = ass_alpha_for_opacity,
    truncate_to_width = truncate_to_width, text_width = text_width,
    format_time = ui.format_time,
    draw_box = draw_box, draw_icon = draw_icon, draw_text = draw_text,
    default_text_font = default_text_font,
    render = render, Modifier = Modifier, Rect = Rect,
    apply_modifier_size = apply_modifier_size, draw_node = draw_node,
    mouse_in = mouse_in, ChapterHeader = ChapterHeader,
    bookmarks = services.bookmarks, update_fields = update_fields,
    theme = ui.theme
  })
  local ChapterPopup = chapter_widgets.ChapterPopup
  local VerticalScrollbar = chapter_widgets.VerticalScrollbar

  local track_popups = popup_factories.new_track_popup({
    opts = opts, dp = dp, clamp = clamp,
    truncate_to_width = truncate_to_width, text_width = text_width,
    draw_box = draw_box, draw_rect = draw_rect, draw_icon = draw_icon,
    draw_text = draw_text,
    draw_loading_shape_morph = draw_loading_shape_morph,
    default_text_font = default_text_font, render = render,
    Modifier = Modifier, Rect = Rect, apply_modifier_size = apply_modifier_size,
    draw_node = draw_node, mouse_in = mouse_in, ChapterHeader = ChapterHeader,
    VerticalScrollbar = VerticalScrollbar, update_fields = update_fields,
    subtitle_state = subtitle_state, audio_state = audio_state,
    theme = ui.theme
  })
  local TrackPopup = track_popups.TrackPopup
  local SubtitlePopup, AudioPopup = track_popups.SubtitlePopup, track_popups.AudioPopup

  -- Unified Fluent row supporting chevron navigation, toggle switch, swatch dot, or value label
  local function SettingsActionRow(name, icon, on_click, row_opts)
    row_opts = row_opts or {}
    local row_h = dp(row_opts.height or 44)
    local node = {
      icon = icon, label = row_opts.label or "", value = "",
      subtitle = nil, chevron = row_opts.chevron == true,
      toggle = nil, swatch = nil, loading = false,
      interactive = false, text_alpha = "00",
      secondary_alpha = "00", hover_alpha = "00",
      selected_alpha = "00",
      modifier = Modifier():fillMaxWidth():height(row_h):clickable({
        name = name, enabled = false, on_click = on_click
      })
    }
    function node:update(props)
      update_fields(self, props)
      self.modifier.pointer_enabled = self.interactive
    end
    function node:measure(parent)
      return apply_modifier_size(self.modifier, {w = 0, h = row_h}, parent)
    end
    function node:draw(ass, bounds)
      local hovered = self.interactive and mouse_in(bounds)
      if hovered then
        draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2,
          dp(12), pal.hover(), self.hover_alpha)
      end
      local cy = bounds.y + bounds.h / 2
      draw_icon(ass, bounds.x + dp(24), cy, self.icon,
        hovered and pal.accent() or pal.text(), 21, self.text_alpha)

      local label_x = bounds.x + dp(48)
      local right_edge = bounds.x2 - dp(12)
      if self.loading then
        draw_loading_shape_morph(ass, right_edge - dp(10), cy, dp(18))
        right_edge = right_edge - dp(28)
      elseif self.toggle ~= nil then
        local sw, sh = dp(38), dp(22)
        local sx, sy = right_edge - sw, cy - sh / 2
        if self.toggle then
          draw_box(ass, sx, sy, sx + sw, sy + sh, sh / 2, pal.accent(), self.text_alpha)
          local kr = dp(7)
          draw_box(ass, sx + sw - dp(4) - kr * 2, cy - kr,
            sx + sw - dp(4), cy + kr, kr, pal.on_accent(), self.text_alpha)
        else
          draw_box(ass, sx, sy, sx + sw, sy + sh, sh / 2, pal.track(), self.secondary_alpha)
          if ui.draw_border_box then
            ui.draw_border_box(ass, sx, sy, sx + sw, sy + sh, sh / 2,
              pal.border(), self.secondary_alpha, math.max(1, dp(1)))
          end
          local kr = dp(7)
          draw_box(ass, sx + dp(4), cy - kr, sx + dp(4) + kr * 2, cy + kr,
            kr, pal.muted(), self.text_alpha)
        end
        right_edge = sx - dp(10)
      else
        if self.chevron then
          draw_icon(ass, right_edge - dp(6), cy, "chevron_right",
            pal.subtle(), 20, self.secondary_alpha)
          right_edge = right_edge - dp(20)
        end
        if self.swatch then
          local sr = dp(6)
          draw_box(ass, right_edge - sr * 2, cy - sr, right_edge, cy + sr,
            sr, self.swatch, self.text_alpha)
          right_edge = right_edge - sr * 2 - dp(8)
        end
      end

      if self.subtitle and self.subtitle ~= "" then
        local max_w = math.max(dp(40), right_edge - label_x)
        draw_text(ass, label_x, bounds.y + bounds.h * 0.36,
          truncate_to_width(self.label, max_w, 18),
          18, pal.text(), self.text_alpha, default_text_font, 4)
        draw_text(ass, label_x, bounds.y + bounds.h * 0.72,
          truncate_to_width(self.subtitle, max_w, 14),
          14, pal.muted(), self.secondary_alpha, default_text_font, 4)
      else
        draw_text(ass, label_x, cy,
          self.label, 19, pal.text(), self.text_alpha, default_text_font, 4)
        if self.value and self.value ~= "" and self.toggle == nil then
          local value_left = label_x + text_width(self.label, 19) + dp(12)
          local value = truncate_to_width(self.value,
            math.max(0, right_edge - value_left), 16)
          draw_text(ass, right_edge, cy,
            value, 16, pal.muted(), self.secondary_alpha, default_text_font, 6)
        end
      end
    end
    return node
  end

  local function draw_action_page(page_node, ass, bounds, rows, row_h, start_offset)
    pal.panel(ass, bounds, dp(22), page_node.panel_alpha)
    draw_node(page_node.header, ass, Rect({x = bounds.x, y = bounds.y,
      w = bounds.w, h = dp(52)}))
    local y = bounds.y + dp(start_offset or 58)
    local h = dp(row_h or 44)
    for _, row in ipairs(rows) do
      draw_node(row, ass, Rect({x = bounds.x + dp(8), y = y,
        w = bounds.w - dp(16), h = h}))
      y = y + h + dp(2)
    end
  end

  local function SubtitleAdjustRow(name, label, on_decrease, on_increase)
    local node = {
      label = label, value = "", interactive = false,
      text_alpha = "00", secondary_alpha = "00", hover_alpha = "00",
      modifier = Modifier():fillMaxWidth():height(dp(42))
    }
    local function button(suffix, text, on_click)
      local item = {text = text, repeat_delay = nil, repeat_timer = nil}
      local function stop_repeat() timers:cancel_all(item, {"repeat_delay", "repeat_timer"}) end
      local function start_repeat()
        stop_repeat()
        on_click()
        timers:after(item, "repeat_delay", 0.38, function()
          timers:every(item, "repeat_timer", 0.08, on_click)
        end)
      end
      item.stop_repeat = stop_repeat
      item.modifier = Modifier():width(dp(32)):height(dp(32)):clickable({
        name = name .. "-" .. suffix, enabled = false,
        on_press = start_repeat, on_release = stop_repeat, on_keyboard = on_click
      })
      function item:measure(parent)
        return apply_modifier_size(self.modifier, {w = dp(32), h = dp(32)}, parent)
      end
      function item:draw(ass, bounds)
        if node.interactive and mouse_in(bounds) then
          draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2,
            bounds.h / 2, pal.hover(), node.hover_alpha)
        end
        draw_text(ass, bounds.x + bounds.w / 2, bounds.y + bounds.h / 2,
          self.text, 24, pal.text(), node.text_alpha, default_text_font)
      end
      return item
    end
    node.decrease = button("decrease", "−", on_decrease)
    node.increase = button("increase", "+", on_increase)
    function node:update(props)
      update_fields(self, props)
      self.decrease.modifier.pointer_enabled = self.interactive
      self.increase.modifier.pointer_enabled = self.interactive
      if not self.interactive then
        self.decrease.stop_repeat()
        self.increase.stop_repeat()
      end
    end
    function node:measure(parent) return {w = parent.w, h = dp(42)} end
    function node:draw(ass, bounds)
      draw_text(ass, bounds.x + dp(14), bounds.y + bounds.h / 2,
        self.label, 19, pal.text(), self.text_alpha, default_text_font, 4)
      local plus = Rect({x = bounds.x2 - dp(40), y = bounds.y + dp(5), w = dp(32), h = dp(32)})
      local minus = Rect({x = plus.x - dp(38), y = plus.y, w = dp(32), h = dp(32)})
      draw_text(ass, minus.x - dp(8), bounds.y + bounds.h / 2,
        self.value, 16, pal.muted(), self.secondary_alpha, default_text_font, 6)
      draw_node(self.decrease, ass, minus)
      draw_node(self.increase, ass, plus)
    end
    return node
  end

  local function SpeedPreset(value)
    local node = {
      value = value, speed = 1, interactive = false, text_alpha = "00",
      hover_alpha = "00", selected_alpha = "00",
      modifier = Modifier():width(dp(62)):height(dp(36)):clickable({
        name = "speed-preset-" .. tostring(value), enabled = false,
        on_click = function() mp.set_property_number("speed", value) end
      })
    }
    function node:update(props)
      update_fields(self, props)
      self.modifier.pointer_enabled = self.interactive
    end
    function node:measure(parent)
      return apply_modifier_size(self.modifier, {w = dp(62), h = dp(36)}, parent)
    end
    function node:draw(ass, bounds)
      local selected = math.abs(self.speed - self.value) < 0.01
      local alpha = selected and "00" or
        (self.interactive and mouse_in(bounds) and self.hover_alpha or "E4")
      draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2,
        bounds.h / 2, selected and pal.accent() or pal.hover(), alpha)
      draw_text(ass, bounds.x + bounds.w / 2, bounds.y + bounds.h / 2,
        string.format("%gx", self.value), 19,
        selected and pal.on_accent() or pal.text(), self.text_alpha, default_text_font)
    end
    return node
  end

  local function SpeedPopup(on_back)
    local speed_min, speed_max, speed_step = 0.25, 3, 0.05
    local node = {
      width = dp(360), height = dp(188), speed = 1, interactive = false,
      panel_alpha = "00", text_alpha = "00", hover_alpha = "00",
      selected_alpha = "00", modifier = Modifier():clickable({
        name = "speed-dialog-panel", enabled = false, on_click = function() end
      })
    }
    local function stepped_speed(value)
      local steps = math.floor(
        (clamp(value, speed_min, speed_max) - speed_min) / speed_step + 0.5)
      return clamp(speed_min + steps * speed_step, speed_min, speed_max)
    end
    local function adjust_speed(amount)
      mp.set_property_number("speed", stepped_speed(node.speed + amount))
    end
    local function speed_at_pointer(box)
      local raw_speed = speed_min + clamp((pointer.x - box.x1) / box.w, 0, 1) * (speed_max - speed_min)
      return clamp(math.floor(raw_speed * 100 + 0.5) / 100, speed_min, speed_max)
    end
    node.header = ChapterHeader(on_back, "Playback Speed", "arrow_back", {
      name = "playback-speed-temporary", icon = "bolt_boost",
      tooltip = function()
        return string.format("Temporary %gx", tonumber(services.config.temporary_speed()) or 2)
      end,
      shortcut = "temporary-speed",
      on_press = function() services.temporary_speed:activate() end,
      on_release = function() services.temporary_speed:deactivate() end
    }, "playback-speed-back")
    node.decrease = ChapterCloseButton({
      name = "playback-speed-decrease", icon = "remove",
      tooltip = "Decrease Speed", shortcut = "speed-down",
      on_click = function() adjust_speed(-speed_step) end
    })
    node.increase = ChapterCloseButton({
      name = "playback-speed-increase", icon = "add",
      tooltip = "Increase Speed", shortcut = "speed-up",
      on_click = function() adjust_speed(speed_step) end
    })
    node.slider = {dragging = false, modifier = Modifier():pointerArea({
      name = "playback-speed-slider", enabled = false,
      on_keyboard_left = function() adjust_speed(-speed_step) end,
      on_keyboard_right = function() adjust_speed(speed_step) end,
      on_press = function(box)
        node.slider.dragging = true
        mp.set_property_number("speed", speed_at_pointer(box))
      end,
      on_move = function(box) mp.set_property_number("speed", speed_at_pointer(box)) end,
      on_release = function() node.slider.dragging = false end
    })}
    function node.slider:measure(parent)
      return apply_modifier_size(self.modifier, {w = parent.w, h = dp(34)}, parent)
    end
    function node.slider:draw(ass, bounds)
      local track_y, track_h = bounds.y + bounds.h / 2, dp(4)
      local ratio = clamp((node.speed - speed_min) / (speed_max - speed_min), 0, 1)
      local cx = bounds.x + bounds.w * ratio
      local handle_w = node.slider.dragging and dp(2) or dp(4)
      local gap = dp(4)
      if cx - handle_w / 2 - gap > bounds.x then
        draw_rect(ass, bounds.x, track_y - track_h / 2, cx - handle_w / 2 - gap,
          track_y + track_h / 2, pal.accent(), node.text_alpha)
      end
      if cx + handle_w / 2 + gap < bounds.x2 then
        draw_rect(ass, cx + handle_w / 2 + gap, track_y - track_h / 2, bounds.x2,
          track_y + track_h / 2, pal.track(), "66")
      end
      local handle_h = dp(mouse_in(bounds) and 22 or 18)
      draw_box(ass, cx - handle_w / 2, track_y - handle_h / 2,
        cx + handle_w / 2, track_y + handle_h / 2, handle_w / 2,
        pal.accent(), node.text_alpha)
    end
    node.presets = {}
    for _, value in ipairs({0.5, 1, 1.5, 2}) do
      node.presets[#node.presets + 1] = SpeedPreset(value)
    end
    function node:update(props)
      update_fields(self, props)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.slider.modifier.pointer_enabled = self.interactive
      self.header:update({alpha = self.text_alpha, hover_alpha = self.hover_alpha,
        interactive = self.interactive})
      local bp = {alpha = self.text_alpha, hover_alpha = self.hover_alpha, enabled = self.interactive}
      self.decrease:update(bp); self.increase:update(bp)
      for _, preset in ipairs(self.presets) do
        preset:update({speed = self.speed, interactive = self.interactive,
          text_alpha = self.text_alpha, hover_alpha = self.hover_alpha,
          selected_alpha = self.selected_alpha})
      end
    end
    function node:measure(parent)
      return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent)
    end
    function node:draw(ass, bounds)
      pal.panel(ass, bounds, dp(22), self.panel_alpha)
      draw_node(self.header, ass, Rect({x = bounds.x, y = bounds.y, w = bounds.w, h = dp(52)}))
      draw_text(ass, bounds.x + bounds.w / 2, bounds.y + dp(78),
        string.format("%.2fx", self.speed), 22, pal.text(), self.text_alpha, default_text_font)
      local slider_y, bs = bounds.y + dp(94), dp(34)
      draw_node(self.decrease, ass, Rect({x = bounds.x + dp(14), y = slider_y, w = bs, h = bs}))
      draw_node(self.slider, ass, Rect({x = bounds.x + dp(56), y = slider_y,
        w = bounds.w - dp(112), h = bs}))
      draw_node(self.increase, ass, Rect({x = bounds.x2 - dp(48), y = slider_y, w = bs, h = bs}))
      local gap, pill_w = dp(8), dp(62)
      local x = bounds.x + (bounds.w - (#self.presets * pill_w + (#self.presets - 1) * gap)) / 2
      for _, preset in ipairs(self.presets) do
        draw_node(preset, ass, Rect({x = x, y = bounds.y + dp(138), w = pill_w, h = dp(36)}))
        x = x + pill_w + gap
      end
    end
    return node
  end

  local function open_image_track(item)
    local source = mp.get_property("path")
    if not source or source == "" then return end
    if not source:match("^%a[%w+.-]*://") and
      not source:match("^[/\\]") and not source:match("^%a:[/\\]") then
      source = filesystem:join(mp.get_property("working-directory") or ".", source)
    end
    local temp_dir = os.getenv("XDG_CACHE_HOME") or os.getenv("TEMP") or
      mp.get_property("working-directory") or "."
    temp_dir = filesystem:join(filesystem:join(temp_dir, "mpv"), "fluentmpv-thumbs")
    if not filesystem:ensure_directory(temp_dir) then return end
    local video_title = (mp.get_property("media-title") or "video")
      :gsub("[/\\:*?\"<>|%c]", "_"):gsub("^%s+", ""):gsub("%s+$", "")
    if video_title == "" then video_title = "video" end
    local output = filesystem:join(temp_dir, string.format("%s-%s.png", video_title, tostring(item.id)))
    local video_index = tonumber(item.video_index)
    if video_index == nil then return end
    process:run_async(
      {"ffmpeg", "-v", "error", "-y", "-i", source,
        "-map", "0:v:" .. tostring(video_index), "-frames:v", "1",
        "-f", "image2", output}, nil, function(success)
      if not success then return end
      filesystem:open(output, nil, function(ok)
        if not ok then msg.error("Could not launch image viewer") end
      end)
    end)
  end

  local subtitle_colors = {
    {name = "White", value = "#FFFFFFFF"},
    {name = "Yellow", value = "#FFFFFF00"},
    {name = "Cyan", value = "#FF00FFFF"},
    {name = "Green", value = "#FF80FF80"},
    {name = "Pink", value = "#FFFFB0D8"}
  }
  local subtitle_fonts = {"sans-serif", "Google Sans Flex", "serif", "monospace"}

  local function normalize_subtitle_color(color)
    color = tostring(color or "#FFFFFFFF"):upper()
    if color:match("^#%x%x%x%x%x%x%x%x") then return color:sub(1, 9) end
    return color
  end

  local function SubtitleStylePopup(on_back)
    local node = {
      width = dp(360), height = dp(370), interactive = false,
      panel_alpha = "00", text_alpha = "00", secondary_alpha = "00",
      hover_alpha = "00", delay_value = 0, font_size = 38, border_size = 1.65,
      position = 100, color = "#FFFFFFFF", font = "sans-serif",
      modifier = Modifier():clickable({name = "subtitle-style-panel", enabled = false, on_click = function() end})
    }
    node.header = ChapterHeader(on_back, "Subtitle Style", "arrow_back", {
      name = "subtitle-style-reset", icon = "restart_alt",
      tooltip = "Reset Subtitle Settings",
      on_click = function()
        local d = services.subtitle_defaults
        mp.set_property_number("sub-delay", d.delay)
        mp.set_property_number("sub-font-size", d.font_size)
        mp.set_property_number("sub-outline-size", d.border)
        mp.set_property("sub-color", d.color)
        mp.set_property("sub-font", d.font)
        services.subtitle_position:set_baseline(services.subtitle_position.configured)
        mp.set_property_number("secondary-sub-pos", d.secondary_position)
        render()
      end
    })
    node.delay = SubtitleAdjustRow("subtitle-delay", "Timing",
      function() mp.set_property_number("sub-delay", clamp(node.delay_value - 0.1, -10, 10)) end,
      function() mp.set_property_number("sub-delay", clamp(node.delay_value + 0.1, -10, 10)) end)
    node.font_size_row = SubtitleAdjustRow("subtitle-font-size", "Font size",
      function() mp.set_property_number("sub-font-size", clamp(node.font_size - 2, 10, 120)) end,
      function() mp.set_property_number("sub-font-size", clamp(node.font_size + 2, 10, 120)) end)
    local function move_sub(step)
      local pos = services.subtitle_position
      pos:set_baseline(clamp(pos.baseline + step, 0, 150))
      render()
    end
    local function move_sec(step)
      mp.set_property_number("secondary-sub-pos",
        clamp(mp.get_property_number("secondary-sub-pos", 0) + step, 0, 150))
      render()
    end
    node.height_row = SubtitleAdjustRow("subtitle-height", "Primary height",
      function() move_sub(1) end, function() move_sub(-1) end)
    node.secondary_height_row = SubtitleAdjustRow("subtitle-secondary-height", "Secondary height",
      function() move_sec(1) end, function() move_sec(-1) end)
    node.border = SubtitleAdjustRow("subtitle-border", "Border",
      function() mp.set_property_number("sub-outline-size", clamp(node.border_size - 0.5, 0, 10)) end,
      function() mp.set_property_number("sub-outline-size", clamp(node.border_size + 0.5, 0, 10)) end)
    node.color_row = SubtitleAdjustRow("subtitle-color", "Color",
      function() mp.set_property("sub-color", cycle_option(subtitle_colors,
        normalize_subtitle_color(node.color), -1, function(v) return v.value end).value) end,
      function() mp.set_property("sub-color", cycle_option(subtitle_colors,
        normalize_subtitle_color(node.color), 1, function(v) return v.value end).value) end)
    node.font_row = SubtitleAdjustRow("subtitle-font", "Font",
      function() mp.set_property("sub-font",
        cycle_option(subtitle_fonts, node.font, -1, function(v) return v end)) end,
      function() mp.set_property("sub-font",
        cycle_option(subtitle_fonts, node.font, 1, function(v) return v end)) end)
    function node:update(props)
      update_fields(self, props)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.header:update({alpha = self.text_alpha, hover_alpha = self.hover_alpha, interactive = self.interactive})
      local c = {interactive = self.interactive, text_alpha = self.text_alpha,
        secondary_alpha = self.secondary_alpha, hover_alpha = self.hover_alpha}
      c.value = string.format("%+.1fs", self.delay_value); self.delay:update(c)
      c.value = string.format("%g", self.font_size); self.font_size_row:update(c)
      self.position = services.subtitle_position.baseline
      c.value = string.format("%g", 100 - self.position); self.height_row:update(c)
      c.value = string.format("%g", 100 - mp.get_property_number("secondary-sub-pos", 0))
      self.secondary_height_row:update(c)
      c.value = string.format("%g", self.border_size); self.border:update(c)
      local cname = normalize_subtitle_color(self.color)
      for _, item in ipairs(subtitle_colors) do if item.value == cname then cname = item.name break end end
      c.value = cname; self.color_row:update(c)
      c.value = self.font; self.font_row:update(c)
    end
    function node:measure(parent) return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent) end
    function node:draw(ass, bounds)
      draw_action_page(self, ass, bounds, {
        self.delay, self.font_size_row, self.height_row,
        self.secondary_height_row, self.border, self.color_row, self.font_row
      }, 42, 58)
    end
    return node
  end

  -- Crop & Aspect presets
  local crop_presets = {
    {label = "Original", value = "", mode = "original", icon = "aspect_ratio"},
    {label = "Stretch", value = "stretch", mode = "stretch", icon = "open_in_full"},
    {label = "Fit", value = "fit", mode = "fit", icon = "fit_screen"},
    {label = "16:9", value = "16:9", ratio = 16 / 9},
    {label = "21:9", value = "21:9", ratio = 21 / 9},
    {label = "4:3", value = "4:3", ratio = 4 / 3},
    {label = "1:1", value = "1:1", ratio = 1},
    {label = "9:16", value = "9:16", ratio = 9 / 16}
  }
  local aspect_presets = {
    {label = "Original", value = "no"},
    {label = "16:9", value = "16:9", ratio = 16 / 9},
    {label = "21:9", value = "21:9", ratio = 21 / 9},
    {label = "4:3", value = "4:3", ratio = 4 / 3},
    {label = "1:1", value = "1:1", ratio = 1},
    {label = "9:16", value = "9:16", ratio = 9 / 16}
  }

  local function crop_preset_value(value)
    value = tostring(value or "")
    if value == "" then return "" end
    local w, h = value:match("^(%d+)[xX](%d+)")
    w, h = tonumber(w), tonumber(h)
    if not w or not h or h <= 0 then return nil end
    local ratio = w / h
    for _, preset in ipairs(crop_presets) do
      if preset.ratio and math.abs(ratio - preset.ratio) < 0.015 then return preset.value end
    end
    return nil
  end

  local function crop_label(value, keepaspect, panscan)
    local sel = (keepaspect == false) and "stretch" or
      (((tonumber(panscan) or 0) > 0.99 and tostring(value or "") == "") and "fit" or
        crop_preset_value(value))
    for _, p in ipairs(crop_presets) do if p.value == sel then return p.label end end
    value = tostring(value or "")
    return value == "" and "Original" or value
  end

  local function apply_crop_preset(item)
    mp.set_property("video-aspect-override", "no")
    if item.mode == "stretch" then
      mp.set_property("video-crop", ""); mp.set_property_native("keepaspect", false)
      mp.set_property_number("panscan", 0); return
    elseif item.mode == "fit" then
      mp.set_property("video-crop", ""); mp.set_property_native("keepaspect", true)
      mp.set_property_number("panscan", 1); return
    elseif not item.ratio then
      mp.set_property("video-crop", ""); mp.set_property_native("keepaspect", true)
      mp.set_property_number("panscan", 0); return
    end
    mp.set_property_native("keepaspect", true)
    mp.set_property_number("panscan", 0)
    local params = mp.get_property_native("video-dec-params") or {}
    local width, height = tonumber(params.w), tonumber(params.h)
    if not width or not height or width <= 0 or height <= 0 then
      services.toast:error("Video dimensions are unavailable", {duration = 2}); return
    end
    local dw, dh = tonumber(params.dw), tonumber(params.dh)
    local par = (dw and dh and dw > 0 and dh > 0) and ((dw / dh) / (width / height)) or 1
    local tpr = item.ratio / par
    local cw, ch = width, height
    if width / height > tpr then cw = math.floor(height * tpr / 2 + 0.5) * 2
    else ch = math.floor(width / tpr / 2 + 0.5) * 2 end
    mp.set_property("video-crop", string.format("%dx%d", clamp(cw, 2, width), clamp(ch, 2, height)))
  end

  local function aspect_preset_value(value)
    value = normalize_aspect_override(value)
    if value == "no" then return "no" end
    local l, r = value:match("^([%d%.]+):([%d%.]+)$")
    local ratio = l and tonumber(l) / tonumber(r) or tonumber(value)
    if not ratio then return value end
    for _, preset in ipairs(aspect_presets) do
      if preset.ratio and math.abs(ratio - preset.ratio) < 0.015 then return preset.value end
    end
    return value
  end

  local function aspect_label(value)
    local sel = aspect_preset_value(value)
    for _, p in ipairs(aspect_presets) do if p.value == sel then return p.label end end
    return sel == "no" and "Original" or sel
  end

  local function CropPill(name, item, on_click)
    on_click = on_click or apply_crop_preset
    local node = {
      item = item, selected = false, interactive = false,
      text_alpha = "00", hover_alpha = "00", selected_alpha = "00",
      modifier = Modifier():height(dp(40)):clickable({
        name = name, enabled = false, on_click = function() on_click(item) end
      })
    }
    function node:update(props) update_fields(self, props); self.modifier.pointer_enabled = self.interactive end
    function node:measure(parent) return apply_modifier_size(self.modifier, {w = parent.w, h = dp(40)}, parent) end
    function node:draw(ass, bounds)
      local hovered = self.interactive and mouse_in(bounds)
      draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2,
        dp(12), self.selected and pal.accent() or pal.hover(),
        self.selected and "00" or (hovered and self.hover_alpha or "EA"))
      local fg = self.selected and pal.on_accent() or pal.text()
      if self.item.icon then
        local icon_s, gap = dp(18), dp(6)
        local sx = bounds.x + (bounds.w - (icon_s + gap + text_width(self.item.label, 17))) / 2
        draw_icon(ass, sx + icon_s / 2, bounds.y + bounds.h / 2, self.item.icon, fg, 18, self.text_alpha)
        draw_text(ass, sx + icon_s + gap, bounds.y + bounds.h / 2,
          self.item.label, 17, fg, self.text_alpha, default_text_font, 4)
      else
        draw_text(ass, bounds.x + bounds.w / 2, bounds.y + bounds.h / 2,
          self.item.label, 17, fg, self.text_alpha, default_text_font)
      end
    end
    return node
  end

  local function VideoCropPopup(on_back)
    local node = {
      width = dp(390), height = dp(158), selected = "", interactive = false,
      panel_alpha = "00", text_alpha = "00", hover_alpha = "00", selected_alpha = "00",
      modifier = Modifier():clickable({name = "video-crop-panel", enabled = false, on_click = function() end})
    }
    node.header = ChapterHeader(on_back, "Crop & Aspect", "arrow_back", {
      name = "video-crop-aspect-override", icon = "aspect_ratio",
      tooltip = "Aspect Override", on_click = function() set_settings_page("video_aspect") end
    })
    node.mode_pills, node.ratio_pills = {}, {}
    for index, preset in ipairs(crop_presets) do
      if preset.mode then
        node.mode_pills[#node.mode_pills + 1] = CropPill("video-crop-mode-" .. index, preset)
      else
        node.ratio_pills[#node.ratio_pills + 1] = CropPill("video-crop-ratio-" .. index, preset)
      end
    end
    function node:update(props)
      update_fields(self, props)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.header:update({alpha = self.text_alpha, hover_alpha = self.hover_alpha, interactive = self.interactive})
      local c = {interactive = self.interactive, text_alpha = self.text_alpha,
        hover_alpha = self.hover_alpha, selected_alpha = self.selected_alpha}
      for _, p in ipairs(self.mode_pills) do c.selected = p.item.value == self.selected; p:update(c) end
      for _, p in ipairs(self.ratio_pills) do c.selected = p.item.value == self.selected; p:update(c) end
    end
    function node:measure(parent) return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent) end
    function node:draw(ass, bounds)
      pal.panel(ass, bounds, dp(22), self.panel_alpha)
      draw_node(self.header, ass, Rect({x = bounds.x, y = bounds.y, w = bounds.w, h = dp(52)}))
      local inset, gap = dp(10), dp(8)
      local mw = (bounds.w - inset * 2 - gap * 2) / 3
      local x, y = bounds.x + inset, bounds.y + dp(62)
      for _, p in ipairs(self.mode_pills) do draw_node(p, ass, Rect({x = x, y = y, w = mw, h = dp(40)})); x = x + mw + gap end
      local rw = (bounds.w - inset * 2 - gap * (#self.ratio_pills - 1)) / #self.ratio_pills
      x, y = bounds.x + inset, bounds.y + dp(108)
      for _, p in ipairs(self.ratio_pills) do draw_node(p, ass, Rect({x = x, y = y, w = rw, h = dp(40)})); x = x + rw + gap end
    end
    return node
  end

  local function VideoAspectPopup(on_back)
    local node = {
      width = dp(390), height = dp(158), selected = "no", interactive = false,
      panel_alpha = "00", text_alpha = "00", hover_alpha = "00", selected_alpha = "00",
      modifier = Modifier():clickable({name = "video-aspect-panel", enabled = false, on_click = function() end})
    }
    node.header = ChapterHeader(on_back, "Aspect Override", "arrow_back")
    node.pills = {}
    for index, preset in ipairs(aspect_presets) do
      node.pills[index] = CropPill("video-aspect-preset-" .. index, preset, function(item)
        if item.value ~= "no" then
          mp.set_property("video-crop", ""); mp.set_property_native("keepaspect", true)
          mp.set_property_number("panscan", 0)
        end
        mp.set_property("video-aspect-override", item.value)
      end)
    end
    function node:update(props)
      update_fields(self, props)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.header:update({alpha = self.text_alpha, hover_alpha = self.hover_alpha, interactive = self.interactive})
      local c = {interactive = self.interactive, text_alpha = self.text_alpha,
        hover_alpha = self.hover_alpha, selected_alpha = self.selected_alpha}
      for _, p in ipairs(self.pills) do c.selected = p.item.value == self.selected; p:update(c) end
    end
    function node:measure(parent) return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent) end
    function node:draw(ass, bounds)
      pal.panel(ass, bounds, dp(22), self.panel_alpha)
      draw_node(self.header, ass, Rect({x = bounds.x, y = bounds.y, w = bounds.w, h = dp(52)}))
      local inset, gap = dp(10), dp(8)
      local pw = (bounds.w - inset * 2 - gap * 2) / 3
      for i, p in ipairs(self.pills) do
        draw_node(p, ass, Rect({
          x = bounds.x + inset + ((i - 1) % 3) * (pw + gap),
          y = bounds.y + dp(62) + math.floor((i - 1) / 3) * dp(46),
          w = pw, h = dp(40)
        }))
      end
    end
    return node
  end

  local function VideoColorPopup(on_back)
    local node = {
      width = dp(370), height = dp(286), interactive = false,
      panel_alpha = "00", text_alpha = "00", secondary_alpha = "00",
      hover_alpha = "00", gamma = 0, brightness = 0, contrast = 0,
      saturation = 0, rotation = 0,
      modifier = Modifier():clickable({name = "video-color-panel", enabled = false, on_click = function() end})
    }
    node.header = ChapterHeader(on_back, "Color & Rotate", "arrow_back", {
      name = "video-color-reset", icon = "restart_alt", tooltip = "Reset Adjustments",
      on_click = function()
        mp.set_property_number("gamma", 0); mp.set_property_number("brightness", 0)
        mp.set_property_number("contrast", 0); mp.set_property_number("saturation", 0)
        mp.set_property_number("video-rotate", 0)
      end
    })
    node.gamma_row = SubtitleAdjustRow("video-color-gamma", "Gamma",
      function() mp.set_property_number("gamma", clamp(node.gamma - 5, -100, 100)) end,
      function() mp.set_property_number("gamma", clamp(node.gamma + 5, -100, 100)) end)
    node.brightness_row = SubtitleAdjustRow("video-color-brightness", "Brightness",
      function() mp.set_property_number("brightness", clamp(node.brightness - 5, -100, 100)) end,
      function() mp.set_property_number("brightness", clamp(node.brightness + 5, -100, 100)) end)
    node.contrast_row = SubtitleAdjustRow("video-color-contrast", "Contrast",
      function() mp.set_property_number("contrast", clamp(node.contrast - 5, -100, 100)) end,
      function() mp.set_property_number("contrast", clamp(node.contrast + 5, -100, 100)) end)
    node.saturation_row = SubtitleAdjustRow("video-color-saturation", "Saturation",
      function() mp.set_property_number("saturation", clamp(node.saturation - 5, -100, 100)) end,
      function() mp.set_property_number("saturation", clamp(node.saturation + 5, -100, 100)) end)
    node.rotation_row = SubtitleAdjustRow("video-color-rotation", "Rotate",
      function() mp.set_property_number("video-rotate", (node.rotation - 90) % 360) end,
      function() mp.set_property_number("video-rotate", (node.rotation + 90) % 360) end)
    function node:update(props)
      update_fields(self, props)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.header:update({alpha = self.text_alpha, hover_alpha = self.hover_alpha, interactive = self.interactive})
      local c = {interactive = self.interactive, text_alpha = self.text_alpha,
        secondary_alpha = self.secondary_alpha, hover_alpha = self.hover_alpha}
      c.value = string.format("%+d", math.floor(self.gamma + 0.5)); self.gamma_row:update(c)
      c.value = string.format("%+d", math.floor(self.brightness + 0.5)); self.brightness_row:update(c)
      c.value = string.format("%+d", math.floor(self.contrast + 0.5)); self.contrast_row:update(c)
      c.value = string.format("%+d", math.floor(self.saturation + 0.5)); self.saturation_row:update(c)
      c.value = string.format("%d°", math.floor(self.rotation + 0.5) % 360); self.rotation_row:update(c)
    end
    function node:measure(parent) return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent) end
    function node:draw(ass, bounds)
      draw_action_page(self, ass, bounds, {
        self.gamma_row, self.brightness_row, self.contrast_row,
        self.saturation_row, self.rotation_row
      }, 42, 58)
    end
    return node
  end

  local hdr_options = {
    {name = "tone-mapping", label = "Tone mapping",
      gpu_next_only = {spline = true, ["bt.2446a"] = true, ["st2094-40"] = true}},
    {name = "gamut-mapping-mode", label = "Gamut mapping",
      gpu_next_only = {perceptual = true, relative = true, saturation = true,
        absolute = true, darken = true, linear = true}},
    {name = "hdr-compute-peak", label = "Peak detection", gpu_next_only = {}}
  }
  local function hdr_choice_label(value)
    value = tostring(value or "")
    if value == "yes" then return "On" elseif value == "no" then return "Off" end
    if value:match("^bt%.") or value:match("^st%d") then return (value:gsub("^%a+", string.upper)) end
    return value:sub(1, 1):upper() .. value:sub(2)
  end

  local function HdrSettingsPopup(on_back)
    local node = {
      width = dp(370), height = dp(196), interactive = false,
      panel_alpha = "00", text_alpha = "00", secondary_alpha = "00",
      hover_alpha = "00", values = {}, rows = {},
      modifier = Modifier():clickable({name = "video-hdr-panel", enabled = false, on_click = function() end})
    }
    local originals = {}
    local function step(option, direction)
      local choices = mp.get_property_native("option-info/" .. option.name .. "/choices")
      if type(choices) ~= "table" then return end
      if mp.get_property("current-vo") ~= "gpu-next" then
        local sup = {}
        for _, ch in ipairs(choices) do if not option.gpu_next_only[ch] then sup[#sup + 1] = ch end end
        choices = sup
      end
      if #choices == 0 then return end
      local cur = mp.get_property(option.name)
      if originals[option.name] == nil then originals[option.name] = cur end
      mp.set_property(option.name, cycle_option(choices, cur, direction, function(v) return v end))
    end
    node.header = ChapterHeader(on_back, "HDR Tone Mapping", "arrow_back", {
      name = "video-hdr-reset", icon = "restart_alt", tooltip = "Reset HDR Settings",
      on_click = function() for k, v in pairs(originals) do mp.set_property(k, v) end; originals = {} end
    })
    for i, opt in ipairs(hdr_options) do
      node.rows[i] = SubtitleAdjustRow("video-hdr-" .. opt.name, opt.label,
        function() step(opt, -1) end, function() step(opt, 1) end)
    end
    function node:update(props)
      update_fields(self, props)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.header:update({alpha = self.text_alpha, hover_alpha = self.hover_alpha, interactive = self.interactive})
      for i, opt in ipairs(hdr_options) do
        self.rows[i]:update({interactive = self.interactive, text_alpha = self.text_alpha,
          secondary_alpha = self.secondary_alpha, hover_alpha = self.hover_alpha,
          value = hdr_choice_label(self.values[opt.name])})
      end
    end
    function node:measure(parent) return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent) end
    function node:draw(ass, bounds) draw_action_page(self, ass, bounds, self.rows, 42, 58) end
    return node
  end

  -- Equalizer
  local EQ_LABEL = "mosc-eq"
  local eq_bands = {
    {freq = 60, label = "60 Hz"}, {freq = 230, label = "230 Hz"},
    {freq = 910, label = "910 Hz"}, {freq = 3600, label = "3.6 kHz"},
    {freq = 14000, label = "14 kHz"}
  }
  local eq_presets = {
    {name = "Flat", gains = {0, 0, 0, 0, 0}},
    {name = "Bass boost", gains = {6, 3, 0, 0, 0}},
    {name = "Treble boost", gains = {0, 0, 0, 3, 6}},
    {name = "Vocal", gains = {-2, 0, 3, 3, 0}},
    {name = "Loudness", gains = {4, 1, -1, 1, 4}}
  }
  local function eq_gains_from(filters)
    local by_freq = {}
    for _, filter in ipairs(filters or {}) do
      if type(filter) == "table" and filter.label == EQ_LABEL then
        local graph = type(filter.params) == "table" and filter.params.graph or ""
        for freq, gain in tostring(graph):gmatch("entry%((%d+),(%-?%d+)%)") do
          by_freq[tonumber(freq)] = tonumber(gain)
        end
      end
    end
    local gains = {}
    for i, b in ipairs(eq_bands) do gains[i] = by_freq[b.freq] or 0 end
    return gains
  end
  local function eq_entries(gains)
    local e = {}
    for i, b in ipairs(eq_bands) do e[i] = string.format("entry(%d,%d)", b.freq, gains[i] or 0) end
    return table.concat(e, ";")
  end
  local function set_eq(gains)
    local filters, entries = {}, eq_entries(gains)
    for _, f in ipairs(mp.get_property_native("af") or {}) do
      if f.label ~= EQ_LABEL then filters[#filters + 1] = f end
    end
    if entries ~= eq_entries({}) then
      filters[#filters + 1] = {name = "lavfi", label = EQ_LABEL, params = {
        graph = "firequalizer=gain_entry='" .. entries .. "'"}}
    end
    mp.set_property_native("af", filters)
  end
  local function eq_preset_name(gains)
    for _, p in ipairs(eq_presets) do
      local same = true
      for i = 1, #eq_bands do if (gains[i] or 0) ~= p.gains[i] then same = false break end end
      if same then return p.name end
    end
    return "Custom"
  end

  local function EqualizerSlider(index, band, on_change, on_done)
    local node = {
      gain = 0, interactive = false, dragging = false, track_top = 0, track_bottom = 0,
      text_alpha = "00", secondary_alpha = "00", inactive_alpha = "00",
      modifier = Modifier():fillMaxWidth():fillMaxHeight()
    }
    local function gain_at_pointer()
      local half = (node.track_bottom - node.track_top) / 2
      if half <= 0 then return node.gain end
      return clamp(math.floor(((node.track_top + half) - pointer.y) / half * 12 + 0.5), -12, 12)
    end
    node.modifier:pointerArea({
      name = "equalizer-band-" .. band.freq, enabled = false,
      on_press = function() node.dragging = true; on_change(index, gain_at_pointer()) end,
      on_move = function() if node.dragging then on_change(index, gain_at_pointer()) end end,
      on_release = function() if not node.dragging then return end; node.dragging = false; on_done(index, gain_at_pointer()) end
    })
    function node:update(props) update_fields(self, props); self.modifier.pointer_enabled = self.interactive end
    function node:measure(parent) return apply_modifier_size(self.modifier, {w = 0, h = 0}, parent) end
    function node:draw(ass, bounds)
      local x = bounds.x + bounds.w / 2
      draw_text(ass, x, bounds.y + dp(11), self.gain == 0 and "0" or string.format("%+d", self.gain),
        16, pal.muted(), self.secondary_alpha, default_text_font, 5)
      draw_text(ass, x, bounds.y2 - dp(11), band.label,
        15, pal.muted(), self.secondary_alpha, default_text_font, 5)
      self.track_top, self.track_bottom = bounds.y + dp(30), bounds.y2 - dp(30)
      local half = (self.track_bottom - self.track_top) / 2
      local zero = self.track_top + half
      local y = zero - half * self.gain / 12
      local tw = dp(4)
      draw_rect(ass, x - tw / 2, self.track_top, x + tw / 2, self.track_bottom, pal.track(), self.inactive_alpha)
      draw_rect(ass, x - tw / 2, math.min(y, zero), x + tw / 2, math.max(y, zero), pal.accent(), self.text_alpha)
      draw_rect(ass, x - dp(7), zero - dp(1), x + dp(7), zero + dp(1), pal.muted(), self.secondary_alpha)
      local hh = self.dragging and dp(2) or dp(4)
      draw_rect(ass, x - dp(11), y - hh / 2, x + dp(11), y + hh / 2, pal.accent(), self.text_alpha)
    end
    return node
  end

  local function EqualizerPopup(on_back)
    local node = {
      width = dp(340), height = dp(350), interactive = false,
      panel_alpha = "00", text_alpha = "00", secondary_alpha = "00",
      hover_alpha = "00", gains = {}, sliders = {},
      modifier = Modifier():clickable({name = "equalizer-panel", enabled = false, on_click = function() end})
    }
    local live
    local function change(i, g)
      local gains = live or eq_gains_from(mp.get_property_native("af"))
      if live and gains[i] == g then return end
      gains[i], live = g, gains
      local present = false
      for _, f in ipairs(mp.get_property_native("af") or {}) do if f.label == EQ_LABEL then present = true end end
      if present then mp.commandv("af-command", EQ_LABEL, "gain_entry", eq_entries(gains))
      else set_eq(gains) end
      render()
    end
    local function done(i, g)
      local gains = live or eq_gains_from(mp.get_property_native("af"))
      gains[i], live = g, nil; set_eq(gains)
    end
    node.header = ChapterHeader(on_back, "Equalizer", "arrow_back", {
      name = "equalizer-reset", icon = "restart_alt", tooltip = "Reset Equalizer",
      on_click = function() set_eq({}) end
    })
    node.preset_row = SubtitleAdjustRow("equalizer-preset", "Preset",
      function() set_eq(cycle_option(eq_presets, eq_preset_name(eq_gains_from(mp.get_property_native("af"))),
        -1, function(p) return p.name end).gains) end,
      function() set_eq(cycle_option(eq_presets, eq_preset_name(eq_gains_from(mp.get_property_native("af"))),
        1, function(p) return p.name end).gains) end)
    for i, b in ipairs(eq_bands) do node.sliders[i] = EqualizerSlider(i, b, change, done) end
    function node:update(props)
      update_fields(self, props)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.header:update({alpha = self.text_alpha, hover_alpha = self.hover_alpha, interactive = self.interactive})
      local gains = live or self.gains
      self.preset_row:update({interactive = self.interactive, text_alpha = self.text_alpha,
        secondary_alpha = self.secondary_alpha, hover_alpha = self.hover_alpha, value = eq_preset_name(gains)})
      local op = 1 - (tonumber(self.text_alpha, 16) or 0) / 255
      for i, s in ipairs(self.sliders) do
        s:update({interactive = self.interactive, gain = gains[i] or 0,
          text_alpha = self.text_alpha, secondary_alpha = self.secondary_alpha,
          inactive_alpha = ass_alpha_for_opacity(op * 0.45)})
      end
    end
    function node:measure(parent) return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent) end
    function node:draw(ass, bounds)
      pal.panel(ass, bounds, dp(22), self.panel_alpha)
      draw_node(self.header, ass, Rect({x = bounds.x, y = bounds.y, w = bounds.w, h = dp(52)}))
      draw_node(self.preset_row, ass, Rect({x = bounds.x + dp(8), y = bounds.y + dp(56),
        w = bounds.w - dp(16), h = dp(42)}))
      local area = Rect({x = bounds.x + dp(14), y = bounds.y + dp(104),
        w = bounds.w - dp(28), h = bounds.h - dp(116)})
      local cw = area.w / #self.sliders
      for i, s in ipairs(self.sliders) do
        draw_node(s, ass, Rect({x = area.x + (i - 1) * cw, y = area.y, w = cw, h = area.h}))
      end
    end
    return node
  end

  local NORMALIZE_FILTER = "@mosc-normalize:dynaudnorm=f=75:g=25:p=0.55"

  local function AudioSettingsPopup(on_back)
    local node = {
      width = dp(350), height = dp(246), interactive = false,
      panel_alpha = "00", text_alpha = "00", secondary_alpha = "00",
      hover_alpha = "00", delay = 0, device = "", normalize = false, equalizer = "Off",
      modifier = Modifier():clickable({name = "audio-settings-panel", enabled = false, on_click = function() end})
    }
    local function shift_delay(step)
      mp.set_property_number("audio-delay", clamp(math.floor((node.delay + step) * 1000 + 0.5) / 1000, -10, 10))
    end
    node.header = ChapterHeader(on_back, "Audio Adjustments", "arrow_back", {
      name = "audio-settings-reset", icon = "restart_alt", tooltip = "Reset Audio Settings",
      on_click = function()
        mp.set_property_number("audio-delay", services.audio_defaults.delay)
        mp.set_property("audio-device", services.audio_defaults.device)
        set_eq({})
        if node.normalize then mp.commandv("af", "remove", "@mosc-normalize") end
      end
    })
    node.delay_row = SubtitleAdjustRow("audio-settings-delay", "Audio Delay",
      function() shift_delay(-0.05) end, function() shift_delay(0.05) end)
    node.device_row = SettingsActionRow("audio-settings-device", "speaker",
      function() set_settings_page("audio_devices") end, {chevron = true})
    node.equalizer_row = SettingsActionRow("audio-settings-equalizer", "equalizer",
      function() set_settings_page("audio_eq") end, {chevron = true})
    node.normalize_row = SettingsActionRow("audio-settings-normalize", "graphic_eq",
      function() mp.commandv("af", "toggle", NORMALIZE_FILTER) end)
    function node:update(props)
      update_fields(self, props)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.header:update({alpha = self.text_alpha, hover_alpha = self.hover_alpha, interactive = self.interactive})
      local c = {interactive = self.interactive, text_alpha = self.text_alpha,
        secondary_alpha = self.secondary_alpha, hover_alpha = self.hover_alpha}
      c.value = string.format("%+d ms", math.floor(self.delay * 1000 + 0.5)); self.delay_row:update(c)
      c.label, c.value, c.toggle = "Device", self.device, nil; self.device_row:update(c)
      c.label, c.value, c.toggle = "Equalizer", self.equalizer, nil; self.equalizer_row:update(c)
      c.label, c.value, c.toggle = "Normalize volume", "", self.normalize; self.normalize_row:update(c)
    end
    function node:measure(parent) return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent) end
    function node:draw(ass, bounds)
      draw_action_page(self, ass, bounds, {
        self.delay_row, self.device_row, self.equalizer_row, self.normalize_row
      }, 42, 58)
    end
    return node
  end

  -- ===== NEW ORGANIZED FLUENT SETTINGS SUBPAGES =====
  local function build_subpage(title, on_back, specs, width, row_h)
    local rh = row_h or 42
    local step = rh + 2
    local page = {
      width = dp(width or 370), interactive = false,
      panel_alpha = "00", text_alpha = "00", secondary_alpha = "00",
      hover_alpha = "00", selected_alpha = "00", rows = {},
      modifier = Modifier():clickable({
        name = "settings-sub-" .. title:lower():gsub("[^%w]+", "-"),
        enabled = false, on_click = function() end
      })
    }
    page.header = ChapterHeader(on_back, title, "arrow_back")
    for i, spec in ipairs(specs) do
      page.rows[i] = SettingsActionRow(spec.name, spec.icon, spec.on_click, {
        label = spec.label, chevron = spec.chevron, height = spec.height or rh
      })
    end
    page.height = dp(64) + #specs * dp(step)
    function page:update(props, values)
      update_fields(self, props)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.header:update({alpha = self.text_alpha, hover_alpha = self.hover_alpha,
        interactive = self.interactive})
      for i, spec in ipairs(specs) do
        local row_props = {
          interactive = self.interactive, text_alpha = self.text_alpha,
          secondary_alpha = self.secondary_alpha, hover_alpha = self.hover_alpha,
          selected_alpha = self.selected_alpha,
          label = spec.label, value = "", subtitle = nil,
          toggle = nil, swatch = nil, loading = false
        }
        if values and values[i] then update_fields(row_props, values[i]) end
        self.rows[i]:update(row_props)
      end
    end
    function page:measure(parent)
      return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent)
    end
    function page:draw(ass, bounds)
      draw_action_page(self, ass, bounds, self.rows, rh, 58)
    end
    return page
  end

  local function format_ytdlp_status()
    local updater = services.ytdlp_updater
    if not updater or not updater.status then return "Unavailable", false end
    local s = updater:status()
    local ver = s.installed_version and ("v" .. s.installed_version) or ""
    if s.busy then
      if s.status == "downloading" then return "Downloading…", true end
      if s.status == "verifying" then return "Verifying SHA-256…", true end
      if s.status == "updating" then return "Installing…", true end
      return "Checking…", true
    end
    if s.status == "pending_restart" then return "Restart to apply", false end
    if s.status == "error" then return "Error (tap to retry)", false end
    if s.status == "up_to_date" then return (ver ~= "" and ver or "Up to date"), false end
    return (ver ~= "" and ver or "Check updates"), false
  end

  local function accent_label(hex)
    local norm = tostring(hex or ""):upper()
    if norm == "SYSTEM" then return "System" end
    for _, preset in ipairs(ACCENT_PRESETS) do
      if preset.id:upper() == norm then return preset.label end
    end
    return norm ~= "" and norm or "Fluent Blue"
  end

  local function gpu_label()
    local a = tostring(opts.gpu_adapter or "auto")
    if a == "" or a:lower() == "auto" then return "Auto (Discrete)" end
    return a
  end

  local function format_component_state(entry)
    if not entry then return "Unavailable", false end
    local st = tostring(entry.state or "idle")
    local ver = entry.current_version and ("v" .. tostring(entry.current_version)) or ""
    if st == "checking" then return "Checking…", true end
    if st == "downloading" then return "Downloading…", true end
    if st == "verifying" then return "Verifying…", true end
    if st == "updating" or st == "installing" then return "Installing…", true end
    if st == "pending_restart" then return "Restart to apply", false end
    if st == "manual_download" then return "Manual update", false end
    if st == "update_available" or entry.has_update then
      return "Update: " .. tostring(entry.latest_version or "new"), false
    end
    if st == "error" then return "Error (tap to retry)", false end
    if st == "up_to_date" then return ver ~= "" and ver or "Up to date", false end
    return ver ~= "" and ver or "Idle", false
  end

  local function format_components_summary()
    local cu = services.component_updater
    if not cu or not cu.list then return format_ytdlp_status() end
    local items = cu:list() or {}
    local updates, busy = 0, false
    for _, entry in ipairs(items) do
      if entry.has_update or entry.state == "update_available" then updates = updates + 1 end
      if entry.state == "checking" or entry.state == "downloading" or
        entry.state == "verifying" or entry.state == "updating" then
        busy = true
      end
    end
    if busy then return "Updating…", true end
    if updates > 0 then return tostring(updates) .. " update(s)", false end
    return "Up to date", false
  end

  local function SettingsPopup(on_close)
    local node = {
      width = dp(370), height = dp(426), interactive = false,
      modifier = Modifier():clickable({
        name = "settings-dialog-panel", enabled = false, on_click = function() end
      })
    }
    node.header = ChapterHeader(on_close, "Settings")

    -- Clean Fluent Settings Hub root rows (7 organized categories)
    local root_specs = {
      {key = "video_settings", name = "settings-cat-video", icon = "movie", label = "Video & Playback"},
      {key = "audio_hub", name = "settings-cat-audio", icon = "volume_up", label = "Audio"},
      {key = "subtitles", name = "settings-cat-subs", icon = "subtitles", label = "Subtitles"},
      {key = "appearance_settings", name = "settings-cat-appearance", icon = "palette", label = "Appearance"},
      {key = "controls_settings", name = "settings-cat-controls", icon = "keyboard", label = "Controls & Keys"},
      {key = "streaming_settings", name = "settings-cat-streaming", icon = "cloud_download", label = "Streaming & Updates"},
      {key = "speed", name = "settings-cat-speed", icon = "speed", label = "Playback Speed"}
    }
    node.root_rows = {}
    for i, spec in ipairs(root_specs) do
      local target = spec.key
      node.root_rows[i] = SettingsActionRow(spec.name, spec.icon,
        function() set_settings_page(target) end,
        {label = spec.label, chevron = true, height = 50})
    end

    -- Organized Hub Subpages
    local pages = {}
    pages.video_settings = build_subpage("Video & Playback",
      function() set_settings_page("root") end, {
        {name = "vs-hwdec", icon = "memory", label = "Playback Mode",
          on_click = function()
            local next_hw = not opts.force_hwdec
            if ui.set_hwdec_mode then ui.set_hwdec_mode(next_hw)
            else pal.set_opt("force_hwdec", next_hw) end
          end},
        {name = "vs-gpu", icon = "developer_board", label = "GPU Adapter", chevron = true,
          on_click = function() set_settings_page("gpu_adapters") end},
        {name = "vs-keep-open", icon = "pause_circle", label = "Keep Open at End",
          on_click = function() pal.set_opt("keep_open_at_end", not opts.keep_open_at_end) end},
        {name = "vs-tracks", icon = "videocam", label = "Video Tracks", chevron = true,
          on_click = function() set_settings_page("video") end},
        {name = "vs-crop", icon = "crop", label = "Crop & Aspect", chevron = true,
          on_click = function() set_settings_page("video_crop") end},
        {name = "vs-color", icon = "tune", label = "Color & Rotate", chevron = true,
          on_click = function() set_settings_page("video_color") end},
        {name = "vs-shaders", icon = "texture", label = "Shaders", chevron = true,
          on_click = function() set_settings_page("video_shaders") end},
        {name = "vs-hdr", icon = "hdr_on", label = "HDR Tone Mapping", chevron = true,
          on_click = function() set_settings_page("video_hdr") end}
      }, 370)

    pages.audio_hub = build_subpage("Audio",
      function() set_settings_page("root") end, {
        {name = "ah-tracks", icon = "record_voice_over", label = "Audio Tracks", chevron = true,
          on_click = function() set_settings_page("audio") end},
        {name = "ah-device", icon = "speaker", label = "Output Device", chevron = true,
          on_click = function() set_settings_page("audio_devices") end},
        {name = "ah-adjust", icon = "tune", label = "Delay & Normalize", chevron = true,
          on_click = function() set_settings_page("audio_settings") end},
        {name = "ah-eq", icon = "equalizer", label = "Equalizer", chevron = true,
          on_click = function() set_settings_page("audio_eq") end},
        {name = "ah-maxvol", icon = "volume_up", label = "Max Volume Limit",
          on_click = function()
            local next_v = cycle_option(MAX_VOL_STEPS, opts.max_volume_percentage, 1,
              function(v) return v end)
            pal.set_opt("max_volume_percentage", next_v)
          end}
      }, 350)

    pages.appearance_settings = build_subpage("Appearance",
      function() set_settings_page("root") end, {
        {name = "ap-theme", icon = "contrast", label = "Theme",
          on_click = function()
            if ui.toggle_theme then ui.toggle_theme()
            else pal.set_opt("theme", pal.is_light() and "dark" or "light") end
          end},
        {name = "ap-accent", icon = "palette", label = "Accent Color", chevron = true,
          on_click = function() set_settings_page("appearance_accent") end},
        {name = "ap-dpi", icon = "aspect_ratio", label = "UI Scale / DPI",
          on_click = function()
            local cur = tostring(opts.dpi_scale or "auto")
            pal.set_opt("dpi_scale", cycle_option(DPI_STEPS, cur, 1, function(v) return v end))
          end},
        {name = "ap-mini", icon = "linear_scale", label = "Mini Seekbar",
          on_click = function() pal.set_opt("show_mini_seekbar", not opts.show_mini_seekbar) end},
        {name = "ap-tooltip", icon = "chat_bubble", label = "Tooltips",
          on_click = function() pal.set_opt("tooltip", not opts.tooltip) end},
        {name = "ap-buttons", icon = "widgets", label = "Toolbar Buttons", chevron = true,
          on_click = function() set_settings_page("appearance_buttons") end}
      }, 360)

    pages.appearance_buttons = build_subpage("Toolbar Buttons",
      function() set_settings_page("appearance_settings") end, {
        {name = "ab-theme", icon = "dark_mode", label = "Theme Toggle",
          on_click = function() pal.set_opt("theme_toggle_button", opts.theme_toggle_button == false) end},
        {name = "ab-download", icon = "download", label = "Download Stream",
          on_click = function() pal.set_opt("download_button", opts.download_button == false) end},
        {name = "ab-shot", icon = "screenshot", label = "Screenshot",
          on_click = function() pal.set_opt("screenshot_button", not opts.screenshot_button) end},
        {name = "ab-pip", icon = "picture_in_picture_alt", label = "Picture-in-Picture",
          on_click = function() pal.set_opt("pip_button", not opts.pip_button) end},
        {name = "ab-ontop", icon = "push_pin", label = "Pin on Top",
          on_click = function() pal.set_opt("ontop_button", not opts.ontop_button) end},
        {name = "ab-info", icon = "info", label = "Media Info",
          on_click = function() pal.set_opt("info_button", not opts.info_button) end}
      }, 340)

    local accent_specs = {}
    for i, preset in ipairs(ACCENT_PRESETS) do
      local target_id = preset.id
      accent_specs[i] = {
        name = "ap-accent-" .. i, icon = "circle", label = preset.label,
        on_click = function() pal.set_opt("accent_color", target_id) end
      }
    end
    pages.appearance_accent = build_subpage("Accent Color",
      function() set_settings_page("appearance_settings") end, accent_specs, 340)

    pages.controls_settings = build_subpage("Controls & Keys",
      function() set_settings_page("root") end, {
        {name = "cs-keys", icon = "keyboard", label = "Open Keybindings", chevron = true,
          on_click = function()
            set_settings_dialog_open(false)
            if ui.open_keybindings then ui.open_keybindings()
            elseif services.context_actions then services.context_actions:open_keybindings() end
          end},
        {name = "cs-show-move", icon = "mouse", label = "Show on Mouse Move",
          on_click = function() pal.set_opt("show_on_mouse_move", not opts.show_on_mouse_move) end},
        {name = "cs-keep-hover", icon = "pan_tool", label = "Keep Controls on Hover",
          on_click = function() pal.set_opt("keep_controls_on_hover", not opts.keep_controls_on_hover) end},
        {name = "cs-timeout", icon = "timer", label = "Mouse Timeout",
          on_click = function()
            local cur = tonumber(opts.mouse_timeout) or 2
            pal.set_opt("mouse_timeout", cycle_option(TIMEOUT_STEPS, cur, 1, function(v) return v end))
          end},
        {name = "cs-seek", icon = "fast_forward", label = "Seek Step",
          on_click = function()
            local cur = tonumber(opts.seek_step_seconds) or 5
            pal.set_opt("seek_step_seconds", cycle_option(SEEK_STEPS, cur, 1, function(v) return v end))
          end},
        {name = "cs-temp-speed", icon = "bolt_boost", label = "Temporary Speed",
          on_click = function()
            local cur = tonumber(opts.temporary_speed) or 2
            pal.set_opt("temporary_speed", cycle_option(TEMP_SPEED_STEPS, cur, 1, function(v) return v end))
          end},
        {name = "cs-edge", icon = "swap_horiz", label = "Edge Seek Zone",
          on_click = function()
            local cur = tonumber(opts.seeking_zone_percentage) or 15
            pal.set_opt("seeking_zone_percentage", cycle_option(EDGE_ZONE_STEPS, cur, 1, function(v) return v end))
          end}
      }, 370)

    pages.streaming_settings = build_subpage("Streaming & Updates",
      function() set_settings_page("root") end, {
        {name = "st-quality", icon = "high_quality", label = "YouTube Quality", chevron = true,
          on_click = function() set_settings_page("streaming_quality") end},
        {name = "st-open-link", icon = "link", label = "Open Stream Link", chevron = true,
          on_click = function()
            set_settings_dialog_open(false)
            if ui.open_link_dialog then ui.open_link_dialog("open")
            elseif player.open_media_link then player.open_media_link() end
          end},
        {name = "st-download", icon = "download", label = "Download Current Stream",
          on_click = function()
            if ui.download_current then
              set_settings_dialog_open(false)
              ui.download_current()
            else
              services.toast:error("Downloader unavailable", {duration = 2})
            end
          end},
        {name = "st-downloads-dir", icon = "folder", label = "Open Downloads Folder", chevron = true,
          on_click = function()
            if services.download_service and services.download_service.open_folder then
              services.download_service:open_folder()
            else
              services.toast:error("Downloads folder unavailable", {duration = 2})
            end
          end},
        {name = "st-sb", icon = "skip_next", label = "SponsorBlock",
          on_click = function() pal.set_opt("sponsorblock_should_use", not opts.sponsorblock_should_use) end},
        {name = "st-components", icon = "system_update_alt", label = "Component Updates", chevron = true,
          on_click = function() set_settings_page("component_updates") end},
        {name = "st-dir-pl", icon = "playlist_play", label = "Directory Playlist",
          on_click = function() pal.set_opt("directory_playlist", not opts.directory_playlist) end},
        {name = "st-config", icon = "folder_open", label = "Open Config Folder", chevron = true,
          on_click = function()
            local dir = mp.command_native({"expand-path", "~~home"})
            if dir and dir ~= "" then
              filesystem:open(dir, nil, function(ok)
                if not ok then services.toast:error("Could not open config folder", {duration = 2}) end
              end)
            end
          end},
        {name = "st-app-upd", icon = "system_update", label = "Check FluentMPV Updates",
          on_click = function()
            if services.updater then
              services.updater:check()
              services.toast:info("Checking for FluentMPV updates…", {duration = 2.5})
            end
          end}
      }, 390, 40)

    local selected_component_id = "yt-dlp"
    local function open_component(id)
      selected_component_id = id
      set_settings_page("component_detail")
    end
    pages.component_updates = build_subpage("Component Updates",
      function() set_settings_page("streaming_settings") end, {
        {name = "cu-auto", icon = "autorenew", label = "Auto-Update Components",
          on_click = function()
            local next_val = opts.auto_update_components == false
            pal.set_opt("auto_update_components", next_val)
            pal.set_opt("auto_update_ytdlp", next_val)
          end},
        {name = "cu-check", icon = "refresh", label = "Check All Now",
          on_click = function()
            if services.component_updater then
              services.component_updater:check_all(true)
            elseif services.ytdlp_updater then
              services.ytdlp_updater:check_and_update(true)
            end
          end},
        {name = "cu-update-all", icon = "download", label = "Update All Available",
          on_click = function()
            if services.component_updater then
              services.component_updater:update_all()
            end
          end},
        {name = "cu-ytdlp", icon = "smart_display", label = "yt-dlp", chevron = true,
          on_click = function() open_component("yt-dlp") end},
        {name = "cu-ffmpeg", icon = "movie", label = "FFmpeg", chevron = true,
          on_click = function() open_component("ffmpeg") end},
        {name = "cu-thumbfast", icon = "image", label = "thumbfast", chevron = true,
          on_click = function() open_component("thumbfast") end},
        {name = "cu-mpv", icon = "play_circle", label = "mpv Core", chevron = true,
          on_click = function() open_component("mpv") end}
      }, 390, 42)

    pages.component_detail = build_subpage("Component Details",
      function() set_settings_page("component_updates") end, {
        {name = "cd-status", icon = "info", label = "Component",
          on_click = function() end},
        {name = "cd-update", icon = "download", label = "Update Now",
          on_click = function()
            if services.component_updater then
              services.component_updater:update(selected_component_id)
            elseif selected_component_id == "yt-dlp" and services.ytdlp_updater then
              services.ytdlp_updater:check_and_update(true)
            end
          end},
        {name = "cd-rollback", icon = "restore", label = "Rollback to Previous",
          on_click = function()
            if services.component_updater then
              if services.component_updater:can_rollback(selected_component_id) then
                services.component_updater:rollback(selected_component_id)
              else
                services.toast:info("No backup available to roll back", {duration = 2.5})
              end
            end
          end}
      }, 380, 46)

    -- Track / picker popups
    node.video = TrackPopup(function() set_settings_page("video_settings") end, {
      name = "settings-video", title = "Video Tracks", action_icon = "arrow_back",
      right_action = {
        name = "settings-video-options", icon = "tune", tooltip = "Video & Playback",
        on_click = function() set_settings_page("video_settings") end
      },
      state = settings_state,
      on_select = function(item)
        if item.id == 0 then mp.set_property("vid", "no")
        elseif item.image then open_image_track(item); return false
        elseif item.stream_quality then
          set_settings_dialog_open(false)
          player.select_stream_quality(item)
          return false
        else mp.set_property_number("vid", tonumber(item.id)) end
      end
    })
    node.gpu_adapters = TrackPopup(function() set_settings_page("video_settings") end, {
      name = "settings-gpu-adapters", title = "GPU Adapter", action_icon = "arrow_back",
      state = settings_state,
      on_select = function(item)
        if ui.set_gpu_adapter then ui.set_gpu_adapter(item.id)
        else pal.set_opt("gpu_adapter", item.id) end
      end
    })
    node.streaming_quality = TrackPopup(function() set_settings_page("streaming_settings") end, {
      name = "settings-streaming-quality", title = "YouTube Quality", action_icon = "arrow_back",
      state = settings_state,
      on_select = function(item) pal.set_opt("youtube_quality", item.id) end
    })
    node.audio = TrackPopup(function() set_settings_page("audio_hub") end, {
      name = "settings-audio", title = "Audio Tracks", action_icon = "arrow_back",
      right_action = {
        name = "settings-audio-options", icon = "tune", tooltip = "Audio Adjustments",
        on_click = function() set_settings_page("audio_settings") end
      },
      state = settings_state,
      on_select = function(item)
        if item.id == 0 then mp.set_property("aid", "no")
        else mp.set_property_number("aid", tonumber(item.id)) end
      end
    })
    node.subtitles = TrackPopup(function() set_settings_page("root") end, {
      name = "settings-subtitles", title = "Subtitles", action_icon = "arrow_back",
      footer = {label = "Add", icon = "add", on_click = player.open_subtitle_file_picker},
      secondary_footer = {label = "Link", icon = "link", on_click = player.open_subtitle_link_picker},
      right_action = {
        {name = "settings-secondary-subtitles", icon = "filter_2",
          tooltip = "Secondary Subtitles",
          on_click = function() set_settings_page("secondary_subtitles") end},
        {name = "settings-subtitles-style", icon = "subtitles_gear",
          tooltip = "Subtitle Style",
          on_click = function() set_settings_page("subtitle_style") end}
      },
      state = settings_state,
      on_select = function(item)
        if item.auto_page then set_settings_page("auto_captions"); return false
        elseif item.id == 0 then mp.set_property("sid", "no")
        else mp.set_property_number("sid", tonumber(item.id)); mp.set_property_native("sub-visibility", true) end
      end
    })
    node.secondary_subtitles = TrackPopup(function() set_settings_page("subtitles") end, {
      name = "settings-secondary-subtitles", title = "Secondary Subtitle",
      action_icon = "arrow_back", state = settings_state,
      footer = {label = "Add", icon = "add", on_click = player.open_secondary_subtitle_file_picker},
      secondary_footer = {label = "Link", icon = "link", on_click = player.open_secondary_subtitle_link_picker},
      on_select = function(item)
        if item.id == 0 then mp.set_property("secondary-sid", "no")
        else mp.set_property_number("secondary-sid", tonumber(item.id)); mp.set_property_native("secondary-sub-visibility", true) end
      end
    })
    node.auto_captions = TrackPopup(function() set_settings_page("subtitles") end, {
      name = "settings-auto-captions", title = "Auto Captions",
      action_icon = "arrow_back", state = settings_state,
      on_select = function(item) player.attach_ytdl_caption(item); return false end
    })
    node.speed = SpeedPopup(function() set_settings_page("root") end)
    node.subtitle_style = SubtitleStylePopup(function() set_settings_page("subtitles") end)
    node.video_hdr = HdrSettingsPopup(function() set_settings_page("video_settings") end)
    node.video_color = VideoColorPopup(function() set_settings_page("video_settings") end)
    node.audio_settings = AudioSettingsPopup(function() set_settings_page("audio_hub") end)
    node.audio_eq = EqualizerPopup(function() set_settings_page("audio_settings") end)
    node.audio_devices = TrackPopup(function() set_settings_page("audio_hub") end, {
      name = "settings-audio-devices", title = "Output Device",
      action_icon = "arrow_back", state = settings_state,
      on_select = function(item) mp.set_property("audio-device", item.id) end
    })
    node.video_crop = VideoCropPopup(function() set_settings_page("video_settings") end)
    node.video_aspect = VideoAspectPopup(function() set_settings_page("video_crop") end)
    node.video_shaders = TrackPopup(function() set_settings_page("video_settings") end, {
      name = "settings-video-shaders", title = "Shaders", action_icon = "arrow_back",
      state = settings_state,
      footer = {label = "Add", icon = "add", on_click = player.open_shader_file_picker},
      secondary_footer = {label = "Link", icon = "link", on_click = player.open_shader_link_picker},
      right_action = {
        name = "settings-video-shaders-clear", icon = "delete_sweep",
        tooltip = "Clear Shaders", on_click = player.clear_shaders
      },
      is_selected = function() return false end,
      on_action = function(item) player.remove_shader(item.id) end,
      on_select = function() return false end
    })
    node.pages = pages

    function node:update(props)
      update_fields(self, props)
      self.video_crop_selected = (self.video_keepaspect == false) and "stretch" or
        (((tonumber(self.video_panscan) or 0) > 0.99 and tostring(self.video_crop_value or "") == "") and "fit" or
          crop_preset_value(self.video_crop_value))
      self.video_aspect_selected = aspect_preset_value(self.video_aspect_override)
      self.modifier.fixed_width, self.modifier.fixed_height = self.width, self.height
      self.modifier.pointer_enabled = self.interactive
      self.header:update({
        alpha = self.text_alpha,
        title_alpha = ass_alpha_for_opacity((self.opacity or 0) * 0.92),
        hover_alpha = self.hover_alpha, interactive = self.interactive
      })

      local ytdlp_text, ytdlp_busy = format_ytdlp_status()
      local root_subtitles = {
        (opts.force_hwdec and "Hardware GPU" or "Default CPU") .. " · " ..
          (opts.keep_open_at_end and "Keep open" or "Close at end"),
        selected_track_label(self.audio_items, self.audio_id, "Default") .. " · EQ",
        selected_track_label(self.subtitle_items, self.subtitle_id, "Off"),
        (pal.is_light() and "Light" or "Dark") .. " · " .. accent_label(opts.accent_color),
        "Keybindings · " .. (opts.show_on_mouse_move and "Show on move" or "Hover only"),
        (opts.youtube_quality == "auto" and "Auto" or (tostring(opts.youtube_quality) .. "p")) ..
          " · yt-dlp " .. ytdlp_text,
        string.format("%gx playback speed", self.speed_value)
      }
      for i, row in ipairs(self.root_rows) do
        row:update({
          interactive = self.interactive, text_alpha = self.text_alpha,
          secondary_alpha = self.secondary_alpha, hover_alpha = self.hover_alpha,
          selected_alpha = self.selected_alpha,
          label = root_specs[i].label, subtitle = root_subtitles[i], value = ""
        })
      end

      local page_props = {
        interactive = self.interactive, panel_alpha = self.panel_alpha,
        text_alpha = self.text_alpha, secondary_alpha = self.secondary_alpha,
        hover_alpha = self.hover_alpha, selected_alpha = self.selected_alpha,
        scrollbar_opacity = self.scrollbar_opacity,
        width = self.width, height = self.height, layout_height = self.layout_height
      }
      local p = settings_state.page
      if p == "video_settings" then
        pages.video_settings:update(page_props, {
          {value = opts.force_hwdec and "Hardware GPU" or "Default CPU", toggle = opts.force_hwdec == true},
          {value = gpu_label()},
          {toggle = opts.keep_open_at_end == true},
          {value = tostring(self.video_track_count or #self.video_items) .. " tracks"},
          {value = self.video_aspect_selected ~= "no" and aspect_label(self.video_aspect_override) or
            crop_label(self.video_crop_value, self.video_keepaspect, self.video_panscan)},
          {value = "Adjust"},
          {value = tostring(#self.shader_items)},
          {value = self.video_is_hdr and hdr_choice_label(self.video_hdr_values["tone-mapping"]) or "SDR"}
        })
      elseif p == "gpu_adapters" then
        local list = {{id = "auto", label = "Auto (Discrete GPU)"}}
        local detected = ui.gpu_adapters and ui.gpu_adapters() or {}
        for _, name in ipairs(detected) do
          list[#list + 1] = {id = name, label = name}
        end
        page_props.items = list
        page_props.active_id = opts.gpu_adapter or "auto"
        self.gpu_adapters:update(page_props)
      elseif p == "streaming_quality" then
        page_props.items = QUALITY_PRESETS
        page_props.active_id = tostring(opts.youtube_quality or "auto")
        self.streaming_quality:update(page_props)
      elseif p == "audio_hub" then
        local gains = eq_gains_from(self.audio_filters)
        local eq_name = eq_preset_name(gains)
        local dev = self.audio_device or "auto"
        for _, d in ipairs(self.audio_device_items or {}) do if d.id == dev then dev = d.label break end end
        local mv = tonumber(opts.max_volume_percentage) or 0
        pages.audio_hub:update(page_props, {
          {value = selected_track_label(self.audio_items, self.audio_id, "None")},
          {value = dev},
          {value = string.format("%+d ms", math.floor((self.audio_delay or 0) * 1000 + 0.5))},
          {value = eq_name == "Flat" and "Off" or eq_name},
          {value = mv > 0 and (tostring(mv) .. "%") or "mpv default"}
        })
      elseif p == "appearance_settings" then
        pages.appearance_settings:update(page_props, {
          {value = pal.is_light() and "Light" or "Dark"},
          {value = accent_label(opts.accent_color), swatch = pal.accent()},
          {value = tostring(opts.dpi_scale or "auto")},
          {toggle = opts.show_mini_seekbar == true},
          {toggle = opts.tooltip ~= false},
          {value = "Configure"}
        })
      elseif p == "appearance_accent" then
        local cur = tostring(opts.accent_color or ""):upper()
        local vals = {}
        for i, preset in ipairs(ACCENT_PRESETS) do
          local is_sel = preset.id:upper() == cur
          vals[i] = {
            swatch = preset.swatch or pal.accent(),
            value = is_sel and "Active" or ""
          }
        end
        pages.appearance_accent:update(page_props, vals)
      elseif p == "appearance_buttons" then
        pages.appearance_buttons:update(page_props, {
          {toggle = opts.theme_toggle_button ~= false},
          {toggle = opts.download_button ~= false},
          {toggle = opts.screenshot_button ~= false},
          {toggle = opts.pip_button ~= false},
          {toggle = opts.ontop_button == true},
          {toggle = opts.info_button == true}
        })
      elseif p == "controls_settings" then
        local mt = tonumber(opts.mouse_timeout) or 2
        pages.controls_settings:update(page_props, {
          {value = "Open"},
          {toggle = opts.show_on_mouse_move == true},
          {toggle = opts.keep_controls_on_hover == true},
          {value = mt <= 0 and "Never" or (tostring(mt) .. "s")},
          {value = tostring(opts.seek_step_seconds or 5) .. "s"},
          {value = tostring(opts.temporary_speed or 2) .. "x"},
          {value = tostring(opts.seeking_zone_percentage or 15) .. "%"}
        })
      elseif p == "streaming_settings" then
        local q = tostring(opts.youtube_quality or "auto")
        local can_dl = ui.can_download and ui.can_download()
        local cu_text, cu_busy = format_components_summary()
        pages.streaming_settings:update(page_props, {
          {value = q == "auto" and "Auto" or (q .. "p")},
          {value = "Paste"},
          {value = can_dl and "MP4" or "No stream"},
          {value = "Open"},
          {toggle = opts.sponsorblock_should_use ~= false},
          {value = cu_text, loading = cu_busy},
          {toggle = opts.directory_playlist ~= false},
          {value = "Open"},
          {value = "v1.0.0"}
        })
      elseif p == "component_updates" then
        local cu = services.component_updater
        local function comp_row(id)
          if not cu or not cu.get then
            if id == "yt-dlp" then
              local t, b = format_ytdlp_status()
              return {value = t, loading = b}
            end
            return {value = "Unavailable"}
          end
          local entry = cu:get(id)
          local t, b = format_component_state(entry)
          return {value = t, loading = b}
        end
        pages.component_updates:update(page_props, {
          {toggle = opts.auto_update_components ~= false},
          {value = "Check"},
          {value = "Run"},
          comp_row("yt-dlp"),
          comp_row("ffmpeg"),
          comp_row("thumbfast"),
          comp_row("mpv")
        })
      elseif p == "component_detail" then
        local cu = services.component_updater
        local entry = cu and cu.get and cu:get(selected_component_id) or nil
        local st_text, st_busy = format_component_state(entry)
        local rb_ok = cu and cu.can_rollback and cu:can_rollback(selected_component_id) or false
        local title_label = entry and entry.name or selected_component_id
        local prev = entry and entry.previous_version and ("v" .. tostring(entry.previous_version)) or "backup"
        pages.component_detail:update(page_props, {
          {label = title_label, subtitle = entry and entry.last_error or st_text, value = st_text},
          {label = entry and entry.has_update and "Install Update" or "Check & Update",
            value = entry and entry.latest_version and ("v" .. tostring(entry.latest_version)) or "",
            loading = st_busy},
          {label = "Rollback to Previous", value = rb_ok and prev or "No backup"}
        })
      elseif p == "video" then
        page_props.items, page_props.active_id = self.video_items, self.video_id
        self.video:update(page_props)
      elseif p == "audio" then
        page_props.items, page_props.active_id = self.audio_items, self.audio_id
        self.audio:update(page_props)
      elseif p == "subtitles" then
        page_props.items, page_props.active_id = self.subtitle_items, self.subtitle_id
        self.subtitles:update(page_props)
      elseif p == "secondary_subtitles" then
        page_props.items, page_props.active_id = self.subtitle_items, self.secondary_subtitle_id
        self.secondary_subtitles:update(page_props)
      elseif p == "auto_captions" then
        page_props.items, page_props.active_id = {}, nil
        for _, item in ipairs(self.auto_caption_items or {}) do
          local row_item = {}
          for k, v in pairs(item) do row_item[k] = v end
          row_item.loading = item.id == ytdl_state.caption_loading_id
          page_props.items[#page_props.items + 1] = row_item
        end
        self.auto_captions:update(page_props)
      elseif p == "speed" then
        page_props.speed = self.speed_value; self.speed:update(page_props)
      elseif p == "subtitle_style" then
        page_props.delay_value = self.subtitle_delay
        page_props.font_size = self.subtitle_font_size
        page_props.border_size = self.subtitle_border_size
        page_props.color = self.subtitle_color
        page_props.font = self.subtitle_font
        self.subtitle_style:update(page_props)
      elseif p == "video_color" then
        page_props.gamma = self.video_gamma
        page_props.brightness = self.video_brightness
        page_props.contrast = self.video_contrast
        page_props.saturation = self.video_saturation
        page_props.rotation = self.video_rotation
        self.video_color:update(page_props)
      elseif p == "video_crop" then
        page_props.selected = self.video_crop_selected; self.video_crop:update(page_props)
      elseif p == "video_aspect" then
        page_props.selected = self.video_aspect_selected; self.video_aspect:update(page_props)
      elseif p == "video_shaders" then
        page_props.items = self.shader_items; self.video_shaders:update(page_props)
      elseif p == "video_hdr" then
        page_props.values = self.video_hdr_values; self.video_hdr:update(page_props)
      elseif p == "audio_settings" then
        page_props.delay, page_props.device = self.audio_delay, self.audio_device
        page_props.normalize = false
        for _, f in ipairs(self.audio_filters or {}) do
          if f.label == "mosc-normalize" and f.enabled ~= false then page_props.normalize = true end
        end
        local name = eq_preset_name(eq_gains_from(self.audio_filters))
        page_props.equalizer = name == "Flat" and "Off" or name
        for _, item in ipairs(self.audio_device_items or {}) do
          if item.id == self.audio_device then page_props.device = item.label end
        end
        self.audio_settings:update(page_props)
      elseif p == "audio_devices" then
        page_props.items = self.audio_device_items or {}
        page_props.active_id = self.audio_device
        self.audio_devices:update(page_props)
      elseif p == "audio_eq" then
        page_props.gains = eq_gains_from(self.audio_filters); self.audio_eq:update(page_props)
      end
    end

    function node:measure(parent)
      return apply_modifier_size(self.modifier, {w = self.width, h = self.height}, parent)
    end

    function node:draw(ass, bounds)
      local p = settings_state.page
      local page = pages[p] or self[p]
      if p ~= "root" and page then
        push_clip(bounds)
        page:draw(ass, bounds)
        pop_clip()
        return
      end
      pal.panel(ass, bounds, dp(22), self.panel_alpha)
      push_clip(bounds)
      draw_node(self.header, ass, Rect({x = bounds.x, y = bounds.y, w = bounds.w, h = dp(52)}))
      local y = bounds.y + dp(60)
      for _, row in ipairs(self.root_rows) do
        draw_node(row, ass, Rect({x = bounds.x + dp(8), y = y,
          w = bounds.w - dp(16), h = dp(50)}))
        y = y + dp(52)
      end
      pop_clip()
    end
    return node
  end

  local function close_or_reverse_from_anchor(dialog_state, anchor_name, set_open)
    if not dialog_state.open then
      local anchor = input.hitboxes[anchor_name]
      if anchor and mouse_in(anchor) then set_open(true); return end
    end
    set_open(false)
  end

  local function ChapterDialogHost()
    local close = function() close_or_reverse_from_anchor(chapter_state, "chapter-display", navigation.set_chapter_open) end
    return PopupHost({
      name = "chapter-dialog", state = chapter_state,
      anchor_name = "chapter-display", anchor_start = true, on_close = close,
      opacity_animation = chapter_state.fade, morph = true,
      popup = ChapterPopup(close),
      update_popup = function(popup, snapshot, opacity, interactive, progress, anchor)
        local content_opacity = opacity * morph_content_opacity(opacity)
        local props = popup_visual_props(content_opacity, interactive)
        props.opacity = content_opacity
        props.panel_alpha = ass_alpha_for_opacity(morph_shell_opacity(chapter_state.open, opacity))
        props.scrollbar_opacity = progress >= 0.9 and content_opacity or 0
        local target_width = math.max(dp(160), math.min(dp(320), viewport.w - dp(24)))
        local content_h = dp(68) + #snapshot.chapters * dp(48)
        if #snapshot.chapters > 0 then content_h = content_h - dp(4) end
        local max_h = math.max(dp(116), math.min(dp(480), viewport.h - dp(24)))
        max_h = dp(64) + math.max(1, math.floor((max_h - dp(64)) / dp(48))) * dp(48)
        local target_height = clamp(content_h, dp(116), max_h)
        props.width = morph_size(anchor and anchor.w, target_width, progress, dp(42))
        props.height = morph_size(anchor and anchor.h, target_height, progress, dp(42))
        props.layout_height = target_height
        props.chapters = snapshot.chapters
        props.selected_index = snapshot.chapter_index or -1
        popup:update(props)
      end
    })
  end

  local function TrackDialogHost(args)
    return PopupHost({
      name = args.name, state = args.state, anchor_name = args.anchor_name,
      on_close = args.close, popup = args.create_popup(args.close),
      update_popup = function(popup, snapshot, opacity, interactive)
        local props = popup_visual_props(opacity, interactive)
        props.width = math.max(dp(220), math.min(dp(420), viewport.w - dp(24)))
        local items = snapshot[args.items_key]
        local content_h = dp(68) + #items * dp(48)
        if #items > 0 then content_h = content_h - dp(4) end
        props.height = clamp(content_h, dp(116), math.max(dp(116), math.min(dp(480), viewport.h - dp(24))))
        props.items, props.active_id = items, snapshot[args.active_key]
        popup:update(props)
      end
    })
  end

  local page_sizes = {
    root = {370, 434},
    video_settings = {370, 416},
    audio_hub = {350, 284},
    appearance_settings = {360, 328},
    appearance_accent = {340, 372},
    appearance_buttons = {340, 328},
    controls_settings = {370, 372},
    streaming_settings = {390, 442},
    component_updates = {390, 372},
    component_detail = {380, 208},
    video_color = {370, 286},
    video_hdr = {370, 196},
    video_crop = {390, 158},
    video_aspect = {390, 158},
    speed = {360, 188},
    subtitle_style = {360, 370},
    audio_settings = {350, 246},
    audio_eq = {340, 350}
  }

  local function SettingsDialogHost()
    local close_from_backdrop = function()
      close_or_reverse_from_anchor(settings_state, "settings-button", set_settings_dialog_open)
    end
    return PopupHost({
      name = "settings-dialog", state = settings_state,
      anchor_name = "settings-button", end_at_edge = true,
      opacity_animation = settings_state.fade, morph = true,
      on_close = close_from_backdrop,
      popup = SettingsPopup(function() set_settings_dialog_open(false) end),
      update_popup = function(popup, snapshot, opacity, interactive, progress, anchor)
        local p = settings_state.page
        local fixed = page_sizes[p]
        local desired_w, desired_h
        if fixed then
          desired_w, desired_h = dp(fixed[1]), dp(fixed[2])
        else
          local wide = p == "subtitles" or p == "secondary_subtitles" or
            p == "auto_captions" or p == "video_shaders" or p == "audio_devices" or
            p == "gpu_adapters"
          desired_w = dp(wide and 420 or 350)
          local count = 0
          if p == "video" then count = #(snapshot.video_items or {})
          elseif p == "audio" then count = #(snapshot.audio_items or {})
          elseif p == "subtitles" or p == "secondary_subtitles" then
            count = #(snapshot.subtitle_items or {}) +
              (p == "subtitles" and ytdl_state.source == "youtube" and 1 or 0)
          elseif p == "auto_captions" then count = #ytdl_state.caption_items
          elseif p == "video_shaders" then count = #(snapshot.shader_items or {})
          elseif p == "audio_devices" then count = #(snapshot.audio_device_items or {})
          elseif p == "gpu_adapters" then count = 1 + #(ui.gpu_adapters and ui.gpu_adapters() or {})
          elseif p == "streaming_quality" then count = #QUALITY_PRESETS end
          local has_footer = p == "subtitles" or p == "secondary_subtitles" or p == "video_shaders"
          desired_h = dp(64) + math.max(1, count) * dp(48) + (has_footer and dp(48) or 0)
        end
        local target_w = math.max(dp(300), math.min(desired_w, viewport.w - dp(24)))
        local max_h = math.max(dp(116), math.min(dp(500), viewport.h - dp(24)))
        if not fixed then
          max_h = dp(64) + math.max(1, math.floor((max_h - dp(64)) / dp(48))) * dp(48)
        end
        local target_h = clamp(desired_h, dp(116), max_h)

        if settings_state.transition_phase == "resize" then
          settings_state.width_animation:set_target(target_w)
          settings_state.height_animation:set_target(target_h)
          settings_state.resize_started = true
        elseif not settings_state.transition_phase then
          local fully_open = settings_state.open and
            not settings_state.animation:is_running() and
            settings_state.animation.value >= 0.999
          if fully_open then
            settings_state.width_animation:set_target(target_w)
            settings_state.height_animation:set_target(target_h)
          else
            settings_state.width_animation:snap(target_w)
            settings_state.height_animation:snap(target_h)
          end
        end
        local content_opacity = opacity * settings_state.content_animation.value *
          morph_content_opacity(opacity)
        local props = popup_visual_props(content_opacity, interactive)
        props.opacity = opacity
        props.panel_alpha = ass_alpha_for_opacity(morph_shell_opacity(settings_state.open, opacity))
        props.scrollbar_opacity = progress >= 0.9 and content_opacity or 0
        props.width = morph_size(anchor and anchor.w, settings_state.width_animation.value, progress, dp(42))
        props.height = morph_size(anchor and anchor.h, settings_state.height_animation.value, progress, dp(42))
        props.layout_height = target_h
        props.video_items = snapshot.video_items or {}
        props.video_id = snapshot.video_id
        props.video_track_count = snapshot.video_track_count
        props.audio_items = snapshot.audio_items or {}
        props.audio_id = snapshot.audio_id
        props.subtitle_items = snapshot.subtitle_items or {}
        props.subtitle_id = snapshot.subtitle_id
        props.secondary_subtitle_id = snapshot.secondary_subtitle_id
        props.auto_caption_items = ytdl_state.caption_items or {}
        props.speed_value = snapshot.speed or 1
        props.subtitle_delay = snapshot.subtitle_delay or 0
        props.subtitle_font_size = snapshot.subtitle_font_size or 38
        props.subtitle_border_size = snapshot.subtitle_border_size or 1.65
        props.subtitle_color = snapshot.subtitle_color or "#FFFFFFFF"
        props.subtitle_font = snapshot.subtitle_font or "sans-serif"
        props.video_crop_value = snapshot.video_crop or ""
        props.video_aspect_override = snapshot.video_aspect_override or "no"
        props.video_keepaspect = snapshot.video_keepaspect ~= false
        props.video_panscan = snapshot.video_panscan or 0
        props.video_gamma = snapshot.video_gamma or 0
        props.video_brightness = snapshot.video_brightness or 0
        props.video_contrast = snapshot.video_contrast or 0
        props.video_saturation = snapshot.video_saturation or 0
        props.video_rotation = snapshot.video_rotation or 0
        props.shader_items = snapshot.shader_items or {}
        props.video_is_hdr = snapshot.video_is_hdr == true
        props.video_hdr_values = snapshot.video_hdr_values or {}
        props.audio_delay = snapshot.audio_delay or 0
        props.audio_device = snapshot.audio_device or "auto"
        props.audio_device_items = snapshot.audio_device_items or {}
        props.audio_filters = snapshot.audio_filters or {}
        popup:update(props)
      end
    })
  end

  local SubtitleDialogHost = function()
    return TrackDialogHost({
      name = "subtitle-dialog", state = subtitle_state,
      anchor_name = "subtitles-button", items_key = "subtitle_items",
      active_key = "subtitle_id", create_popup = SubtitlePopup,
      close = function() navigation.set_subtitle_open(false) end
    })
  end
  local AudioDialogHost = function()
    return TrackDialogHost({
      name = "audio-dialog", state = audio_state,
      anchor_name = "audio-button", items_key = "audio_items",
      active_key = "audio_id", create_popup = AudioPopup,
      close = function() navigation.set_audio_open(false) end
    })
  end

  return {
    ChapterDialogHost = ChapterDialogHost,
    SubtitleDialogHost = SubtitleDialogHost,
    AudioDialogHost = AudioDialogHost,
    SettingsDialogHost = SettingsDialogHost
  }
end

return popups
