local ytdlp_updater = {}
local windows_command = require "src.platform.windows_command"

local REPOSITORY = "yt-dlp/yt-dlp"
local API_URL = "https://api.github.com/repos/" .. REPOSITORY .. "/releases/latest"
local CHECK_INTERVAL_SECONDS = 24 * 60 * 60
local STATE_FILENAME = "ytdlp-updater-state.json"

local function trim(value)
  return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function is_file(filesystem, path)
  if not path or path == "" then return false end
  if path:find("~~", 1, true) then return false end
  if filesystem and filesystem.info then
    local info = filesystem:info(path)
    return info ~= nil and info.is_dir ~= true
  end
  local f = io.open(path, "rb")
  if f then
    f:close()
    return true
  end
  return false
end

local function expand_path(mp_api, path)
  if not mp_api or not mp_api.command_native then return nil end
  local ok, expanded = pcall(mp_api.command_native, {"expand-path", path})
  if ok and type(expanded) == "string" and expanded ~= "" and
    not expanded:find("~~", 1, true) then
    return expanded
  end
  return nil
end

local function normalize_path(filesystem, path)
  if not path or path == "" then return path end
  if filesystem and filesystem.normalize then
    return filesystem:normalize(path)
  end
  return path
end

function ytdlp_updater.find_binary(mp_api, filesystem, is_windows)
  if is_windows == nil then
    is_windows = package.config:sub(1, 1) == "\\"
  end
  local exe_name = is_windows and "yt-dlp.exe" or "yt-dlp"

  -- 1. ~~home/yt-dlp.exe (portable_config or user mpv config dir)
  local home_candidate = expand_path(mp_api, "~~home/" .. exe_name)
  if is_file(filesystem, home_candidate) then
    return normalize_path(filesystem, home_candidate), home_candidate
  end

  -- 2. Beside mpv.exe (if mpv supports ~~exe_dir)
  local exe_dir_candidate = expand_path(mp_api, "~~exe_dir/" .. exe_name)
  if is_file(filesystem, exe_dir_candidate) then
    return normalize_path(filesystem, exe_dir_candidate), exe_dir_candidate
  end

  -- 3. Fallback via mp.find_config_file
  if mp_api and mp_api.find_config_file then
    local ok, found = pcall(mp_api.find_config_file, exe_name)
    if ok and is_file(filesystem, found) then
      return normalize_path(filesystem, found), found
    end
  end

  -- 4. Fallback to PATH
  return "yt-dlp", nil
end

function ytdlp_updater.parse_version(text)
  text = trim(text)
  -- yt-dlp versions look like "2026.03.17" or "2026.03.17.123456"
  local tag = text:match("[vV]?(%d%d%d%d%.%d%d?%.%d%d?%.?%d*)")
  if tag then return tag end
  local simple = text:match("^[vV]?(%d[%d%.%-_%w]*)$")
  return simple
end

local function version_parts(value)
  local parts = {}
  value = tostring(value or ""):gsub("^[vV]", "")
  for part in value:gmatch("%d+") do
    parts[#parts + 1] = tonumber(part) or 0
  end
  return parts
end

function ytdlp_updater.is_newer_version(latest, current)
  local left, right = version_parts(latest), version_parts(current)
  if #left == 0 then return false end
  if #right == 0 then return true end
  local count = math.max(#left, #right)
  for index = 1, count do
    local a, b = left[index] or 0, right[index] or 0
    if a ~= b then return a > b end
  end
  return false
end

function ytdlp_updater.parse_checksum(sums_content, target_filename)
  if type(sums_content) ~= "string" or not target_filename then return nil end
  local needle = target_filename:lower()
  for line in (sums_content .. "\n"):gmatch("(.-)\n") do
    local hash, name = line:match("^%s*(%x+)%s+%*?(%S+)%s*$")
    if hash and #hash == 64 and name:lower() == needle then
      return hash:lower()
    end
  end
  return nil
end

function ytdlp_updater.verify_checksum(sums_content, target_filename, actual_hash)
  if type(actual_hash) ~= "string" then return false, "Missing SHA-256 hash" end
  local normalized = trim(actual_hash):lower()
  if #normalized ~= 64 or not normalized:match("^%x+$") then
    return false, "Invalid SHA-256 hash format"
  end
  local expected = ytdlp_updater.parse_checksum(sums_content, target_filename)
  if not expected then
    return false, "Checksum entry missing for " .. tostring(target_filename)
  end
  if expected ~= normalized then
    return false, "SHA-256 mismatch"
  end
  return true, expected
end

function ytdlp_updater.new(args)
  local mp_api = args.mp
  local utils = args.utils
  local msg = args.msg
  local filesystem = args.filesystem
  local process = args.process
  local runtime = args.runtime
  local opts = args.opts or {}
  local is_windows = runtime and runtime.is_windows or (package.config:sub(1, 1) == "\\")
  local exe_name = is_windows and "yt-dlp.exe" or "yt-dlp"

  local state_path = expand_path(mp_api, "~~home/" .. STATE_FILENAME)
  local state = {
    status = "idle",
    installed_version = nil,
    latest_version = nil,
    last_check = 0,
    last_update = 0,
    last_error = nil,
    pending_swap = false,
    busy = false,
    binary_path = nil
  }

  local service = {}

  local function notify_render()
    if args.render then args.render() end
  end

  local function toast_info(text)
    if args.toast and args.toast.info then
      args.toast:info(text, {icon = "download", duration = 3})
    elseif args.toast and args.toast.success then
      args.toast:success(text, {icon = "download", duration = 3})
    end
  end

  local function toast_success(text)
    if args.toast and args.toast.success then
      args.toast:success(text, {icon = "check_circle", duration = 3.5})
    end
  end

  local function toast_error(text)
    if args.toast and args.toast.error then
      args.toast:error(text, {duration = 4})
    end
  end

  local function load_state()
    if not state_path or not filesystem then return end
    local raw = filesystem:read(state_path)
    if not raw or raw == "" or not utils or not utils.parse_json then return end
    local parsed = utils.parse_json(raw)
    if type(parsed) ~= "table" then return end
    state.last_check = tonumber(parsed.last_check) or 0
    state.last_update = tonumber(parsed.last_update) or 0
    state.installed_version = type(parsed.installed_version) == "string" and
      parsed.installed_version or nil
    state.latest_version = type(parsed.latest_version) == "string" and
      parsed.latest_version or nil
    state.last_error = type(parsed.last_error) == "string" and
      parsed.last_error or nil
    state.pending_swap = parsed.pending_swap == true
    if type(parsed.status) == "string" and parsed.status ~= "" and
      parsed.status ~= "checking" and parsed.status ~= "downloading" and
      parsed.status ~= "verifying" and parsed.status ~= "updating" then
      state.status = parsed.status
    end
  end

  local function save_state()
    if not state_path or not filesystem or not utils or not utils.format_json then
      return
    end
    local payload = utils.format_json({
      last_check = state.last_check,
      last_update = state.last_update,
      installed_version = state.installed_version or "",
      latest_version = state.latest_version or "",
      last_error = state.last_error or "",
      pending_swap = state.pending_swap == true,
      status = state.status
    })
    if payload then
      filesystem:write_atomic(state_path, payload)
    end
  end

  function service:resolve_path()
    local resolved, absolute = ytdlp_updater.find_binary(mp_api, filesystem, is_windows)
    state.binary_path = resolved
    return resolved, absolute
  end

  local function update_target_path()
    local _, absolute = service:resolve_path()
    if absolute then return absolute end
    local home_dir = expand_path(mp_api, "~~home")
    if home_dir and home_dir ~= "" then
      return normalize_path(filesystem, filesystem:join(home_dir, exe_name))
    end
    return nil
  end

  local function set_error(message, notify)
    state.busy = false
    state.status = "error"
    state.last_error = tostring(message or "Unknown update error")
    if msg then msg.warn("yt-dlp updater: " .. state.last_error) end
    save_state()
    if notify then toast_error("yt-dlp update failed: " .. state.last_error) end
    notify_render()
  end

  local function cleanup_staging(staging_path)
    if staging_path and filesystem and is_file(filesystem, staging_path) then
      filesystem:remove(staging_path)
    end
  end

  local function try_swap_sync(staging_path, target_path)
    if not is_file(filesystem, staging_path) then return false, "staging missing" end
    local backup_path = target_path .. ".bak"
    local had_target = is_file(filesystem, target_path)

    if had_target then
      if is_file(filesystem, backup_path) then
        filesystem:remove(backup_path)
      end
      if not filesystem:rename(target_path, backup_path) then
        return false, "target locked"
      end
    end

    if not filesystem:rename(staging_path, target_path) then
      if had_target then
        filesystem:rename(backup_path, target_path)
      end
      return false, "rename failed"
    end

    state.pending_swap = false
    return true
  end

  local function try_pending_swap(silent)
    local target_path = update_target_path()
    if not target_path then return false end
    local staging_path = target_path .. ".new"
    if not is_file(filesystem, staging_path) then
      if state.pending_swap then
        state.pending_swap = false
        save_state()
      end
      return false
    end

    local ok, reason = try_swap_sync(staging_path, target_path)
    if ok then
      state.status = "up_to_date"
      state.last_error = nil
      state.last_update = os.time()
      save_state()
      if msg then msg.info("yt-dlp updater: applied pending update to " .. target_path) end
      if not silent then toast_success("yt-dlp pending update applied") end
      notify_render()
      return true
    end
    if msg then msg.verbose("yt-dlp updater: pending swap deferred (" .. tostring(reason) .. ")") end
    return false
  end

  local function run_ps(script, arguments, callback)
    if not is_windows or not process then
      callback(false, {stderr = "PowerShell unavailable"})
      return
    end
    local cmd = windows_command.powershell(script, arguments)
    process:run_async(cmd, {playback_only = false}, callback)
  end

  local function fetch_installed_version(binary, callback)
    if not process then
      callback(nil)
      return
    end
    process:run_async({binary, "--version"}, {playback_only = false}, function(ok, result)
      if ok and result and result.stdout then
        local ver = ytdlp_updater.parse_version(result.stdout)
        if ver then
          state.installed_version = ver
          callback(ver)
          return
        end
      end
      callback(nil)
    end)
  end

  local function finalize_swap(staging_path, target_path, new_version, notify)
    state.status = "updating"
    notify_render()

    local ok, reason = try_swap_sync(staging_path, target_path)
    if ok then
      state.busy = false
      state.status = "up_to_date"
      state.installed_version = new_version or state.installed_version
      state.latest_version = new_version or state.latest_version
      state.last_update = os.time()
      state.last_error = nil
      state.pending_swap = false
      save_state()
      if msg then
        msg.info("yt-dlp updated successfully to " .. tostring(state.installed_version))
      end
      toast_success("yt-dlp updated to " .. tostring(state.installed_version or "latest"))
      notify_render()
      return
    end

    if reason == "target locked" then
      -- Never break active playback; apply on next startup or shutdown.
      state.busy = false
      state.status = "pending_restart"
      state.pending_swap = true
      state.last_error = nil
      save_state()
      if msg then
        msg.info("yt-dlp update staged at " .. staging_path ..
          "; will apply on next launch/exit")
      end
      toast_info("yt-dlp update ready — applies on restart")
      notify_render()
      return
    end

    cleanup_staging(staging_path)
    set_error("Could not install update (" .. tostring(reason) .. ")", notify)
  end

  local function sanity_test_and_install(staging_path, target_path, latest_tag, notify)
    process:run_async({staging_path, "--version"}, {playback_only = false},
      function(ok, result)
        local tested_version = ok and result and result.stdout and
          ytdlp_updater.parse_version(result.stdout) or nil
        if not ok or not tested_version then
          cleanup_staging(staging_path)
          set_error("Downloaded yt-dlp failed version check", notify)
          return
        end
        finalize_swap(staging_path, target_path, tested_version or latest_tag, notify)
      end)
  end

  local function verify_and_install(staging_path, target_path, sums_url, latest_tag, notify)
    state.status = "verifying"
    notify_render()

    local script =
      "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
      "$sums = (Invoke-WebRequest -UseBasicParsing -Uri $argument1 -TimeoutSec 30).Content; " ..
      "$hash = (Get-FileHash -LiteralPath $argument2 -Algorithm SHA256).Hash; " ..
      "Write-Output $hash; Write-Output '---FLUENT_SUMS---'; Write-Output $sums"

    run_ps(script, {sums_url, staging_path}, function(ok, result)
      if not ok or not result or not result.stdout then
        cleanup_staging(staging_path)
        set_error("Failed to download or compute SHA-256 checksum", notify)
        return
      end

      local stdout = result.stdout
      local actual_hash, sums_content =
        stdout:match("^(.-)%-%-%-FLUENT_SUMS%-%-%-(.*)$")
      if not actual_hash or not sums_content then
        cleanup_staging(staging_path)
        set_error("Unexpected checksum verification response", notify)
        return
      end

      local verified, reason = ytdlp_updater.verify_checksum(
        sums_content, exe_name, actual_hash)
      if not verified then
        cleanup_staging(staging_path)
        set_error(reason, notify)
        return
      end

      sanity_test_and_install(staging_path, target_path, latest_tag, notify)
    end)
  end

  local function download_and_verify(target_path, exe_url, sums_url, latest_tag, notify)
    local staging_path = target_path .. ".new"
    cleanup_staging(staging_path)
    if filesystem and filesystem.ensure_parent then
      filesystem:ensure_parent(target_path)
    end

    state.status = "downloading"
    state.last_error = nil
    notify_render()
    if notify then
      toast_info("Downloading yt-dlp " .. tostring(latest_tag) .. "…")
    end

    local script =
      "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
      "Invoke-WebRequest -UseBasicParsing -Uri $argument1 -OutFile $argument2 -TimeoutSec 120"

    run_ps(script, {exe_url, staging_path}, function(ok)
      if not ok or not is_file(filesystem, staging_path) then
        cleanup_staging(staging_path)
        set_error("Download failed", notify)
        return
      end
      verify_and_install(staging_path, target_path, sums_url, latest_tag, notify)
    end)
  end

  function service:status()
    local resolved = self:resolve_path()
    return {
      status = state.status,
      installed_version = state.installed_version,
      latest_version = state.latest_version,
      last_check = state.last_check,
      last_update = state.last_update,
      last_error = state.last_error,
      pending_swap = state.pending_swap,
      busy = state.busy,
      binary_path = resolved
    }
  end

  function service:check_and_update(force)
    if not is_windows then
      state.status = "idle"
      return
    end
    if state.busy then
      if force then toast_info("yt-dlp update check already in progress…") end
      return
    end
    if not force and opts.auto_update_ytdlp == false then
      return
    end

    local now = os.time()
    if not force and state.last_check > 0 and
      (now - state.last_check) >= 0 and
      (now - state.last_check) < CHECK_INTERVAL_SECONDS then
      return
    end

    local target_path = update_target_path()
    if not target_path then
      set_error("Could not determine yt-dlp target directory", force == true)
      return
    end

    state.busy = true
    state.status = "checking"
    state.last_error = nil
    notify_render()
    if force then toast_info("Checking for yt-dlp updates…") end

    local resolved = self:resolve_path()
    fetch_installed_version(resolved, function(installed_ver)
      local script =
        "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
        "$headers = @{ 'User-Agent' = 'FluentMPV-Updater' }; " ..
        "$r = Invoke-RestMethod -Uri $argument1 -Headers $headers -TimeoutSec 20; " ..
        "$r | ConvertTo-Json -Depth 4 -Compress"

      run_ps(script, {API_URL}, function(ok, result)
        state.last_check = os.time()
        if not ok or not result or not result.stdout then
          set_error("Could not reach GitHub releases API", force == true)
          return
        end

        local release = utils and utils.parse_json and utils.parse_json(result.stdout) or nil
        if type(release) ~= "table" or not release.tag_name then
          set_error("Invalid GitHub release metadata", force == true)
          return
        end

        local latest_tag = ytdlp_updater.parse_version(release.tag_name) or trim(release.tag_name)
        state.latest_version = latest_tag

        local exe_url, sums_url
        for _, asset in ipairs(release.assets or {}) do
          local name = tostring(asset.name or "")
          if name:lower() == exe_name:lower() then
            exe_url = asset.browser_download_url
          elseif name == "SHA2-256SUMS" then
            sums_url = asset.browser_download_url
          end
        end

        if installed_ver and not ytdlp_updater.is_newer_version(latest_tag, installed_ver) then
          state.busy = false
          state.status = "up_to_date"
          state.last_error = nil
          save_state()
          if force then
            toast_success("yt-dlp is up to date (" .. installed_ver .. ")")
          end
          notify_render()
          return
        end

        if not exe_url or not sums_url then
          set_error("Release assets missing yt-dlp.exe or SHA2-256SUMS", force == true)
          return
        end

        save_state()
        download_and_verify(target_path, exe_url, sums_url, latest_tag, force == true)
      end)
    end)
  end

  function service:start_background_check(delay_seconds)
    load_state()
    self:resolve_path()
    try_pending_swap(true)

    if mp_api and mp_api.register_event then
      mp_api.register_event("shutdown", function()
        if state.pending_swap then try_pending_swap(true) end
      end)
    end

    if not is_windows then return end
    if mp_api and mp_api.add_timeout then
      mp_api.add_timeout(delay_seconds or 6, function()
        -- Always grab the installed version once for the Settings UI
        if not state.installed_version then
          local resolved = self:resolve_path()
          fetch_installed_version(resolved, function()
            save_state()
            notify_render()
          end)
        end
        if opts.auto_update_ytdlp ~= false then
          self:check_and_update(false)
        end
      end)
    end
  end

  load_state()
  service:resolve_path()
  return service
end

return ytdlp_updater
