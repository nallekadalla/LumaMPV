local keybindings_service = {}

keybindings_service.CATEGORIES = {
  "Playback",
  "Seeking",
  "Speed",
  "Audio & Subs",
  "Window & UI",
  "Video",
  "Other"
}

keybindings_service.DEFAULT_INPUT_CONF = [[# FluentMPV custom keybindings
l seek 10
j seek -10
k cycle pause
SPACE cycle pause
> add speed 0.25
< add speed -0.25
]]

local KEY_LABELS = {
  SPACE = "Space",
  ENTER = "Enter",
  KP_ENTER = "Enter",
  ESC = "Esc",
  TAB = "Tab",
  BS = "Backspace",
  DEL = "Delete",
  INS = "Insert",
  HOME = "Home",
  END = "End",
  PGUP = "PgUp",
  PGDWN = "PgDn",
  LEFT = "←",
  RIGHT = "→",
  UP = "↑",
  DOWN = "↓",
  MENU = "Menu",
  SHARP = "#",
  PLAY = "Play",
  PAUSE = "Pause",
  PLAYPAUSE = "Play/Pause",
  STOP = "Stop",
  NEXT = "Next",
  PREV = "Prev",
  FORWARD = "Fwd",
  REWIND = "Rew",
  VOLUME_UP = "Vol+",
  VOLUME_DOWN = "Vol-",
  MUTE = "Mute",
  CTRL = "Ctrl",
  CONTROL = "Ctrl",
  ALT = "Alt",
  SHIFT = "Shift",
  META = "Meta",
  SUPER = "Win",
  MBTN_LEFT = "Click",
  MBTN_LEFT_DBL = "Dbl-Click",
  MBTN_RIGHT = "Right-Click",
  MBTN_MID = "Mid-Click",
  MBTN_BACK = "Mouse Back",
  MBTN_FORWARD = "Mouse Fwd",
  WHEEL_UP = "Wheel ↑",
  WHEEL_DOWN = "Wheel ↓",
  WHEEL_LEFT = "Wheel ←",
  WHEEL_RIGHT = "Wheel →",
  KP0 = "Num 0", KP1 = "Num 1", KP2 = "Num 2", KP3 = "Num 3", KP4 = "Num 4",
  KP5 = "Num 5", KP6 = "Num 6", KP7 = "Num 7", KP8 = "Num 8", KP9 = "Num 9",
  KP_ADD = "Num +", KP_SUBTRACT = "Num -", KP_MULTIPLY = "Num *",
  KP_DIVIDE = "Num /", KP_DEC = "Num ."
}

local SHIFTED_SYMBOLS = {
  [">"] = ".",
  ["<"] = ",",
  ["?"] = "/",
  ["!"] = "1",
  ["@"] = "2",
  ["$"] = "4",
  ["%"] = "5",
  ["^"] = "6",
  ["&"] = "7",
  ["*"] = "8",
  ["("] = "9",
  [")"] = "0",
  ["_"] = "-",
  ["{"] = "[",
  ["}"] = "]",
  ["|"] = "\\",
  [":"] = ";",
  ['"'] = "'",
  ["~"] = "`"
}

local MODIFIER_KEYS = {
  SHIFT = true, SHIFT_L = true, SHIFT_R = true,
  CTRL = true, CTRL_L = true, CTRL_R = true, CONTROL = true,
  ALT = true, ALT_L = true, ALT_R = true,
  META = true, META_L = true, META_R = true,
  SUPER = true, SUPER_L = true, SUPER_R = true,
  CAPS_LOCK = true, NUM_LOCK = true, SCROLL_LOCK = true
}

local NOISY_KEYS = {
  mouse_move = true,
  mouse_leave = true,
  mouse_enter = true,
  unmapped = true,
  any_unicode = true,
  power = true
}

local CATEGORY_ORDER = {}
for index, name in ipairs(keybindings_service.CATEGORIES) do
  CATEGORY_ORDER[name] = index
end

local function trim(value)
  return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function strip_command_prefixes(command)
  command = trim(command)
  while true do
    local next_cmd
    for _, prefix in ipairs({
      "no-osd", "osd-auto", "osd-bar", "osd-msg", "osd-msg-bar",
      "async", "repeatable", "nonscalable", "scalable", "raw", "expand-properties"
    }) do
      local pattern = "^" .. prefix:gsub("%-", "%%-") .. "%s+"
      if command:match(pattern) then
        next_cmd = trim(command:gsub(pattern, "", 1))
        break
      end
    end
    if not next_cmd then break end
    command = next_cmd
  end
  return command
end

local function strip_inline_comment(command)
  local in_single, in_double, escaped = false, false, false
  local len = #command
  for i = 1, len do
    local ch = command:sub(i, i)
    if escaped then
      escaped = false
    elseif ch == "\\" and (in_single or in_double) then
      escaped = true
    elseif ch == "'" and not in_double then
      in_single = not in_single
    elseif ch == '"' and not in_single then
      in_double = not in_double
    elseif ch == "#" and not in_single and not in_double then
      local before = i > 1 and command:sub(i - 1, i - 1) or " "
      if before:match("%s") then
        return trim(command:sub(1, i - 1)), trim(command:sub(i + 1))
      end
    end
  end
  return trim(command), ""
end

local function split_key_parts(key)
  local text = tostring(key or "")
  if text == "" then return {}, "" end
  if text == "+" then return {}, "+" end

  local modifiers = {}
  local rest = text
  while true do
    local mod, tail = rest:match("^([A-Za-z]+)%+(.+)$")
    if not mod then break end
    local upper = mod:upper()
    if upper == "CTRL" or upper == "CONTROL" or upper == "ALT" or
      upper == "SHIFT" or upper == "META" or upper == "SUPER" then
      modifiers[#modifiers + 1] = upper == "CONTROL" and "CTRL" or upper
      rest = tail
    else
      break
    end
  end
  return modifiers, rest
end

local function canonical_key_id(key)
  local modifiers, base = split_key_parts(key)
  local norm_mods = {}
  local seen = {}
  for _, mod in ipairs(modifiers) do
    if not seen[mod] then
      seen[mod] = true
      norm_mods[#norm_mods + 1] = mod
    end
  end
  table.sort(norm_mods)
  if #base == 1 then
    if base:match("%u") and not seen.SHIFT then
      norm_mods[#norm_mods + 1] = "SHIFT"
      table.sort(norm_mods)
      base = base:lower()
    end
  else
    base = base:upper()
  end
  if #norm_mods == 0 then return base end
  return table.concat(norm_mods, "+") .. "+" .. base
end

function keybindings_service.is_modifier_only(key)
  local upper = tostring(key or ""):upper()
  return MODIFIER_KEYS[upper] == true
end

function keybindings_service.format_keycaps(key)
  local raw = tostring(key or "")
  if raw == "" then return {} end

  local modifiers, base = split_key_parts(raw)
  local chips = {}
  local seen = {}
  for _, mod in ipairs(modifiers) do
    if not seen[mod] then
      seen[mod] = true
      chips[#chips + 1] = KEY_LABELS[mod] or mod
    end
  end

  local shifted_symbol = SHIFTED_SYMBOLS[base]
  if shifted_symbol then
    if not seen.SHIFT then chips[#chips + 1] = "Shift" end
    chips[#chips + 1] = shifted_symbol
  elseif #base == 1 then
    if base:match("%u") and not seen.SHIFT then
      chips[#chips + 1] = "Shift"
    end
    chips[#chips + 1] = base:upper()
  else
    local upper = base:upper()
    chips[#chips + 1] = KEY_LABELS[upper] or base
  end

  return chips
end

function keybindings_service.format_key_label(key)
  local chips = keybindings_service.format_keycaps(key)
  return table.concat(chips, " + ")
end

local function format_duration_delta(num_str)
  local value = tonumber(num_str)
  if not value then return tostring(num_str) .. "s" end
  local abs_val = math.abs(value)
  if abs_val >= 60 and abs_val % 60 == 0 then
    return tostring(math.floor(abs_val / 60)) .. "m"
  end
  if abs_val == math.floor(abs_val) then
    return tostring(math.floor(abs_val)) .. "s"
  end
  return string.format("%.2g", abs_val) .. "s"
end

local function format_signed_number(num_str)
  local value = tonumber(num_str)
  if not value then return tostring(num_str) end
  local sign = value >= 0 and "+" or ""
  if value == math.floor(value) then
    return sign .. tostring(math.floor(value))
  end
  return sign .. string.format("%.4g", value)
end

function keybindings_service.format_label(raw_cmd, comment)
  local cmd = strip_command_prefixes(strip_inline_comment(raw_cmd or ""))
  local lower = cmd:lower()

  -- Exact high-value FluentMPV / mpv actions
  if lower == "cycle pause" or lower == "cycle-values pause yes no" then
    return "Play / Pause"
  end
  if lower == "set pause yes" then return "Pause playback" end
  if lower == "set pause no" then return "Resume playback" end
  if lower == "cycle mute" then return "Mute / Unmute" end
  if lower == "cycle fullscreen" then return "Toggle fullscreen" end
  if lower == "set fullscreen no" then return "Exit fullscreen" end
  if lower == "cycle ontop" then return "Toggle always on top" end
  if lower == "cycle border" then return "Toggle window border" end
  if lower == "cycle title-bar" then return "Toggle title bar" end
  if lower == "cycle sub-visibility" then return "Toggle subtitles" end
  if lower == "cycle secondary-sub-visibility" then
    return "Toggle secondary subtitles"
  end
  if lower == "cycle keepaspect" then return "Toggle aspect lock" end
  if lower == "cycle deinterlace" then return "Toggle deinterlace" end
  if lower == "cycle loop-file inf no" or lower == "cycle-values loop-file inf no" or
    lower:match("^cycle%-values%s+loop%-file") then
    return "Toggle loop current file"
  end
  if lower:match("^cycle%-values%s+loop%-playlist") then
    return "Toggle loop playlist"
  end
  if lower == "frame-step" then return "Next frame" end
  if lower == "frame-back-step" then return "Previous frame" end
  if lower == "ab-loop" then return "Set / Clear A–B loop" end
  if lower == "stop" then return "Stop playback" end
  if lower == "quit" then return "Quit player" end
  if lower == "quit-watch-later" then return "Quit & save position" end
  if lower:match("^playlist%-next") then return "Next playlist item" end
  if lower:match("^playlist%-prev") then return "Previous playlist item" end
  if lower == "playlist-shuffle" then return "Shuffle playlist" end
  if lower == "playlist-unshuffle" then return "Unshuffle playlist" end
  if lower == "revert-seek" then return "Revert last seek" end
  if lower == "revert-seek mark" then return "Mark seek position" end
  if lower == "show-progress" then return "Show progress bar" end
  if lower == "screenshot" then return "Take screenshot" end
  if lower == "screenshot video" then return "Screenshot (video only)" end
  if lower == "screenshot window" then return "Screenshot (window)" end
  if lower == "screenshot each-frame" then return "Screenshot every frame" end
  if lower:match("^sub%-seek%s+1") then return "Next subtitle line" end
  if lower:match("^sub%-seek%s+%-1") then return "Previous subtitle line" end

  -- Seek commands
  do
    local amount, flags = lower:match("^seek%s+([%+%-]?[%d%.]+)%s*(.*)$")
    if amount then
      local num = tonumber(amount)
      flags = trim(flags)
      if flags:find("absolute%-percent", 1, true) then
        return "Jump to " .. tostring(num) .. "% of media"
      elseif flags:find("absolute", 1, true) and num == 0 then
        return "Restart from beginning"
      elseif flags:find("absolute", 1, true) then
        return "Seek to " .. format_duration_delta(amount)
      end
      local dir = (num and num < 0) and "Seek backward " or "Seek forward "
      local suffix = flags:find("exact", 1, true) and " (exact)" or
        (flags:find("keyframes", 1, true) and " (keyframe)" or "")
      return dir .. format_duration_delta(amount) .. suffix
    end
  end

  -- Speed commands
  do
    local amount = lower:match("^add%s+speed%s+([%+%-]?[%d%.]+)")
    if amount then
      return "Speed " .. format_signed_number(amount) .. "x"
    end
    local numer, denom = lower:match("^multiply%s+speed%s+([%d%.]+)%s*/%s*([%d%.]+)")
    if numer and denom and tonumber(denom) ~= 0 then
      local ratio = tonumber(numer) / tonumber(denom)
      if ratio == 0.5 then return "Half speed (÷2)" end
      return ratio > 1 and "Increase speed" or "Decrease speed"
    end
    local factor = lower:match("^multiply%s+speed%s+([%d%.]+)")
    if factor then
      local val = tonumber(factor)
      if val == 0.5 then return "Half speed (÷2)" end
      if val == 2 then return "Double speed (×2)" end
      return (val and val > 1) and "Increase speed" or "Decrease speed"
    end
    local target = lower:match("^set%s+speed%s+([%d%.]+)")
    if target then
      local val = tonumber(target)
      if val == 1 then return "Reset speed to 1x" end
      return "Set speed to " .. tostring(val) .. "x"
    end
  end

  -- Volume commands
  do
    local amount = lower:match("^add%s+volume%s+([%+%-]?[%d%.]+)")
    if amount then return "Volume " .. format_signed_number(amount) .. "%" end
    local target = lower:match("^set%s+volume%s+([%d%.]+)")
    if target then return "Set volume to " .. tostring(target) .. "%" end
  end

  -- Chapters
  do
    local amount = lower:match("^add%s+chapter%s+([%+%-]?%d+)")
    if amount then
      local val = tonumber(amount)
      if val and val > 0 then return "Next chapter" end
      if val and val < 0 then return "Previous chapter" end
    end
  end

  -- Tracks
  if lower:match("^cycle%s+sub%s+down") then return "Previous subtitle track" end
  if lower == "cycle sub" or lower:match("^cycle%s+sub$") then
    return "Next subtitle track"
  end
  if lower:match("^cycle%s+audio%s+down") then return "Previous audio track" end
  if lower == "cycle audio" or lower:match("^cycle%s+audio$") then
    return "Next audio track"
  end
  if lower:match("^cycle%s+video%s+down") then return "Previous video track" end
  if lower == "cycle video" or lower:match("^cycle%s+video$") then
    return "Next video track"
  end

  -- Delays & subtitle placement
  do
    local amount = lower:match("^add%s+sub%-delay%s+([%+%-]?[%d%.]+)")
    if amount then return "Subtitle delay " .. format_signed_number(amount) .. "s" end
    amount = lower:match("^add%s+audio%-delay%s+([%+%-]?[%d%.]+)")
    if amount then return "Audio delay " .. format_signed_number(amount) .. "s" end
    amount = lower:match("^add%s+sub%-scale%s+([%+%-]?[%d%.]+)")
    if amount then
      local num = tonumber(amount)
      return num and string.format("Subtitle scale %s%.0f%%",
        num >= 0 and "+" or "", num * 100) or ("Subtitle scale " .. amount)
    end
    amount = lower:match("^add%s+sub%-pos%s+([%+%-]?[%d%.]+)")
    if amount then
      local num = tonumber(amount)
      return (num and num < 0) and "Move subtitles up" or "Move subtitles down"
    end
    amount = lower:match("^add%s+sub%-font%-size%s+([%+%-]?[%d%.]+)")
    if amount then
      return "Subtitle font size " .. format_signed_number(amount)
    end
  end

  -- Video adjustments
  for prop, pretty in pairs({
    contrast = "Contrast",
    brightness = "Brightness",
    gamma = "Gamma",
    saturation = "Saturation",
    hue = "Hue",
    panscan = "Pan-and-scan",
    ["video-zoom"] = "Video zoom",
    ["window-scale"] = "Window scale"
  }) do
    local esc = prop:gsub("%-", "%%-")
    local amount = lower:match("^add%s+" .. esc .. "%s+([%+%-]?[%d%.]+)")
    if amount then
      return pretty .. " " .. format_signed_number(amount)
    end
  end

  -- Script bindings
  if lower:find("stats/display-stats-toggle", 1, true) then
    return "Media information"
  end
  if lower:find("stats/display-page-", 1, true) then
    local page = lower:match("display%-page%-(%d+)")
    return page and ("Media stats page " .. page) or "Media stats"
  end
  if lower:find("material-osc-open-settings", 1, true) then
    return "Open Settings"
  end
  if lower:find("material-osc-open-playlist", 1, true) then
    return "Open Playlist"
  end
  if lower:find("material-osc-open-keybindings", 1, true) then
    return "Open Keybindings"
  end
  if lower:find("hold-double-speed", 1, true) then
    return "Hold for temporary speed"
  end
  if lower:find("select/select-binding", 1, true) then
    return "Open Keybindings"
  end
  if lower:find("select/select-playlist", 1, true) then
    return "Select playlist item"
  end
  if lower:find("select/select-chapter", 1, true) then
    return "Select chapter"
  end
  if lower:find("select/select-track", 1, true) then
    return "Select track"
  end
  if lower:find("select/select-sid", 1, true) then
    return "Select subtitle track"
  end
  if lower:find("select/select-aid", 1, true) then
    return "Select audio track"
  end
  if lower:find("select/select-vid", 1, true) then
    return "Select video track"
  end
  if lower:find("console/enable", 1, true) then
    return "Open mpv console"
  end
  if lower:find("sponsorblock", 1, true) then
    return "SponsorBlock action"
  end
  if lower:find("material-osc", 1, true) or lower:find("material_osc", 1, true) then
    local tail = cmd:match("/([%w_%-]+)%s*$") or cmd:match("([%w_%-]+)%s*$")
    if tail then
      local cleaned = tail:gsub("^material%-osc%-", ""):gsub("[_%-]", " ")
      return cleaned:sub(1, 1):upper() .. cleaned:sub(2)
    end
  end

  -- Prefer explicit user comment when present
  comment = trim(comment)
  if comment ~= "" and #comment <= 64 and not comment:find("^__") then
    return comment:sub(1, 1):upper() .. comment:sub(2)
  end

  -- Generic readable fallback
  local cycle_prop = cmd:match("^cycle%s+([%w_%-]+)%s*$")
  if cycle_prop then
    local label = cycle_prop:gsub("[_%-]", " ")
    return "Toggle " .. label
  end
  local add_prop, add_val = cmd:match("^add%s+([%w_%-]+)%s+([%+%-]?[%d%.]+)")
  if add_prop and add_val then
    local label = add_prop:gsub("[_%-]", " ")
    label = label:sub(1, 1):upper() .. label:sub(2)
    return label .. " " .. format_signed_number(add_val)
  end
  local set_prop, set_val = cmd:match("^set%s+([%w_%-]+)%s+(.+)$")
  if set_prop and set_val then
    local label = set_prop:gsub("[_%-]", " ")
    label = label:sub(1, 1):upper() .. label:sub(2)
    return label .. ": " .. trim(set_val)
  end
  local first = cmd:sub(1, 1):upper() .. cmd:sub(2)
  if #first > 52 then first = first:sub(1, 49) .. "…" end
  return first
end

function keybindings_service.categorize(raw_cmd)
  local cmd = strip_command_prefixes(strip_inline_comment(raw_cmd or "")):lower()

  if cmd:find("^seek%s") or cmd:find("^revert%-seek") or cmd:find("^sub%-seek") then
    return "Seeking"
  end
  if cmd:find("speed", 1, true) then
    return "Speed"
  end
  if cmd:find("volume", 1, true) or cmd:find("mute", 1, true) or
    cmd:find("audio", 1, true) or cmd:find("^cycle%s+aid") or
    cmd:find("^set%s+aid") or cmd:find("^sub%-") or cmd:find("^cycle%s+sub") or
    cmd:find("^set%s+sub") or cmd:find("sid", 1, true) or
    cmd:find("secondary%-sub", 1, true) or cmd:find("^af%s") or
    cmd:find("select%-sid", 1, true) or cmd:find("select%-aid", 1, true) or
    cmd:find("select%-audio", 1, true) then
    return "Audio & Subs"
  end
  if cmd:find("pause", 1, true) or cmd:find("playlist", 1, true) or
    cmd:find("chapter", 1, true) or cmd:find("ab%-loop", 1, true) or
    cmd:find("frame%-step", 1, true) or cmd:find("frame%-back%-step", 1, true) or
    cmd:find("loop%-file", 1, true) or cmd:find("^stop", 1, true) or
    cmd:find("^quit", 1, true) or cmd:find("edition", 1, true) or
    cmd:find("shuffle", 1, true) then
    return "Playback"
  end
  if cmd:find("contrast", 1, true) or cmd:find("brightness", 1, true) or
    cmd:find("gamma", 1, true) or cmd:find("saturation", 1, true) or
    cmd:find("hue", 1, true) or cmd:find("panscan", 1, true) or
    cmd:find("crop", 1, true) or cmd:find("aspect", 1, true) or
    cmd:find("rotate", 1, true) or cmd:find("zoom", 1, true) or
    cmd:find("glsl", 1, true) or cmd:find("shader", 1, true) or
    cmd:find("hwdec", 1, true) or cmd:find("deinterlace", 1, true) or
    cmd:find("deband", 1, true) or cmd:find("tone%-mapping", 1, true) or
    cmd:find("^cycle%s+vid") or cmd:find("^set%s+vid") or
    cmd:find("video%-", 1, true) or cmd:find("select%-vid", 1, true) then
    return "Video"
  end
  if cmd:find("fullscreen", 1, true) or cmd:find("ontop", 1, true) or
    cmd:find("border", 1, true) or cmd:find("title%-bar", 1, true) or
    cmd:find("window%-", 1, true) or cmd:find("screenshot", 1, true) or
    cmd:find("stats/", 1, true) or cmd:find("osc", 1, true) or
    cmd:find("material%-osc", 1, true) or cmd:find("material_osc", 1, true) or
    cmd:find("select/", 1, true) or cmd:find("console/", 1, true) or
    cmd:find("show%-progress", 1, true) or cmd:find("show%-text", 1, true) or
    cmd:find("theme", 1, true) or cmd:find("keybinding", 1, true) or
    cmd:find("menu", 1, true) then
    return "Window & UI"
  end
  return "Other"
end

function keybindings_service.is_noisy_binding(binding)
  if type(binding) ~= "table" then return true end
  local key = trim(binding.key)
  local raw_cmd = trim(binding.cmd)
  if key == "" or raw_cmd == "" then return true end

  local key_lower = key:lower()
  if NOISY_KEYS[key_lower] then return true end
  if key:match("^__") then return true end
  if key_lower:find("gamepad", 1, true) or key_lower:find("axis", 1, true) then
    return true
  end
  if key_lower:match("^mouse_") then return true end

  local cmd_stripped = strip_command_prefixes(strip_inline_comment(raw_cmd))
  local cmd_lower = cmd_stripped:lower()
  if cmd_stripped == "" or cmd_lower == "ignore" then return true end
  if cmd_lower:find("material_osc/__keybinding", 1, true) then return true end
  if cmd_lower:find("__keybinding", 1, true) then return true end
  if cmd_lower:find("__forced_", 1, true) then return true end
  if cmd_lower:find("script%-binding%s+[%w_%-]+/__") then return true end

  local section = tostring(binding.section or "")
  if section:find("^input_forced_material_osc") or
    section:find("^material%-osc%-") then
    if cmd_lower:find("material_osc/", 1, true) and
      not cmd_lower:find("open%-settings", 1, true) and
      not cmd_lower:find("open%-playlist", 1, true) and
      not cmd_lower:find("open%-keybindings", 1, true) and
      not cmd_lower:find("hold%-double%-speed", 1, true) then
      return true
    end
  end

  return false
end

local function parse_input_conf_lines(contents)
  local lines = {}
  local text = tostring(contents or ""):gsub("^\239\187\191", ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  if text == "" then return lines end
  -- preserve lines without a phantom trailing empty entry when text ends in \n
  local start = 1
  local len = #text
  while start <= len do
    local nl = text:find("\n", start, true)
    local line
    if nl then
      line = text:sub(start, nl - 1)
      start = nl + 1
    else
      line = text:sub(start)
      start = len + 1
    end
    lines[#lines + 1] = line
  end
  return lines
end

local function parse_input_conf_line(line)
  local trimmed = trim(line)
  if trimmed == "" or trimmed:sub(1, 1) == "#" then return nil end
  local key, rest = trimmed:match("^(%S+)%s+(.+)$")
  if not key or not rest then return nil end
  local cmd, comment = strip_inline_comment(rest)
  if cmd == "" then return nil end
  return {
    key = key,
    key_id = canonical_key_id(key),
    cmd = cmd,
    comment = comment
  }
end

function keybindings_service.parse_input_conf(contents)
  local lines = parse_input_conf_lines(contents)
  local map = {}
  local order = {}
  for index, line in ipairs(lines) do
    local parsed = parse_input_conf_line(line)
    if parsed then
      parsed.line_index = index
      parsed.raw_line = line
      if not map[parsed.key_id] then
        order[#order + 1] = parsed.key_id
      end
      map[parsed.key_id] = parsed
    end
  end
  return map, order, lines
end

function keybindings_service.new(args)
  args = args or {}
  local mp = args.mp
  local filesystem = args.filesystem
  local toast = args.toast
  local service = {
    entries = {},
    custom_count = 0,
    last_error = nil
  }

  local function resolve_input_conf_path()
    if args.input_conf_path and args.input_conf_path ~= "" then
      return args.input_conf_path
    end
    if mp and mp.command_native then
      local ok, expanded = pcall(mp.command_native, {"expand-path", "~~home/input.conf"})
      if ok and type(expanded) == "string" and expanded ~= "" then
        if filesystem and filesystem.normalize then
          return filesystem:normalize(expanded)
        end
        return expanded
      end
    end
    if mp and mp.find_config_file then
      local found = mp.find_config_file("input.conf")
      if found and found ~= "" then return found end
    end
    return nil
  end

  local function read_file(path)
    if not path or path == "" then return nil end
    if filesystem and filesystem.read then
      return filesystem:read(path)
    end
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
  end

  local function write_file_atomic(path, contents)
    if not path or path == "" then return false, "input.conf path unavailable" end
    if filesystem and filesystem.ensure_parent then
      filesystem:ensure_parent(path)
    end
    if filesystem and filesystem.write_atomic then
      local ok = filesystem:write_atomic(path, contents)
      if ok then return true end
    end
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "wb")
    if f then
      local wrote = f:write(contents)
      f:close()
      if wrote then
        if os.rename(tmp, path) then return true end
        local direct = io.open(path, "wb")
        if direct then
          local direct_ok = direct:write(contents)
          direct:close()
          os.remove(tmp)
          if direct_ok then return true end
        end
        os.remove(tmp)
      else
        os.remove(tmp)
      end
    end
    return false, "could not write " .. tostring(path)
  end

  local function reload_input_conf(path)
    if not mp or not path or path == "" then return false end
    local ok = pcall(mp.commandv, "load-input-conf", path)
    if ok then return true end
    -- Live fallback using define-section if load-input-conf isn't available
    local contents = read_file(path) or ""
    if mp.commandv and contents ~= "" then
      local def_ok = pcall(mp.commandv, "define-section", "fluentmpv-user", contents, "force")
      if def_ok then
        pcall(mp.commandv, "enable-section", "fluentmpv-user", "allow-hide-cursor+allow-vo-dragging")
        return true
      end
    end
    return false
  end

  local function raw_bindings()
    if args.bindings then
      return args.bindings() or {}
    end
    if mp and mp.get_property_native then
      local ok, data = pcall(mp.get_property_native, "input-bindings", {})
      if ok and type(data) == "table" then return data end
    end
    return {}
  end

  local function notify_success(message)
    if toast and toast.success then
      toast:success(message, {icon = "keyboard", duration = 2.2})
    end
  end

  local function notify_error(message)
    if toast and toast.error then
      toast:error(message, {duration = 2.8})
    end
  end

  function service:input_conf_path()
    return resolve_input_conf_path()
  end

  function service:categories()
    return keybindings_service.CATEGORIES
  end

  function service:refresh()
    local conf_path = resolve_input_conf_path()
    local conf_text = read_file(conf_path) or ""
    local custom_map, custom_order = keybindings_service.parse_input_conf(conf_text)

    local best_by_key = {}
    local raw = raw_bindings()
    for index, binding in ipairs(raw) do
      if not keybindings_service.is_noisy_binding(binding) then
        local key = trim(binding.key)
        local key_id = canonical_key_id(key)
        local priority = tonumber(binding.priority) or 0
        local strong = binding.is_weak == false and 1 or 0
        local score = priority * 10000 + strong * 1000 - index / 10000
        local prev = best_by_key[key_id]
        if not prev or score > prev.score then
          best_by_key[key_id] = {
            score = score,
            binding = binding,
            key = key,
            key_id = key_id
          }
        end
      end
    end

    -- Ensure user-defined bindings in input.conf are always visible even if
    -- mpv hasn't reflected them into input-bindings yet (e.g. headless tests)
    for _, key_id in ipairs(custom_order) do
      local custom = custom_map[key_id]
      if custom and custom.cmd:lower() ~= "ignore" and not best_by_key[key_id] then
        best_by_key[key_id] = {
          score = 1e9,
          key = custom.key,
          key_id = key_id,
          binding = {
            key = custom.key,
            cmd = custom.cmd,
            comment = custom.comment,
            section = "input.conf",
            is_weak = false,
            priority = 100
          }
        }
      end
    end

    local entries = {}
    local custom_count = 0
    for key_id, info in pairs(best_by_key) do
      local binding = info.binding
      local raw_cmd = trim(binding.cmd)
      local clean_cmd, inline_comment = strip_inline_comment(raw_cmd)
      local custom_info = custom_map[key_id]
      local is_custom = custom_info ~= nil
      if is_custom then custom_count = custom_count + 1 end
      local comment = (custom_info and custom_info.comment ~= "" and custom_info.comment) or
        (inline_comment ~= "" and inline_comment) or
        trim(binding.comment or "")
      local category = keybindings_service.categorize(clean_cmd)
      local label = keybindings_service.format_label(clean_cmd, comment)
      local keycaps = keybindings_service.format_keycaps(info.key)
      local key_label = table.concat(keycaps, " + ")

      entries[#entries + 1] = {
        key = info.key,
        key_id = key_id,
        keycaps = keycaps,
        key_label = key_label,
        cmd = clean_cmd,
        raw_cmd = (custom_info and custom_info.cmd) or clean_cmd,
        label = label,
        category = category,
        comment = comment,
        custom = is_custom,
        source = is_custom and "input.conf" or tostring(binding.section or "default"),
        search_text = table.concat({
          info.key, key_label, table.concat(keycaps, " "),
          label, clean_cmd, category, comment
        }, " "):lower()
      }
    end

    table.sort(entries, function(a, b)
      if a.custom ~= b.custom then return a.custom end
      local ca, cb = CATEGORY_ORDER[a.category] or 99, CATEGORY_ORDER[b.category] or 99
      if ca ~= cb then return ca < cb end
      local la, lb = a.label:lower(), b.label:lower()
      if la ~= lb then return la < lb end
      return a.key_label:lower() < b.key_label:lower()
    end)

    self.entries = entries
    self.custom_count = custom_count
    return entries
  end

  function service:list()
    if #self.entries == 0 then
      return self:refresh()
    end
    return self.entries
  end

  function service:count()
    return #self.entries
  end

  function service:filter(query, category)
    local all = self.entries
    if #all == 0 then all = self:refresh() end

    local q = trim(query):lower()
    local cat = (category and category ~= "" and category ~= "All") and category or nil
    if q == "" and not cat then return all end

    local terms = {}
    if q ~= "" then
      for word in q:gmatch("%S+") do terms[#terms + 1] = word end
    end

    local result = {}
    for _, entry in ipairs(all) do
      if not cat or entry.category == cat then
        local matched = true
        for _, term in ipairs(terms) do
          if not entry.search_text:find(term, 1, true) then
            matched = false
            break
          end
        end
        if matched then result[#result + 1] = entry end
      end
    end
    return result
  end

  function service:rebind(entry, new_key)
    self.last_error = nil
    if type(entry) ~= "table" then
      self.last_error = "Invalid binding entry"
      return false, self.last_error
    end

    local key = trim(new_key)
    if key == "" then
      self.last_error = "Empty key"
      return false, self.last_error
    end
    local key_lower = key:lower()
    if key_lower == "esc" or key_lower == "escape" then
      self.last_error = "Rebind cancelled"
      return false, self.last_error
    end
    if NOISY_KEYS[key_lower] or keybindings_service.is_modifier_only(key) or
      key_lower:match("^mouse_") then
      self.last_error = "Cannot bind " .. key
      return false, self.last_error
    end

    local conf_path = resolve_input_conf_path()
    if not conf_path then
      self.last_error = "mpv input.conf path unavailable"
      notify_error(self.last_error)
      return false, self.last_error
    end

    local existing = read_file(conf_path)
    if not existing or trim(existing) == "" then
      existing = keybindings_service.DEFAULT_INPUT_CONF
    end

    local new_key_id = canonical_key_id(key)
    local old_key_id = entry.key_id or canonical_key_id(entry.key)
    local cmd_text = trim(entry.raw_cmd or entry.cmd)
    local new_line = key .. " " .. cmd_text

    local _, _, lines = keybindings_service.parse_input_conf(existing)
    local out = {}
    local replaced = false

    for _, line in ipairs(lines) do
      local parsed = parse_input_conf_line(line)
      if not parsed then
        out[#out + 1] = line
      elseif parsed.key_id == new_key_id then
        -- Replace existing binding on target key so no conflict remains
        if not replaced then
          out[#out + 1] = new_line
          replaced = true
        end
      elseif parsed.key_id == old_key_id and entry.custom then
        -- Move the user's customized binding from old key to new key
        if not replaced then
          local comment_suffix = parsed.comment ~= "" and (" # " .. parsed.comment) or ""
          out[#out + 1] = new_line .. comment_suffix
          replaced = true
        end
      else
        out[#out + 1] = line
      end
    end

    if not replaced then
      out[#out + 1] = new_line
    end

    local contents = table.concat(out, "\n") .. "\n"
    local ok, err = write_file_atomic(conf_path, contents)
    if not ok then
      self.last_error = err or "Failed to save input.conf"
      notify_error(self.last_error)
      return false, self.last_error
    end

    reload_input_conf(conf_path)
    self:refresh()

    local label = keybindings_service.format_key_label(key)
    notify_success("Bound \"" .. tostring(entry.label or entry.cmd or entry.key or "") .. "\" to " .. label)
    if args.on_change then args.on_change() end
    return true, {key = key, key_label = label, cmd = cmd_text}
  end

  function service:remove(entry)
    self.last_error = nil
    if type(entry) ~= "table" then return false, "Invalid binding entry" end
    local conf_path = resolve_input_conf_path()
    if not conf_path then
      self.last_error = "mpv input.conf path unavailable"
      return false, self.last_error
    end

    local existing = read_file(conf_path)
    if not existing then return false, "input.conf does not exist" end

    local target_id = entry.key_id or canonical_key_id(entry.key)
    local _, _, lines = keybindings_service.parse_input_conf(existing)
    local out = {}
    local removed = false

    for _, line in ipairs(lines) do
      local parsed = parse_input_conf_line(line)
      if parsed and parsed.key_id == target_id then
        removed = true
      else
        out[#out + 1] = line
      end
    end

    if not removed then
      return false, "Binding is not customized in input.conf"
    end

    local contents = #out > 0 and (table.concat(out, "\n") .. "\n") or ""
    local ok, err = write_file_atomic(conf_path, contents)
    if not ok then
      self.last_error = err or "Failed to update input.conf"
      notify_error(self.last_error)
      return false, self.last_error
    end

    reload_input_conf(conf_path)
    self:refresh()
    local removed_label = entry.key_label or keybindings_service.format_key_label(entry.key) or ""
    notify_success("Reset \"" .. removed_label .. "\" binding")
    if args.on_change then args.on_change() end
    return true
  end

  service.reset_binding = service.remove

  function service:restore_defaults()
    self.last_error = nil
    local conf_path = resolve_input_conf_path()
    if not conf_path then
      self.last_error = "mpv input.conf path unavailable"
      notify_error(self.last_error)
      return false, self.last_error
    end

    local ok, err = write_file_atomic(conf_path, keybindings_service.DEFAULT_INPUT_CONF)
    if not ok then
      self.last_error = err or "Failed to restore input.conf"
      notify_error(self.last_error)
      return false, self.last_error
    end

    reload_input_conf(conf_path)
    self:refresh()
    notify_success("Restored default FluentMPV keybindings")
    if args.on_change then args.on_change() end
    return true
  end

  function service:open_input_conf()
    local conf_path = resolve_input_conf_path()
    if not conf_path then
      notify_error("mpv input.conf path unavailable")
      return false
    end
    if not read_file(conf_path) then
      local ok, err = write_file_atomic(conf_path, keybindings_service.DEFAULT_INPUT_CONF)
      if not ok then
        notify_error(err or "Could not create input.conf")
        return false
      end
    end
    if filesystem and filesystem.open then
      filesystem:open(conf_path, {reveal = false}, function(ok)
        if not ok then
          notify_error("Could not open input.conf")
        end
      end)
      return true
    end
    return false
  end

  function service:run(entry)
    if type(entry) ~= "table" then return false, "Invalid binding entry" end
    local cmd = trim(entry.raw_cmd or entry.cmd)
    if cmd == "" then return false, "Empty command" end
    if not mp or not mp.command then
      return false, "mpv command API unavailable"
    end
    local ok, err = pcall(mp.command, cmd)
    if not ok then
      notify_error("Failed: " .. tostring(err))
      return false, err
    end
    return true
  end

  return service
end

return keybindings_service
