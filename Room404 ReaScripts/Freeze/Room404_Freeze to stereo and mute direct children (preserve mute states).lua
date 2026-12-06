-- @description Room404_Freeze to stereo and mute direct children (preserve mute states)
-- @version 1.0.5
-- @author Minseok Bang

local ACTION_NAME = 'Room404_Freeze to stereo and mute direct children (preserve mute states)'
local MODE = 'stereo'
local PRESERVE_MUTE = true

-- Requires REAPER 7.43+; no SWS or other extensions required.
-- Each distributed action is standalone. Native freeze settings are unchanged.
local r = reaper
local THRESHOLD_DB = -90
local SILENCE_SECONDS = 0.100
local BLOCK_FRAMES = 4096
local FREEZE_PREFIX = '❄️ '
local STATE_PREFIX = 'P_EXT:MSB_FREEZE_MUTE_V1_'
local warnings = {}
local function warn(s) warnings[#warnings + 1] = s end
local function label(tr)
  local _, name = r.GetTrackName(tr)
  return name
end
local function depth(tr) return math.floor(r.GetMediaTrackInfo_Value(tr, 'I_FREEZECOUNT')) end
local function key(n) return STATE_PREFIX .. n end
local function read_state(tr, n)
  local _, s = r.GetSetMediaTrackInfo_String(tr, key(n), '', false)
  return s
end
local function write_state(tr, n, s)
  -- Empty P_EXT values remove the entry. A false API return must not be
  -- interpreted as a failed deletion; verify the stored value instead.
  r.GetSetMediaTrackInfo_String(tr, key(n), s, true)
  local _, actual = r.GetSetMediaTrackInfo_String(tr, key(n), '', false)
  assert((actual or '') == s, 'Could not save mute state (read-back mismatch)')
end
local function track_name(tr)
  local _, name = r.GetSetMediaTrackInfo_String(tr, 'P_NAME', '', false)
  return name or ''
end
local function update_freeze_name(tr, name, frozen)
  -- Only the exact leading marker is managed. Keep the current user-edited
  -- name rather than restoring an old name from a native freeze snapshot.
  if frozen then
    if name:sub(1, #FREEZE_PREFIX) ~= FREEZE_PREFIX then name = FREEZE_PREFIX .. name end
  elseif name:sub(1, #FREEZE_PREFIX) == FREEZE_PREFIX then
    name = name:sub(#FREEZE_PREFIX + 1)
  end
  r.GetSetMediaTrackInfo_String(tr, 'P_NAME', name, true)
  if track_name(tr) ~= name then warn('Could not update freeze marker in track name.') end
end
local function children(tr)
  local out = {}
  for i = 0, r.CountTracks(0) - 1 do
    local child = r.GetTrack(0, i)
    if r.GetParentTrack(child) == tr then out[#out + 1] = child end
  end
  return out
end
local function snapshot(tr, list)
  local lines = {'v1 ' .. r.GetTrackGUID(tr)}
  for _, child in ipairs(list) do
    lines[#lines + 1] = r.GetTrackGUID(child) .. ' ' ..
      (r.GetMediaTrackInfo_Value(child, 'B_MUTE') > 0 and '1' or '0')
  end
  return table.concat(lines, '\n')
end
local function unmute_children(tr)
  for _, child in ipairs(children(tr)) do r.SetMediaTrackInfo_Value(child, 'B_MUTE', 0) end
end
local function restore_children(tr, saved)
  local owner = (saved or ''):match('^v1 ([^\n]+)')
  local states, valid = {}, owner == r.GetTrackGUID(tr)
  if valid then
    for line in saved:gmatch('[^\n]+') do
      if line ~= 'v1 ' .. owner then
        local guid, mute = line:match('^({[^}]+}) ([01])$')
        if not guid or states[guid] ~= nil then valid = false; break end
        states[guid] = tonumber(mute)
      end
    end
  end
  if not valid then
    -- Native/other freeze actions may have no matching snapshot. Fall back
    -- silently, but only after the native unfreeze has actually succeeded.
    unmute_children(tr)
    return
  end
  -- With a valid snapshot, leave newly added/reparented tracks unchanged.
  for _, child in ipairs(children(tr)) do
    local mute = states[r.GetTrackGUID(child)]
    if mute ~= nil then r.SetMediaTrackInfo_Value(child, 'B_MUTE', mute) end
  end
end
local function snapshot_routing(list)
  local states = {}
  for _, child in ipairs(list) do
    states[child] = r.GetMediaTrackInfo_Value(child, 'B_MAINSEND')
  end
  return states
end

-- Inspect only the rendered track's trailing audio, never source-item bounds.
local function find_cut(tr)
  local first, last, sr, channels = math.huge, -math.huge, 0, 0
  for i = 0, r.CountTrackMediaItems(tr) - 1 do
    local item = r.GetTrackMediaItem(tr, i)
    local take = r.GetActiveTake(item)
    if not take or r.TakeIsMIDI(take) then error('Non-audio freeze result; trim skipped') end
    local src = r.GetMediaItemTake_Source(take)
    sr = math.max(sr, r.GetMediaSourceSampleRate(src))
    channels = math.max(channels, r.GetMediaSourceNumChannels(src))
    local pos = r.GetMediaItemInfo_Value(item, 'D_POSITION')
    first = math.min(first, pos)
    last = math.max(last, pos + r.GetMediaItemInfo_Value(item, 'D_LENGTH'))
  end
  if sr <= 0 or channels <= 0 or last - first < SILENCE_SECONDS then return nil end
  local accessor = r.CreateTrackAudioAccessor(tr)
  if not accessor then error('Cannot read frozen audio; trim skipped') end
  local ok, result = xpcall(function()
    -- Track accessor times are project times. Refuse incomplete coverage so an
    -- unreadable tail is not mistaken for silence.
    local start = math.max(first, r.GetAudioAccessorStartTime(accessor))
    local finish = r.GetAudioAccessorEndTime(accessor)
    if finish < last - 1 / sr then error('Incomplete audio coverage; trim skipped') end
    local total = math.floor((last - start) * sr + 1e-7)
    local required = math.ceil(SILENCE_SECONDS * sr)
    if total < required then return nil end
    local threshold = 10 ^ (THRESHOLD_DB / 20)
    local buffer = r.new_array(BLOCK_FRAMES * channels)
    local quiet_frames, remaining = 0, total
    while remaining > 0 do
      local frames = math.min(BLOCK_FRAMES, remaining)
      local offset = remaining - frames
      buffer.clear()
      local status = r.GetAudioAccessorSamples(accessor, sr, channels,
        start + offset / sr, frames, buffer)
      if status < 0 then error('Audio read failed; trim skipped') end
      local samples = buffer.table(1, frames * channels)
      for frame = frames - 1, 0, -1 do
        local quiet = true
        for ch = 1, channels do
          local value = samples[frame * channels + ch]
          if value ~= value or math.abs(value) >= threshold then quiet = false; break end
        end
        if not quiet then
          -- Keep the last audible frame; cut at the following frame boundary.
          if quiet_frames >= required then return start + (offset + frame + 1) / sr end
          return nil
        end
        quiet_frames = quiet_frames + 1
      end
      remaining = offset
    end
    -- An entirely silent render has no last audible frame. Keep it rather than
    -- deleting every frozen item (which can complicate native unfreeze).
    return nil
  end, debug.traceback)
  r.DestroyAudioAccessor(accessor)
  if not ok then error(result) end
  return result
end
local function trim(tr)
  local cut = find_cut(tr)
  if not cut then return end
  for i = r.CountTrackMediaItems(tr) - 1, 0, -1 do
    local item = r.GetTrackMediaItem(tr, i)
    local pos = r.GetMediaItemInfo_Value(item, 'D_POSITION')
    local finish = pos + r.GetMediaItemInfo_Value(item, 'D_LENGTH')
    if pos >= cut then
      assert(r.DeleteTrackMediaItem(tr, item), 'Could not remove tail-only item')
    elseif finish > cut then
      -- Direct API edits preserve source media files; successful freeze unlocks below.
      assert(r.SetMediaItemLength(item, cut - pos, false), 'Could not shorten frozen item')
    end
  end
end

local major, minor = r.GetAppVersion():match('^(%d+)%.(%d+)')
if not major or tonumber(major) < 7 or (tonumber(major) == 7 and tonumber(minor) < 43) then
  r.ShowMessageBox('These actions require REAPER 7.43 or newer (freeze-state API).', ACTION_NAME, 0)
  return
end
local selected, records = {}, {}
for i = 0, r.CountSelectedTracks(0) - 1 do selected[#selected + 1] = r.GetSelectedTrack(0, i) end
if #selected == 0 then r.defer(function() end); return end
-- Snapshot every track before rendering or muting any track.
for _, tr in ipairs(selected) do
  local n = depth(tr)
  local list = children(tr)
  records[#records + 1] = {
    track = tr, before = n, children = list, name = track_name(tr),
    routing = MODE ~= 'unfreeze' and snapshot_routing(list) or nil,
    saved = MODE == 'unfreeze' and read_state(tr, n) or snapshot(tr, list),
  }
end
r.Undo_BeginBlock2(0)
local ok, err = xpcall(function()
  -- Use one native multi-track action. Do not mute inputs while it renders.
  local command = MODE == 'stereo' and 41223 or MODE == 'mono' and 40901 or 41644
  r.Main_OnCommand(command, 0)
  for _, record in ipairs(records) do
    local tr = record.track
    local after = depth(tr)
    if (MODE == 'unfreeze' and after == record.before - 1)
        or (MODE ~= 'unfreeze' and after == record.before + 1) then
      update_freeze_name(tr, record.name, after > 0)
    end
    if MODE == 'unfreeze' then
      if after == record.before - 1 then
        if PRESERVE_MUTE then restore_children(tr, record.saved)
        else unmute_children(tr) end
        write_state(tr, record.before, '')
      end
    elseif after == record.before + 1 then
      -- Save BEFORE muting. One key per native freeze layer supports repeated freezes.
      -- Non-preserving actions clear this layer's key to avoid stale restoration.
      write_state(tr, after, PRESERVE_MUTE and record.saved or '')
      local trim_ok, trim_err = xpcall(function() trim(tr) end, debug.traceback)
      if not trim_ok then warn(label(tr) .. ': ' .. trim_err) end
      -- Native freeze locks its rendered items. Leave the final items editable.
      for i = 0, r.CountTrackMediaItems(tr) - 1 do
        local item = r.GetTrackMediaItem(tr, i)
        if not r.SetMediaItemInfo_Value(item, 'C_LOCK', 0) then
          warn(label(tr) .. ': could not unlock a frozen item.')
        end
      end
      for _, child in ipairs(record.children) do r.SetMediaTrackInfo_Value(child, 'B_MUTE', 1) end
      -- Native folder freeze disables child parent sends. Restore their original
      -- on/off state AFTER muting, without retaining routing data in the project.
      for _, child in ipairs(record.children) do
        assert(r.SetMediaTrackInfo_Value(child, 'B_MAINSEND', record.routing[child]),
          'Could not restore direct child parent routing')
      end
    end
    -- No depth change means cancelled/failed/not applicable: do not trim or mute.
  end
end, debug.traceback)
r.Undo_EndBlock2(0, ACTION_NAME, -1)
r.UpdateArrange()
if not ok then warn(err .. '\nUse Undo to revert this action if needed.') end
if #warnings > 0 then r.ShowMessageBox(table.concat(warnings, '\n\n'), ACTION_NAME, 0) end
