local download_toast = {}

local DISPLAY_AFTER_FINISH = 8.0

local FALLBACK_DARK = {
  surface_dialog = "#1F222A",
  surface_container = "#14171D",
  surface_chip = "#2A2E39",
  border = "#383D4A",
  border_subtle = "#2D323E",
  on_surface = "#F2F4F8",
  on_surface_variant = "#B9C0CE",
  on_surface_muted = "#858E9F",
  hover = "#FFFFFF",
  divider = "#2E333F",
  on_accent = "#FFFFFF",
  error = "#F87171",
  success = "#34D399",
  warning = "#FBBF24"
}

function download_toast.new(services)
  local ui = services.ui
  local dp, clamp, alpha = ui.dp, ui.clamp, ui.alpha
  local Modifier, Rect = ui.Modifier, ui.Rect
  local draw_box, draw_text, draw_icon = ui.draw_box, ui.draw_text, ui.draw_icon
  local mouse_in = ui.mouse_in
  local opts = (services.config and services.config.opts) or {}
  local mp_ref = (services.platform and services.platform.mp) or mp

  local function tcolor(key)
    local t = ui.theme
    if t and type(t.color) == "function" then
      local val = t:color(key)
      if val ~= nil then return val end
    end
    return FALLBACK_DARK[key]
  end

  local function is_light_theme()
    local t = ui.theme
    if t and type(t.is_light) == "function" then
      return t:is_light() == true
    end
    return false
  end

  local function accent_color()
    local c = opts.accent_color
    if type(c) == "string" and c:match("^#?%x%x%x%x%x%x$") then
      return c:sub(1, 1) == "#" and c or ("#" .. c)
    end
    return "#0078D4"
  end

  local function draw_surface_with_border(ass, x1, y1, x2, y2, radius,
      fill_color, fill_alpha, border_color, border_alpha, thickness)
    thickness = thickness or dp(1)
    if ui.draw_border_box then
      draw_box(ass, x1, y1, x2, y2, radius, fill_color, fill_alpha, true)
      ui.draw_border_box(ass, x1, y1, x2, y2, radius, border_color, border_alpha,
        thickness, true)
    else
      draw_box(ass, x1 - thickness, y1 - thickness, x2 + thickness, y2 + thickness,
        radius + thickness, border_color, border_alpha or "00", true)
      draw_box(ass, x1, y1, x2, y2, radius, fill_color, fill_alpha, true)
    end
  end

  local function register(modifier, bounds)
    local placeholder = {modifier = modifier}
    function placeholder:measure() return {w = bounds.w, h = bounds.h} end
    function placeholder:draw() end
    ui.draw_node(placeholder, nil, bounds)
  end

  local function short_folder(dir)
    if not dir or dir == "" then return "Downloads\\FluentMPV" end
    local tail = dir:match("Downloads[/\\].+$")
    return tail or dir:match("([^/\\]+)$") or dir
  end

  local function status_text(s)
    if s.active then
      if s.status == "starting" then return "Preparing download…" end
      if s.status == "merging" then return "Merging video & audio…" end
      if s.status == "processing" then return "Processing media…" end
      local parts = {}
      local pct = math.floor((tonumber(s.percent) or 0) + 0.5)
      parts[#parts + 1] = string.format("Downloading %d%%", clamp(pct, 0, 100))
      if s.speed and s.speed ~= "" then parts[#parts + 1] = s.speed end
      if s.eta and s.eta ~= "" then parts[#parts + 1] = "ETA " .. s.eta end
      return table.concat(parts, "  ·  ")
    end
    if s.cancelled then return "Download cancelled" end
    if s.error and s.error ~= "" then return s.error end
    if s.status == "already_downloaded" then
      return "Already in " .. short_folder(s.output_dir)
    end
    return "Saved to " .. short_folder(s.output_dir)
  end

  local node = {modifier = Modifier():fillMaxWidth():fillMaxHeight()}

  local function dl_state()
    local dl = services.download_service
    if not dl or not dl.get_state then return nil end
    return dl:get_state()
  end

  function node:is_visible()
    local s = dl_state()
    if not s or s.dismissed then return false end
    if s.active then return true end
    if s.status == "idle" or (not s.finished and not s.cancelled) then
      return false
    end
    local elapsed = mp_ref.get_time() - (s.finished_at or 0)
    return elapsed >= 0 and elapsed < DISPLAY_AFTER_FINISH
  end

  function node:update() end
  function node:measure(parent)
    return {w = parent.w, h = parent.h}
  end

  node.card_guard = Modifier():clickable({
    name = "download-toast-card",
    on_click = function() end
  })
  node.cancel_btn = Modifier():clickable({
    name = "download-toast-cancel",
    on_click = function()
      local dl = services.download_service
      if dl and dl.cancel then dl:cancel() end
    end
  })
  node.folder_btn = Modifier():clickable({
    name = "download-toast-folder",
    on_click = function()
      local dl = services.download_service
      if dl and dl.open_folder then dl:open_folder() end
    end
  })
  node.dismiss_btn = Modifier():clickable({
    name = "download-toast-dismiss",
    on_click = function()
      local dl = services.download_service
      if dl and dl.dismiss then dl:dismiss() end
    end
  })

  function node:draw(ass, bounds)
    if not self:is_visible() then return end
    local s = dl_state()
    if not s then return end

    local light = is_light_theme()
    local accent = accent_color()
    local now = mp_ref.get_time()
    local opacity = 1
    if not s.active then
      local remaining = DISPLAY_AFTER_FINISH - (now - (s.finished_at or now))
      if remaining < 0.4 then
        opacity = clamp(remaining / 0.4, 0, 1)
      end
    end

    local card_w = clamp(bounds.w - dp(32), dp(260), dp(364))
    local card_h = s.active and dp(88) or dp(84)
    local top_offset = dp(52) -- sits cleanly below window controls
    local right_margin = dp(16)
    local card = Rect({
      x = bounds.x2 - right_margin - card_w,
      y = bounds.y + top_offset,
      w = card_w,
      h = card_h
    })

    -- Shadow + Fluent hairline border + surface
    draw_box(ass, card.x - dp(1), card.y + dp(4), card.x2 + dp(1), card.y2 + dp(6),
      dp(14), "#000000", alpha((light and 0.10 or 0.30) * opacity), true)
    local card_radius = dp(12)
    draw_surface_with_border(ass, card.x, card.y, card.x2, card.y2, card_radius,
      tcolor("surface_dialog"), alpha(0.96 * opacity),
      tcolor("border"), alpha((light and 0.72 or 0.85) * opacity), dp(1))
    register(self.card_guard, card)

    local icon_name = "download"
    local icon_color = accent
    if not s.active then
      if s.error and s.error ~= "" then
        icon_name = "error"
        icon_color = tcolor("error")
      elseif s.cancelled then
        icon_name = "cancel"
        icon_color = tcolor("warning")
      else
        icon_name = "check_circle"
        icon_color = tcolor("success")
      end
    end

    local pad_x = dp(12)
    local icon_badge = dp(34)
    local badge_x = card.x + pad_x
    local badge_y = card.y + dp(12)
    draw_box(ass, badge_x, badge_y, badge_x + icon_badge, badge_y + icon_badge,
      dp(9), icon_color, alpha(0.16 * opacity), true)
    draw_icon(ass, badge_x + icon_badge / 2, badge_y + icon_badge / 2,
      icon_name, icon_color, 19, alpha(opacity), true)

    -- Dismiss X button
    local dismiss_size = dp(24)
    local dismiss_rect = Rect({
      x = card.x2 - dp(10) - dismiss_size,
      y = card.y + dp(10),
      w = dismiss_size,
      h = dismiss_size
    })
    register(self.dismiss_btn, dismiss_rect)
    if mouse_in(dismiss_rect) then
      draw_box(ass, dismiss_rect.x, dismiss_rect.y, dismiss_rect.x2, dismiss_rect.y2,
        dismiss_size / 2, tcolor("hover"), light and "EA" or "E0", true)
    end
    draw_icon(ass, dismiss_rect.x + dismiss_size / 2, dismiss_rect.y + dismiss_size / 2,
      "close", tcolor("on_surface_muted"), 15, alpha(opacity), true)

    -- Title & status lines
    local text_x = badge_x + icon_badge + dp(10)
    local text_max_w = math.max(dp(60), dismiss_rect.x - dp(6) - text_x)
    local raw_title = (s.title and s.title ~= "") and s.title or
      ((s.url and s.url ~= "") and s.url or "Stream Download")
    local title_str = ui.truncate_to_width(raw_title, text_max_w, 15)
    local status_str = ui.truncate_to_width(status_text(s), text_max_w, 13)
    local status_col = (not s.active and s.error and s.error ~= "") and
      tcolor("error") or tcolor("on_surface_variant")

    draw_text(ass, text_x, badge_y + dp(9), title_str, 15,
      tcolor("on_surface"), alpha(opacity), ui.default_text_font, 4, true, true)
    draw_text(ass, text_x, badge_y + dp(26), status_str, 13,
      status_col, alpha(opacity), ui.default_text_font, 4, false, true)

    -- Bottom row: progress bar (active) + Cancel / Open Folder pill button
    local bottom_y = card.y2 - dp(12)
    if s.active then
      local cancel_w = dp(66)
      local cancel_h = dp(24)
      local cancel_rect = Rect({
        x = card.x2 - pad_x - cancel_w,
        y = bottom_y - cancel_h,
        w = cancel_w,
        h = cancel_h
      })
      register(self.cancel_btn, cancel_rect)
      local c_hover = mouse_in(cancel_rect)
      draw_surface_with_border(ass, cancel_rect.x, cancel_rect.y, cancel_rect.x2, cancel_rect.y2,
        dp(6), c_hover and tcolor("error") or tcolor("surface_chip"),
        alpha((c_hover and 0.14 or 0.7) * opacity),
        c_hover and tcolor("error") or tcolor("border"),
        alpha((c_hover and 0.8 or 0.5) * opacity), dp(1))
      draw_text(ass, cancel_rect.x + cancel_w / 2, cancel_rect.y + cancel_h / 2,
        "Cancel", 12, c_hover and tcolor("error") or tcolor("on_surface"),
        alpha(opacity), ui.default_text_font, 5, false, true)

      -- Smooth accent progress bar
      local bar_h = dp(5)
      local bar_x1 = card.x + pad_x
      local bar_x2 = cancel_rect.x - dp(10)
      local bar_y1 = cancel_rect.y + (cancel_h - bar_h) / 2
      draw_box(ass, bar_x1, bar_y1, bar_x2, bar_y1 + bar_h,
        bar_h / 2, tcolor("surface_container"), alpha(opacity), true)
      local bar_w = math.max(0, bar_x2 - bar_x1)
      local pct = clamp((tonumber(s.percent) or 0) / 100, 0, 1)
      if s.status == "starting" or s.status == "merging" or s.status == "processing" then
        -- Indeterminate sliding highlight
        local seg_w = bar_w * 0.32
        local t = (now * 0.85) % 1.0
        local seg_x1 = bar_x1 + (bar_w - seg_w) * (0.5 - 0.5 * math.cos(t * math.pi * 2))
        draw_box(ass, seg_x1, bar_y1, seg_x1 + seg_w, bar_y1 + bar_h,
          bar_h / 2, accent, alpha(opacity), true)
      elseif pct > 0 then
        local fill_w = math.max(bar_h, bar_w * pct)
        draw_box(ass, bar_x1, bar_y1, math.min(bar_x2, bar_x1 + fill_w), bar_y1 + bar_h,
          bar_h / 2, accent, alpha(opacity), true)
      end
    elseif not s.cancelled and (not s.error or s.error == "") then
      local btn_w = dp(108)
      local btn_h = dp(26)
      local btn_rect = Rect({
        x = card.x2 - pad_x - btn_w,
        y = bottom_y - btn_h,
        w = btn_w,
        h = btn_h
      })
      register(self.folder_btn, btn_rect)
      local f_hover = mouse_in(btn_rect)
      draw_surface_with_border(ass, btn_rect.x, btn_rect.y, btn_rect.x2, btn_rect.y2,
        dp(6), f_hover and accent or tcolor("surface_chip"),
        alpha((f_hover and 0.14 or 0.75) * opacity),
        f_hover and accent or tcolor("border"),
        alpha((f_hover and 0.85 or 0.55) * opacity), dp(1))
      draw_icon(ass, btn_rect.x + dp(15), btn_rect.y + btn_h / 2,
        "folder_open", f_hover and accent or tcolor("on_surface"), 14,
        alpha(opacity), true)
      draw_text(ass, btn_rect.x + dp(26), btn_rect.y + btn_h / 2,
        "Open Folder", 12, f_hover and accent or tcolor("on_surface"),
        alpha(opacity), ui.default_text_font, 4, false, true)
    end
  end

  return node
end

return download_toast
