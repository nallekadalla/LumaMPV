local component_updater = {}
local windows_command = require "src.platform.windows_command"

local CHECK_INTERVAL_SECONDS = 24 * 60 * 60
local STATE_FILENAME = "component-updater-state.json"
local MPV_APPLY_SCRIPT_NAME = "apply-mpv-update.ps1"

local COMPONENT_ORDER = {"yt-dlp", "ffmpeg", "thumbfast", "mpv"}

local COMPONENT_META = {
  ["yt-dlp"] = {
    name = "yt-dlp",
    api_url = "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest",
    release_page = "https://github.com/yt-dlp/yt-dlp/releases/latest"
  },
  ffmpeg = {
    name = "FFmpeg",
    version_url = "https://www.gyan.dev/ffmpeg/builds/release-version",
    zip_url = "https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip",
    fallback_api_url = "https://api.github.com/repos/BtbN/FFmpeg-Builds/releases/latest",
    release_page = "https://www.gyan.dev/ffmpeg/builds/"
  },
  thumbfast = {
    name = "thumbfast",
    api_url = "https://api.github.com/repos/po5/thumbfast/commits?path=thumbfast.lua&per_page=1",
    raw_base = "https://raw.githubusercontent.com/po5/thumbfast/",
    release_page = "https://github.com/po5/thumbfast"
  },
  mpv = {
    name = "mpv",
    api_url = "https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/latest",
    release_page = "https://github.com/shinchiro/mpv-winbuild-cmake/releases/latest"
  }
}

local MONTH_MAP = {
  jan = "01", feb = "02", mar = "03", apr = "04", may = "05", jun = "06",
  jul = "07", aug = "08", sep = "09", oct = "10", nov = "11", dec = "12"
}

local function trim(value)
  return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function ps_literal(value)
  return "'" .. tostring(value or ""):gsub("'", "''") .. "'"
end

local function is_windows_os(runtime)
  if runtime and runtime.is_windows ~= nil then return runtime.is_windows end
  return package.config:sub(1, 1) == "\\"
end

local function file_exists(filesystem, path)
  if not path or path == "" or path:find("~~", 1, true) then return false end
  if filesystem and filesystem.info then
    local info = filesystem:info(path)
    return info ~= nil and info.is_dir ~= true
  end
  local f = io.open(path, "rb")
  if f then f:close() return true end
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
    local ok, normalized = pcall(filesystem.normalize, filesystem, path)
    if ok and type(normalized) == "string" and normalized ~= "" then
      return normalized
    end
  end
  return path
end

local function join_path(filesystem, left, right)
  if not left or left == "" then return right end
  if not right or right == "" then return left end
  if filesystem and filesystem.join then
    return filesystem:join(left, right)
  end
  local sep = package.config:sub(1, 1)
  left = left:gsub("[/\\]+$", "")
  right = right:gsub("^[/\\]+", "")
  return left .. sep .. right
end

local function split_dir(filesystem, path)
  if not path or path == "" then return nil end
  if filesystem and filesystem.split then
    return select(1, filesystem:split(path))
  end
  return path:match("^(.*)[/\\][^/\\]+$")
end

local function remove_file(filesystem, path)
  if not path or path == "" then return false end
  if filesystem and filesystem.remove then
    return filesystem:remove(path)
  end
  return os.remove(path) ~= nil
end

local function rename_file(filesystem, src, dst)
  if not src or src == "" or not dst or dst == "" then return false end
  if filesystem and filesystem.rename then
    return filesystem:rename(src, dst)
  end
  return os.rename(src, dst) ~= nil
end

local function read_file(filesystem, path)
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

local function write_file_atomic(filesystem, path, contents)
  if not path or path == "" then return false end
  if filesystem and filesystem.ensure_parent then
    pcall(filesystem.ensure_parent, filesystem, path)
  end
  if filesystem and filesystem.write_atomic then
    return filesystem:write_atomic(path, contents)
  end
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "wb")
  if not f then return false end
  local ok = f:write(contents or "")
  f:close()
  if not ok then remove_file(filesystem, tmp) return false end
  if rename_file(filesystem, tmp, path) then return true end
  local direct = io.open(path, "wb")
  if not direct then remove_file(filesystem, tmp) return false end
  local dok = direct:write(contents or "")
  direct:close()
  remove_file(filesystem, tmp)
  return dok ~= nil
end

local function short_sha(value)
  value = trim(value)
  if value:match("^%x+$") and #value >= 7 then
    return value:sub(1, 7):lower()
  end
  return value
end

local function version_parts(value)
  local parts = {}
  local cleaned = tostring(value or ""):gsub("^[vV]", "")
  for part in cleaned:gmatch("%d+") do
    parts[#parts + 1] = tonumber(part) or 0
  end
  return parts
end

function component_updater.parse_version(id, text)
  local raw = trim(text)
  if raw == "" then return nil end

  if id == "yt-dlp" then
    local date_ver = raw:match("[vV]?(%d%d%d%d%.%d%d?%.%d%d?%.?%d*)")
    if date_ver then return date_ver end
    return raw:match("^[vV]?(%d[%d%.%-_%w]*)$")
  end

  if id == "ffmpeg" then
    -- e.g. "ffmpeg version 9.1-essentials_build-www.gyan.dev ..." or "9.1"
    local ver = raw:match("version%s+n?(%d+%.%d+%.?%d*)")
    if ver then return ver end
    ver = raw:match("^[nNvV]?(%d+%.%d+%.?%d*)$")
    if ver then return ver end
    ver = raw:match("[nN](%d+%.%d+%.?%d*)")
    if ver then return ver end
    return raw:match("(%d+%.%d+%.?%d*)")
  end

  if id == "thumbfast" then
    local sha = raw:match("(%x%x%x%x%x%x%x+)")
    if sha then return sha:lower() end
    return nil
  end

  if id == "mpv" then
    -- Prefer YYYYMMDD build date for consistent comparison across mpv --version & shinchiro tags
    local y, m, d = raw:match("(%d%d%d%d)%-(%d%d)%-(%d%d)")
    if y and m and d then return y .. m .. d end
    local compact = raw:match("mpv%-x86_64%-(%d%d%d%d%d%d%d%d)")
    if compact then return compact end
    local mon, day, year = raw:match("[Bb]uilt on%s+([A-Za-z]+)%s+(%d%d?)%s+(%d%d%d%d)")
    if mon and day and year then
      local mm = MONTH_MAP[mon:sub(1, 3):lower()]
      if mm then
        return string.format("%s%s%02d", year, mm, tonumber(day) or 1)
      end
    end
    local plain_date = raw:match("^(%d%d%d%d%d%d%d%d)")
    if plain_date then return plain_date end
    local semver = raw:match("[vV](%d+%.%d+%.%d+)")
    if semver then return semver end
    return raw:match("g(%x%x%x%x%x%x%x+)")
  end

  return raw:match("[vV]?(%d[%d%.%-_%w]*)")
end

function component_updater.is_newer_version(id, latest, current)
  local l = trim(latest)
  local c = trim(current)
  if l == "" then return false end
  if c == "" then return true end

  if id == "thumbfast" then
    local ll, cc = l:lower(), c:lower()
    if #ll >= 7 and #cc >= 7 then
      return ll:sub(1, 7) ~= cc:sub(1, 7)
    end
    return ll ~= cc
  end

  if id == "mpv" then
    local ld = l:match("^(%d%d%d%d%d%d%d%d)$")
    local cd = c:match("^(%d%d%d%d%d%d%d%d)$")
    if ld and cd then
      return tonumber(ld) > tonumber(cd)
    end
  end

  local left, right = version_parts(l), version_parts(c)
  if #left == 0 then return false end
  if #right == 0 then return true end
  local count = math.max(#left, #right)
  for i = 1, count do
    local a, b = left[i] or 0, right[i] or 0
    if a ~= b then return a > b end
  end
  return false
end

function component_updater.parse_checksum(sums_content, target_filename)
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

function component_updater.verify_checksum(sums_content, target_filename, actual_hash)
  if type(actual_hash) ~= "string" then return false, "Missing SHA-256 hash" end
  local normalized = trim(actual_hash):lower()
  if #normalized ~= 64 or not normalized:match("^%x+$") then
    return false, "Invalid SHA-256 hash format"
  end
  local expected = component_updater.parse_checksum(sums_content, target_filename)
  if not expected then
    return false, "Checksum entry missing for " .. tostring(target_filename)
  end
  if expected ~= normalized then
    return false, "SHA-256 mismatch"
  end
  return true, expected
end

function component_updater.verify_sha256(file_path, expected_hex, process)
  if type(file_path) ~= "string" or file_path == "" then
    return false, "Missing file path"
  end
  if type(expected_hex) ~= "string" then
    return false, "Missing expected SHA-256 hash"
  end
  local expected = trim(expected_hex):lower()
  if #expected ~= 64 or not expected:match("^%x+$") then
    return false, "Invalid expected SHA-256 format"
  end
  if not file_exists(nil, file_path) then
    return false, "File not found: " .. file_path
  end

  local actual
  local ps_script = "(Get-FileHash -LiteralPath $argument1 -Algorithm SHA256).Hash"
  if process and process.run then
    local cmd = windows_command.powershell(ps_script, {file_path})
    local ok, res = process:run(cmd, {playback_only = false})
    if ok and res and res.stdout then
      actual = trim(res.stdout):lower()
    else
      return false, "Failed to compute SHA-256 hash"
    end
  elseif is_windows_os() then
    local inline = "$ErrorActionPreference='Stop'; (Get-FileHash -LiteralPath " ..
      ps_literal(file_path) .. " -Algorithm SHA256).Hash"
    local cmd = 'powershell -NoProfile -NonInteractive -Command "' ..
      inline:gsub('"', '\\"') .. '"'
    local pipe = io.popen(cmd, "r")
    if not pipe then return false, "Could not launch PowerShell" end
    local out = pipe:read("*a")
    local closed = pipe:close()
    if closed == false then return false, "Get-FileHash failed" end
    actual = trim(out):lower()
  else
    local escaped = file_path:gsub("'", "'\\''")
    local pipe = io.popen("sha256sum '" .. escaped .. "' 2>/dev/null || shasum -a 256 '" ..
      escaped .. "' 2>/dev/null", "r")
    if not pipe then return false, "No SHA-256 tool available" end
    local out = pipe:read("*a")
    pipe:close()
    actual = (out or ""):match("^(%x+)")
    actual = actual and actual:lower() or nil
  end

  if not actual or #actual ~= 64 or not actual:match("^%x+$") then
    return false, "Invalid computed SHA-256 output"
  end
  if actual ~= expected then
    return false, "SHA-256 mismatch (expected " .. expected:sub(1, 12) ..
      "..., got " .. actual:sub(1, 12) .. "...)"
  end
  return true, actual
end

function component_updater.check_lua_syntax(file_path)
  if type(file_path) ~= "string" or file_path == "" then
    return false, "Missing Lua file path"
  end
  local chunk, err = loadfile(file_path)
  if not chunk then
    return false, "Lua syntax error: " .. tostring(err or "unknown error")
  end
  return true
end

function component_updater.is_version_skipped(skipped_map, id, version)
  if type(skipped_map) ~= "table" or not id or not version then return false end
  local entries = skipped_map[id]
  if type(entries) ~= "table" then return false end
  local v = trim(version)
  if v == "" then return false end
  if entries[v] == true then return true end
  if id == "thumbfast" then
    local short = short_sha(v)
    if entries[short] == true then return true end
    for k, flag in pairs(entries) do
      if flag == true and short_sha(k) == short then return true end
    end
  end
  return false
end

function component_updater.build_mpv_apply_script()
  return [[
param(
  [Parameter(Mandatory=$true)][string]$TargetDir,
  [string]$StagingDir = "",
  [int]$WaitPid = 0,
  [switch]$Rollback
)

$ErrorActionPreference = "Stop"
$logPath = Join-Path $env:TEMP "fluentmpv-mpv-updater.log"

function Write-Log([string]$msg) {
  $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $msg
  Add-Content -LiteralPath $logPath -Value $line -ErrorAction SilentlyContinue
}

if ($WaitPid -gt 0) {
  Write-Log "Waiting for mpv PID $WaitPid to exit..."
  $deadline = (Get-Date).AddSeconds(60)
  while ((Get-Date) -lt $deadline) {
    $proc = Get-Process -Id $WaitPid -ErrorAction SilentlyContinue
    if (-not $proc) { break }
    Start-Sleep -Milliseconds 300
  }
}

$exePath = Join-Path $TargetDir "mpv.exe"
$comPath = Join-Path $TargetDir "mpv.com"
$exeBak  = "$exePath.bak"
$comBak  = "$comPath.bak"

function Test-MpvBinary {
  if (Test-Path -LiteralPath $comPath) {
    try {
      $out = & $comPath --version 2>&1
      if ($LASTEXITCODE -eq 0 -and ($out -match "mpv ")) { return $true }
    } catch {}
    return $false
  }
  if (Test-Path -LiteralPath $exePath) {
    try {
      $p = Start-Process -FilePath $exePath -ArgumentList "--version" -Wait -PassThru -WindowStyle Hidden
      return ($p.ExitCode -eq 0)
    } catch {}
  }
  return $false
}

function Restore-Backup {
  Write-Log "Restoring mpv backup files..."
  if (Test-Path -LiteralPath $exeBak) {
    Move-Item -LiteralPath $exeBak -Destination $exePath -Force
  }
  if (Test-Path -LiteralPath $comBak) {
    Move-Item -LiteralPath $comBak -Destination $comPath -Force
  }
}

if ($Rollback) {
  if (-not (Test-Path -LiteralPath $exeBak)) {
    Write-Log "Rollback aborted: mpv.exe.bak not found"
    exit 1
  }
  try {
    $exePrev = "$exePath.rolled_back"
    $comPrev = "$comPath.rolled_back"
    if (Test-Path -LiteralPath $exePath) { Move-Item -LiteralPath $exePath -Destination $exePrev -Force }
    if (Test-Path -LiteralPath $comPath) { Move-Item -LiteralPath $comPath -Destination $comPrev -Force }
    if (Test-Path -LiteralPath $exeBak)  { Move-Item -LiteralPath $exeBak -Destination $exePath -Force }
    if (Test-Path -LiteralPath $comBak)  { Move-Item -LiteralPath $comBak -Destination $comPath -Force }
    if (-not (Test-MpvBinary)) {
      Write-Log "Rollback verification failed, restoring previous files"
      if (Test-Path -LiteralPath $exePrev) { Move-Item -LiteralPath $exePrev -Destination $exePath -Force }
      if (Test-Path -LiteralPath $comPrev) { Move-Item -LiteralPath $comPrev -Destination $comPath -Force }
      exit 1
    }
    Remove-Item -LiteralPath $exePrev -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $comPrev -Force -ErrorAction SilentlyContinue
    Write-Log "Rollback succeeded"
    exit 0
  } catch {
    Write-Log "Rollback error: $($_.Exception.Message)"
    exit 1
  }
}

if (-not $StagingDir -or -not (Test-Path -LiteralPath $StagingDir)) {
  Write-Log "Update aborted: StagingDir missing"
  exit 1
}

$newExe = Join-Path $StagingDir "mpv.exe"
$newCom = Join-Path $StagingDir "mpv.com"
if (-not (Test-Path -LiteralPath $newExe)) {
  Write-Log "Update aborted: staged mpv.exe missing"
  exit 1
}

try {
  if (Test-Path -LiteralPath $exePath) {
    Copy-Item -LiteralPath $exePath -Destination $exeBak -Force
  }
  if (Test-Path -LiteralPath $comPath) {
    Copy-Item -LiteralPath $comPath -Destination $comBak -Force
  }
  Move-Item -LiteralPath $newExe -Destination $exePath -Force
  if (Test-Path -LiteralPath $newCom) {
    Move-Item -LiteralPath $newCom -Destination $comPath -Force
  }
  $newDll = Join-Path $StagingDir "d3dcompiler_43.dll"
  if (Test-Path -LiteralPath $newDll) {
    Move-Item -LiteralPath $newDll -Destination (Join-Path $TargetDir "d3dcompiler_43.dll") -Force
  }
  if (-not (Test-MpvBinary)) {
    Write-Log "New mpv failed --version check! Auto-rolling back."
    Restore-Backup
    exit 2
  }
  Remove-Item -LiteralPath $StagingDir -Recurse -Force -ErrorAction SilentlyContinue
  Write-Log "mpv update succeeded and passed --version check"
  exit 0
} catch {
  Write-Log "mpv update error: $($_.Exception.Message). Attempting rollback."
  try { Restore-Backup } catch {}
  exit 1
}
]]
end

local function swap_pair_sync(filesystem, pairs_list)
  -- Atomically move each {staging, target} into place, backing up target -> target.bak.
  -- If any step fails, restore all previously moved files.
  local done = {}
  local failed_reason

  for _, entry in ipairs(pairs_list) do
    local staging, target = entry.staging, entry.target
    if not file_exists(filesystem, staging) then
      failed_reason = "staging missing"
      break
    end
    local backup = target .. ".bak"
    local old_bak_tmp = target .. ".bak.prev"
    local had_target = file_exists(filesystem, target)
    local had_old_bak = file_exists(filesystem, backup)

    if had_old_bak then
      remove_file(filesystem, old_bak_tmp)
      rename_file(filesystem, backup, old_bak_tmp)
    end

    if had_target then
      if not rename_file(filesystem, target, backup) then
        if had_old_bak then rename_file(filesystem, old_bak_tmp, backup) end
        failed_reason = "target locked"
        break
      end
    end

    if not rename_file(filesystem, staging, target) then
      if had_target then rename_file(filesystem, backup, target) end
      if had_old_bak then rename_file(filesystem, old_bak_tmp, backup) end
      failed_reason = "rename failed"
      break
    end

    done[#done + 1] = {
      staging = staging,
      target = target,
      backup = backup,
      old_bak_tmp = old_bak_tmp,
      had_target = had_target,
      had_old_bak = had_old_bak
    }
  end

  if failed_reason then
    -- Roll back everything we already swapped
    for i = #done, 1, -1 do
      local rec = done[i]
      rename_file(filesystem, rec.target, rec.staging)
      if rec.had_target then rename_file(filesystem, rec.backup, rec.target) end
      if rec.had_old_bak then rename_file(filesystem, rec.old_bak_tmp, rec.backup) end
    end
    return false, failed_reason
  end

  for _, rec in ipairs(done) do
    remove_file(filesystem, rec.old_bak_tmp)
  end
  return true
end

local function restore_pair_sync(filesystem, targets)
  -- Atomically restore each target.bak -> target using .rolled_back temp staging.
  local done = {}
  local failed_reason

  for _, target in ipairs(targets) do
    local backup = target .. ".bak"
    if not file_exists(filesystem, backup) then
      failed_reason = "backup missing"
      break
    end
    local prev = target .. ".rolled_back"
    local had_target = file_exists(filesystem, target)
    remove_file(filesystem, prev)

    if had_target then
      if not rename_file(filesystem, target, prev) then
        failed_reason = "target locked"
        break
      end
    end

    if not rename_file(filesystem, backup, target) then
      if had_target then rename_file(filesystem, prev, target) end
      failed_reason = "restore rename failed"
      break
    end

    done[#done + 1] = {
      target = target,
      backup = backup,
      prev = prev,
      had_target = had_target
    }
  end

  if failed_reason then
    for i = #done, 1, -1 do
      local rec = done[i]
      rename_file(filesystem, rec.target, rec.backup)
      if rec.had_target then rename_file(filesystem, rec.prev, rec.target) end
    end
    return false, failed_reason
  end

  for _, rec in ipairs(done) do
    remove_file(filesystem, rec.prev)
  end
  return true
end

local function default_entry(id)
  return {
    current_version = nil,
    previous_version = nil,
    latest_version = nil,
    state = "idle",
    last_update = 0,
    last_error = nil,
    pending_swap = false,
    pending_rollback = false,
    release_url = COMPONENT_META[id] and COMPONENT_META[id].release_page or nil,
    staged_dir = nil,
    installed_sha = nil,
    latest_sha = nil,
    asset_url = nil,
    sums_url = nil,
    busy = false
  }
end

function component_updater.new(args)
  args = args or {}
  local mp_api = args.mp
  local utils = args.utils
  local msg = args.msg
  local filesystem = args.filesystem
  local process = args.process
  local opts = args.opts or {}
  local is_windows = is_windows_os(args.runtime)
  local overrides = args.paths or {}

  local state_path = args.state_path or expand_path(mp_api, "~~home/" .. STATE_FILENAME)
  local apply_script_path = overrides.mpv_apply_script or
    expand_path(mp_api, "~~home/" .. MPV_APPLY_SCRIPT_NAME)

  local store = {
    last_check = 0,
    components = {},
    skipped_versions = {}
  }
  for _, id in ipairs(COMPONENT_ORDER) do
    store.components[id] = default_entry(id)
    store.skipped_versions[id] = {}
  end

  local service = {}
  local shutdown_hook_registered = false
  local active_checks = 0
  local update_queue = {}
  local queue_running = false

  local function notify_render()
    if args.render then args.render() end
  end

  local function log_info(text)
    if msg and msg.info then msg.info("component-updater: " .. text) end
  end

  local function log_warn(text)
    if msg and msg.warn then msg.warn("component-updater: " .. text) end
  end

  local function toast_info(text)
    if args.toast and args.toast.info then
      args.toast:info(text, {icon = "download", duration = 3.2})
    end
  end

  local function toast_success(text)
    if args.toast and args.toast.success then
      args.toast:success(text, {icon = "check_circle", duration = 3.5})
    end
  end

  local function toast_error(text)
    if args.toast and args.toast.error then
      args.toast:error(text, {duration = 4.2})
    end
  end

  local function run_ps(script, arguments, callback)
    if not is_windows or not process or not process.run_async then
      callback(false, {stderr = "PowerShell unavailable"})
      return
    end
    local cmd = windows_command.powershell(script, arguments)
    process:run_async(cmd, {playback_only = false}, callback)
  end

  local function get_mpv_pid()
    if utils and utils.getpid then
      local ok, pid = pcall(utils.getpid)
      if ok and tonumber(pid) and tonumber(pid) > 0 then return math.floor(tonumber(pid)) end
    end
    if mp_api and mp_api.get_property_number then
      local ok, pid = pcall(mp_api.get_property_number, "pid", 0)
      if ok and tonumber(pid) and tonumber(pid) > 0 then return math.floor(tonumber(pid)) end
    end
    return 0
  end

  local function resolve_ytdlp()
    if overrides["yt-dlp"] then
      return overrides["yt-dlp"], overrides["yt-dlp"]
    end
    if args.ytdlp_updater and args.ytdlp_updater.find_binary then
      return args.ytdlp_updater.find_binary(mp_api, filesystem, is_windows)
    end
    if args.ytdlp_updater and args.ytdlp_updater.resolve_path then
      local r, a = args.ytdlp_updater:resolve_path()
      return r, a or (r ~= "yt-dlp" and r or nil)
    end
    local exe = is_windows and "yt-dlp.exe" or "yt-dlp"
    local c1 = expand_path(mp_api, "~~home/" .. exe)
    if file_exists(filesystem, c1) then return normalize_path(filesystem, c1), normalize_path(filesystem, c1) end
    local c2 = expand_path(mp_api, "~~exe_dir/" .. exe)
    if file_exists(filesystem, c2) then return normalize_path(filesystem, c2), normalize_path(filesystem, c2) end
    if mp_api and mp_api.find_config_file then
      local ok, found = pcall(mp_api.find_config_file, exe)
      if ok and file_exists(filesystem, found) then
        local n = normalize_path(filesystem, found)
        return n, n
      end
    end
    local home = expand_path(mp_api, "~~home")
    if home then return "yt-dlp", normalize_path(filesystem, join_path(filesystem, home, exe)) end
    return "yt-dlp", nil
  end

  local function resolve_ffmpeg()
    if overrides.ffmpeg then
      local exe = normalize_path(filesystem, overrides.ffmpeg)
      local dir = split_dir(filesystem, exe)
      local probe = overrides.ffprobe or join_path(filesystem, dir, is_windows and "ffprobe.exe" or "ffprobe")
      return exe, probe, dir
    end
    local exe_name = is_windows and "ffmpeg.exe" or "ffmpeg"
    local probe_name = is_windows and "ffprobe.exe" or "ffprobe"
    local candidates = {
      expand_path(mp_api, "~~home/" .. exe_name),
      expand_path(mp_api, "~~home/ffmpeg/" .. exe_name),
      expand_path(mp_api, "~~exe_dir/" .. exe_name),
      expand_path(mp_api, "~~exe_dir/ffmpeg/" .. exe_name)
    }
    for _, path in ipairs(candidates) do
      if file_exists(filesystem, path) then
        local norm = normalize_path(filesystem, path)
        local dir = split_dir(filesystem, norm)
        return norm, join_path(filesystem, dir, probe_name), dir
      end
    end
    if mp_api and mp_api.find_config_file then
      local ok, found = pcall(mp_api.find_config_file, exe_name)
      if ok and file_exists(filesystem, found) then
        local norm = normalize_path(filesystem, found)
        local dir = split_dir(filesystem, norm)
        return norm, join_path(filesystem, dir, probe_name), dir
      end
    end
    local home_ff = expand_path(mp_api, "~~home/ffmpeg")
    if home_ff then
      local norm_dir = normalize_path(filesystem, home_ff)
      return join_path(filesystem, norm_dir, exe_name),
        join_path(filesystem, norm_dir, probe_name), norm_dir
    end
    return nil, nil, nil
  end

  local function resolve_thumbfast()
    if overrides.thumbfast then return normalize_path(filesystem, overrides.thumbfast) end
    local candidates = {
      expand_path(mp_api, "~~home/scripts/thumbfast.lua"),
      expand_path(mp_api, "~~exe_dir/scripts/thumbfast.lua")
    }
    for _, path in ipairs(candidates) do
      if file_exists(filesystem, path) then return normalize_path(filesystem, path) end
    end
    if mp_api and mp_api.find_config_file then
      local ok, found = pcall(mp_api.find_config_file, "scripts/thumbfast.lua")
      if ok and file_exists(filesystem, found) then return normalize_path(filesystem, found) end
    end
    local target = expand_path(mp_api, "~~home/scripts/thumbfast.lua")
    return target and normalize_path(filesystem, target) or nil
  end

  local function resolve_mpv()
    if overrides.mpv then
      local exe = normalize_path(filesystem, overrides.mpv)
      local dir = split_dir(filesystem, exe)
      local com = overrides.mpv_com or join_path(filesystem, dir, "mpv.com")
      return exe, com, dir
    end
    local exe_dir = expand_path(mp_api, "~~exe_dir")
    if exe_dir then
      local dir = normalize_path(filesystem, exe_dir)
      local exe = join_path(filesystem, dir, "mpv.exe")
      local com = join_path(filesystem, dir, "mpv.com")
      if file_exists(filesystem, exe) or file_exists(filesystem, com) then
        return exe, com, dir
      end
      return exe, com, dir
    end
    return nil, nil, nil
  end

  local function resolve_7z()
    if overrides["7z"] then
      return file_exists(filesystem, overrides["7z"]) and overrides["7z"] or nil
    end
    if not is_windows then return nil end
    local candidates = {
      "C:\\Program Files\\7-Zip\\7z.exe",
      "C:\\Program Files (x86)\\7-Zip\\7z.exe"
    }
    local exe_dir = expand_path(mp_api, "~~exe_dir")
    if exe_dir then
      candidates[#candidates + 1] = join_path(filesystem, exe_dir, "7z.exe")
    end
    for _, path in ipairs(candidates) do
      if file_exists(filesystem, path) then return path end
    end
    if process and process.run then
      local ok, res = process:run({"where", "7z.exe"}, {playback_only = false})
      if ok and res and res.stdout then
        local first = trim(res.stdout:match("^[^\r\n]+") or "")
        if first ~= "" and file_exists(filesystem, first) then return first end
      end
    end
    return nil
  end

  local function target_files(id)
    if id == "yt-dlp" then
      local _, abs = resolve_ytdlp()
      return abs and {abs} or {}
    elseif id == "ffmpeg" then
      local ff, fp = resolve_ffmpeg()
      if ff and fp then return {ff, fp} end
      return ff and {ff} or {}
    elseif id == "thumbfast" then
      local tf = resolve_thumbfast()
      return tf and {tf} or {}
    elseif id == "mpv" then
      local exe, com = resolve_mpv()
      local out = {}
      if exe then out[#out + 1] = exe end
      if com and file_exists(filesystem, com) then out[#out + 1] = com end
      return out
    end
    return {}
  end

  local function load_state()
    if not state_path then return end
    local raw = read_file(filesystem, state_path)
    if not raw or raw == "" or not utils or not utils.parse_json then return end
    local parsed = utils.parse_json(raw)
    if type(parsed) ~= "table" then return end
    store.last_check = tonumber(parsed.last_check) or 0
    if type(parsed.skipped_versions) == "table" then
      for _, id in ipairs(COMPONENT_ORDER) do
        local map = parsed.skipped_versions[id]
        store.skipped_versions[id] = {}
        if type(map) == "table" then
          for ver, flag in pairs(map) do
            if flag == true then store.skipped_versions[id][tostring(ver)] = true end
          end
        end
      end
    end
    if type(parsed.components) == "table" then
      for _, id in ipairs(COMPONENT_ORDER) do
        local saved = parsed.components[id]
        local entry = store.components[id]
        if type(saved) == "table" then
          entry.current_version = (saved.current_version ~= "" and saved.current_version) or nil
          entry.previous_version = (saved.previous_version ~= "" and saved.previous_version) or nil
          entry.latest_version = (saved.latest_version ~= "" and saved.latest_version) or nil
          entry.last_update = tonumber(saved.last_update) or 0
          entry.last_error = (saved.last_error ~= "" and saved.last_error) or nil
          entry.pending_swap = saved.pending_swap == true
          entry.pending_rollback = saved.pending_rollback == true
          entry.release_url = (saved.release_url ~= "" and saved.release_url) or entry.release_url
          entry.staged_dir = (saved.staged_dir ~= "" and saved.staged_dir) or nil
          entry.installed_sha = (saved.installed_sha ~= "" and saved.installed_sha) or nil
          entry.latest_sha = (saved.latest_sha ~= "" and saved.latest_sha) or nil
          local st = saved.state
          if type(st) == "string" and st ~= "" and
            st ~= "checking" and st ~= "downloading" and
            st ~= "verifying" and st ~= "extracting" and st ~= "updating" then
            entry.state = st
          end
        end
      end
    end
  end

  local function save_state()
    if not state_path or not utils or not utils.format_json then return false end
    local serialized_components = {}
    for _, id in ipairs(COMPONENT_ORDER) do
      local e = store.components[id]
      serialized_components[id] = {
        current_version = e.current_version or "",
        previous_version = e.previous_version or "",
        latest_version = e.latest_version or "",
        state = e.state or "idle",
        last_update = e.last_update or 0,
        last_error = e.last_error or "",
        pending_swap = e.pending_swap == true,
        pending_rollback = e.pending_rollback == true,
        release_url = e.release_url or "",
        staged_dir = e.staged_dir or "",
        installed_sha = e.installed_sha or "",
        latest_sha = e.latest_sha or ""
      }
    end
    local payload = utils.format_json({
      last_check = store.last_check,
      skipped_versions = store.skipped_versions,
      components = serialized_components
    })
    if payload then
      return write_file_atomic(filesystem, state_path, payload .. "\n")
    end
    return false
  end

  local function mark_skipped(id, version)
    local v = trim(version)
    if v == "" then return end
    if type(store.skipped_versions[id]) ~= "table" then
      store.skipped_versions[id] = {}
    end
    store.skipped_versions[id][v] = true
    if id == "thumbfast" then
      store.skipped_versions[id][short_sha(v)] = true
    end
  end

  local function clear_skipped(id, version)
    local map = store.skipped_versions[id]
    if type(map) ~= "table" then return end
    if not version then
      store.skipped_versions[id] = {}
      return
    end
    map[trim(version)] = nil
    if id == "thumbfast" then
      map[short_sha(version)] = nil
    end
  end

  function service:can_rollback(id)
    local files = target_files(id)
    if #files == 0 then return false end
    return file_exists(filesystem, files[1] .. ".bak")
  end

  local function compute_has_update(id)
    local e = store.components[id]
    if not e or not e.latest_version then return false end
    if e.pending_swap or e.pending_rollback then return false end
    if id == "thumbfast" then
      if not e.latest_sha then return false end
      if not e.installed_sha then return true end
      return component_updater.is_newer_version(id, e.latest_sha, e.installed_sha)
    end
    return component_updater.is_newer_version(id, e.latest_version, e.current_version)
  end

  local function format_item(id)
    local meta = COMPONENT_META[id]
    local e = store.components[id]
    if not meta or not e then return nil end
    local cur = e.current_version
    local lat = e.latest_version
    local prev = e.previous_version
    if id == "thumbfast" then
      cur = cur and short_sha(cur) or (e.installed_sha and short_sha(e.installed_sha) or nil)
      lat = lat and short_sha(lat) or (e.latest_sha and short_sha(e.latest_sha) or nil)
      prev = prev and short_sha(prev) or nil
    end
    local has_upd = compute_has_update(id)
    if has_upd and component_updater.is_version_skipped(
      store.skipped_versions, id, id == "thumbfast" and (e.latest_sha or lat) or lat) then
      has_upd = false
    end
    return {
      id = id,
      name = meta.name,
      current_version = cur,
      previous_version = prev,
      latest_version = lat,
      state = e.state,
      can_rollback = service:can_rollback(id),
      has_update = has_upd,
      last_error = e.last_error,
      release_url = e.release_url
    }
  end

  function service:get(id)
    return format_item(id)
  end

  function service:list()
    local items = {}
    for _, id in ipairs(COMPONENT_ORDER) do
      items[#items + 1] = format_item(id)
    end
    return items
  end

  function service:verify_sha256(file_path, expected_hex)
    return component_updater.verify_sha256(file_path, expected_hex, process)
  end

  local function set_error(id, message, notify)
    local e = store.components[id]
    if not e then return end
    e.busy = false
    e.state = "error"
    e.last_error = tostring(message or "Unknown error")
    log_warn(id .. ": " .. e.last_error)
    save_state()
    if notify then
      toast_error(COMPONENT_META[id].name .. " update failed: " .. e.last_error)
    end
    notify_render()
  end

  local function finish_update_next()
    if not queue_running then return end
    local next_id = table.remove(update_queue, 1)
    if not next_id then
      queue_running = false
      return
    end
    service:update(next_id, {on_done = finish_update_next, force = true})
  end

  local function write_mpv_apply_script()
    if not apply_script_path then return nil end
    local ok = write_file_atomic(filesystem, apply_script_path,
      component_updater.build_mpv_apply_script())
    return ok and apply_script_path or nil
  end

  local function launch_mpv_helper(mode)
    if not is_windows or not process or not process.run_async then return false end
    local _, _, target_dir = resolve_mpv()
    if not target_dir then return false end
    local script_path = write_mpv_apply_script()
    if not script_path then return false end
    local pid = get_mpv_pid()
    local args_list
    if mode == "rollback" then
      args_list = {
        "powershell", "-NoProfile", "-WindowStyle", "Hidden",
        "-ExecutionPolicy", "Bypass", "-File", script_path,
        "-TargetDir", target_dir, "-WaitPid", tostring(pid), "-Rollback"
      }
    else
      local e = store.components.mpv
      if not e.staged_dir or e.staged_dir == "" then return false end
      args_list = {
        "powershell", "-NoProfile", "-WindowStyle", "Hidden",
        "-ExecutionPolicy", "Bypass", "-File", script_path,
        "-TargetDir", target_dir, "-StagingDir", e.staged_dir,
        "-WaitPid", tostring(pid)
      }
    end
    process:run_async(args_list, {detach = true, playback_only = false}, function() end)
    return true
  end

  local function ensure_shutdown_hook()
    if shutdown_hook_registered or not mp_api or not mp_api.register_event then return end
    shutdown_hook_registered = true
    mp_api.register_event("shutdown", function()
      -- Apply pending file swaps for yt-dlp / ffmpeg / thumbfast
      for _, id in ipairs({"yt-dlp", "ffmpeg", "thumbfast"}) do
        if store.components[id].pending_swap then
          service:apply_pending_swap(id, true)
        end
      end
      -- Launch mpv external PowerShell helper on exit if pending
      local m = store.components.mpv
      if m.pending_rollback then
        launch_mpv_helper("rollback")
        m.pending_rollback = false
        save_state()
      elseif m.pending_swap and m.staged_dir then
        launch_mpv_helper("update")
        m.pending_swap = false
        m.staged_dir = nil
        save_state()
      end
    end)
  end

  function service:apply_pending_swap(id, silent)
    local e = store.components[id]
    if not e or id == "mpv" then return false end
    local targets = target_files(id)
    if #targets == 0 then return false end
    local pairs_list = {}
    local any_exists = false
    for _, t in ipairs(targets) do
      local st = t .. ".new"
      if file_exists(filesystem, st) then
        any_exists = true
      end
      pairs_list[#pairs_list + 1] = {staging = st, target = t}
    end
    if not any_exists then
      if e.pending_swap then
        e.pending_swap = false
        save_state()
      end
      return false
    end
    local ok, reason = swap_pair_sync(filesystem, pairs_list)
    if ok then
      e.pending_swap = false
      e.state = "up_to_date"
      e.last_error = nil
      e.last_update = os.time()
      save_state()
      log_info("applied pending swap for " .. id)
      if not silent then toast_success(COMPONENT_META[id].name .. " pending update applied") end
      notify_render()
      return true
    end
    log_warn(id .. " pending swap deferred (" .. tostring(reason) .. ")")
    return false
  end

  function service:rollback(id)
    local e = store.components[id]
    if not e then return false, "Unknown component: " .. tostring(id) end
    if e.busy then return false, "Operation in progress" end

    if not self:can_rollback(id) then
      return false, "No backup (.bak) available for " .. COMPONENT_META[id].name
    end

    local broken_ver = (id == "thumbfast" and (e.installed_sha or e.current_version)) or e.current_version

    if id == "mpv" then
      local script_path = write_mpv_apply_script()
      if not script_path then
        return false, "Could not create mpv rollback helper script"
      end
      if broken_ver then mark_skipped("mpv", broken_ver) end
      e.pending_rollback = true
      e.pending_swap = false
      e.state = "pending_rollback"
      e.last_error = nil
      ensure_shutdown_hook()
      save_state()
      toast_info("mpv rollback scheduled — close mpv to restore backup")
      notify_render()
      return true
    end

    local targets = target_files(id)
    local ok, reason = restore_pair_sync(filesystem, targets)
    if not ok then
      e.last_error = "Rollback failed: " .. tostring(reason)
      save_state()
      toast_error(COMPONENT_META[id].name .. " rollback failed: " .. tostring(reason))
      notify_render()
      return false, e.last_error
    end

    if broken_ver then mark_skipped(id, broken_ver) end
    local restored_ver = e.previous_version
    e.current_version = restored_ver
    if id == "thumbfast" then
      e.installed_sha = restored_ver
    end
    e.previous_version = nil
    e.pending_swap = false
    e.pending_rollback = false
    e.last_error = nil
    e.state = "rolled_back"
    e.last_update = os.time()
    save_state()

    local label = restored_ver and
      (COMPONENT_META[id].name .. " rolled back to " .. (id == "thumbfast" and short_sha(restored_ver) or restored_ver)) or
      (COMPONENT_META[id].name .. " rolled back to backup")
    log_info(label)
    toast_success(label)
    notify_render()
    return true
  end

  local function finalize_swap(id, pairs_list, new_version, notify, on_done)
    local e = store.components[id]
    e.state = "updating"
    notify_render()

    local prev_ver = (id == "thumbfast" and (e.installed_sha or e.current_version)) or e.current_version
    local ok, reason = swap_pair_sync(filesystem, pairs_list)
    if ok then
      e.busy = false
      e.previous_version = prev_ver
      e.current_version = new_version or e.current_version
      e.latest_version = new_version or e.latest_version
      if id == "thumbfast" and new_version then
        e.installed_sha = new_version
        e.latest_sha = new_version
      end
      e.pending_swap = false
      e.state = "up_to_date"
      e.last_error = nil
      e.last_update = os.time()
      save_state()
      local ver_label = new_version and (id == "thumbfast" and short_sha(new_version) or new_version) or "latest"
      log_info(id .. " updated to " .. ver_label)
      if id == "thumbfast" then
        toast_success("thumbfast updated (" .. ver_label .. ") — restart mpv to apply")
      else
        toast_success(COMPONENT_META[id].name .. " updated to " .. ver_label)
      end
      notify_render()
      if on_done then on_done() end
      return
    end

    if reason == "target locked" then
      e.busy = false
      e.pending_swap = true
      e.state = "pending_restart"
      e.last_error = nil
      ensure_shutdown_hook()
      save_state()
      toast_info(COMPONENT_META[id].name .. " update staged — applies on restart")
      notify_render()
      if on_done then on_done() end
      return
    end

    for _, p in ipairs(pairs_list) do remove_file(filesystem, p.staging) end
    set_error(id, "Could not install update (" .. tostring(reason) .. ")", notify)
    if on_done then on_done() end
  end

  local function detect_version_async(id, callback)
    if not process or not process.run_async then callback(nil) return end
    if id == "yt-dlp" then
      local bin = select(1, resolve_ytdlp())
      process:run_async({bin, "--version"}, {playback_only = false}, function(ok, res)
        local v = ok and res and component_updater.parse_version("yt-dlp", res.stdout) or nil
        if v then store.components["yt-dlp"].current_version = v end
        callback(v)
      end)
    elseif id == "ffmpeg" then
      local ff = select(1, resolve_ffmpeg())
      local bin = (ff and file_exists(filesystem, ff)) and ff or "ffmpeg"
      process:run_async({bin, "-version"}, {playback_only = false}, function(ok, res)
        local first = ok and res and res.stdout and res.stdout:match("^[^\r\n]+") or nil
        local v = first and component_updater.parse_version("ffmpeg", first) or nil
        if v then store.components.ffmpeg.current_version = v end
        callback(v)
      end)
    elseif id == "thumbfast" then
      local e = store.components.thumbfast
      callback(e.installed_sha or e.current_version)
    elseif id == "mpv" then
      local exe, com = resolve_mpv()
      local bin = (com and file_exists(filesystem, com)) and com or exe
      if bin and file_exists(filesystem, bin) then
        process:run_async({bin, "--version"}, {playback_only = false}, function(ok, res)
          local v = ok and res and component_updater.parse_version("mpv", res.stdout) or nil
          if not v and mp_api and mp_api.get_property then
            v = component_updater.parse_version("mpv", mp_api.get_property("mpv-version", ""))
          end
          if v then store.components.mpv.current_version = v end
          callback(v)
        end)
      elseif mp_api and mp_api.get_property then
        local v = component_updater.parse_version("mpv", mp_api.get_property("mpv-version", ""))
        if v then store.components.mpv.current_version = v end
        callback(v)
      else
        callback(nil)
      end
    end
  end

  local function fetch_latest(id, callback)
    if id == "yt-dlp" then
      local script =
        "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
        "$r = Invoke-RestMethod -Uri $argument1 -Headers @{ 'User-Agent' = 'FluentMPV-Updater' } -TimeoutSec 20; " ..
        "$r | ConvertTo-Json -Depth 4 -Compress"
      run_ps(script, {COMPONENT_META["yt-dlp"].api_url}, function(ok, res)
        if not ok or not res or not res.stdout then callback(false, "GitHub API unreachable") return end
        local release = utils and utils.parse_json and utils.parse_json(res.stdout) or nil
        if type(release) ~= "table" or not release.tag_name then
          callback(false, "Invalid release JSON") return
        end
        local latest = component_updater.parse_version("yt-dlp", release.tag_name)
        local exe_url, sums_url
        for _, asset in ipairs(release.assets or {}) do
          local name = tostring(asset.name or ""):lower()
          if name == "yt-dlp.exe" then exe_url = asset.browser_download_url
          elseif name == "sha2-256sums" then sums_url = asset.browser_download_url end
        end
        callback(true, {
          latest_version = latest,
          asset_url = exe_url,
          sums_url = sums_url,
          release_url = release.html_url or COMPONENT_META["yt-dlp"].release_page
        })
      end)
    elseif id == "ffmpeg" then
      -- Prefer lightweight gyan.dev release-version text endpoint; fall back to BtbN API.
      local script =
        "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
        "try { " ..
        "  $v = (Invoke-WebRequest -UseBasicParsing -Uri $argument1 -TimeoutSec 15).Content.Trim(); " ..
        "  Write-Output ('GYAN:' + $v) " ..
        "} catch { " ..
        "  $r = Invoke-RestMethod -Uri $argument2 -Headers @{ 'User-Agent' = 'FluentMPV-Updater' } -TimeoutSec 20; " ..
        "  Write-Output ('BTBN:' + ($r | ConvertTo-Json -Depth 4 -Compress)) " ..
        "}"
      run_ps(script, {COMPONENT_META.ffmpeg.version_url, COMPONENT_META.ffmpeg.fallback_api_url},
        function(ok, res)
          if not ok or not res or not res.stdout then callback(false, "FFmpeg endpoint unreachable") return end
          local out = trim(res.stdout)
          if out:sub(1, 5) == "GYAN:" then
            local latest = component_updater.parse_version("ffmpeg", out:sub(6))
            if not latest then callback(false, "Invalid gyan.dev version text") return end
            callback(true, {
              latest_version = latest,
              asset_url = COMPONENT_META.ffmpeg.zip_url,
              release_url = COMPONENT_META.ffmpeg.release_page
            })
            return
          end
          if out:sub(1, 5) == "BTBN:" then
            local rel = utils and utils.parse_json and utils.parse_json(out:sub(6)) or nil
            if type(rel) ~= "table" then callback(false, "Invalid BtbN release JSON") return end
            local zip_url
            for _, asset in ipairs(rel.assets or {}) do
              local name = tostring(asset.name or ""):lower()
              if name:find("win64%-gpl%.zip$") and not name:find("shared") then
                zip_url = asset.browser_download_url
                break
              end
            end
            local latest = component_updater.parse_version("ffmpeg", rel.tag_name or rel.name or "")
            callback(true, {
              latest_version = latest,
              asset_url = zip_url,
              release_url = rel.html_url or COMPONENT_META.ffmpeg.release_page
            })
            return
          end
          callback(false, "Unexpected FFmpeg check output")
        end)
    elseif id == "thumbfast" then
      local script =
        "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
        "$r = Invoke-RestMethod -Uri $argument1 -Headers @{ 'User-Agent' = 'FluentMPV-Updater' } -TimeoutSec 20; " ..
        "$r | ConvertTo-Json -Depth 4 -Compress"
      run_ps(script, {COMPONENT_META.thumbfast.api_url}, function(ok, res)
        if not ok or not res or not res.stdout then callback(false, "GitHub commits API unreachable") return end
        local parsed = utils and utils.parse_json and utils.parse_json(res.stdout) or nil
        local commit = type(parsed) == "table" and (parsed[1] or parsed) or nil
        local sha = type(commit) == "table" and commit.sha or nil
        if type(sha) ~= "string" or #sha < 7 then callback(false, "Invalid commit SHA response") return end
        callback(true, {
          latest_version = sha,
          latest_sha = sha,
          asset_url = COMPONENT_META.thumbfast.raw_base .. sha .. "/thumbfast.lua",
          release_url = commit.html_url or COMPONENT_META.thumbfast.release_page
        })
      end)
    elseif id == "mpv" then
      local script =
        "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
        "$r = Invoke-RestMethod -Uri $argument1 -Headers @{ 'User-Agent' = 'FluentMPV-Updater' } -TimeoutSec 20; " ..
        "$r | ConvertTo-Json -Depth 4 -Compress"
      run_ps(script, {COMPONENT_META.mpv.api_url}, function(ok, res)
        if not ok or not res or not res.stdout then callback(false, "mpv releases API unreachable") return end
        local rel = utils and utils.parse_json and utils.parse_json(res.stdout) or nil
        if type(rel) ~= "table" then callback(false, "Invalid mpv release JSON") return end
        local url, fallback_url, asset_name
        for _, asset in ipairs(rel.assets or {}) do
          local name = tostring(asset.name or "")
          if name:match("^mpv%-x86_64%-20%d%d%d%d%d%d.*%.7z$") and not name:find("%-dev%-") then
            url = asset.browser_download_url
            asset_name = name
            break
          elseif name:match("^mpv%-x86_64%-.*%.7z$") and not fallback_url then
            fallback_url = asset.browser_download_url
            asset_name = name
          end
        end
        local latest = component_updater.parse_version("mpv", asset_name or rel.tag_name or rel.name or "")
        callback(true, {
          latest_version = latest,
          asset_url = url or fallback_url,
          release_url = rel.html_url or COMPONENT_META.mpv.release_page
        })
      end)
    end
  end

  local function update_ytdlp(e, notify, on_done)
    local _, target_path = resolve_ytdlp()
    if not target_path then
      set_error("yt-dlp", "Target path unavailable", notify)
      if on_done then on_done() end
      return
    end
    if not e.asset_url or not e.sums_url then
      set_error("yt-dlp", "Missing yt-dlp.exe or SHA2-256SUMS URL", notify)
      if on_done then on_done() end
      return
    end
    local staging = target_path .. ".new"
    remove_file(filesystem, staging)
    if filesystem and filesystem.ensure_parent then filesystem:ensure_parent(target_path) end
    e.state = "downloading"
    notify_render()
    if notify then toast_info("Downloading yt-dlp " .. tostring(e.latest_version) .. "…") end

    local dl_script =
      "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
      "Invoke-WebRequest -UseBasicParsing -Uri $argument1 -OutFile $argument2 -TimeoutSec 120"
    run_ps(dl_script, {e.asset_url, staging}, function(ok)
      if not ok or not file_exists(filesystem, staging) then
        remove_file(filesystem, staging)
        set_error("yt-dlp", "Download failed", notify)
        if on_done then on_done() end
        return
      end
      e.state = "verifying"
      notify_render()
      local sum_script =
        "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
        "$sums = (Invoke-WebRequest -UseBasicParsing -Uri $argument1 -TimeoutSec 30).Content; " ..
        "$hash = (Get-FileHash -LiteralPath $argument2 -Algorithm SHA256).Hash; " ..
        "Write-Output $hash; Write-Output '---FLUENT_SUMS---'; Write-Output $sums"
      run_ps(sum_script, {e.sums_url, staging}, function(vok, vres)
        if not vok or not vres or not vres.stdout then
          remove_file(filesystem, staging)
          set_error("yt-dlp", "Checksum verification failed", notify)
          if on_done then on_done() end
          return
        end
        local actual_hash, sums_content = vres.stdout:match("^(.-)%-%-%-FLUENT_SUMS%-%-%-(.*)$")
        local verified, reason = component_updater.verify_checksum(sums_content, "yt-dlp.exe", actual_hash)
        if not verified then
          remove_file(filesystem, staging)
          set_error("yt-dlp", reason, notify)
          if on_done then on_done() end
          return
        end
        process:run_async({staging, "--version"}, {playback_only = false}, function(tok, tres)
          local ver = tok and tres and component_updater.parse_version("yt-dlp", tres.stdout) or nil
          if not tok or not ver then
            remove_file(filesystem, staging)
            set_error("yt-dlp", "Staged yt-dlp failed --version check", notify)
            if on_done then on_done() end
            return
          end
          finalize_swap("yt-dlp", {{staging = staging, target = target_path}}, ver, notify, on_done)
        end)
      end)
    end)
  end

  local function update_ffmpeg(e, notify, on_done)
    local ff_path, fp_path, ff_dir = resolve_ffmpeg()
    if not ff_path or not fp_path or not ff_dir then
      set_error("ffmpeg", "Target directory unavailable", notify)
      if on_done then on_done() end
      return
    end
    if not e.asset_url then
      set_error("ffmpeg", "No FFmpeg archive URL available", notify)
      if on_done then on_done() end
      return
    end
    if filesystem and filesystem.ensure_directory then filesystem:ensure_directory(ff_dir) end
    local tmp_base = (filesystem and filesystem.temporary_base and filesystem:temporary_base()) or os.tmpname()
    local zip_path = tmp_base .. "-ffmpeg.zip"
    local extract_dir = tmp_base .. "-ffmpeg-extract"
    local ff_new, fp_new = ff_path .. ".new", fp_path .. ".new"
    remove_file(filesystem, ff_new)
    remove_file(filesystem, fp_new)
    e.state = "downloading"
    notify_render()
    if notify then toast_info("Downloading FFmpeg " .. tostring(e.latest_version) .. "…") end

    local dl_extract =
      "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
      "Invoke-WebRequest -UseBasicParsing -Uri $argument1 -OutFile $argument2 -TimeoutSec 300; " ..
      "if (Test-Path -LiteralPath $argument3) { Remove-Item -LiteralPath $argument3 -Recurse -Force }; " ..
      "Expand-Archive -LiteralPath $argument2 -DestinationPath $argument3 -Force; " ..
      "$ff = Get-ChildItem -LiteralPath $argument3 -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1; " ..
      "$fp = Get-ChildItem -LiteralPath $argument3 -Recurse -Filter 'ffprobe.exe' | Select-Object -First 1; " ..
      "if (-not $ff -or -not $fp) { throw 'ffmpeg.exe or ffprobe.exe missing from archive' }; " ..
      "Copy-Item -LiteralPath $ff.FullName -Destination $argument4 -Force; " ..
      "Copy-Item -LiteralPath $fp.FullName -Destination $argument5 -Force; " ..
      "Remove-Item -LiteralPath $argument2 -Force -ErrorAction SilentlyContinue; " ..
      "Remove-Item -LiteralPath $argument3 -Recurse -Force -ErrorAction SilentlyContinue"

    run_ps(dl_extract, {e.asset_url, zip_path, extract_dir, ff_new, fp_new}, function(ok)
      if not ok or not file_exists(filesystem, ff_new) or not file_exists(filesystem, fp_new) then
        remove_file(filesystem, ff_new)
        remove_file(filesystem, fp_new)
        set_error("ffmpeg", "Download or extraction failed", notify)
        if on_done then on_done() end
        return
      end
      e.state = "verifying"
      notify_render()
      process:run_async({ff_new, "-version"}, {playback_only = false}, function(ffok, ffres)
        local ff_ver = ffok and ffres and component_updater.parse_version("ffmpeg", ffres.stdout) or nil
        if not ffok or not ff_ver then
          remove_file(filesystem, ff_new)
          remove_file(filesystem, fp_new)
          set_error("ffmpeg", "Staged ffmpeg.exe failed -version check", notify)
          if on_done then on_done() end
          return
        end
        process:run_async({fp_new, "-version"}, {playback_only = false}, function(fpok)
          if not fpok then
            remove_file(filesystem, ff_new)
            remove_file(filesystem, fp_new)
            set_error("ffmpeg", "Staged ffprobe.exe failed -version check", notify)
            if on_done then on_done() end
            return
          end
          finalize_swap("ffmpeg", {
            {staging = ff_new, target = ff_path},
            {staging = fp_new, target = fp_path}
          }, ff_ver or e.latest_version, notify, on_done)
        end)
      end)
    end)
  end

  local function update_thumbfast(e, notify, on_done)
    local target = resolve_thumbfast()
    if not target then
      set_error("thumbfast", "Target path unavailable", notify)
      if on_done then on_done() end
      return
    end
    local sha = e.latest_sha or e.latest_version
    if not sha or sha == "" then
      set_error("thumbfast", "Missing target commit SHA", notify)
      if on_done then on_done() end
      return
    end
    local url = e.asset_url or (COMPONENT_META.thumbfast.raw_base .. sha .. "/thumbfast.lua")
    local staging = target .. ".new"
    remove_file(filesystem, staging)
    if filesystem and filesystem.ensure_parent then filesystem:ensure_parent(target) end
    e.state = "downloading"
    notify_render()
    if notify then toast_info("Downloading thumbfast (" .. short_sha(sha) .. ")…") end

    local script =
      "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
      "Invoke-WebRequest -UseBasicParsing -Uri $argument1 -OutFile $argument2 -TimeoutSec 45"
    run_ps(script, {url, staging}, function(ok)
      if not ok or not file_exists(filesystem, staging) then
        remove_file(filesystem, staging)
        set_error("thumbfast", "Download failed", notify)
        if on_done then on_done() end
        return
      end
      e.state = "verifying"
      notify_render()
      local syntax_ok, syntax_err = component_updater.check_lua_syntax(staging)
      if not syntax_ok then
        remove_file(filesystem, staging)
        set_error("thumbfast", syntax_err, notify)
        if on_done then on_done() end
        return
      end
      finalize_swap("thumbfast", {{staging = staging, target = target}}, sha, notify, on_done)
    end)
  end

  local function update_mpv(e, notify, on_done)
    local seven_zip = resolve_7z()
    if not seven_zip then
      e.busy = false
      e.state = "manual_download"
      e.last_error = nil
      save_state()
      if notify then
        toast_info("7-Zip not found — download mpv manually from GitHub")
      end
      notify_render()
      if on_done then on_done() end
      return
    end
    if not e.asset_url then
      set_error("mpv", "No mpv 7z asset URL available", notify)
      if on_done then on_done() end
      return
    end
    local tmp_base = (filesystem and filesystem.temporary_base and filesystem:temporary_base()) or os.tmpname()
    local archive_path = tmp_base .. "-mpv.7z"
    local stage_dir = expand_path(mp_api, "~~home/mpv-staging") or (tmp_base .. "-mpv-stage")
    e.state = "downloading"
    notify_render()
    if notify then toast_info("Downloading mpv " .. tostring(e.latest_version) .. "…") end

    local dl_extract =
      "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ..
      "Invoke-WebRequest -UseBasicParsing -Uri $argument1 -OutFile $argument2 -TimeoutSec 300; " ..
      "if (Test-Path -LiteralPath $argument3) { Remove-Item -LiteralPath $argument3 -Recurse -Force }; " ..
      "New-Item -ItemType Directory -Path $argument3 -Force | Out-Null; " ..
      "& $argument4 x $argument2 ('-o' + $argument3) -y | Out-Null; " ..
      "if ($LASTEXITCODE -ne 0) { throw '7z extraction failed' }; " ..
      "Remove-Item -LiteralPath $argument2 -Force -ErrorAction SilentlyContinue; " ..
      "if (-not (Test-Path -LiteralPath (Join-Path $argument3 'mpv.exe'))) { throw 'mpv.exe missing from archive' }"

    run_ps(dl_extract, {e.asset_url, archive_path, stage_dir, seven_zip}, function(ok)
      if not ok then
        set_error("mpv", "Download or 7z extraction failed", notify)
        if on_done then on_done() end
        return
      end
      if not write_mpv_apply_script() then
        set_error("mpv", "Could not write apply-mpv-update.ps1", notify)
        if on_done then on_done() end
        return
      end
      e.busy = false
      e.staged_dir = stage_dir
      e.pending_swap = true
      e.pending_rollback = false
      e.state = "pending_restart"
      e.last_error = nil
      ensure_shutdown_hook()
      save_state()
      toast_info("mpv update staged — close mpv to apply safely")
      notify_render()
      if on_done then on_done() end
    end)
  end

  local function perform_update(id, notify, on_done)
    local e = store.components[id]
    if id == "yt-dlp" then update_ytdlp(e, notify, on_done)
    elseif id == "ffmpeg" then update_ffmpeg(e, notify, on_done)
    elseif id == "thumbfast" then update_thumbfast(e, notify, on_done)
    elseif id == "mpv" then update_mpv(e, notify, on_done)
    elseif on_done then on_done() end
  end

  function service:update(id, options)
    options = options or {}
    local e = store.components[id]
    if not e then return false end
    local on_done = options.on_done
    local force = options.force ~= false
    if not is_windows then
      if on_done then on_done() end
      return false
    end
    if e.busy then
      if force then toast_info(COMPONENT_META[id].name .. " update already in progress…") end
      if on_done then on_done() end
      return false
    end

    e.busy = true
    e.state = "checking"
    e.last_error = nil
    notify_render()

    detect_version_async(id, function(cur_ver)
      if force and e.latest_version then
        clear_skipped(id, id == "thumbfast" and (e.latest_sha or e.latest_version) or e.latest_version)
      end
      local needs_fetch = not e.asset_url or not e.latest_version
      if not needs_fetch then
        local cmp_latest = id == "thumbfast" and (e.latest_sha or e.latest_version) or e.latest_version
        local cmp_cur = id == "thumbfast" and (e.installed_sha or cur_ver) or cur_ver
        if not component_updater.is_newer_version(id, cmp_latest, cmp_cur) then
          e.busy = false
          e.state = "up_to_date"
          save_state()
          if force then toast_success(COMPONENT_META[id].name .. " is up to date") end
          notify_render()
          if on_done then on_done() end
          return
        end
        perform_update(id, force, on_done)
        return
      end

      fetch_latest(id, function(ok, info)
        if not ok then
          set_error(id, info, force)
          if on_done then on_done() end
          return
        end
        e.latest_version = info.latest_version
        e.latest_sha = info.latest_sha or e.latest_sha
        e.asset_url = info.asset_url
        e.sums_url = info.sums_url
        e.release_url = info.release_url or e.release_url
        if force then
          clear_skipped(id, id == "thumbfast" and (e.latest_sha or e.latest_version) or e.latest_version)
        end
        local cmp_latest = id == "thumbfast" and (e.latest_sha or e.latest_version) or e.latest_version
        local cmp_cur = id == "thumbfast" and (e.installed_sha or cur_ver) or cur_ver
        if not component_updater.is_newer_version(id, cmp_latest, cmp_cur) then
          e.busy = false
          e.state = "up_to_date"
          save_state()
          if force then toast_success(COMPONENT_META[id].name .. " is up to date") end
          notify_render()
          if on_done then on_done() end
          return
        end
        perform_update(id, force, on_done)
      end)
    end)
    return true
  end

  function service:update_all()
    if queue_running then
      toast_info("Component updates are already running…")
      return false
    end
    update_queue = {}
    for _, id in ipairs(COMPONENT_ORDER) do
      local item = format_item(id)
      if item and item.has_update and item.state ~= "manual_download" and not store.components[id].busy then
        update_queue[#update_queue + 1] = id
      end
    end
    if #update_queue == 0 then
      toast_info("No component updates ready to install")
      return false
    end
    queue_running = true
    finish_update_next()
    return true
  end

  function service:check_all(force)
    if not is_windows then return end
    if active_checks > 0 then
      if force then toast_info("Checking components already in progress…") end
      return
    end
    local auto_all = opts.auto_update_components ~= false
    local auto_yt = opts.auto_update_ytdlp ~= false
    if not force and not auto_all and not auto_yt then return end

    local now = os.time()
    if not force and store.last_check > 0 and
      (now - store.last_check) >= 0 and (now - store.last_check) < CHECK_INTERVAL_SECONDS then
      return
    end

    store.last_check = now
    if force then toast_info("Checking all components for updates…") end

    for _, id in ipairs(COMPONENT_ORDER) do
      local e = store.components[id]
      local should_auto_check = force or auto_all or (id == "yt-dlp" and auto_yt)
      if should_auto_check and not e.busy then
        active_checks = active_checks + 1
        e.busy = true
        e.state = "checking"
        e.last_error = nil
        notify_render()

        detect_version_async(id, function(cur_ver)
          fetch_latest(id, function(ok, info)
            active_checks = math.max(0, active_checks - 1)
            if not ok then
              e.busy = false
              e.state = "error"
              e.last_error = tostring(info or "Check failed")
              save_state()
              notify_render()
              return
            end
            e.latest_version = info.latest_version
            e.latest_sha = info.latest_sha or e.latest_sha
            e.asset_url = info.asset_url
            e.sums_url = info.sums_url
            e.release_url = info.release_url or e.release_url

            local cmp_latest = id == "thumbfast" and (e.latest_sha or e.latest_version) or e.latest_version
            local cmp_cur = id == "thumbfast" and (e.installed_sha or cur_ver) or cur_ver
            local newer = component_updater.is_newer_version(id, cmp_latest, cmp_cur)
            if not newer then
              e.busy = false
              e.state = "up_to_date"
              save_state()
              notify_render()
              return
            end

            if component_updater.is_version_skipped(store.skipped_versions, id, cmp_latest) then
              e.busy = false
              e.state = "skipped"
              save_state()
              notify_render()
              return
            end

            -- Auto-update safe components when not forcing a check-only refresh
            local should_auto_install = (not force) and (
              (auto_all and id ~= "mpv") or (id == "yt-dlp" and auto_yt)
            )
            if id == "mpv" and not resolve_7z() then
              e.busy = false
              e.state = "manual_download"
              save_state()
              notify_render()
              return
            end
            if should_auto_install then
              perform_update(id, false)
            else
              e.busy = false
              e.state = "update_available"
              save_state()
              notify_render()
            end
          end)
        end)
      end
    end
  end

  function service:start_background_check(delay_seconds)
    load_state()
    ensure_shutdown_hook()
    for _, id in ipairs({"yt-dlp", "ffmpeg", "thumbfast"}) do
      self:apply_pending_swap(id, true)
    end
    if not is_windows then return end
    if mp_api and mp_api.add_timeout then
      mp_api.add_timeout(delay_seconds or 8, function()
        -- Populate installed versions once for the Settings UI
        for _, id in ipairs(COMPONENT_ORDER) do
          if not store.components[id].current_version then
            detect_version_async(id, function()
              save_state()
              notify_render()
            end)
          end
        end
        if opts.auto_update_components ~= false or opts.auto_update_ytdlp ~= false then
          self:check_all(false)
        end
      end)
    end
  end

  load_state()
  return service
end

return component_updater
