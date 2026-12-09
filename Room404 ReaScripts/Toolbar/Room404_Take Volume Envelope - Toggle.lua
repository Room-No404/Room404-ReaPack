-- @description Room404_Take Volume Envelope - Toggle
-- @version 1.0.1
-- @author Minseok Bang

local r = reaper
local namespace = "Room404_TakeVolumeEnvelope"
local _, _, section, command = r.get_action_context()

local function get_volume_envelope(take)
  for index = 0, r.CountTakeEnvelopes(take) - 1 do
    local envelope = r.GetTakeEnvelope(take, index)
    local ok, chunk = r.GetEnvelopeStateChunk(envelope, "", false)
    if ok and chunk:match("^%s*<VOLENV%s") then
      return envelope, chunk
    end
  end
end

local function set_visible(envelope, chunk, visible)
  local value = visible and "1" or "0"
  if r.GetSetEnvelopeInfo_String then
    local ok, current = r.GetSetEnvelopeInfo_String(envelope, "VISIBLE", "", false)
    if ok then
      if current == value then
        return false
      end
      if r.GetSetEnvelopeInfo_String(envelope, "VISIBLE", value, true) then
        return true
      end
    end
  end

  -- Older REAPER builds expose visibility only through the envelope chunk.
  local field = "(\n[ \t]*VIS[ \t]+)([01])([ \t\r\n])"
  local _, current = chunk:match(field)
  if not current or current == value then
    return false
  end
  local updated = chunk:gsub(field, function(prefix, _, suffix)
    return prefix .. value .. suffix
  end, 1)
  return r.SetEnvelopeStateChunk(envelope, updated, false)
end

local function unity_envelope()
  return table.concat({
    "<VOLENV",
    "EGUID " .. r.genGuid(),
    "ACT 1 -1",
    "VIS 1 1 1",
    "LANEHEIGHT 0 0",
    "ARM 0",
    "DEFSHAPE 0 -1 -1",
    "VOLTYPE 0",
    "PT 0 1 0",
    ">",
    "",
  }, "\n")
end

local function add_missing_envelopes(item, missing, expected)
  local ok, chunk = r.GetItemStateChunk(item, "", false)
  if not ok then
    return false
  end

  -- The first take is inline in <ITEM. Later takes begin with a TAKE line.
  -- Only examine the item's top level, since media sources and FX have their own chunks.
  local lines, depth, take_guid, additions = {}, 0, nil, 0
  local has_volume = false
  for raw_line in chunk:gmatch("[^\n]*\n?") do
    local line = raw_line:match("^%s*(.-)%s*$")
    if depth == 1 then
      if line == ">" or line == "TAKE" or line:match("^TAKE%s") then
        if take_guid and missing[take_guid] then
          if has_volume then
            return false
          end
          lines[#lines + 1] = unity_envelope()
          additions = additions + 1
        end
        take_guid = nil
        has_volume = false
      elseif line == "<VOLENV" or line:match("^<VOLENV%s") then
        has_volume = true
      else
        take_guid = line:match("^GUID%s+({[^}]+})$") or take_guid
      end
    end
    if line:sub(1, 1) == "<" then
      depth = depth + 1
    elseif line == ">" then
      depth = depth - 1
    end
    lines[#lines + 1] = raw_line
  end

  if depth ~= 0 or additions ~= expected then
    return false
  end
  return r.SetItemStateChunk(item, table.concat(lines), false)
end

local function apply_item(item, visible, seen, found)
  local missing, missing_count, changed = {}, 0, false
  for index = 0, r.CountTakes(item) - 1 do
    local take = r.GetTake(item, index)
    local source = take and r.GetMediaItemTake_Source(take)
    if source and not r.TakeIsMIDI(take) and r.GetMediaSourceNumChannels(source) > 0 then
      local _, guid = r.GetSetMediaItemTakeInfo_String(take, "GUID", "", false)
      local key = tostring(item) .. guid
      found[key] = true
      if not seen or not seen[key] then
        local envelope, chunk = get_volume_envelope(take)
        if envelope then
          if set_visible(envelope, chunk, visible) then
            changed = true
          end
        elseif visible then
          missing[guid] = key
          missing_count = missing_count + 1
        end
      end
    end
  end

  if missing_count > 0 then
    if add_missing_envelopes(item, missing, missing_count) then
      changed = true
    else
      for _, key in pairs(missing) do
        found[key] = nil
      end
      r.ShowConsoleMsg("Room404 Take Volume Envelope: could not add an envelope to an audio item.\n")
    end
  end
  if changed then
    r.UpdateItemInProject(item)
  end
  return changed
end

local function apply_project(project, visible, seen)
  local found, changed = {}, false
  r.PreventUIRefresh(1)
  local ok, err = xpcall(function()
    for index = 0, r.CountMediaItems(project) - 1 do
      if apply_item(r.GetMediaItem(project, index), visible, seen, found) then
        changed = true
      end
    end
  end, debug.traceback)
  r.PreventUIRefresh(-1)
  if changed then
    r.MarkProjectDirty(project)
    r.UpdateArrange()
  end
  if not ok then
    error(err, 0)
  end
  return found
end

local function project_key(project)
  return "enabled:" .. tostring(project)
end

local function enabled(project)
  return project and r.HasExtState(namespace, project_key(project))
end

local function refresh_toolbar(project)
  if command > 0 then
    local state = enabled(project) and 1 or 0
    if r.GetToggleCommandStateEx(section, command) ~= state then
      r.SetToggleCommandState(section, command, state)
      r.RefreshToolbar2(section, command)
    end
  end
end

local function is_recording(project)
  return math.floor(r.GetPlayStateEx(project) / 4) % 2 == 1
end

local function start_watcher(initial_project, initial_seen)
  local projects = {}
  local last_poll = 0
  if initial_seen then
    projects[initial_project] = {
      seen = initial_seen,
      revision = r.GetProjectStateChangeCount(initial_project),
    }
  end

  local function watch()
    local now = r.time_precise()
    if now - last_poll < 0.15 then
      r.defer(watch)
      return
    end
    last_poll = now

    local current = r.EnumProjects(-1, "")
    local open, any_enabled = {}, false
    local index = 0
    while true do
      local project = r.EnumProjects(index, "")
      if not project then
        break
      end
      open[project] = true
      if enabled(project) then
        any_enabled = true
        projects[project] = projects[project] or {}
      end
      index = index + 1
    end
    for project in pairs(projects) do
      if not open[project] then
        r.DeleteExtState(namespace, project_key(project), false)
        projects[project] = nil
      elseif not enabled(project) then
        projects[project] = nil
      end
    end
    refresh_toolbar(current)
    if not any_enabled then
      return
    end

    -- Wait for recording to finish before touching the newly recorded takes.
    local entry = projects[current]
    if entry and not is_recording(current) then
      local revision = r.GetProjectStateChangeCount(current)
      if revision ~= entry.revision then
        entry.seen = apply_project(current, true, entry.seen)
        entry.revision = r.GetProjectStateChangeCount(current)
      end
    end
    r.defer(watch)
  end
  r.defer(watch)
end

local function main()
  if not r.set_action_options then
    r.MB("This action requires a version of REAPER that supports set_action_options.",
      "Room404 Take Volume Envelope", 0)
    return
  end
  -- Restart this deferred script immediately on the next toolbar click.
  r.set_action_options(3)

  local project = r.EnumProjects(-1, "")
  if not project then
    return
  end

  local visible = not enabled(project)
  if visible then
    r.SetExtState(namespace, project_key(project), "1", false)
  else
    r.DeleteExtState(namespace, project_key(project), false)
  end

  local seen
  if not visible or not is_recording(project) then
    seen = apply_project(project, visible)
  end
  refresh_toolbar(project)

  -- Other tabs can still be enabled when the current one is switched off.
  -- Deferring also prevents a display toggle from adding its own undo step.
  start_watcher(project, visible and seen or nil)
end

main()
