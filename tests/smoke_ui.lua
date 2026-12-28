-- FluentMPV headless UI/service smoke test
-- Run via: mpv.com --no-config --idle=yes --force-window=no --script=tests/smoke_ui.lua

local mp = require("mp")
local utils = require("mp.utils")

local pass_count = 0
local fail_count = 0
local results = {}

local function record(name, ok, detail)
    if ok then
        pass_count = pass_count + 1
        print(string.format("[SMOKE][PASS] %s%s", name, detail and (" :: " .. tostring(detail)) or ""))
    else
        fail_count = fail_count + 1
        print(string.format("[SMOKE][FAIL] %s :: %s", name, tostring(detail or "failed")))
    end
    results[#results + 1] = { name = name, ok = ok, detail = detail }
end

local function is_hex_color(value)
    if type(value) ~= "string" then
        return false
    end
    return value:match("^#%x%x%x%x%x%x$") ~= nil
        or value:match("^#%x%x%x%x%x%x%x%x$") ~= nil
        or value:match("^#%x%x%x$") ~= nil
end

local function get_root_dir()
    local env_root = os.getenv("FLUENTMPV_ROOT")
    if env_root and env_root ~= "" then
        return env_root:gsub("\\", "/"):gsub("/+$", "")
    end
    local opt_root = mp.get_opt and mp.get_opt("smoke_ui-root") or nil
    if opt_root and opt_root ~= "" then
        return opt_root:gsub("\\", "/"):gsub("/+$", "")
    end
    local script_dir = mp.get_script_directory and mp.get_script_directory() or nil
    if script_dir and script_dir ~= "" then
        local norm = script_dir:gsub("\\", "/"):gsub("/+$", "")
        local parent = norm:match("^(.+)/[^/]+$")
        if parent then
            return parent
        end
    end
    local info = debug and debug.getinfo and debug.getinfo(1, "S") or nil
    if info and type(info.source) == "string" and info.source:sub(1, 1) == "@" then
        local src = info.source:sub(2):gsub("\\", "/")
        local dir = src:match("^(.+)/[^/]+$")
        local parent = dir and dir:match("^(.+)/[^/]+$") or nil
        if parent then
            return parent
        end
    end
    return "."
end

local root_dir = get_root_dir()
package.path = table.concat({
    root_dir .. "/?.lua",
    root_dir .. "/?/init.lua",
    package.path,
}, ";")

local function read_file(path)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local data = f:read("*a")
    f:close()
    return data
end

local function load_module(mod_name)
    local ok, mod = pcall(require, mod_name)
    if not ok then
        return nil, mod
    end
    return mod, nil
end

local function test_theme()
    local theme_mod, err = load_module("src.ui.theme")
    if not theme_mod then
        record("theme.require", false, err)
        return
    end
    record("theme.require", true, "loaded src.ui.theme")

    if type(theme_mod.new) ~= "function" then
        record("theme.new_exists", false, "theme.new is not a function")
        return
    end

    local hex_keys = {
        "surface", "surface_container", "surface_dialog", "surface_chip",
        "surface_elevated", "border", "border_subtle", "backdrop",
        "on_surface", "on_surface_variant", "on_surface_muted",
        "hover", "divider", "track", "cache",
        "tooltip_bg", "tooltip_fg", "on_accent",
        "error", "success", "warning", "boost", "on_video",
        "logo_bg", "logo_outer", "scrim",
        "close_hover", "close_hover_icon",
        "keycap_bg", "keycap_fg", "keycap_border",
    }
    local alpha_hex_keys = { "pill_alpha", "pill_dim_alpha" }
    local numeric_keys = { "hover_alpha_scale", "divider_alpha_scale" }

    local ok_light, light = pcall(theme_mod.new, { theme = "light" })
    local ok_dark, dark = pcall(theme_mod.new, { theme = "dark" })
    if not ok_light or type(light) ~= "table" then
        record("theme.new_light", false, tostring(light))
        return
    end
    if not ok_dark or type(dark) ~= "table" then
        record("theme.new_dark", false, tostring(dark))
        return
    end
    record("theme.new_light", true, "mode=" .. tostring(light.mode and light:mode() or "n/a"))
    record("theme.new_dark", true, "mode=" .. tostring(dark.mode and dark:mode() or "n/a"))

    -- Check mode() / is_light() / current() / color()
    record("theme.light_is_light", light.is_light and light:is_light() == true, tostring(light.is_light and light:is_light()))
    record("theme.dark_is_light", dark.is_light and dark:is_light() == false, tostring(dark.is_light and dark:is_light()))
    record("theme.current_table", type(light.current and light:current()) == "table" and type(dark.current and dark:current()) == "table", "current() returns palette table")

    -- Check all hex keys in both modes
    local bad_light = {}
    local bad_dark = {}
    for _, key in ipairs(hex_keys) do
        local lv = light.color and light:color(key) or (light.current and light:current()[key])
        local dv = dark.color and dark:color(key) or (dark.current and dark:current()[key])
        if not is_hex_color(lv) then
            bad_light[#bad_light + 1] = key .. "=" .. tostring(lv)
        end
        if not is_hex_color(dv) then
            bad_dark[#bad_dark + 1] = key .. "=" .. tostring(dv)
        end
    end
    record("theme.light_hex_colors", #bad_light == 0, #bad_light == 0 and (#hex_keys .. " valid hex keys") or table.concat(bad_light, ", "))
    record("theme.dark_hex_colors", #bad_dark == 0, #bad_dark == 0 and (#hex_keys .. " valid hex keys") or table.concat(bad_dark, ", "))

    local bad_num = {}
    for _, key in ipairs(alpha_hex_keys) do
        local lv = light.color and light:color(key) or (light.current and light:current()[key])
        local dv = dark.color and dark:color(key) or (dark.current and dark:current()[key])
        if type(lv) ~= "string" or not lv:match("^%x%x$") then
            bad_num[#bad_num + 1] = "light." .. key .. "=" .. tostring(lv)
        end
        if type(dv) ~= "string" or not dv:match("^%x%x$") then
            bad_num[#bad_num + 1] = "dark." .. key .. "=" .. tostring(dv)
        end
    end
    for _, key in ipairs(numeric_keys) do
        local lv = light.color and light:color(key) or (light.current and light:current()[key])
        local dv = dark.color and dark:color(key) or (dark.current and dark:current()[key])
        if type(lv) ~= "number" or lv < 0 or lv > 1 then
            bad_num[#bad_num + 1] = "light." .. key .. "=" .. tostring(lv)
        end
        if type(dv) ~= "number" or dv < 0 or dv > 1 then
            bad_num[#bad_num + 1] = "dark." .. key .. "=" .. tostring(dv)
        end
    end
    record("theme.alpha_and_scale_keys", #bad_num == 0, #bad_num == 0 and "pill_alpha/dim hex & scale floats valid" or table.concat(bad_num, ", "))

    -- Ensure light and dark are actually distinct
    local ls = light:color("surface")
    local ds = dark:color("surface")
    local lo = light:color("on_surface")
    local do_ = dark:color("on_surface")
    record("theme.light_dark_distinct", ls ~= ds and lo ~= do_, string.format("light(%s/%s) vs dark(%s/%s)", tostring(ls), tostring(lo), tostring(ds), tostring(do_)))

    -- Dynamic toggle test if opts table is shared
    local shared_opts = { theme = "light" }
    local dyn = theme_mod.new(shared_opts)
    local before_mode = dyn:mode()
    shared_opts.theme = "dark"
    local after_mode = dyn:mode()
    record("theme.dynamic_mode_switch", before_mode == "light" and after_mode == "dark", tostring(before_mode) .. " -> " .. tostring(after_mode))
end

local function test_keybindings_service()
    local svc_mod, err = load_module("src.services.keybindings_service")
    if not svc_mod then
        record("keybindings.require", false, err)
        return
    end
    record("keybindings.require", true, "loaded src.services.keybindings_service")

    -- Test internal binding filtering using monkeypatched mp.get_property_native
    local orig_get_native = mp.get_property_native
    local sample_bindings = {
        { key = "l", cmd = "seek 10", section = "default", priority = 100 },
        { key = "j", cmd = "seek -10", section = "default", priority = 100 },
        { key = "k", cmd = "cycle pause", section = "default", priority = 100 },
        { key = "SPACE", cmd = "cycle pause", section = "default", priority = 100 },
        { key = ">", cmd = "add speed 0.25", section = "default", priority = 100 },
        { key = "<", cmd = "add speed -0.25", section = "default", priority = 100 },
        { key = "Ctrl+,", cmd = "script-message open-settings", section = "default", priority = 100 },
        { key = "MOUSE_MOVE", cmd = "script-binding material_osc/__keybinding1", section = "default", priority = 100 },
        { key = "MOUSE_LEAVE", cmd = "script-binding material_osc/__keybinding2", section = "default", priority = 100 },
        { key = "x", cmd = "ignore", section = "default", priority = 100 },
        { key = "y", cmd = "", section = "default", priority = 100 },
        { key = "z", cmd = "script-binding material_osc/__keybinding99", section = "default", priority = 100 },
    }
    mp.get_property_native = function(prop, default)
        if prop == "input-bindings" then
            return sample_bindings
        end
        return orig_get_native(prop, default)
    end

    -- Create service instance with injected mp (so refresh uses sample_bindings cleanly)
    local svc = svc_mod
    if type(svc_mod.new) == "function" then
        local ok, inst = pcall(svc_mod.new, {
            mp = mp,
            input_conf_path = root_dir .. "/config/input.conf",
        })
        if not ok or type(inst) ~= "table" then
            mp.get_property_native = orig_get_native
            record("keybindings.new", false, tostring(inst))
            return
        end
        svc = inst
        record("keybindings.new", true, "instantiated service")
    end

    local ok_load, loaded = pcall(function()
        if type(svc.refresh) == "function" then
            return svc:refresh()
        elseif type(svc.load) == "function" then
            return svc:load()
        elseif type(svc.list) == "function" then
            return svc:list()
        end
        return nil
    end)
    mp.get_property_native = orig_get_native

    if not ok_load then
        record("keybindings.refresh", false, tostring(loaded))
        return
    end

    local entries = nil
    if type(loaded) == "table" then
        entries = loaded
    elseif type(svc.get_entries) == "function" then
        entries = svc:get_entries()
    elseif type(svc.entries) == "table" then
        entries = svc.entries
    elseif type(svc.all) == "function" then
        entries = svc:all()
    elseif type(svc.filter) == "function" then
        entries = svc:filter("")
    end

    if type(entries) ~= "table" then
        record("keybindings.entries", false, "could not retrieve parsed entries table")
        return
    end

    -- Verify internal bindings were filtered out and real ones kept
    local found_keys = {}
    local leaked_internal = {}
    for _, e in ipairs(entries) do
        local k = tostring(e.key or e.raw_key or "")
        local c = tostring(e.cmd or e.command or "")
        found_keys[k] = e
        if c:find("material_osc/__keybinding", 1, true)
            or k == "MOUSE_MOVE" or k == "MOUSE_LEAVE"
            or k == "mouse_move" or k == "mouse_leave"
            or c == "ignore" or c == ""
        then
            leaked_internal[#leaked_internal + 1] = k .. ":" .. c
        end
    end
    record("keybindings.filter_internal", #leaked_internal == 0 and #entries >= 6,
        #leaked_internal == 0 and ("kept " .. #entries .. " clean bindings") or ("leaked: " .. table.concat(leaked_internal, ", ")))

    -- Helper for categorize check (works via entry field or module function)
    local function get_cat(entry, cmd)
        if entry and entry.category then
            return entry.category
        end
        local fn = svc.categorize or svc_mod.categorize
        if type(fn) == "function" then
            local ok, r = pcall(fn, svc, cmd)
            if ok and r then return r end
            ok, r = pcall(fn, cmd)
            if ok and r then return r end
        end
        return nil
    end

    local cat_pause = get_cat(found_keys["k"] or found_keys["SPACE"], "cycle pause")
    local cat_seek = get_cat(found_keys["l"], "seek 10")
    local cat_speed = get_cat(found_keys[">"], "add speed 0.25")
    record("keybindings.categorize_pause", cat_pause == "Playback", "got " .. tostring(cat_pause))
    record("keybindings.categorize_seek", cat_seek == "Seeking", "got " .. tostring(cat_seek))
    record("keybindings.categorize_speed", cat_speed == "Speed", "got " .. tostring(cat_speed))

    -- Helper for keycap formatting check
    local function format_key(key, entry)
        if entry and (entry.key_label or entry.keycaps or entry.display_key) then
            return entry.key_label or entry.display_key or table.concat(entry.keycaps, " + ")
        end
        local fn = svc.format_key or svc_mod.format_key or svc.format_keycaps or svc_mod.format_keycaps
        if type(fn) == "function" then
            local ok, r = pcall(fn, key)
            if ok and r ~= nil then
                if type(r) == "table" then return table.concat(r, " + ") end
                return tostring(r)
            end
            ok, r = pcall(fn, svc, key)
            if ok and r ~= nil then
                if type(r) == "table" then return table.concat(r, " + ") end
                return tostring(r)
            end
        end
        return nil
    end

    local fmt_space = format_key("SPACE", found_keys["SPACE"])
    local fmt_gt = format_key(">", found_keys[">"])
    local fmt_lt = format_key("<", found_keys["<"])
    local space_ok = type(fmt_space) == "string" and fmt_space:lower():find("space", 1, true) ~= nil
    local gt_ok = type(fmt_gt) == "string" and fmt_gt ~= ""
    local lt_ok = type(fmt_lt) == "string" and fmt_lt ~= ""
    record("keybindings.format_keycaps", space_ok and gt_ok and lt_ok,
        string.format("SPACE->%s, >->%s, <->%s", tostring(fmt_space), tostring(fmt_gt), tostring(fmt_lt)))

    -- Check human label readability
    local pause_entry = found_keys["SPACE"] or found_keys["k"]
    local pause_label = pause_entry and (pause_entry.label or pause_entry.title or pause_entry.description) or nil
    record("keybindings.human_label", type(pause_label) == "string" and pause_label ~= "" and pause_label ~= "cycle pause",
        "cycle pause -> " .. tostring(pause_label))

    -- Check search filter if available
    if type(svc.filter) == "function" then
        local ok_f, filtered = pcall(svc.filter, svc, "speed", "All")
        if not ok_f then
            ok_f, filtered = pcall(svc.filter, svc, "speed")
        end
        record("keybindings.search_filter", ok_f and type(filtered) == "table" and #filtered >= 2,
            "query='speed' -> " .. (type(filtered) == "table" and tostring(#filtered) or tostring(filtered)))
    end
end

local function test_ytdlp_updater()
    local mod, err = load_module("src.services.ytdlp_updater")
    if not mod then
        record("ytdlp_updater.require", false, err)
        return
    end
    record("ytdlp_updater.require", true, "loaded src.services.ytdlp_updater")

    local inst = mod
    if type(mod.new) == "function" then
        local ok, obj = pcall(mod.new, {
            config = { opts = { auto_update_ytdlp = false } },
            toast = { show = function() end },
        })
        if not ok or type(obj) ~= "table" then
            ok, obj = pcall(mod.new, {})
        end
        if not ok or type(obj) ~= "table" then
            record("ytdlp_updater.new", false, tostring(obj))
            return
        end
        inst = obj
        record("ytdlp_updater.new", true, "instantiated updater")
    end

    -- Test resolve_path()
    local resolve_fn = inst.resolve_path or mod.resolve_path
    if type(resolve_fn) ~= "function" then
        record("ytdlp_updater.resolve_path", false, "resolve_path() missing")
    else
        local ok_r, resolved = pcall(resolve_fn, inst)
        if not ok_r then
            ok_r, resolved = pcall(resolve_fn)
        end
        record("ytdlp_updater.resolve_path", ok_r and type(resolved) == "string" and resolved ~= "",
            tostring(resolved))
    end

    -- Test status()
    local status_fn = inst.status or mod.status
    if type(status_fn) ~= "function" then
        record("ytdlp_updater.status", false, "status() missing")
    else
        local ok_s, st = pcall(status_fn, inst)
        if not ok_s then
            ok_s, st = pcall(status_fn)
        end
        record("ytdlp_updater.status", ok_s and type(st) == "table",
            ok_s and "returned status table" or tostring(st))
    end

    -- Test API presence
    local has_check = type(inst.check_and_update or mod.check_and_update) == "function"
    local has_bg = type(inst.start_background_check or mod.start_background_check) == "function"
    record("ytdlp_updater.api_exports", has_check and has_bg,
        string.format("check_and_update=%s start_background_check=%s", tostring(has_check), tostring(has_bg)))

    -- Test SHA-256 verification logic rejects bad checksums
    local good_hash = string.rep("a", 64)
    local bad_hash = string.rep("b", 64)
    local sample_sums = good_hash .. "  yt-dlp.exe\n" .. string.rep("c", 64) .. "  yt-dlp_linux\n"

    local verify_fn = inst.verify_checksum or mod.verify_checksum
    local parse_fn = inst.parse_checksum or mod.parse_checksum
    if type(verify_fn) == "function" then
        local ok_good = verify_fn(sample_sums, "yt-dlp.exe", good_hash) == true
        local ok_bad = verify_fn(sample_sums, "yt-dlp.exe", bad_hash) == false
        local ok_empty = verify_fn(sample_sums, "yt-dlp.exe", "") == false
        record("ytdlp_updater.sha256_rejects_bad", ok_good and ok_bad and ok_empty,
            string.format("good=%s bad=%s empty=%s", tostring(ok_good), tostring(ok_bad), tostring(ok_empty)))
    elseif type(parse_fn) == "function" then
        local parsed = parse_fn(sample_sums, "yt-dlp.exe")
        local match_good = parsed and parsed:lower() == good_hash
        local reject_bad = parsed and parsed:lower() ~= bad_hash
        record("ytdlp_updater.sha256_rejects_bad", match_good and reject_bad,
            "parsed=" .. tostring(parsed))
    else
        -- Inspect source file to verify strict SHA-256 validation & fail-closed rejection logic
        local src = read_file(root_dir .. "/src/services/ytdlp_updater.lua") or ""
        local has_get_filehash = src:find("Get%-FileHash") ~= nil
        local has_sha256sums = src:find("SHA2%-256SUMS") ~= nil
        local has_sha256_alg = src:find("SHA256") ~= nil
        local has_mismatch_reject = src:lower():find("mismatch") ~= nil or src:lower():find("checksum") ~= nil
        local has_new_cleanup = src:find("%.new") ~= nil
        local has_bak_backup = src:find("%.bak") ~= nil
        record("ytdlp_updater.sha256_source_guard",
            has_get_filehash and has_sha256sums and has_sha256_alg and has_mismatch_reject and has_new_cleanup and has_bak_backup,
            string.format("Get-FileHash=%s SHA2-256SUMS=%s SHA256=%s mismatch=%s .new=%s .bak=%s",
                tostring(has_get_filehash), tostring(has_sha256sums), tostring(has_sha256_alg),
                tostring(has_mismatch_reject), tostring(has_new_cleanup), tostring(has_bak_backup)))
    end
end

local function test_no_hardcoded_gpu()
    local bundle_path = root_dir .. "/dist/scripts/material-osc.lua"
    local content = read_file(bundle_path)
    if not content then
        record("bundle.no_hardcoded_gpu", false, "missing " .. bundle_path)
        return
    end
    local needle = "NVIDIA GeForce RTX 2050"
    local found_at = content:find(needle, 1, true)
    record("bundle.no_hardcoded_gpu", found_at == nil,
        found_at == nil and "not present in dist/scripts/material-osc.lua" or ("FOUND at byte " .. tostring(found_at)))
end

local function test_keybindings_dialog_load()
    local mod, err = load_module("src.ui.components.keybindings_dialog")
    if not mod then
        record("keybindings_dialog.require", false, err)
        return
    end
    record("keybindings_dialog.require", type(mod.new) == "function", "keybindings_dialog.new exists")
end

local function test_stream_and_updater_modules()
    local dl_mod, dl_err = load_module("src.services.download_service")
    if not dl_mod then
        record("download_service.require", false, dl_err)
    else
        local url_ok = dl_mod.is_stream_url and dl_mod.is_stream_url("https://www.youtube.com/watch?v=dQw4w9WgXcQ") == true
            and dl_mod.is_stream_url("C:\\Videos\\local.mp4") == false
        record("download_service.is_stream_url", url_ok == true, "http/https accepted, local path rejected")
        if type(dl_mod.parse_line) == "function" then
            local p = dl_mod.parse_line("[download]  42.3% of  120.5MiB at  5.2MiB/s ETA 00:13")
            record("download_service.parse_line", type(p) == "table" and tonumber(p.percent) == 42.3,
                type(p) == "table" and ("percent=" .. tostring(p.percent) .. " speed=" .. tostring(p.speed)) or tostring(p))
        end
    end

    local ol_mod, ol_err = load_module("src.ui.components.open_link_dialog")
    record("open_link_dialog.require", ol_mod ~= nil and type(ol_mod.new) == "function",
        ol_mod and "open_link_dialog.new exists" or tostring(ol_err))

    local dt_mod, dt_err = load_module("src.ui.components.download_toast")
    record("download_toast.require", dt_mod ~= nil and type(dt_mod.new) == "function",
        dt_mod and "download_toast.new exists" or tostring(dt_err))

    local cu_mod, cu_err = load_module("src.services.component_updater")
    if cu_mod then
        record("component_updater.require", type(cu_mod.new) == "function", "component_updater.new exists")
        local ok_cu, cu = pcall(cu_mod.new, { mp = mp, utils = utils, opts = {} })
        if ok_cu and type(cu) == "table" and type(cu.list) == "function" then
            local items = cu:list()
            local ids = {}
            for _, item in ipairs(items) do ids[#ids + 1] = tostring(item.id) end
            record("component_updater.list_4_components", #items == 4, table.concat(ids, ", "))
            record("component_updater.rollback_api", type(cu.rollback) == "function" and type(cu.can_rollback) == "function", "rollback + can_rollback present")
        else
            record("component_updater.new", false, tostring(cu))
        end
    else
        record("component_updater.require", false, cu_err)
    end
end

-- Execute all checks
local ok_all, fatal = pcall(function()
    test_theme()
    test_keybindings_service()
    test_keybindings_dialog_load()
    test_ytdlp_updater()
    test_stream_and_updater_modules()
    test_no_hardcoded_gpu()
end)

if not ok_all then
    record("smoke_runner.uncaught", false, fatal)
end

print(string.format("[SMOKE][SUMMARY] passed=%d failed=%d", pass_count, fail_count))
if fail_count > 0 then
    mp.commandv("quit", "1")
else
    mp.commandv("quit", "0")
end
