-- @description Room404_Insert new track below selected track (same color)
-- @version 1.1.0
-- @author Minseok Bang

local sel = reaper.GetSelectedTrack(0, 0)
if not sel then return end

local color = reaper.GetTrackColor(sel)
local idx = reaper.GetMediaTrackInfo_Value(sel, "IP_TRACKNUMBER")
local tail = sel
local depth = reaper.GetMediaTrackInfo_Value(sel, "I_FOLDERDEPTH")

-- 폴더 부모라면 전체 자식 뒤로 삽입 위치 이동
if depth > 0 then
  local count = reaper.CountTracks(0)

  while depth > 0 and idx < count do
    tail = reaper.GetTrack(0, idx)
    depth = depth
      + reaper.GetMediaTrackInfo_Value(tail, "I_FOLDERDEPTH")
    idx = idx + 1
  end

  -- 종료 지점을 찾지 못한 폴더는 변경하지 않음
  if depth > 0 then return end
end

local tailDepth = reaper.GetMediaTrackInfo_Value(tail, "I_FOLDERDEPTH")

reaper.Undo_BeginBlock()

reaper.InsertTrackAtIndex(idx, true)
local dst = reaper.GetTrack(0, idx)

-- 같은 부모를 유지하도록 필요한 폴더 종료만 새 트랙으로 이동
if depth < 0 then
  reaper.SetMediaTrackInfo_Value(tail, "I_FOLDERDEPTH", tailDepth - depth)
end
reaper.SetMediaTrackInfo_Value(dst, "I_FOLDERDEPTH", depth)

if color ~= 0 then
  reaper.SetTrackColor(dst, color)
end

reaper.SetOnlyTrackSelected(dst)

reaper.TrackList_AdjustWindows(false)
reaper.UpdateArrange()
reaper.Undo_EndBlock(
  "Room404_Insert new track below selected track (same color)", -1
)
