local open_link_dialog = {}
local windows_command = require "src.platform.windows_command"

local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"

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
  scrim = "#000000",
  on_accent = "#FFFFFF",
  keycap_bg = "#2A2E39",
  keycap_fg = "#DDE2EC",
  error = "#F87171",
  success = "#34D399",
  warning = "#FBBF24",
  is_light = false
}

local function split_utf8(text)
  local chars = {}
  for ch in tostring(text or ""):gmatch(UTF8_CHAR) do
    chars[#chars + 1] = ch
  end
  return chars
end

local function trim(value)
  return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function sanitize_single_line(value)
  return (tostring(value or ""):gsub("[\r\n\t]+", ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function is_valid_url(url)
  local clean = trim(url)
  if clean == "" or clean:find("[%c%s]") then return false end
  return clean:match("^[%a][%w+%.%-]*://.+$") ~= nil or
    clean:match("^magnet:%?.+$") ~= nil
end

local function is_downloadable_url(url)
  local clean = trim(url)
  if clean == "" or clean:find("[%c%s]") then return false end
  local scheme = clean:match("^([%a][%w+%.%-]*)://.+$")
  if not scheme then return false end
  scheme = scheme:lower()
  return scheme == "http" or scheme == "https"
end

function open_link_dialog.new(services)
  local ui = services.ui
  local dp, clamp, alpha = ui.dp, ui.clamp, ui.alpha
  local Modifier, Rect = ui.Modifier, ui.Rect
  local draw_box, draw_text, draw_icon = ui.draw_box, ui.draw_text, ui.draw_icon
  local mouse_in = ui.mouse_in
  local opts = (services.config and services.config.opts) or {}
  local platform = services.platform or {}
  local process = platform.process
  local runtime = platform.runtime or {is_windows = package.config:sub(1, 1) == "\\"}
  local mp_ref = platform.mp or mp
  local render = (services.effects and services.effects.render) or function() end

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

  local state = {
    open = false,
    mode = "replace",
    text = "",
    cursor = 0,
    selected_all = false,
    error = nil,
    on_submit = nil,
    opened_at = 0,
    blink_reset = 0,
    paste_busy = false,
    user_edited = false,
    request_id = 0
  }

  local function set_text(value, move_to_end)
    local clean = sanitize_single_line(value)
    state.text = clean
    state.cursor = move_to_end ~= false and #split_utf8(clean) or 0
    state.selected_all = false
    state.error = nil
    state.blink_reset = mp_ref.get_time()
  end

  local function read_clipboard_async(callback)
    -- Try mpv's built-in clipboard property first (instant, cross-platform)
    local ok, clip = pcall(mp_ref.get_property, "clipboard/text")
    if ok and type(clip) == "string" and clip ~= "" then
      callback(clip)
      return
    end
    if not process or not process.run_async then
      callback("")
      return
    end
    local commands
    if runtime.is_windows then
      commands = {windows_command.powershell(
        "[Console]::OutputEncoding=[Text.Encoding]::UTF8; " ..
        "$v=Get-Clipboard -Raw; if($null -ne $v){[Console]::Write($v)}")}
    elseif runtime.is_macos then
      commands = {{"pbpaste"}}
    else
      commands = {
        {"wl-paste", "--no-newline"},
        {"xclip", "-selection", "clipboard", "-out"},
        {"xsel", "--clipboard", "--output"}
      }
    end
    local index = 0
    local function try_next()
      index = index + 1
      local cmd = commands[index]
      if not cmd then callback(""); return end
      process:run_async(cmd, {playback_only = false}, function(success, result)
        if success then callback(result and result.stdout or "")
        else try_next() end
      end)
    end
    try_next()
  end

  local function write_clipboard(value)
    if not value or value == "" then return end
    local ok, native_ok = pcall(mp_ref.set_property, "clipboard/text", value)
    if ok and native_ok == true then return end
    if runtime.is_windows and process and process.run_async then
      process:run_async(windows_command.powershell(
        "Set-Clipboard -Value $argument1", {value}),
        {playback_only = false, capture_stdout = false, capture_stderr = false},
        function() end)
    end
  end

  local function do_paste()
    if state.paste_busy then return end
    state.paste_busy = true
    local req = state.request_id
    render()
    read_clipboard_async(function(raw)
      if req ~= state.request_id then return end
      state.paste_busy = false
      if not state.open then return end
      local clean = sanitize_single_line(raw)
      if clean ~= "" then
        state.user_edited = true
        set_text(clean, true)
      else
        state.error = "Clipboard is empty"
      end
      render()
    end)
  end

  local node = {modifier = Modifier():fillMaxWidth():fillMaxHeight()}

  function node:is_open()
    return state.open
  end

  function node:close()
    if not state.open then return end
    state.open = false
    state.error = nil
    state.paste_busy = false
    state.selected_all = false
    state.on_submit = nil
    state.request_id = state.request_id + 1
    render()
  end

  function node:open(mode, initial_url, on_submit)
    state.request_id = state.request_id + 1
    local req = state.request_id
    state.open = true
    state.mode = (mode == "append") and "append" or "replace"
    state.on_submit = on_submit
    state.opened_at = mp_ref.get_time()
    state.blink_reset = state.opened_at
    state.error = nil
    state.paste_busy = false
    state.selected_all = false
    state.user_edited = false

    if type(initial_url) == "string" and trim(initial_url) ~= "" then
      set_text(initial_url, true)
      state.selected_all = true
    else
      set_text("", true)
      -- Gently prefill if clipboard already holds a clean stream URL
      read_clipboard_async(function(raw)
        if req ~= state.request_id or not state.open or state.user_edited then
          return
        end
        local clean = sanitize_single_line(raw)
        if clean ~= "" and is_valid_url(clean) and state.text == "" then
          set_text(clean, true)
          state.selected_all = true
          render()
        end
      end)
    end
    render()
  end

  local function submit_stream()
    local url = trim(state.text)
    if url == "" then
      state.error = "Paste or type a video URL first"
      render()
      return
    end
    if not is_valid_url(url) then
      state.error = "URL must start with http://, https://, or a valid scheme"
      render()
      return
    end
    local cb = state.on_submit
    local mode = state.mode
    node:close()
    if cb then
      cb(url)
    else
      mp_ref.commandv("loadfile", url,
        mode == "append" and "append-play" or "replace")
      render()
    end
  end

  local function submit_download()
    local url = trim(state.text)
    if url == "" then
      state.error = "Paste or type a video URL to download"
      render()
      return
    end
    local dl = services.download_service
    local valid = dl and dl.is_stream_url and dl:is_stream_url(url) or
      is_downloadable_url(url)
    if not valid then
      state.error = "Downloads require an http:// or https:// URL"
      render()
      return
    end
    if not dl or not dl.start then
      state.error = "Download service is unavailable"
      render()
      return
    end
    local ok, err = dl:start(url)
    if ok then
      node:close()
    else
      state.error = err or "Could not start download"
      render()
    end
  end

  function node:update() end
  function node:measure(parent)
    return {w = parent.w, h = parent.h}
  end

  local function register(modifier, bounds)
    local placeholder = {modifier = modifier}
    function placeholder:measure() return {w = bounds.w, h = bounds.h} end
    function placeholder:draw() end
    ui.draw_node(placeholder, nil, bounds)
  end

  -- Interactive modifiers with explicit bounds registered each frame
  node.backdrop = Modifier():fillMaxWidth():fillMaxHeight():clickable({
    name = "open-link-backdrop",
    on_click = function() node:close() end
  })
  node.card_guard = Modifier():clickable({
    name = "open-link-card",
    on_click = function() end
  })
  node.close_btn = Modifier():clickable({
    name = "open-link-close",
    on_click = function() node:close() end
  })
  node.input_area = Modifier():clickable({
    name = "open-link-input",
    on_click = function()
      state.selected_all = false
      state.blink_reset = mp_ref.get_time()
      render()
    end
  })
  node.clear_btn = Modifier():clickable({
    name = "open-link-clear",
    on_click = function()
      state.user_edited = true
      set_text("", true)
      render()
    end
  })
  node.paste_btn = Modifier():clickable({
    name = "open-link-paste",
    on_click = function() do_paste() end
  })
  node.download_btn = Modifier():clickable({
    name = "open-link-download",
    on_click = function() submit_download() end
  })
  node.cancel_btn = Modifier():clickable({
    name = "open-link-cancel",
    on_click = function() node:close() end
  })
  node.stream_btn = Modifier():clickable({
    name = "open-link-stream",
    on_click = function() submit_stream() end
  })

  local function draw_pill_button(ass, modifier, bounds, label, icon, style)
    register(modifier, bounds)
    local hovered = mouse_in(bounds)
    local radius = style.radius or dp(9)
    local accent = accent_color()
    local light = is_light_theme()

    if style.primary then
      draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2, radius,
        accent, hovered and "18" or "00", true)
      if hovered then
        draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2, radius,
          "#FFFFFF", "E4", true)
      end
    elseif style.outlined then
      draw_surface_with_border(ass, bounds.x, bounds.y, bounds.x2, bounds.y2, radius,
        hovered and tcolor("hover") or tcolor("surface_chip"),
        hovered and (light and "EE" or "E6") or (light and "20" or "40"),
        hovered and accent or tcolor("border"),
        hovered and "40" or "20", dp(1))
    else
      if hovered then
        draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2, radius,
          tcolor("hover"), light and "EB" or "E2", true)
      end
    end

    local fg = style.fg or (style.primary and tcolor("on_accent") or tcolor("on_surface"))
    local text_size = style.text_size or 18
    local icon_size = style.icon_size or 19
    local gap = icon and dp(6) or 0
    local icon_w = icon and dp(18) or 0
    local label_w = ui.text_width(label, text_size)
    local total_w = icon_w + gap + label_w
    local start_x = bounds.x + (bounds.w - total_w) / 2
    local cy = bounds.y + bounds.h / 2

    if icon then
      draw_icon(ass, start_x + icon_w / 2, cy, icon, fg, icon_size, "00", true)
    end
    draw_text(ass, start_x + icon_w + gap, cy, label, text_size, fg, "00",
      ui.default_text_font, 4, style.primary == true, true)
  end

  function node:draw(ass, bounds)
    if not state.open then return end

    local now = mp_ref.get_time()
    local elapsed = clamp((now - state.opened_at) / 0.16, 0, 1)
    local ease = 1 - (1 - elapsed) * (1 - elapsed) * (1 - elapsed)
    local light = is_light_theme()
    local accent = accent_color()

    -- Full-screen scrim backdrop
    register(self.backdrop, bounds)
    local scrim_opacity = (light and 0.42 or 0.60) * ease
    draw_box(ass, bounds.x, bounds.y, bounds.x2, bounds.y2, 0,
      tcolor("scrim"), alpha(scrim_opacity), true)

    -- Centered Fluent card
    local card_w = clamp(bounds.w - dp(40), dp(340), dp(580))
    local card_h = dp(244)
    local lift = (1 - ease) * dp(12)
    local card = Rect({
      x = bounds.x + (bounds.w - card_w) / 2,
      y = bounds.y + (bounds.h - card_h) / 2 + lift,
      w = card_w,
      h = card_h
    })

    -- Soft elevation shadow
    draw_box(ass, card.x - dp(2), card.y + dp(6), card.x2 + dp(2), card.y2 + dp(10),
      dp(18), "#000000", alpha((light and 0.12 or 0.34) * ease), true)

    -- Crisp hairline border + card surface
    local card_radius = dp(16)
    draw_surface_with_border(ass, card.x, card.y, card.x2, card.y2, card_radius,
      tcolor("surface_dialog"), "00",
      tcolor("border"), light and "40" or "28", dp(1))
    register(self.card_guard, card)

    local pad = dp(24)

    -- Header row: icon badge + title + subtitle + close X
    local badge_size = dp(40)
    local badge = Rect({x = card.x + pad, y = card.y + dp(20), w = badge_size, h = badge_size})
    draw_box(ass, badge.x, badge.y, badge.x2, badge.y2, dp(10), accent, "DD", true)
    draw_icon(ass, badge.x + badge.w / 2, badge.y + badge.h / 2,
      "link", accent, 22, "00", true)

    local title = state.mode == "append" and "Append Stream Link" or "Open Stream Link"
    local subtitle = "YouTube, Twitch, Vimeo, direct video URLs & more"
    local title_x = badge.x2 + dp(12)
    draw_text(ass, title_x, badge.y + dp(11), title, 22,
      tcolor("on_surface"), "00", ui.default_text_font, 4, true, true)
    draw_text(ass, title_x, badge.y + dp(31), subtitle, 15,
      tcolor("on_surface_variant"), "00", ui.default_text_font, 4, false, true)

    local close_size = dp(32)
    local close_rect = Rect({
      x = card.x2 - dp(16) - close_size,
      y = card.y + dp(16),
      w = close_size,
      h = close_size
    })
    register(self.close_btn, close_rect)
    if mouse_in(close_rect) then
      draw_box(ass, close_rect.x, close_rect.y, close_rect.x2, close_rect.y2,
        close_size / 2, tcolor("hover"), light and "EA" or "E0", true)
    end
    draw_icon(ass, close_rect.x + close_size / 2, close_rect.y + close_size / 2,
      "close", tcolor("on_surface_variant"), 19, "00", true)

    -- Rounded URL input field
    local input_y = badge.y2 + dp(20)
    local input_h = dp(48)
    local input_rect = Rect({
      x = card.x + pad,
      y = input_y,
      w = card.w - pad * 2,
      h = input_h
    })
    local input_radius = dp(10)
    local border_col = state.error and tcolor("error") or accent
    draw_surface_with_border(ass, input_rect.x, input_rect.y, input_rect.x2, input_rect.y2,
      input_radius, tcolor("surface_container"), "00",
      border_col, state.error and "18" or "40", dp(1.5))

    -- Left subtle input icon
    local icon_cx = input_rect.x + dp(18)
    local input_cy = input_rect.y + input_h / 2
    draw_icon(ass, icon_cx, input_cy, "link", tcolor("on_surface_muted"), 18, "00", true)

    -- Right Paste pill button inside input field
    local paste_w = dp(78)
    local paste_h = dp(32)
    local paste_rect = Rect({
      x = input_rect.x2 - dp(8) - paste_w,
      y = input_cy - paste_h / 2,
      w = paste_w,
      h = paste_h
    })

    -- Optional Clear X button beside Paste when input is non-empty
    local text_right_edge = paste_rect.x - dp(8)
    local has_text = state.text ~= ""
    if has_text then
      local clr_size = dp(26)
      local clr_rect = Rect({
        x = paste_rect.x - dp(6) - clr_size,
        y = input_cy - clr_size / 2,
        w = clr_size,
        h = clr_size
      })
      register(self.clear_btn, clr_rect)
      if mouse_in(clr_rect) then
        draw_box(ass, clr_rect.x, clr_rect.y, clr_rect.x2, clr_rect.y2,
          clr_size / 2, tcolor("hover"), light and "EA" or "E0", true)
      end
      draw_icon(ass, clr_rect.x + clr_size / 2, clr_rect.y + clr_size / 2,
        "close", tcolor("on_surface_muted"), 16, "00", true)
      text_right_edge = clr_rect.x - dp(6)
    end

    -- Clickable text area (between icon and clear/paste)
    local text_x = input_rect.x + dp(34)
    local text_w = math.max(dp(40), text_right_edge - text_x)
    local text_rect = Rect({
      x = text_x,
      y = input_rect.y,
      w = text_w,
      h = input_h
    })
    register(self.input_area, text_rect)

    -- Text clip bounds + horizontal auto-scroll keeping cursor visible
    local font_size = 18
    local clip = {
      x1 = text_rect.x,
      y1 = input_rect.y + dp(4),
      x2 = text_rect.x2,
      y2 = input_rect.y2 - dp(4)
    }

    if not has_text then
      draw_text(ass, text_rect.x, input_cy, "https://...", font_size,
        tcolor("on_surface_muted"), "40", ui.default_text_font, 4, false, true, clip)
      -- Blinking caret at start
      local blink = ((now - state.blink_reset) % 1.06) < 0.53
      if blink then
        draw_box(ass, text_rect.x, input_cy - dp(10), text_rect.x + dp(1.5),
          input_cy + dp(10), dp(0.75), accent, "00", true, clip)
      end
    else
      local chars = split_utf8(state.text)
      state.cursor = clamp(state.cursor, 0, #chars)
      local before = state.cursor > 0 and table.concat(chars, "", 1, state.cursor) or ""
      local full_w = ui.text_width(state.text, font_size)
      local cursor_offset = ui.text_width(before, font_size)
      local scroll_x = 0
      if full_w > text_w - dp(4) then
        if cursor_offset > text_w - dp(6) then
          scroll_x = cursor_offset - (text_w - dp(6))
        end
        local max_scroll = math.max(0, full_w - (text_w - dp(4)))
        scroll_x = clamp(scroll_x, 0, max_scroll)
      end
      local draw_x = text_rect.x - scroll_x

      if state.selected_all then
        local sel_x2 = math.min(text_rect.x2, draw_x + full_w + dp(3))
        draw_box(ass, text_rect.x - dp(2), input_cy - dp(11), sel_x2,
          input_cy + dp(11), dp(4), accent, "BB", true, clip)
      end

      draw_text(ass, draw_x, input_cy, state.text, font_size,
        tcolor("on_surface"), "00", ui.default_text_font, 4, false, true,
        clip, {no_wrap = true})

      if not state.selected_all then
        local blink = ((now - state.blink_reset) % 1.06) < 0.53
        if blink then
          local cx = clamp(draw_x + cursor_offset, text_rect.x, text_rect.x2 - dp(1.5))
          draw_box(ass, cx, input_cy - dp(10), cx + dp(1.5),
            input_cy + dp(10), dp(0.75), accent, "00", true, clip)
        end
      end
    end

    -- Draw Paste pill button on top of right end of input
    draw_pill_button(ass, self.paste_btn, paste_rect,
      state.paste_busy and "…" or "Paste",
      "content_paste",
      {
        outlined = true,
        radius = dp(7),
        text_size = 15,
        icon_size = 16,
        fg = tcolor("keycap_fg")
      })

    -- Inline error or keyboard hint
    local hint_y = input_rect.y2 + dp(16)
    if state.error then
      draw_text(ass, card.x + pad, hint_y, state.error, 14,
        tcolor("error"), "00", ui.default_text_font, 4, false, true)
    else
      draw_text(ass, card.x + pad, hint_y,
        "Ctrl+V to paste  ·  Enter to stream  ·  Esc to close", 14,
        tcolor("on_surface_muted"), "20", ui.default_text_font, 4, false, true)
    end

    -- Divider
    local div_y = card.y2 - dp(72)
    draw_box(ass, card.x + pad, div_y, card.x2 - pad, div_y + dp(1),
      0, tcolor("divider"), light and "35" or "40", true)

    -- Bottom action row: [Download] ... [Cancel] [Stream / Add]
    local btn_h = dp(38)
    local btn_y = div_y + (dp(72) - btn_h) / 2

    local dl_w = dp(122)
    local dl_rect = Rect({x = card.x + pad, y = btn_y, w = dl_w, h = btn_h})
    draw_pill_button(ass, self.download_btn, dl_rect, "Download", "download", {
      outlined = true,
      radius = dp(10),
      text_size = 17,
      icon_size = 18,
      fg = tcolor("on_surface")
    })

    local primary_label = state.mode == "append" and "Add" or "Stream"
    local primary_icon = state.mode == "append" and "playlist_add" or "play_arrow"
    local primary_w = dp(112)
    local cancel_w = dp(86)
    local gap = dp(10)

    local primary_rect = Rect({
      x = card.x2 - pad - primary_w,
      y = btn_y,
      w = primary_w,
      h = btn_h
    })
    local cancel_rect = Rect({
      x = primary_rect.x - gap - cancel_w,
      y = btn_y,
      w = cancel_w,
      h = btn_h
    })

    draw_pill_button(ass, self.cancel_btn, cancel_rect, "Cancel", nil, {
      radius = dp(10),
      text_size = 17,
      fg = tcolor("on_surface_variant")
    })
    draw_pill_button(ass, self.stream_btn, primary_rect, primary_label, primary_icon, {
      primary = true,
      radius = dp(10),
      text_size = 17,
      icon_size = 20,
      fg = tcolor("on_accent")
    })
  end

  local function insert_text(snippet)
    snippet = tostring(snippet or ""):gsub("[\r\n\t]+", "")
    if snippet == "" then return end
    state.user_edited = true
    state.error = nil
    state.blink_reset = mp_ref.get_time()
    if state.selected_all then
      state.text = snippet
      state.cursor = #split_utf8(snippet)
      state.selected_all = false
      return
    end
    local chars = split_utf8(state.text)
    local pos = clamp(state.cursor, 0, #chars)
    local add_chars = split_utf8(snippet)
    local out = {}
    for i = 1, pos do out[#out + 1] = chars[i] end
    for i = 1, #add_chars do out[#out + 1] = add_chars[i] end
    for i = pos + 1, #chars do out[#out + 1] = chars[i] end
    state.text = table.concat(out)
    state.cursor = pos + #add_chars
  end

  local function delete_backward()
    state.user_edited = true
    state.error = nil
    state.blink_reset = mp_ref.get_time()
    if state.selected_all then
      state.text = ""
      state.cursor = 0
      state.selected_all = false
      return
    end
    local chars = split_utf8(state.text)
    local pos = clamp(state.cursor, 0, #chars)
    if pos <= 0 then return end
    table.remove(chars, pos)
    state.text = table.concat(chars)
    state.cursor = pos - 1
  end

  local function delete_forward()
    state.user_edited = true
    state.error = nil
    state.blink_reset = mp_ref.get_time()
    if state.selected_all then
      state.text = ""
      state.cursor = 0
      state.selected_all = false
      return
    end
    local chars = split_utf8(state.text)
    local pos = clamp(state.cursor, 0, #chars)
    if pos >= #chars then return end
    table.remove(chars, pos + 1)
    state.text = table.concat(chars)
  end

  function node:handle_key_event(event)
    if not state.open then return false end
    if type(event) == "string" then
      event = {event = "down", key_name = event}
    end
    if type(event) ~= "table" then return true end
    if event.is_mouse then return false end
    if event.event == "up" then return true end

    local raw_name = tostring(event.key_name or event.key or "")
    local upper = raw_name:upper()

    if upper == "ESC" or upper == "ESCAPE" then
      self:close()
      return true
    end
    if upper == "ENTER" or upper == "KP_ENTER" then
      submit_stream()
      return true
    end
    if upper == "CTRL+V" or upper == "SHIFT+INS" or upper == "META+V" then
      do_paste()
      return true
    end
    if upper == "CTRL+A" or upper == "CTRL+L" or upper == "META+A" then
      if state.text ~= "" then
        state.selected_all = true
        state.blink_reset = mp_ref.get_time()
        render()
      end
      return true
    end
    if upper == "CTRL+C" or upper == "META+C" then
      write_clipboard(state.text)
      return true
    end
    if upper == "CTRL+X" or upper == "META+X" then
      write_clipboard(state.text)
      state.user_edited = true
      set_text("", true)
      render()
      return true
    end
    if upper == "BS" or upper == "BACKSPACE" then
      delete_backward()
      render()
      return true
    end
    if upper == "DEL" or upper == "DELETE" then
      delete_forward()
      render()
      return true
    end
    if upper == "LEFT" then
      local chars = split_utf8(state.text)
      if state.selected_all then
        state.selected_all = false
        state.cursor = 0
      else
        state.cursor = math.max(0, clamp(state.cursor, 0, #chars) - 1)
      end
      state.blink_reset = mp_ref.get_time()
      render()
      return true
    end
    if upper == "RIGHT" then
      local chars = split_utf8(state.text)
      if state.selected_all then
        state.selected_all = false
        state.cursor = #chars
      else
        state.cursor = math.min(#chars, clamp(state.cursor, 0, #chars) + 1)
      end
      state.blink_reset = mp_ref.get_time()
      render()
      return true
    end
    if upper == "HOME" then
      state.selected_all = false
      state.cursor = 0
      state.blink_reset = mp_ref.get_time()
      render()
      return true
    end
    if upper == "END" then
      state.selected_all = false
      state.cursor = #split_utf8(state.text)
      state.blink_reset = mp_ref.get_time()
      render()
      return true
    end
    if upper == "SPACE" then
      insert_text(" ")
      render()
      return true
    end
    if upper == "TAB" or upper:find("^CTRL%+") or upper:find("^ALT%+") or
      upper:find("^META%+") then
      return true
    end

    local text = event.key_text
    if type(text) == "string" and text ~= "" and not text:find("^%c+$") then
      insert_text(text)
      render()
      return true
    end

    if #raw_name == 1 then
      local byte = raw_name:byte(1)
      if byte and byte >= 32 and byte <= 126 then
        insert_text(raw_name)
        render()
        return true
      end
    end

    return true
  end

  return node
end

return open_link_dialog
