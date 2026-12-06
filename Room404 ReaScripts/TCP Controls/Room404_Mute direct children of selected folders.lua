-- @description Room404_Mute direct children of selected folders
-- @version 1.0.0
-- @author Minseok Bang
-- Mute only immediate folder children. No freeze/unfreeze commands are run.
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
  if parent and parents[parent] and reaper.GetMediaTrackInfo_Value(track, "B_MUTE") ~= 1 then
    targets[#targets + 1] = track
  end
end
if #targets == 0 then return end

reaper.Undo_BeginBlock2(project)
for _, track in ipairs(targets) do
  reaper.SetMediaTrackInfo_Value(track, "B_MUTE", 1)
end
reaper.UpdateArrange()
reaper.Undo_EndBlock2(project, "Room404_Mute direct children of selected folders", -1)
