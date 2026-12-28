local utils = require "src.config.color.utils"
local theme = {}

local DEFAULT_ACCENT = "#0078D4"

local PALETTES = {
  light = {
    is_light = true,
    surface = "#F8F9FA",
    surface_container = "#F3F4F6",
    surface_dialog = "#FFFFFF",
    surface_chip = "#EAECEF",
    surface_elevated = "#FFFFFF",
    background = "#F3F4F6",
    border = "#CBD2D9",
    border_subtle = "#DFE3E8",
    backdrop = "#EFF2F5",
    on_surface = "#181C24",
    on_surface_variant = "#4A5260",
    on_surface_muted = "#6E7785",
    text = "#181C24",
    secondary_text = "#4A5260",
    hover = "#181C24",
    divider = "#181C24",
    track = "#6E7785",
    cache = "#8C95A6",
    tooltip_bg = "#1F242D",
    tooltip_fg = "#FFFFFF",
    accent = DEFAULT_ACCENT,
    on_accent = "#FFFFFF",
    error = "#C42B1C",
    success = "#0F7B0F",
    warning = "#9D5D00",
    boost = "#C75000",
    on_video = "#FFFFFF",
    logo_bg = "#FFFFFF",
    logo_outer = "#E4E9F0",
    scrim = "#0F172A",
    close_hover = "#C42B1C",
    close_hover_icon = "#FFFFFF",
    pill_alpha = "22",
    pill_dim_alpha = "38",
    hover_alpha_scale = 0.09,
    divider_alpha_scale = 0.14,
    keycap_bg = "#F1F3F6",
    keycap_fg = "#1F242D",
    keycap_border = "#C5CCD6"
  },
  dark = {
    is_light = false,
    surface = "#1B1E26",
    surface_container = "#161920",
    surface_dialog = "#1B1E26",
    surface_chip = "#262B36",
    surface_elevated = "#222630",
    background = "#12141A",
    border = "#343B4A",
    border_subtle = "#2A303D",
    backdrop = "#0B0D12",
    on_surface = "#F2F4F8",
    on_surface_variant = "#B4BDCB",
    on_surface_muted = "#848FA2",
    text = "#F2F4F8",
    secondary_text = "#B4BDCB",
    hover = "#FFFFFF",
    divider = "#FFFFFF",
    track = "#5A6475",
    cache = "#8E99AD",
    tooltip_bg = "#F2F4F8",
    tooltip_fg = "#12141A",
    accent = DEFAULT_ACCENT,
    on_accent = "#FFFFFF",
    error = "#FF6B6B",
    success = "#4ADE80",
    warning = "#FBBF24",
    boost = "#FB923C",
    on_video = "#FFFFFF",
    logo_bg = "#1B1E26",
    logo_outer = "#282D3A",
    scrim = "#05070A",
    close_hover = "#C42B1C",
    close_hover_icon = "#FFFFFF",
    pill_alpha = "32",
    pill_dim_alpha = "48",
    hover_alpha_scale = 0.14,
    divider_alpha_scale = 0.15,
    keycap_bg = "#2A2F3B",
    keycap_fg = "#E6EAF2",
    keycap_border = "#3E4656"
  }
}

local function normalize_mode(value)
  local mode = tostring(value or "light"):lower()
  if mode == "dark" then return "dark" end
  return "light"
end

local function normalize_hex(value)
  if type(value) ~= "string" then return nil end
  local hex = value:match("^#?(%x%x%x%x%x%x)$")
  if not hex then return nil end
  return "#" .. hex:upper()
end

local function contrast_on_accent(hex)
  local rgb = utils.hexToRgb(hex)
  local lstar = utils.lstarFromRgb(rgb[1], rgb[2], rgb[3])
  return lstar > 62 and "#12141A" or "#FFFFFF"
end

local function copy_table(source)
  local result = {}
  for key, value in pairs(source) do result[key] = value end
  return result
end

function theme.new(opts)
  local instance = {}
  local active_opts = opts or {}
  local active_mode = normalize_mode(active_opts.theme)
  local active_palette = copy_table(PALETTES[active_mode])

  local function rebuild()
    active_mode = normalize_mode(active_opts.theme)
    active_palette = copy_table(PALETTES[active_mode])
    local accent = normalize_hex(active_opts.accent_color) or DEFAULT_ACCENT
    active_palette.accent = accent
    active_palette.on_accent = contrast_on_accent(accent)
  end

  rebuild()

  function instance:refresh(new_opts)
    if new_opts ~= nil then active_opts = new_opts end
    rebuild()
    return active_palette
  end

  function instance:mode()
    local opt_mode = normalize_mode(active_opts.theme)
    if opt_mode ~= active_mode then rebuild() end
    return active_mode
  end

  function instance:is_light()
    return self:mode() == "light"
  end

  function instance:current()
    self:mode()
    return active_palette
  end

  function instance:color(key)
    local palette = self:current()
    local value = palette[key]
    if value ~= nil then return value end
    return PALETTES.light[key]
  end

  function instance:set_mode(new_mode)
    active_opts.theme = normalize_mode(new_mode)
    rebuild()
    return active_mode
  end

  return instance
end

theme.palettes = PALETTES
theme.default_accent = DEFAULT_ACCENT

return theme
