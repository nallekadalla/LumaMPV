-- watch-later-periodic.lua
-- Periodically saves playback position for resume across crashes or restarts.
-- - Saves every 5 seconds while actively playing
-- - Saves immediately when pausing or seeking
-- - Deletes watch-later state when reaching end of file (eof-reached)

local SAVE_INTERVAL_SECONDS = 5

local function has_active_media()
  local path = mp.get_property("path")
  if not path or path == "" then return false end
  if mp.get_property_bool("idle-active", false) then return false end
  if mp.get_property_bool("eof-reached", false) then return false end
  local pos = mp.get_property_number("time-pos")
  if not pos or pos < 1 then return false end
  return true
end

local function save_watch_later()
  if not has_active_media() then return end
  mp.command("write-watch-later-config")
end

local function delete_watch_later()
  local path = mp.get_property("path")
  if not path or path == "" then return end
  mp.command("delete-watch-later-config")
end

local timer = mp.add_periodic_timer(SAVE_INTERVAL_SECONDS, function()
  if not mp.get_property_bool("pause", true) then
    save_watch_later()
  end
end)

mp.observe_property("pause", "bool", function(_, paused)
  if paused == true then
    save_watch_later()
  end
end)

mp.register_event("seek", function()
  save_watch_later()
end)

mp.observe_property("eof-reached", "bool", function(_, eof)
  if eof == true then
    delete_watch_later()
  end
end)

mp.register_event("end-file", function(event)
  if event and event.reason == "eof" then
    delete_watch_later()
  end
end)

-- Stop timer cleanly while idle to avoid unnecessary wakeups
mp.observe_property("idle-active", "bool", function(_, idle)
  if idle then
    timer:stop()
  else
    timer:resume()
  end
end)
