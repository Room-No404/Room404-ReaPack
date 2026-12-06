-- @description Room404_Unmute direct children of selected folders
-- @version 1.0.0
-- @author Minseok Bang
-- Unmute only immediate folder children. No freeze/unfreeze commands are run.
-- This sets mute OFF; it does not restore a previously saved mute state.
-- Multiple selected folders are supported; each one's direct children are affected.
local project = 0
local parents = {}
for i = 0, reaper.CountSelectedTracks(project) - 1 do
  parents[reaper.GetSelectedTrack(project, i)] = true
end

local targets = {}
for i = 0, reaper.CountTracks(project) - 1 do
  local track = reaper.GetTrack(project, i)
  local parent = reaper.GetParentTrack(track)
  if parent and parents[parent] and reaper.GetMediaTrackInfo_Value(track, "B_MUTE") ~= 0 then
    targets[#targets + 1] = track
  end
end
if #targets == 0 then return end

reaper.Undo_BeginBlock2(project)
for _, track in ipairs(targets) do
  reaper.SetMediaTrackInfo_Value(track, "B_MUTE", 0)
end
reaper.UpdateArrange()
reaper.Undo_EndBlock2(project, "Room404_Unmute direct children of selected folders", -1)
