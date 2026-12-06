-- @description Room404_Bounce to track 1 - Restore selected items
-- @version 1.0.2
-- @author Minseok Bang

local ACTION_NAME = 'Room404_Bounce to track 1 - Restore selected items'
local MODE = 'restore'

-- REAPER 7.62+; native stereo post-fader stem render, one file per selected item.
-- P_EXT records are project-persistent and participate in the undo state.
local r = reaper
local ITEM_KEY = 'P_EXT:MSB_BOUNCE_TRACK1_V1'
local TRACK_KEY = 'P_EXT:MSB_BOUNCE_TRACK1_BASE_V1'
local EPS = 1e-9
local function require_ok(ok, message) if not ok then error(message, 0) end end
local function short_error(message) return tostring(message):match('^(.-)\nstack traceback:') or tostring(message) end
local function info(message) r.ShowMessageBox(short_error(message), ACTION_NAME, 0) end
local function hex(s) return (tostring(s):gsub('.', function(c) return ('%02x'):format(c:byte()) end)) end
local function unhex(s)
  require_ok(#s % 2 == 0 and not s:find('[^0-9a-f]'), 'Invalid saved bounce data.')
  return (s:gsub('..', function(c) return string.char(tonumber(c, 16)) end))
end
local function encode(t)
  local keys, lines = {}, {'MSB1'}
  for k in pairs(t) do keys[#keys+1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do lines[#lines+1] = hex(k) .. '=' .. hex(t[k]) end
  return table.concat(lines, '\n')
end
local function decode(s)
  if s == '' then return nil end
  require_ok(s:sub(1, 5) == 'MSB1\n', 'Invalid saved bounce data.')
  local out = {}
  for line in s:sub(6):gmatch('[^\n]+') do
    local k, v = line:match('^([0-9a-f]+)=([0-9a-f]*)$')
    require_ok(k, 'Invalid saved bounce data.')
    k = unhex(k); require_ok(out[k] == nil, 'Duplicate saved bounce field.')
    out[k] = unhex(v)
  end
  return out
end
local function istr(item, key, value)
  if value ~= nil then r.GetSetMediaItemInfo_String(item, key, value, true) end
  local _, s = r.GetSetMediaItemInfo_String(item, key, '', false)
  if value ~= nil then require_ok(s == value, 'Could not save item state.') end
  return s
end
local function tstr(tr, key, value)
  if value ~= nil then r.GetSetMediaTrackInfo_String(tr, key, value, true) end
  local _, s = r.GetSetMediaTrackInfo_String(tr, key, '', false)
  if value ~= nil then require_ok(s == value, 'Could not save track state.') end
  return s
end
local function iguid(item) return istr(item, 'GUID') end
local function tracks()
  local out = {}; for i=0,r.CountTracks(0)-1 do out[#out+1]=r.GetTrack(0,i) end; return out
end
local function items(tr)
  local out={}
  for i=0,r.CountTrackMediaItems(tr)-1 do out[#out+1]=r.GetTrackMediaItem(tr,i) end
  return out
end
local function all_items()
  local out={}; for _,tr in ipairs(tracks()) do for _,it in ipairs(items(tr)) do out[#out+1]=it end end; return out
end
local function find_track(guid)
  for _,tr in ipairs(tracks()) do if r.GetTrackGUID(tr)==guid then return tr end end
end
local function find_item(guid)
  for _,it in ipairs(all_items()) do if iguid(it)==guid then return it end end
end
local function bounds(it)
  local a=r.GetMediaItemInfo_Value(it,'D_POSITION')
  return a,a+r.GetMediaItemInfo_Value(it,'D_LENGTH')
end
local function overlap(a,b,c,d) return a < d-EPS and c < b-EPS end
local function region_list()
  local out={}; local i=0
  while true do
    local ok,isr,a,b,name,id,color=r.EnumProjectMarkers3(0,i)
    if ok==0 then break end
    if isr then
      local success,guid=r.GetSetProjectInfo_String(0,'MARKER_GUID:'..i,'',false)
      out[#out+1]={id=id,guid=success and guid or '',a=a,b=b,name=name,index=i,color=color}
    end
    i=i+1
  end
  return out
end
local function renumber_regions()
  local regions=region_list()
  table.sort(regions,function(x,y)
    if x.a~=y.a then return x.a<y.a end
    if x.b~=y.b then return x.b<y.b end
    return x.index<y.index
  end)
  local changed,highest=false,#regions
  for i,region in ipairs(regions) do
    highest=math.max(highest,region.id)
    if region.id~=i then changed=true end
  end
  if not changed then return end
  -- Update existing regions in place: GUIDs and render targets stay attached.
  -- Stage into unused IDs first to avoid region-ID collisions (e.g. 2 -> 1).
  -- Positions never change; deferred sorting keeps enumeration indices stable.
  local function set_id(region,id)
    local flags=region.name=='' and 3 or 2
    require_ok(r.SetProjectMarkerByIndex2(0,region.index,true,region.a,region.b,
      id,region.name,region.color,flags),'리전 번호를 재정렬하지 못했습니다.')
  end
  local ok,err=xpcall(function()
    for i,region in ipairs(regions) do set_id(region,highest+i) end
    for i,region in ipairs(regions) do set_id(region,i) end
  end,debug.traceback)
  r.SetProjectMarkerByIndex2(0,-1,false,0,0,0,'',0,2)
  if not ok then error(err,0) end
end
local function fx_snapshot(tr)
  local t={owner=r.GetTrackGUID(tr),mute=tostring(r.GetMediaTrackInfo_Value(tr,'B_MUTE'))}
  for i=0,r.TrackFX_GetCount(tr)-1 do t['fx:'..r.TrackFX_GetFXGUID(tr,i)]=r.TrackFX_GetOffline(tr,i) and '1' or '0' end
  return t
end
local function apply_fx(tr,state)
  for i=0,r.TrackFX_GetCount(tr)-1 do
    local value=state['fx:'..r.TrackFX_GetFXGUID(tr,i)]
    if value and r.TrackFX_GetOffline(tr,i) ~= (value=='1') then
      r.TrackFX_SetOffline(tr,i,value=='1')
    end
  end
end
local function baseline(tr)
  local saved=decode(tstr(tr,TRACK_KEY))
  if saved then require_ok(saved.owner==r.GetTrackGUID(tr) and tonumber(saved.mute), 'Source track state does not match.') end
  return saved
end
local function job_on(it)
  local data=decode(istr(it,ITEM_KEY))
  if data then
    require_ok(data.id and data.original and data.result and data.source and data.region and
      tonumber(data.mute) and tonumber(data.solo), 'Incomplete saved bounce data.')
    require_ok(iguid(it)==data.original or iguid(it)==data.result,
      '복제된 아이템입니다. 연결된 원본 또는 원래 바운스 결과를 선택해 주세요.')
  end
  return data
end
local function selection()
  local out={}; for i=0,r.CountSelectedMediaItems(0)-1 do out[#out+1]=r.GetSelectedMediaItem(0,i) end; return out
end
local function preflight_render(selected)
  require_ok(#selected>0,'바운스할 원본 아이템을 선택해 주세요.')
  local target=r.GetTrack(0,0)
  require_ok(target,'1번 트랙이 없습니다.')
  local jobs={}
  for _,it in ipairs(selected) do
    local tr=r.GetMediaItem_Track(it)
    require_ok(tr~=target,'1번 트랙의 아이템은 바운스 원본으로 사용할 수 없습니다.')
    require_ok(not job_on(it),'이미 바운스된 아이템입니다. 먼저 Restore를 실행해 주세요.')
    local take=r.GetActiveTake(it)
    require_ok(take and not r.TakeIsMIDI(take),'오디오 아이템만 선택해 주세요.')
    require_ok(r.GetMediaTrackInfo_Value(tr,'I_FREEMODE')~=2,
      '고정 레인 트랙은 지원하지 않습니다. 재생할 대사를 일반 트랙으로 옮겨 주세요.')
    local a,b=bounds(it);require_ok(b>a,'길이가 없는 아이템입니다.')
    for _,existing in ipairs(items(target)) do
      local c,d=bounds(existing)
      require_ok(not overlap(a,b,c,d),'같은 구간에 아이템이 있습니다')
    end
    for _,other in ipairs(jobs) do require_ok(not overlap(a,b,other.a,other.b),
      '선택한 아이템끼리 시간이 겹칩니다. 1번 트랙에 겹치지 않게 바운스할 수 있도록 나누어 선택해 주세요.') end
    local _,name=r.GetSetMediaItemTakeInfo_String(take,'P_NAME','',false)
    jobs[#jobs+1]={item=it,track=tr,a=a,b=b,name=name,
      mute=r.GetMediaItemInfo_Value(it,'B_MUTE_ACTUAL'),solo=r.GetMediaItemInfo_Value(it,'C_MUTE_SOLO')}
  end
  table.sort(jobs,function(x,y) return x.a<y.a end)
  return target,jobs
end
local function preflight_restore(selected)
  require_ok(#selected>0,'복원할 바운스 결과 또는 원본 아이템을 선택해 주세요.')
  local jobs,seen={},{}
  for _,it in ipairs(selected) do
    local job=job_on(it);require_ok(job,'선택한 아이템에 바운스 연결 정보가 없습니다.')
    if not seen[job.id] then
      local tr=find_track(job.source);local original=find_item(job.original)
      require_ok(tr and original and r.GetMediaItem_Track(original)==tr,
        '원본 트랙 또는 원본 아이템이 삭제되었거나 다른 트랙으로 옮겨졌습니다. 복원을 중단합니다.')
      require_ok(baseline(tr),'원본 트랙 상태 정보가 없습니다.')
      local origdata=job_on(original)
      require_ok(origdata and origdata.id==job.id,'원본의 연결 정보가 다릅니다.')
      local result=find_item(job.result)
      if result then local rd=job_on(result);require_ok(rd and rd.id==job.id,'결과의 연결 정보가 다릅니다.') end
      jobs[#jobs+1]=job;seen[job.id]=true
    end
  end
  return jobs
end
local function snapshot_ui()
  local t={tracks={},selected_items=selection()}
  for _,tr in ipairs(tracks()) do
    if r.IsTrackSelected(tr) then t.tracks[#t.tracks+1]=tr end
  end
  t.a,t.b=r.GetSet_LoopTimeRange2(0,false,false,0,0,false)
  t.la,t.lb=r.GetSet_LoopTimeRange2(0,false,true,0,0,false)
  return t
end
local function restore_ui(t)
  for _,tr in ipairs(tracks()) do r.SetTrackSelected(tr,false) end
  for _,tr in ipairs(t.tracks) do if r.ValidatePtr2(0,tr,'MediaTrack*') then r.SetTrackSelected(tr,true) end end
  r.SelectAllMediaItems(0,false)
  for _,it in ipairs(t.selected_items) do if r.ValidatePtr2(0,it,'MediaItem*') then r.SetMediaItemSelected(it,true) end end
  r.GetSet_LoopTimeRange2(0,true,false,t.a,t.b,false)
  r.GetSet_LoopTimeRange2(0,true,true,t.la,t.lb,false)
end
-- In-memory configuration overrides are restored even when rendering fails.
local function config_tail()
  if r.set_config_var_string then
    local ok,value=r.get_config_var_string('rendertail')
    require_ok(ok,'Could not read render tail preference.')
    require_ok(r.set_config_var_string('rendertail','0',0)>0,'Could not disable render tail.')
    return function() require_ok(r.set_config_var_string('rendertail',value,0)>0,'Could not restore render tail preference.') end
  end
  require_ok(r.SNM_GetIntConfigVar and r.SNM_SetIntConfigVar,'REAPER 최신 버전 또는 SWS 확장이 필요합니다.')
  local value=r.SNM_GetIntConfigVar('rendertail',-999)
  require_ok(value~=-999 and r.SNM_SetIntConfigVar('rendertail',0),'Could not set render tail.')
  return function() require_ok(r.SNM_SetIntConfigVar('rendertail',value),'Could not restore render tail.') end
end
local function isolate(job)
  local state={tracks={},items={},receives={},fx=fx_snapshot(job.track)}
  for _,tr in ipairs(tracks()) do
    state.tracks[#state.tracks+1]={tr=tr,solo=r.GetMediaTrackInfo_Value(tr,'I_SOLO'),main=r.GetMediaTrackInfo_Value(tr,'B_MAINSEND')}
  end
  state.mute=r.GetMediaTrackInfo_Value(job.track,'B_MUTE')
  for _,it in ipairs(items(job.track)) do state.items[#state.items+1]={it=it,mute=r.GetMediaItemInfo_Value(it,'B_MUTE_ACTUAL'),solo=r.GetMediaItemInfo_Value(it,'C_MUTE_SOLO')} end
  for i=0,r.GetTrackNumSends(job.track,-1)-1 do state.receives[i]=r.GetTrackSendInfo_Value(job.track,-1,i,'B_MUTE') end
  local function restore()
    for _,s in ipairs(state.tracks) do
      if r.ValidatePtr2(0,s.tr,'MediaTrack*') then
        r.SetMediaTrackInfo_Value(s.tr,'I_SOLO',s.solo);r.SetMediaTrackInfo_Value(s.tr,'B_MAINSEND',s.main)
      end
    end
    for _,s in ipairs(state.items) do
      r.SetMediaItemInfo_Value(s.it,'B_MUTE_ACTUAL',s.mute);r.SetMediaItemInfo_Value(s.it,'C_MUTE_SOLO',s.solo)
    end
    for i,mute in pairs(state.receives) do r.SetTrackSendInfo_Value(job.track,-1,i,'B_MUTE',mute) end
    apply_fx(job.track,state.fx);r.SetMediaTrackInfo_Value(job.track,'B_MUTE',state.mute)
  end
  local ok,err=xpcall(function()
    for _,s in ipairs(state.tracks) do
      r.SetMediaTrackInfo_Value(s.tr,'I_SOLO',0)
      -- Suppress folder-child audio entering the rendered source track.
      if r.GetParentTrack(s.tr)==job.track then r.SetMediaTrackInfo_Value(s.tr,'B_MAINSEND',0) end
    end
    for _,s in ipairs(state.items) do
      r.SetMediaItemInfo_Value(s.it,'B_MUTE',s.it==job.item and job.mute or 1)
      if s.it==job.item then r.SetMediaItemInfo_Value(s.it,'C_MUTE_SOLO',job.solo) end
    end
    for i in pairs(state.receives) do r.SetTrackSendInfo_Value(job.track,-1,i,'B_MUTE',1) end
    r.SetMediaTrackInfo_Value(job.track,'B_MUTE',0)
    local base=baseline(job.track);if base then apply_fx(job.track,base) end
    r.SetOnlyTrackSelected(job.track)
    r.GetSet_LoopTimeRange2(0,true,false,job.a,job.b,false)
  end,debug.traceback)
  if not ok then restore();error(err,0) end
  return restore
end
local function render_one(target,job)
  local before={};for _,tr in ipairs(tracks()) do before[tr]=true end
  local cleanup=isolate(job)
  local ok,err=xpcall(function() r.Main_OnCommand(41716,0) end,debug.traceback)
  cleanup();if not ok then error(err,0) end
  local added={};for _,tr in ipairs(tracks()) do if not before[tr] then added[#added+1]=tr end end
  require_ok(#added==1 and r.CountTrackMediaItems(added[1])==1,
    '렌더가 취소되었거나 결과를 확인할 수 없습니다. 이번 바운스를 되돌립니다.')
  local stem=added[1];local it=r.GetTrackMediaItem(stem,0);local a,b=bounds(it)
  local take=r.GetActiveTake(it);require_ok(take,'Rendered take is missing.')
  local src=r.GetMediaItemTake_Source(take);local sr=r.GetMediaSourceSampleRate(src)
  local tolerance=sr>0 and 1.1/sr or 0.0001
  local length,isqn=r.GetMediaSourceLength(src)
  require_ok(math.abs(a-job.a)<=tolerance and math.abs(b-job.b)<=tolerance and not isqn and
    math.abs(length-(job.b-job.a))<=tolerance,'렌더 파일 길이가 선택한 아이템 길이와 다릅니다. 이번 바운스를 되돌립니다.')
  require_ok(r.MoveMediaItemToTrack(it,target),'Could not move rendered item to track 1.')
  -- Fades and gains are already printed; do not apply defaults a second time.
  for _,k in ipairs({'D_FADEINLEN','D_FADEOUTLEN','D_FADEINLEN_AUTO','D_FADEOUTLEN_AUTO','C_LOCK','B_MUTE'}) do r.SetMediaItemInfo_Value(it,k,0) end
  r.SetMediaItemInfo_Value(it,'D_VOL',1);r.SetMediaItemTakeInfo_Value(take,'D_VOL',1)
  r.SetMediaItemTakeInfo_Value(take,'D_PAN',0)
  r.GetSetMediaItemTakeInfo_String(take,'P_NAME',job.name,true)
  r.DeleteTrack(stem)
  local next_id=1;for _,region in ipairs(region_list()) do next_id=math.max(next_id,region.id+1) end
  local id=r.AddProjectMarker2(0,true,job.a,job.b,job.name,next_id,0)
  require_ok(id>=0,'Could not create region.')
  r.SetRegionRenderMatrix(0,id,target,1)
  local guid
  for _,region in ipairs(region_list()) do if region.id==id then guid=region.guid end end
  require_ok(guid and guid~='','Could not identify region.')
  local record={id=r.genGuid(),original=iguid(job.item),result=iguid(it),source=r.GetTrackGUID(job.track),
    target=r.GetTrackGUID(target),region=guid,mute=tostring(job.mute),solo=tostring(job.solo)}
  local encoded=encode(record)
  istr(job.item,ITEM_KEY,encoded);istr(it,ITEM_KEY,encoded)
  r.SetMediaItemInfo_Value(job.item,'B_MUTE',1)
  return it
end
local function do_render(target,jobs)
  -- Baselines are captured once per source, before any rendering in this batch.
  local sources={}
  for _,job in ipairs(jobs) do
    if not sources[job.track] then
      sources[job.track]=true
      local base=baseline(job.track)
      if not base then
        -- New bounces only change mute; FX offline flags belong to the user.
        -- Existing fx: fields are kept solely for restoring v1.0.0 bounces.
        base={owner=r.GetTrackGUID(job.track),mute=tostring(r.GetMediaTrackInfo_Value(job.track,'B_MUTE'))}
      end
      tstr(job.track,TRACK_KEY,encode(base))
    end
  end
  local outputs={}
  for _,job in ipairs(jobs) do outputs[#outputs+1]=render_one(target,job) end
  for tr in pairs(sources) do
    r.SetMediaTrackInfo_Value(tr,'B_MUTE',1)
  end
  return outputs
end
local function do_restore(jobs)
  local originals,sources={},{ }
  for _,job in ipairs(jobs) do
    local tr=find_track(job.source);local orig=find_item(job.original);local result=find_item(job.result)
    if result then require_ok(r.DeleteTrackMediaItem(r.GetMediaItem_Track(result),result),'Could not remove bounce result.') end
    for _,region in ipairs(region_list()) do
      if region.guid==job.region then require_ok(r.DeleteProjectMarker(0,region.id,true),'Could not remove bounce region.');break end
    end
    r.SetMediaItemInfo_Value(orig,'B_MUTE_ACTUAL',tonumber(job.mute))
    r.SetMediaItemInfo_Value(orig,'C_MUTE_SOLO',tonumber(job.solo))
    istr(orig,ITEM_KEY,''); originals[#originals+1]=orig;sources[tr]=true
  end
  for tr in pairs(sources) do
    local base=baseline(tr);apply_fx(tr,base);r.SetMediaTrackInfo_Value(tr,'B_MUTE',tonumber(base.mute))
    local remaining=false
    for _,it in ipairs(all_items()) do
      local data=decode(istr(it,ITEM_KEY))
      if data and data.source==r.GetTrackGUID(tr) and (iguid(it)==data.original or iguid(it)==data.result) then
        remaining=true
        local orig=find_item(data.original)
        if orig then r.SetMediaItemInfo_Value(orig,'B_MUTE',1) end
      end
    end
    if not remaining then tstr(tr,TRACK_KEY,'') end
  end
  return originals
end

local function main()
  require_ok(r.GetPlayState()==0,'재생 또는 녹음을 멈춘 뒤 실행해 주세요.')
  local selected=selection();local target,jobs
  if MODE=='render' then target,jobs=preflight_render(selected) else jobs=preflight_restore(selected) end
  local ui=snapshot_ui();local restore_tail;local settings={};local outputs
  -- Configuration failures occur before starting a project transaction.
  if MODE=='render' then restore_tail=config_tail() end
  r.Undo_BeginBlock2(0)
  local ok,err=xpcall(function()
    if MODE=='render' then
      for _,k in ipairs({'RENDER_TAILFLAG','RENDER_TAILMS','RENDER_NORMALIZE'}) do
        settings[k]=r.GetSetProjectInfo(0,k,0,false);r.GetSetProjectInfo(0,k,0,true)
      end
      outputs=do_render(target,jobs)
    else outputs=do_restore(jobs) end
    renumber_regions() -- Once per successful batch, inside the same Undo block.
  end,debug.traceback)
  local clean_ok,clean_err=xpcall(function()
    for k,v in pairs(settings) do r.GetSetProjectInfo(0,k,v,true) end
    if restore_tail then restore_tail() end
    restore_ui(ui)
    if ok and outputs then
      r.SelectAllMediaItems(0,false)
      for _,it in ipairs(outputs) do r.SetMediaItemSelected(it,true) end
    end
  end,debug.traceback)
  local undo_label=(ok and clean_ok) and ACTION_NAME or (ACTION_NAME..' [failed '..r.genGuid()..']')
  r.Undo_EndBlock2(0,undo_label,-1)
  if not ok or not clean_ok then
    -- Only roll back this exact transaction, never a previous user's action.
    if r.Undo_CanUndo2(0)==undo_label then r.Undo_DoUndo2(0) end
    restore_ui(ui)
    error(short_error(err or clean_err or 'Bounce failed')..'\n이번 작업을 되돌렸습니다. 생성된 미디어 파일은 디스크에 남을 수 있습니다.',0)
  end
  -- Media files stay on disk so Undo/Redo can restore references safely.
  r.UpdateArrange();r.TrackList_AdjustWindows(false)
end
local ok,err=xpcall(main,debug.traceback)
if not ok then info(err) end
