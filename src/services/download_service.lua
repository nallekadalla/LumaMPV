local download_service = {}
local windows_command = require "src.platform.windows_command"

local function trim(value)
  return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function file_exists(filesystem, path)
  if not path or path == "" then return false end
  if filesystem and filesystem.info then
    local info = filesystem:info(path)
    return info ~= nil and info.is_dir ~= true
  end
  local f = io.open(path, "rb")
  if f then f:close(); return true end
  return false
end

local function dir_exists(filesystem, path)
  if not path or path == "" then return false end
  if filesystem and filesystem.info then
    local info = filesystem:info(path)
    return info ~= nil and info.is_dir == true
  end
  return false
end

local function split_dir(path)
  if not path or path == "" then return nil end
  local dir = path:match("^(.*)[/\\][^/\\]+$")
  return dir
end

local function join_path(filesystem, left, right)
  if filesystem and filesystem.join then
    return filesystem:join(left, right)
  end
  left = tostring(left or ""):gsub("[/\\]+$", "")
  local sep = package.config:sub(1, 1)
  if left == "" then return tostring(right or "") end
  return left .. sep .. tostring(right or "")
end

local function expand_path(mp_ref, path)
  if not mp_ref or not path or path == "" then return path end
  local ok, expanded = pcall(mp_ref.command_native, {"expand-path", path})
  if ok and type(expanded) == "string" and expanded ~= "" then
    return expanded
  end
  return path
end

local function derive_title_from_path(path)
  if not path or path == "" then return nil end
  local name = path:match("([^/\\]+)$") or path
  -- Strip common final extension
  name = name:gsub("%.[^%.]+$", "")
  -- Strip yt-dlp's trailing " [id]" and intermediate format code like ".f399"
  name = name:gsub("%.f%d+$", "")
  name = name:gsub("%s*%[[^%]]+%]%s*$", "")
  name = trim(name)
  return name ~= "" and name or nil
end

local function strip_quotes(value)
  value = trim(value)
  if #value >= 2 then
    local first, last = value:sub(1, 1), value:sub(-1)
    if (first == '"' and last == '"') or (first == "'" and last == "'") then
      return value:sub(2, -2)
    end
  end
  return value
end

function download_service.is_stream_url(url)
  local clean = trim(url)
  if clean == "" then return false end
  if clean:find("[%c%s]") then return false end
  local scheme = clean:match("^([%a][%w+%.%-]*)://.+$")
  if not scheme then return false end
  scheme = scheme:lower()
  return scheme == "http" or scheme == "https"
end

function download_service.parse_line(raw_line)
  local line = trim(tostring(raw_line or ""):gsub("\r", ""))
  if line == "" then return nil end

  -- Standard progress:
  -- [download]  42.3% of  120.5MiB at  5.2MiB/s ETA 00:13
  -- [download]  42.3% of ~ 120.5MiB at  5.2MiB/s ETA 00:13
  -- [download] 100% of  120.5MiB in 00:23 at 5.2MiB/s
  local pct, size, speed, eta = line:match(
    "^%[download%]%s+([%d%.]+)%%%s+of%s+~?%s*([^%s]+)%s+at%s+([^%s]+)%s+ETA%s+([^%s]+)")
  if pct then
    return {
      status = "downloading",
      percent = tonumber(pct) or 0,
      size = size,
      speed = speed ~= "Unknown" and speed or "",
      eta = (eta ~= "Unknown" and eta ~= "NA") and eta or ""
    }
  end

  pct, size = line:match("^%[download%]%s+([%d%.]+)%%%s+of%s+~?%s*([^%s]+)%s+in%s+")
  if pct then
    local done_speed = line:match("at%s+([^%s]+)")
    return {
      status = "downloading",
      percent = tonumber(pct) or 100,
      size = size,
      speed = done_speed or "",
      eta = ""
    }
  end

  pct = line:match("^%[download%]%s+([%d%.]+)%%")
  if pct then
    return {
      status = "downloading",
      percent = tonumber(pct) or 0
    }
  end

  local dest = line:match("^%[download%]%s+Destination:%s+(.+)$")
  if dest then
    dest = strip_quotes(dest)
    return {
      status = "downloading",
      file_path = dest,
      title = derive_title_from_path(dest)
    }
  end

  local already = line:match("^%[download%]%s+(.+)%s+has already been downloaded")
  if already then
    already = strip_quotes(already)
    return {
      status = "already_downloaded",
      percent = 100,
      file_path = already,
      title = derive_title_from_path(already),
      speed = "",
      eta = ""
    }
  end

  local merged = line:match("^%[Merger%]%s+Merging formats into%s+\"(.+)\"$")
  if merged then
    return {
      status = "merging",
      percent = 100,
      file_path = merged,
      title = derive_title_from_path(merged),
      speed = "",
      eta = ""
    }
  end

  local extracted = line:match("^%[ExtractAudio%]%s+Destination:%s+(.+)$")
  if extracted then
    extracted = strip_quotes(extracted)
    return {
      status = "processing",
      percent = 100,
      file_path = extracted,
      title = derive_title_from_path(extracted),
      speed = "",
      eta = ""
    }
  end

  if line:match("^%[Fixup") or line:match("^%[ffmpeg%]") or
    line:match("^%[VideoRemuxer%]") or line:match("^%[VideoConvertor%]") then
    return {
      status = "merging",
      percent = 100,
      speed = "",
      eta = ""
    }
  end

  local err = line:match("^ERROR:%s*(.+)$")
  if err then
    return {
      status = "error",
      error = err
    }
  end

  return nil
end

function download_service.new(args)
  args = args or {}
  local mp_ref = args.mp or mp
  local process = args.process
  local filesystem = args.filesystem
  local runtime = args.runtime or {is_windows = package.config:sub(1, 1) == "\\"}
  local opts = args.opts or {}
  local toast = args.toast
  local render = args.render or function() end

  local service = {}
  local job_counter = 0
  local active_op = nil
  local active_pid_file = nil
  local active_log_file = nil
  local poll_timer = nil
  local last_log_pos = 0
  local active_job_id = 0

  local state = {
    active = false,
    url = "",
    title = "",
    percent = 0,
    size = "",
    speed = "",
    eta = "",
    status = "idle",
    file_path = nil,
    error = nil,
    finished = false,
    cancelled = false,
    output_dir = "",
    started_at = 0,
    finished_at = 0,
    dismissed = false
  }

  local function notify(kind, message, options)
    if toast and toast[kind] then
      toast[kind](toast, message, options)
    end
  end

  local function temp_dir()
    if runtime.is_windows then
      return os.getenv("TEMP") or os.getenv("TMP") or
        expand_path(mp_ref, "~~/cache")
    end
    return os.getenv("TMPDIR") or "/tmp"
  end

  local function stop_poll_timer()
    if poll_timer then
      poll_timer:kill()
      poll_timer = nil
    end
  end

  local function cleanup_temp_files(pid_file, log_file)
    if pid_file then os.remove(pid_file) end
    if log_file then os.remove(log_file) end
  end

  local function read_pid(pid_file)
    if not pid_file then return nil end
    local f = io.open(pid_file, "r")
    if not f then return nil end
    local content = f:read("*a") or ""
    f:close()
    local pid = content:match("(%d+)")
    return pid and tonumber(pid) or nil
  end

  local function kill_process_tree(pid)
    if not pid then return end
    if runtime.is_windows then
      if process and process.run_async then
        process:run_async(
          {"taskkill", "/PID", tostring(pid), "/T", "/F"},
          {capture_stdout = false, capture_stderr = false, playback_only = false},
          function() end)
      else
        mp_ref.command_native_async({
          name = "subprocess",
          args = {"taskkill", "/PID", tostring(pid), "/T", "/F"},
          playback_only = false,
          capture_stdout = false,
          capture_stderr = false
        }, function() end)
      end
    else
      if process and process.run_async then
        process:run_async(
          {"sh", "-c", "kill -TERM -\"$1\" 2>/dev/null || kill -TERM \"$1\" 2>/dev/null", "_", tostring(pid)},
          {capture_stdout = false, capture_stderr = false, playback_only = false},
          function() end)
      end
    end
  end

  function service:is_stream_url(url)
    return download_service.is_stream_url(url)
  end

  function service:resolve_ytdlp()
    local exe = runtime.is_windows and "yt-dlp.exe" or "yt-dlp"
    local home_path = expand_path(mp_ref, "~~home/" .. exe)
    if home_path ~= ("~~home/" .. exe) and file_exists(filesystem, home_path) then
      return home_path
    end
    local exe_dir_path = expand_path(mp_ref, "~~exe_dir/" .. exe)
    if exe_dir_path ~= ("~~exe_dir/" .. exe) and file_exists(filesystem, exe_dir_path) then
      return exe_dir_path
    end
    return "yt-dlp"
  end

  function service:resolve_ffmpeg_dir()
    local exe = runtime.is_windows and "ffmpeg.exe" or "ffmpeg"
    local home_dir = expand_path(mp_ref, "~~home")
    if home_dir and home_dir ~= "~~home" then
      if file_exists(filesystem, join_path(filesystem, home_dir, exe)) then
        return home_dir
      end
      local home_sub = join_path(filesystem, home_dir, "ffmpeg")
      if file_exists(filesystem, join_path(filesystem, home_sub, exe)) then
        return home_sub
      end
    end
    local exe_dir = expand_path(mp_ref, "~~exe_dir")
    if exe_dir and exe_dir ~= "~~exe_dir" then
      if file_exists(filesystem, join_path(filesystem, exe_dir, exe)) then
        return exe_dir
      end
      local exe_sub = join_path(filesystem, exe_dir, "ffmpeg")
      if file_exists(filesystem, join_path(filesystem, exe_sub, exe)) then
        return exe_sub
      end
    end
    return nil
  end

  function service:default_output_dir()
    if opts.download_dir and trim(opts.download_dir) ~= "" then
      local custom = expand_path(mp_ref, trim(opts.download_dir))
      if filesystem and filesystem.normalize then
        custom = filesystem:normalize(custom)
      end
      return custom
    end
    if runtime.is_windows then
      local profile = os.getenv("USERPROFILE")
      if not profile or profile == "" then
        local drive = os.getenv("HOMEDRIVE") or ""
        local homepath = os.getenv("HOMEPATH") or ""
        if drive ~= "" and homepath ~= "" then profile = drive .. homepath end
      end
      if profile and profile ~= "" then
        return profile:gsub("[/\\]+$", "") .. "\\Downloads\\FluentMPV"
      end
      local desktop = expand_path(mp_ref, "~~desktop")
      local parent = split_dir(desktop)
      if parent then
        return parent:gsub("[/\\]+$", "") .. "\\Downloads\\FluentMPV"
      end
      return "Downloads\\FluentMPV"
    end
    local home = os.getenv("HOME") or expand_path(mp_ref, "~")
    return home:gsub("/+$", "") .. "/Downloads/FluentMPV"
  end

  function service:get_state()
    local copy = {}
    for k, v in pairs(state) do copy[k] = v end
    return copy
  end

  function service:dismiss()
    state.dismissed = true
    render()
  end

  local function short_folder_label(dir)
    if not dir or dir == "" then return "Downloads\\FluentMPV" end
    local tail = dir:match("Downloads[/\\].+$")
    if tail then return tail end
    local last = dir:match("([^/\\]+)$")
    return last or dir
  end

  local function consume_log(log_file)
    if not log_file then return false end
    local f = io.open(log_file, "rb")
    if not f then return false end
    local size = f:seek("end") or 0
    if size <= last_log_pos then
      f:close()
      return false
    end
    f:seek("set", last_log_pos)
    local chunk = f:read(size - last_log_pos) or ""
    f:close()

    -- Only process complete lines so partial writes are picked up next tick
    local last_nl = chunk:match(".*()\n")
    if not last_nl then return false end
    local complete = chunk:sub(1, last_nl)
    last_log_pos = last_log_pos + last_nl

    local changed = false
    for raw_line in complete:gmatch("([^\n]+)") do
      local parsed = download_service.parse_line(raw_line)
      if parsed then
        if parsed.status then
          state.status = parsed.status
          changed = true
        end
        if parsed.percent ~= nil then
          state.percent = parsed.percent
          changed = true
        end
        if parsed.size ~= nil then
          state.size = parsed.size
          changed = true
        end
        if parsed.speed ~= nil then
          state.speed = parsed.speed
          changed = true
        end
        if parsed.eta ~= nil then
          state.eta = parsed.eta
          changed = true
        end
        if parsed.file_path and parsed.file_path ~= "" then
          state.file_path = parsed.file_path
          changed = true
        end
        if parsed.title and parsed.title ~= "" then
          state.title = parsed.title
          changed = true
        end
        if parsed.error and parsed.error ~= "" then
          state.error = parsed.error
          changed = true
        end
      end
    end
    return changed
  end

  function service:open_folder()
    local dir = (state.output_dir and state.output_dir ~= "") and
      state.output_dir or self:default_output_dir()
    if filesystem and filesystem.ensure_directory then
      filesystem:ensure_directory(dir)
    end
    if state.file_path and state.file_path ~= "" and
      file_exists(filesystem, state.file_path) and
      filesystem and filesystem.open then
      filesystem:open(state.file_path, {reveal = true})
      return true
    end
    if filesystem and filesystem.open then
      filesystem:open(dir, {reveal = false})
      return true
    end
    if runtime.is_windows and process then
      process:run_async({"explorer", dir},
        {capture_stdout = false, capture_stderr = false}, function() end)
      return true
    end
    return false
  end

  function service:cancel()
    if not state.active then return false end
    local job_id = active_job_id
    active_job_id = job_id + 1
    local op = active_op
    local pid_file = active_pid_file
    local log_file = active_log_file
    active_op, active_pid_file, active_log_file = nil, nil, nil
    stop_poll_timer()

    local pid = read_pid(pid_file)
    kill_process_tree(pid)
    if op and op.cancel then pcall(op.cancel, op) end

    state.active = false
    state.finished = false
    state.cancelled = true
    state.status = "cancelled"
    state.speed = ""
    state.eta = ""
    state.finished_at = mp_ref.get_time()
    state.dismissed = false

    cleanup_temp_files(pid_file, log_file)
    notify("info", "Download cancelled", {icon = "cancel", duration = 2.5})
    render()
    return true
  end

  function service:start(url, options)
    options = options or {}
    local clean_url = trim(url)
    if not download_service.is_stream_url(clean_url) then
      notify("error", "Enter a valid http:// or https:// URL", {duration = 2.5})
      return false, "Invalid URL"
    end
    if state.active then
      notify("warning", "A download is already in progress", {duration = 2.5})
      return false, "Already downloading"
    end

    local output_dir = options.output_dir and trim(options.output_dir) or
      self:default_output_dir()
    if output_dir == "" then output_dir = self:default_output_dir() end

    if filesystem and filesystem.ensure_directory then
      local ok, reason = filesystem:ensure_directory(output_dir)
      if not ok and not dir_exists(filesystem, output_dir) then
        local msg = reason and ("Cannot create download folder: " .. reason) or
          "Cannot create download folder"
        notify("error", msg, {duration = 3.5})
        return false, msg
      end
    end

    local ytdlp = self:resolve_ytdlp()
    local ffmpeg_dir = self:resolve_ffmpeg_dir()
    local dl_args = {
      "--no-playlist",
      "--newline",
      "--encoding", "utf-8",
      "--merge-output-format", "mp4",
      "-f", tostring(options.format or "bestvideo+bestaudio/best")
    }
    if ffmpeg_dir and ffmpeg_dir ~= "" then
      dl_args[#dl_args + 1] = "--ffmpeg-location"
      dl_args[#dl_args + 1] = ffmpeg_dir
    end
    dl_args[#dl_args + 1] = "-P"
    dl_args[#dl_args + 1] = output_dir
    dl_args[#dl_args + 1] = "-o"
    dl_args[#dl_args + 1] = "%(title).120s [%(id)s].%(ext)s"
    dl_args[#dl_args + 1] = clean_url

    job_counter = job_counter + 1
    active_job_id = active_job_id + 1
    local job_id = active_job_id
    local base = join_path(filesystem, temp_dir(),
      string.format("fluentmpv-dl-%d-%d", os.time(), job_counter))
    local pid_file = base .. ".pid"
    local log_file = base .. ".log"
    active_pid_file = pid_file
    active_log_file = log_file
    last_log_pos = 0

    local host_fallback = clean_url:match("^https?://([^/%?#]+)") or "Stream video"
    state.active = true
    state.url = clean_url
    state.title = host_fallback
    state.percent = 0
    state.size = ""
    state.speed = ""
    state.eta = ""
    state.status = "starting"
    state.file_path = nil
    state.error = nil
    state.finished = false
    state.cancelled = false
    state.output_dir = output_dir
    state.started_at = mp_ref.get_time()
    state.finished_at = 0
    state.dismissed = false

    local command
    if runtime.is_windows then
      -- Pass arguments cleanly as PowerShell script parameters so spaces,
      -- quotes, unicode, and %() templates survive untouched.
      local ps_args = {pid_file, log_file, ytdlp}
      local arg_refs = {}
      for i, val in ipairs(dl_args) do
        ps_args[#ps_args + 1] = val
        arg_refs[i] = "$argument" .. tostring(i + 3)
      end
      local script = table.concat({
        "[Console]::OutputEncoding=[Text.Encoding]::UTF8;",
        "$OutputEncoding=[Text.Encoding]::UTF8;",
        "$ErrorActionPreference='Continue';",
        "[IO.File]::WriteAllText($argument1, [string]$PID);",
        "$sw=New-Object IO.StreamWriter($argument2,$false,(New-Object Text.UTF8Encoding($false)));",
        "$sw.AutoFlush=$true;",
        "$dlArgs=@(" .. table.concat(arg_refs, ",") .. ");",
        "try {",
        "& $argument3 @dlArgs 2>&1 | ForEach-Object { $sw.WriteLine([string]$_) };",
        "$code=$LASTEXITCODE;",
        "} catch {",
        "$sw.WriteLine('ERROR: ' + $_.Exception.Message);",
        "$code=1;",
        "} finally {",
        "$sw.Close();",
        "}",
        "exit $code"
      }, " ")
      command = windows_command.powershell(script, ps_args)
    else
      command = {
        "sh", "-c",
        "echo $$ > \"$1\"; log=\"$2\"; shift 2; exec \"$@\" > \"$log\" 2>&1",
        "fluentmpv-dl", pid_file, log_file, ytdlp
      }
      for _, val in ipairs(dl_args) do
        command[#command + 1] = val
      end
    end

    stop_poll_timer()
    poll_timer = mp_ref.add_periodic_timer(0.25, function()
      if job_id ~= active_job_id or not state.active then
        stop_poll_timer()
        return
      end
      if consume_log(log_file) then render() end
    end)

    local function on_done(ok, result)
      if job_id ~= active_job_id then return end
      active_op = nil
      stop_poll_timer()
      consume_log(log_file)
      -- Drain any final trailing line without newline
      local f = io.open(log_file, "rb")
      if f then
        f:seek("set", last_log_pos)
        local tail = f:read("*a") or ""
        f:close()
        for raw_line in tail:gmatch("([^\n]+)") do
          local parsed = download_service.parse_line(raw_line)
          if parsed then
            if parsed.status then state.status = parsed.status end
            if parsed.percent ~= nil then state.percent = parsed.percent end
            if parsed.file_path and parsed.file_path ~= "" then
              state.file_path = parsed.file_path
            end
            if parsed.title and parsed.title ~= "" then
              state.title = parsed.title
            end
            if parsed.error and parsed.error ~= "" then
              state.error = parsed.error
            end
          end
        end
      end

      cleanup_temp_files(pid_file, log_file)
      active_pid_file, active_log_file = nil, nil

      state.active = false
      state.finished = true
      state.speed = ""
      state.eta = ""
      state.finished_at = mp_ref.get_time()
      state.dismissed = false

      if ok then
        state.percent = 100
        state.status = state.status == "already_downloaded" and
          "already_downloaded" or "completed"
        state.error = nil
        local label = short_folder_label(output_dir)
        notify("success", "Saved to " .. label, {
          icon = "download",
          duration = 3.5
        })
      else
        local exit_code = result and tonumber(result.status) or -1
        state.status = "error"
        if not state.error or state.error == "" then
          local stderr = trim(result and result.stderr or "")
          state.error = stderr ~= "" and stderr:match("([^\r\n]+)") or
            ("Download failed (exit " .. tostring(exit_code) .. ")")
        end
        notify("error", state.error, {duration = 4})
      end
      render()
    end

    if process and process.run_async then
      active_op = process:run_async(command, {
        playback_only = false,
        capture_stdout = false,
        capture_stderr = true
      }, on_done)
    else
      local cmd_id = mp_ref.command_native_async({
        name = "subprocess",
        args = command,
        playback_only = false,
        capture_stdout = false,
        capture_stderr = true
      }, function(success, result)
        local status = result and tonumber(result.status) or -1
        on_done(success and status == 0, result)
      end)
      active_op = {
        cancel = function()
          if cmd_id then mp_ref.abort_async_command(cmd_id) end
          cmd_id = nil
        end
      }
    end

    notify("info", "Starting download…", {icon = "download", duration = 2})
    render()
    return true
  end

  return service
end

return download_service
