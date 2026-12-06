-- @description Room404_ReNamer
-- @version 2.0.1
-- @author Minseok Bang
-- @requires REAPER 7 and ReaImGui 0.10+ (ReaPack)
-- Double-click editable names to edit. Drag name cells to select a range.
-- Drag the green fill handle to copy / extend trailing numbers.
-- All changes are drafts until Apply visible changes is clicked.

local R = reaper
local M = {}
function M.track_name(track)
  local _, name = R.GetSetMediaTrackInfo_String(track, 'P_NAME', '', false)
  return name
end
function M.take_name(take)
  local _, name = R.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)
  return name
end
function M.track_key(track) return 'T:' .. R.GetTrackGUID(track) end
function M.take_key(take)
  local _, guid = R.GetSetMediaItemTakeInfo_String(take, 'GUID', '', false)
  return 'K:' .. guid
end
function M.source_filename(take)
  local source = R.GetMediaItemTake_Source(take)
  if not source then return nil end
  while R.GetMediaSourceParent(source) do source = R.GetMediaSourceParent(source) end
  local path = R.GetMediaSourceFileName(source, '')
  return path and path:match('([^/\\]+)$') or nil
end
function M.compact_path(path)
  local parts = {}
  for part in path:gmatch('[^/\\]+') do parts[#parts + 1] = part end
  if #parts <= 6 then return path end
  local separator = path:find('/', 1, true) and '/' or '\\'
  local prefix = path:match('^[/\\]+') or ''
  return prefix .. table.concat({parts[1], parts[2], parts[3], '...', parts[#parts-2], parts[#parts-1], parts[#parts]}, separator)
end
function M.snapshot(project)
  local groups, rows, wanted, selected = {}, {}, {}, {}
  for i = 0, R.CountSelectedTracks(project) - 1 do
    wanted[R.GetSelectedTrack(project, i)] = true
  end
  for i = 0, R.CountSelectedMediaItems(project) - 1 do
    local item = R.GetSelectedMediaItem(project, i)
    local track = R.GetMediaItemTrack(item)
    wanted[track] = true
    selected[track] = selected[track] or {}
    selected[track][#selected[track] + 1] = {item=item,
      position=R.GetMediaItemInfo_Value(item, 'D_POSITION'),
      index=R.GetMediaItemInfo_Value(item, 'IP_ITEMNUMBER')}
  end
  for i = 0, R.CountTracks(project) - 1 do
    local track = R.GetTrack(project, i)
    if wanted[track] then
      local g = {track = track, key = M.track_key(track), number = i + 1,
        name = M.track_name(track), first = #rows + 1}
      local items = selected[track] or {}
      table.sort(items, function(a, b)
        if a.position ~= b.position then return a.position < b.position end
        return a.index < b.index
      end)
      for n, entry in ipairs(items) do
        local item = entry.item
        local take = R.GetActiveTake(item)
        local _, guid = R.GetSetMediaItemInfo_String(item, 'GUID', '', false)
        rows[#rows + 1] = {id = guid, group = g, item = item, take = take,
          key = take and M.take_key(take), name = take and M.take_name(take), ordinal = n,
          file_name = take and M.source_filename(take),
          position = entry.position,
          position_text = R.format_timestr_pos and R.format_timestr_pos(entry.position, '', 0)}
      end
      if #items == 0 then rows[#rows + 1] = {id = g.key, group = g} end
      g.last = #rows
      groups[#groups + 1] = g
    end
  end
  return groups, rows
end
local audio_extensions = {wav=true, wave=true, aif=true, aiff=true, flac=true, mp3=true,
  ogg=true, opus=true, m4a=true, aac=true, wv=true, caf=true}
function M.clean_item_name(name)
  if not name then return name end
  local stem, ext = name:match('^(.*)%.([^%.]+)$')
  if stem and stem ~= '' and audio_extensions[ext:lower()] then return stem end
  return name
end
function M.value(drafts, key, original)
  if drafts[key] then return drafts[key].value end
  return key and key:sub(1, 2) == 'K:' and M.clean_item_name(original) or original
end
function M.stage(drafts, key, original, value)
  if not key then return end
  local base = drafts[key] and drafts[key].base or original
  local compare = base
  if key:sub(1, 2) == 'K:' then value = M.clean_item_name(value); compare = M.clean_item_name(base) end
  if value == compare then drafts[key] = nil
  else drafts[key] = {base = base, value = value} end
end
function M.folder_prefix(track, drafts)
  local names, parent = {}, R.GetParentTrack(track)
  while parent do
    table.insert(names, 1, M.value(drafts, M.track_key(parent), M.track_name(parent)))
    parent = R.GetParentTrack(parent)
  end
  if #names == 0 then return nil end -- A root track must not be erased.
  return table.concat(names, '_') .. '_'
end
function M.targets(rows, selected, column)
  local result, seen = {}, {}
  for i, row in ipairs(rows) do
    if selected[i] then
      local key = column == 3 and row.group.key or row.key
      if key and not seen[key] then
        seen[key] = true
        result[#result + 1] = {key = key, original = column == 3 and row.group.name or row.name,
          ptr = column == 3 and row.group.track or row.take, row = row}
      end
    end
  end
  return result
end
function M.series(values, index)
  if #values < 2 then return values[1] end
  local a, na = values[#values - 1]:match('^(.-)(%d+)$')
  local b, nb = values[#values]:match('^(.-)(%d+)$')
  if a and a == b then
    local n = tonumber(nb) + (tonumber(nb) - tonumber(na)) * index
    if n >= 0 then return b .. string.format('%0' .. #nb .. 'd', n) end
  end
  return values[#values]
end
-- Track-name ranges always contain complete merged cells.
function M.is_name_column(col)
  return col == 3 or col == 6 or col == 7
end
function M.span(rows, a, b, col)
  local first, last = math.min(a, b), math.max(a, b)
  if col == 3 then first, last = rows[first].group.first, rows[last].group.last end
  return first, last
end
function M.fill_plan(rows, source, hovered)
  local first, last = M.span(rows, math.min(source.first, hovered), math.max(source.last, hovered), source.column)
  local upward = hovered < source.first
  local range = {}
  for n = first, last do if n < source.first or n > source.last then range[n] = true end end
  local targets = M.targets(rows, range, source.column)
  local values = {}
  for n = 1, #source.values do values[n] = source.values[upward and (#source.values - n + 1) or n] end
  local changes, index = {}, 0
  for n = 1, #targets do
    local t = targets[upward and (#targets - n + 1) or n]
    if not source.keys[t.key] then
      index = index + 1
      t.value = M.series(values, index)
      changes[#changes + 1] = t
    end
  end
  return first, last, changes
end
function M.refresh_due(cache, p, state, selection, now)
  if cache.project ~= p or cache.state ~= state or cache.selection ~= selection or not cache.time or now - cache.time >= 1 then
    cache.project, cache.state, cache.selection, cache.time = p, state, selection, now
    return true
  end
  return false
end
function M.viewport_rows(count, origin_y, view_y, view_height, row_height)
  return math.max(1, math.floor((view_y - origin_y) / row_height) - 1),
    math.min(count, math.ceil((view_y + view_height - origin_y) / row_height) + 1)
end
-- View navigation never changes track/item selection or track height.
function M.center_scroll(position, track_y, track_height, page, minimum, maximum)
  local limit = math.max(minimum, maximum - math.max(0, page - 1))
  local target = math.floor(position + track_y + track_height / 2 - page / 2 + 0.5)
  return math.max(minimum, math.min(limit, target))
end
function M.focus_track(project, track)
  if not R.ValidatePtr2(project, track, 'MediaTrack*') then return false, 'Track is no longer available.' end
  if not (R.JS_Window_FindChildByID and R.JS_Window_GetScrollInfo and R.JS_Window_SetScrollPos) then
    return false, 'Track centering requires js_ReaScriptAPI (ReaPack).'
  end
  local arrange = R.JS_Window_FindChildByID(R.GetMainHwnd(), 1000)
  if not arrange then return false, 'Arrange view is not available.' end
  local ok, position, page, minimum, maximum = R.JS_Window_GetScrollInfo(arrange, 'VERT')
  if not ok or page <= 0 then return false, 'Arrange view scroll information is unavailable.' end
  local height = R.GetMediaTrackInfo_Value(track, 'I_TCPH')
  if height <= 0 then return false, 'Track is hidden or fully collapsed. Show it first.' end
  local y = R.GetMediaTrackInfo_Value(track, 'I_TCPY')
  local target = M.center_scroll(position, y, height, page, minimum, maximum)
  if target ~= position then
    -- The extension sends the vertical-scroll message as well as setting the scrollbar.
    R.JS_Window_SetScrollPos(arrange, 'VERT', target)
  end
  R.UpdateArrange()
  return true
end
function M.item_view_bounds(start, length, pixels)
  local margin = math.min(0.2, 20 / math.max(100, pixels))
  local pad = (length / (1 - 2 * margin) - length) / 2
  return start - pad, start + length + pad
end
function M.next_name_row(rows, row, col, direction)
  local n = row
  if col == 3 then n = direction > 0 and rows[row].group.last or rows[row].group.first end
  n = n + direction
  while rows[n] do
    if col == 3 or (col == 6 and rows[n].key) or (col == 7 and rows[n].file_name) then return n end
    n = n + direction
  end
  return row
end
function M.focus_item(project, item)
  if not R.ValidatePtr2(project, item, 'MediaItem*') then return false, 'Item is no longer available.' end
  local start = R.GetMediaItemInfo_Value(item, 'D_POSITION')
  local length = R.GetMediaItemInfo_Value(item, 'D_LENGTH')
  if length <= 0 then return false, 'Cannot fit an item with zero length.' end
  local pixels = R.GetSetProjectInfo(project, 'ARRANGE_W', 0, false)
  local left, right = M.item_view_bounds(start, length, pixels)
  R.GetSet_ArrangeView2(project, true, 0, 0, left, right)
  local ok, err = M.focus_track(project, R.GetMediaItemTrack(item))
  R.UpdateArrange()
  return ok, err
end
-- Internal source-file engine; kept in a scope so this action is fully standalone.
local Files = (function()
-- Room404_ReNamer source-file operations. No file is changed while building a plan.
local F = {}
local R = reaper
local function path_of(take)
  local source = R.GetMediaItemTake_Source(take)
  if not source then return nil end
  local root = source
  while R.GetMediaSourceParent(root) do root = R.GetMediaSourceParent(root) end
  return R.GetMediaSourceFileName(root, ''), source, root
end
local function exists(path)
  if R.file_exists(path) then return true end
  local f = io.open(path, 'rb')
  if f then f:close(); return true end
  return false
end
local function valid_name(name)
  if name == '' or name == '.' or name == '..' or name:find('[/\\:*?"<>|]') or name:find('[%. ]$') then return false end
  for n=1,#name do local byte=name:byte(n); if byte<32 or byte==127 then return false end end
  local stem = name:match('^[^%.]+')
  if not stem then return false end
  stem = stem:upper()
  return not (stem == 'CON' or stem == 'PRN' or stem == 'AUX' or stem == 'NUL' or stem:match('^COM[1-9]$') or stem:match('^LPT[1-9]$'))
end
F.valid_name = valid_name
function F.build(project, rows, drafts, model)
  local plan = {project=project, files={}, targets={}, refs={}}
  local by_path, destinations = {}, {}
  for _, row in ipairs(rows) do
    if row.take then
      if not R.ValidatePtr2(project, row.take, 'MediaItem_Take*') then return nil, 'An item was removed. Reopen Rename Files.' end
      local original = model.take_name(row.take)
      if drafts[row.key] and drafts[row.key].base ~= original then return nil, 'An item name changed outside this window. Revert its draft first.' end
      local path, source, root = path_of(row.take)
      if not path or path == '' or source ~= root then return nil, 'Only direct audio-file takes are supported. Reverse/section/MIDI sources are not renamed.' end
      if not path:match('^/') and not path:match('^%a:[/\\]') and not path:match('^\\\\') then
        return nil, 'Source path is not absolute: ' .. path
      end
      local folder, file = path:match('^(.*[/\\])([^/\\]+)$')
      local extension = file and file:match('(%.[^%.]+)$')
      if not extension or model.clean_item_name('test' .. extension) == 'test' .. extension then return nil, 'Unsupported audio file: ' .. path end
      local name = model.value(drafts, row.key, original)
      if not valid_name(name) then return nil, 'Invalid file name: ' .. name end
      local destination = folder .. name .. extension
      local existing = by_path[path]
      if existing and existing.new ~= destination then return nil, 'The same source has different requested names:\n' .. path end
      local target = {take=row.take, key=row.key, original=original, name=name, source=source, path=path}
      plan.targets[#plan.targets+1] = target
      if not existing then
        existing = {old=path, new=destination}
        by_path[path] = existing
        if path ~= destination then
          if not exists(path) then return nil, 'Source file is missing: ' .. path end
          if exists(destination) then return nil, 'Destination already exists (including case-only renames):\n' .. destination end
          local key = destination:lower()
          if destinations[key] then return nil, 'Two files would have the same destination:\n' .. destination end
          destinations[key] = true
          plan.files[#plan.files+1] = existing
        end
      end
    end
  end
  if #plan.files == 0 then return nil, 'No source filenames would change. Edit Item Name first.' end
  local changing = {}
  for _, file in ipairs(plan.files) do changing[file.old] = file end
  -- Reconnect every take in the current project that shares a changed source, not just selected items.
  local pi = 0
  while true do
    local p = R.EnumProjects(pi, '')
    if not p then break end
    for i=0,R.CountMediaItems(p)-1 do
      local item = R.GetMediaItem(p,i)
      for k=0,R.CountTakes(item)-1 do
        local take = R.GetTake(item,k)
        local path, source, root = path_of(take)
        local file = path and changing[path]
        if file then
          if p ~= project then return nil, 'A source is also used in another open project. Close that project before renaming:\n' .. path end
          if source ~= root then return nil, 'A shared source has a reversed/section take. This batch cannot be safely renamed:\n' .. path end
          plan.refs[#plan.refs+1] = {take=take, old_source=source, file=file}
        end
      end
    end
    pi=pi+1
  end
  return plan
end
local function fingerprint(plan)
  local values={}
  for _, f in ipairs(plan.files) do values[#values+1]=f.old .. '\0' .. f.new end
  for _, t in ipairs(plan.targets) do values[#values+1]=t.key .. '\0' .. t.original .. '\0' .. t.name end
  for _, ref in ipairs(plan.refs) do values[#values+1]=tostring(ref.take) .. '\0' .. ref.file.old end
  return table.concat(values,'\n')
end
F.fingerprint=fingerprint
function F.execute(plan)
  if R.EnumProjects(-1,'') ~= plan.project then return false, 'Active project changed. Reopen Rename Files.' end
  for _, f in ipairs(plan.files) do
    if not exists(f.old) or exists(f.new) then return false, 'Source/destination changed. Reopen Rename Files.' end
  end
  for _, t in ipairs(plan.targets) do
    if not R.ValidatePtr2(plan.project,t.take,'MediaItem_Take*') or path_of(t.take) ~= t.path then
      return false, 'A source changed. Reopen Rename Files.'
    end
  end
  local folder=R.GetResourcePath() .. '/Room404_ReNamer Logs'
  R.RecursiveCreateDirectory(folder,0)
  local log_path=folder .. '/rename-' .. os.date('%Y%m%d-%H%M%S') .. '-' .. tostring(math.floor(R.time_precise()*1000000)) .. '.log'
  local log, err=io.open(log_path,'w')
  if not log then return false, 'Cannot create the rename log: ' .. tostring(err) end
  log:write('Room404_ReNamer source rename\nPaths are Lua-quoted. File operations are NOT reversed by REAPER Undo.\n')
  for _, f in ipairs(plan.files) do log:write(string.format('%q -> %q\n',f.old,f.new)) end
  if not log:flush() then log:close(); return false,'Cannot write rename log. Nothing changed.' end
  local moved, attached, named = {}, {}, {}
  local function rollback(reason)
    local failures={}
    for i=#named,1,-1 do
      local t=named[i]
      if not R.GetSetMediaItemTakeInfo_String(t.take,'P_NAME',t.original,true) then failures[#failures+1]='Take name could not be restored.' end
    end
    for i=#attached,1,-1 do
      local ref=attached[i]
      if R.SetMediaItemTake_Source(ref.take,ref.old_source) then ref.attached=false
      else failures[#failures+1]='Could not restore a take source: '..ref.file.old end
    end
    for _, ref in ipairs(plan.refs) do
      if ref.new_source and not ref.attached then R.PCM_Source_Destroy(ref.new_source); ref.new_source=nil end
    end
    for i=#moved,1,-1 do
      local f=moved[i]
      local restored, why
      if exists(f.old) then restored,why=false,'Original path is now occupied.' else restored,why=os.rename(f.new,f.old) end
      if not restored then failures[#failures+1]=f.new .. ' -> ' .. f.old .. ': ' .. tostring(why) end
    end
    local result=reason .. (#failures==0 and '\nChanges were rolled back.' or '\nRESTORE INCOMPLETE:\n'..table.concat(failures,'\n'))
    log:write('\nFAILED\n'..result..'\n');log:close()
    R.UpdateArrange()
    return false,result..'\nLog: '..log_path
  end
  local ran, succeeded, reason = xpcall(function()
  for _, f in ipairs(plan.files) do
    if exists(f.new) then return false, 'Destination appeared: '..f.new end
    local renamed, why=os.rename(f.old,f.new)
    if not renamed then return false, 'Cannot rename file: '..f.old..'\n'..tostring(why) end
    moved[#moved+1]=f
  end
  -- Load all replacement sources before changing project links.
  for _, ref in ipairs(plan.refs) do
    ref.new_source=R.PCM_Source_CreateFromFile(ref.file.new)
    if not ref.new_source then return false, 'Cannot load renamed file: '..ref.file.new end
  end
  for _, ref in ipairs(plan.refs) do
    if not R.SetMediaItemTake_Source(ref.take,ref.new_source) then return false, 'Cannot reconnect a renamed source.' end
    ref.attached=true;attached[#attached+1]=ref
  end
  for _, t in ipairs(plan.targets) do
    if not R.GetSetMediaItemTakeInfo_String(t.take,'P_NAME',t.name,true) then return false, 'Cannot update an item name.' end
    named[#named+1]=t
  end
    return true
  end, debug.traceback)
  if not ran then return rollback(tostring(succeeded)) end
  if not succeeded then return rollback(reason) end
  -- Old sources have been detached. Deduplicate shared pointers before freeing them.
  local old_sources={}
  for _, ref in ipairs(plan.refs) do old_sources[ref.old_source]=true end
  for source in pairs(old_sources) do R.PCM_Source_Destroy(source) end
  R.MarkProjectDirty(plan.project)
  R.UpdateArrange()
  log:write('\nCOMPLETED\n');log:close()
  return true, #plan.files .. ' source file(s) renamed. Save the project.\nLog: '..log_path
end
return F

end)()
M.files = Files
-- Test entry point: no UI or project mutation.
if rawget(_G, 'Room404_RENAME_TEST') then return M end

if not R.ImGui_GetBuiltinPath then
  R.MB('Install ReaImGui via ReaPack, then run this action again.', 'Room404_Rename', 0)
  return
end
package.path = R.ImGui_GetBuiltinPath() .. '/?.lua;' .. package.path
local ok, I = pcall(function() return require('imgui')('0.10') end)
if not ok then R.MB('ReaImGui 0.10 or newer is required.\n' .. tostring(I), 'Room404_Rename', 0); return end
local confirmation = nil
-- Running the same action again closes it quietly rather than asking to relaunch.
R.set_action_options(1 | 4)
R.atexit(function() R.set_action_options(8) end)
local ctx = I.CreateContext('Room404_Track and Item Rename')
local font = I.CreateFont('sans-serif')
I.Attach(ctx, font)
local projects, project, drafts = {}, nil, {}
local rows, groups, selected, anchor, signature = {}, {}, {}, nil, ''
local column, edit, drag, fill, message = 6, nil, nil, nil, ''
local selection_mode = 'cells'
local headers = {'#', 'Track #', 'Track Name', 'Item #', 'Position', 'Item Name', 'File Name'}
local widths, minimum_widths, resize_column = {}, {}, nil
local width_section = 'MSB_TrackItemRename'
local measured_font_size, cached_minimum_total
local function column_layout()
  local size = I.GetFontSize(ctx)
  if measured_font_size == size then return cached_minimum_total end
  measured_font_size = size
  local samples = {'99', '99', 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcd', '99', '10:00:000',
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcd', 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcd'}
  local minimum_total = 0
  for j, sample in ipairs(samples) do
    minimum_widths[j] = math.ceil(I.CalcTextSize(ctx, sample)) + 16
    minimum_total = minimum_total + minimum_widths[j]
    if not widths[j] then
      local saved = tonumber(R.GetExtState(width_section, 'column_width_' .. j))
      widths[j] = saved and saved == saved and saved < 10000 and math.max(minimum_widths[j], saved) or minimum_widths[j]
    else widths[j] = math.max(minimum_widths[j], widths[j]) end
  end
  cached_minimum_total = minimum_total
  return minimum_total
end
local function save_widths()
  for j, w in ipairs(widths) do R.SetExtState(width_section, 'column_width_' .. j, tostring(w), true) end
end
local C = {bg = 0x202123FF, alt = 0x242527FF, line = 0x36383BFF,
  text = 0xE0E1E3FF, muted = 0x85898FFF, select = 0x344A48FF,
  green = 0x83B7A5FF, dirty = 0xDCC08AFF, header = 0x2B2D30FF}
local theme = {
  {I.Col_WindowBg, 0x191A1CFF}, {I.Col_ChildBg, 0x191A1CFF},
  {I.Col_Text, C.text}, {I.Col_TextDisabled, C.muted}, {I.Col_Border, C.line},
  {I.Col_TitleBg, 0x17181AFF}, {I.Col_TitleBgActive, 0x242628FF},
  {I.Col_FrameBg, 0x2B2D30FF}, {I.Col_FrameBgHovered, 0x383C40FF},
  {I.Col_FrameBgActive, 0x344A48FF}, {I.Col_Button, 0x303235FF},
  {I.Col_ButtonHovered, 0x41464AFF}, {I.Col_ButtonActive, 0x466157FF},
  {I.Col_ScrollbarBg, 0x1B1C1EFF}, {I.Col_ScrollbarGrab, 0x45494EFF},
  {I.Col_ScrollbarGrabHovered, 0x60666CFF}, {I.Col_ScrollbarGrabActive, 0x83B7A5FF},
  {I.Col_Separator, C.line}, {I.Col_ResizeGrip, 0x58665C66},
  {I.Col_ResizeGripHovered, C.green}, {I.Col_ResizeGripActive, C.green},
  {I.Col_TextSelectedBg, 0x53786B99},
}
local function hint(text)
  if I.IsItemHovered(ctx, I.HoveredFlags_AllowWhenDisabled) then
    I.BeginTooltip(ctx); I.Text(ctx, text); I.EndTooltip(ctx)
  end
end
local function stage_target(t, value) M.stage(drafts, t.key, t.original, value) end
local refresh_cache, next_selection_poll = {}, 0
local function refresh()
  local p = R.EnumProjects(-1, '')
  if project ~= p then
    project = p
    projects[p] = projects[p] or {}
    drafts = projects[p]
    signature, edit, fill, drag = '', nil, nil, nil
    refresh_cache, next_selection_poll = {}, 0
  end
  local now, state = R.time_precise(), R.GetProjectStateChangeCount(project)
  if now < next_selection_poll and refresh_cache.state == state then return end
  next_selection_poll = now + 0.05
  local selection_ids = {}
  for n=0,R.CountSelectedTracks(project)-1 do selection_ids[#selection_ids+1] = tostring(R.GetSelectedTrack(project,n)) end
  selection_ids[#selection_ids+1] = '/items/'
  for n=0,R.CountSelectedMediaItems(project)-1 do selection_ids[#selection_ids+1] = tostring(R.GetSelectedMediaItem(project,n)) end
  if not M.refresh_due(refresh_cache, project, state, table.concat(selection_ids, '|'), now) then return end
  groups, rows = M.snapshot(project)
  local ids = {}
  for _, row in ipairs(rows) do ids[#ids + 1] = row.group.key .. row.id .. (row.key or '') end
  local next_signature = table.concat(ids, '|')
  if next_signature ~= signature then
    selected, anchor, edit, drag, fill = {}, nil, nil, nil, nil
    selection_mode = 'cells'
    signature = next_signature
  end
end
local function select_range(a, b)
  selected = {}
  for i = math.min(a, b), math.max(a, b) do selected[i] = true end
end
local function selected_targets(col)
  col = col or column
  if col ~= 3 and col ~= 6 then return {} end
  if selection_mode == 'cells' and col ~= column then return {} end
  return M.targets(rows, selected, col)
end
local function current(t) return M.value(drafts, t.key, t.original) end
local function toolbar_prefix(kind)
  edit = nil
  local count = 0
  for _, t in ipairs(selected_targets(kind == 'folder' and 3 or 6)) do
    local value
    if kind == 'folder' then value = M.folder_prefix(t.ptr, drafts)
    else
      local g = t.row.group
      value = M.value(drafts, g.key, g.name):gsub('_+$', '') .. '_'
    end
    if value then stage_target(t, value); count = count + 1 end
  end
  message = count .. ' name(s) prepared.' .. (kind == 'folder' and ' Root tracks without folders are skipped.' or '')
end
local function visible_changes()
  local all, changes = {}, {}
  for i in ipairs(rows) do all[i] = true end
  for _, col in ipairs({3, 6}) do
    for _, t in ipairs(M.targets(rows, all, col)) do
      if drafts[t.key] then t.column = col; changes[#changes + 1] = t end
    end
  end
  return changes
end
local function apply()
  local changes = visible_changes()
  if #changes == 0 then return end
  -- Preflight all names before opening the undo block. External edits are never overwritten silently.
  for _, t in ipairs(changes) do
    local valid = R.ValidatePtr2(project, t.ptr, t.column == 3 and 'MediaTrack*' or 'MediaItem_Take*')
    local actual = valid and (t.column == 3 and M.track_name(t.ptr) or M.take_name(t.ptr))
    if not valid or actual ~= drafts[t.key].base then
      message = 'External name change detected. Revert visible drafts before editing again.'
      return
    end
  end
  R.Undo_BeginBlock2(project)
  local applied, failed = 0, 0
  for _, t in ipairs(changes) do
    local setter = t.column == 3 and R.GetSetMediaTrackInfo_String or R.GetSetMediaItemTakeInfo_String
    local success = setter(t.ptr, 'P_NAME', drafts[t.key].value, true)
    if success then drafts[t.key] = nil; applied = applied + 1 else failed = failed + 1 end
  end
  R.Undo_EndBlock2(project, 'Room404_Rename tracks and active takes', -1)
  R.TrackList_AdjustWindows(false)
  R.UpdateArrange()
  message = applied .. ' name(s) applied.' .. (failed > 0 and (' ' .. failed .. ' failed; drafts retained.') or '')
end
local function copy()
  if #selected_targets() == 0 then return end
  local values = {}
  for _, t in ipairs(selected_targets()) do values[#values + 1] = current(t) end
  I.SetClipboardText(ctx, table.concat(values, '\n'))
end
local function paste()
  if #selected_targets() == 0 then return end
  edit = nil
  local text = I.GetClipboardText(ctx):gsub('\r\n', '\n'):gsub('\r', '\n')
  if text:find('\t') then message = 'Paste one column of names at a time.'; return end
  text = text:gsub('\n$', '')
  local values = {}
  for line in (text .. '\n'):gmatch('(.-)\n') do values[#values + 1] = line end
  local targets = selected_targets()
  if #values ~= 1 and #values ~= #targets then
    message = 'Select exactly ' .. #values .. ' target cells before pasting.'; return
  end
  for i, t in ipairs(targets) do stage_target(t, values[#values == 1 and 1 or i]) end
end
local pending_navigation, reveal_row, keyboard_consumed
local input_callback = I.CreateFunctionFromEEL([[
  move_end ? (
    CursorPos = strlen(#Buf);
    SelectionStart = CursorPos;
    SelectionEnd = CursorPos;
    move_end = 0;
  );
  EventFlag == completion_flag ? advance = 1;
]])
I.Attach(ctx, input_callback)
I.Function_SetValue(input_callback, 'completion_flag', I.InputTextFlags_CallbackCompletion)
local function begin_edit(t)
  edit = {key = t.key, original = t.original, value = current(t), focus = true}
  I.Function_SetValue(input_callback, 'move_end', 1)
end
local function navigate_name(row, direction, editing)
  local n = M.next_name_row(rows, row, column, direction)
  local a, b = M.span(rows, n, n, column)
  select_range(a, b)
  anchor, reveal_row = a, n
  edit = nil
  if editing and (column == 3 or column == 6) then
    local target = selected_targets()[1]
    if target then begin_edit(target) end
  end
end
local function cell(dl, x, y, w, h, text, color, bg)
  I.DrawList_AddRectFilled(dl, x, y, x + w, y + h, bg)
  I.DrawList_AddRect(dl, x, y, x + w, y + h, C.line)
  I.DrawList_PushClipRect(dl, x + 5, y + 1, x + w - 5, y + h - 1, true)
  I.DrawList_AddText(dl, x + 8, y + (h - I.GetTextLineHeight(ctx)) / 2, color, text)
  I.DrawList_PopClipRect(dl)
end
local function auto_fit(j)
  local longest = I.CalcTextSize(ctx, headers[j])
  for n, row in ipairs(rows) do
    local g = row.group
    local value
    if j == 1 then value = tostring(n)
    elseif j == 2 then value = tostring(g.number)
    elseif j == 3 then value = M.value(drafts, g.key, g.name)
    elseif j == 4 then value = row.ordinal and tostring(row.ordinal) or '-'
    elseif j == 5 then value = row.position_text or (row.position and R.format_timestr_pos(row.position, '', 0)) or '-'
    elseif j == 6 then value = row.key and M.value(drafts, row.key, row.name) or '-'
    else value = row.file_name or '-' end
    -- Capture width only: Lua expands additional returns in the final argument.
    local text_width = I.CalcTextSize(ctx, value)
    longest = math.max(longest, text_width)
  end
  widths[j] = math.max(minimum_widths[j], math.ceil(longest) + 20)
  save_widths()
end
local pending_auto_fit = nil
local function grid(height)
  local rh = math.max(30, I.GetFrameHeight(ctx) + 6)
  if I.BeginChild(ctx, 'RenameGrid', 0, height, I.ChildFlags_Borders, I.WindowFlags_HorizontalScrollbar) then
    if reveal_row then
      local _, start_y = I.GetCursorStartPos(ctx)
      I.SetScrollFromPosY(ctx, start_y + (reveal_row + 0.5) * rh, 0.5)
      reveal_row = nil
    end
    -- Resolve resize input before measuring or drawing any part of this frame.
    if pending_auto_fit then auto_fit(pending_auto_fit); pending_auto_fit = nil end
    if resize_column then
      local mx = I.GetMousePos(ctx)
      local j = resize_column.index
      widths[j] = math.max(minimum_widths[j], resize_column.start_width + mx - resize_column.start_x)
      if not I.IsMouseDown(ctx, 0) then save_widths(); resize_column = nil end
    end
    -- Explicit column widths keep their size; overflow belongs to the scrollable table.
    local total = 0
    for _, w in ipairs(widths) do total = total + w end
    local x, y = I.GetCursorScreenPos(ctx)
    local dl = I.GetWindowDrawList(ctx)
    local xs = {x}
    for j = 1, #headers do xs[j + 1] = xs[j] + widths[j] end
    -- Reserve the entire canvas before positioning individual cell widgets.
    I.Dummy(ctx, total, (#rows + 1) * rh)
    for j, name in ipairs(headers) do cell(dl, xs[j], y, widths[j], rh, name, C.text, C.header) end
    -- Only header boundaries resize columns, without selecting or editing any row.
    for j in ipairs(headers) do
      I.SetCursorScreenPos(ctx, xs[j + 1] - 4, y + 1)
      I.InvisibleButton(ctx, 'resize_column_' .. j, 8, rh - 2)
      if I.IsItemHovered(ctx) or (resize_column and resize_column.index == j) then
        I.SetMouseCursor(ctx, I.MouseCursor_ResizeEW)
      end
      hint('Drag to resize / Double-click to fit ' .. headers[j])
      if I.IsItemClicked(ctx, 0) then
        if I.IsMouseDoubleClicked(ctx, 0) then
          resize_column = nil
          pending_auto_fit = j -- Apply before layout next frame, never halfway through drawing.
        else
          local mx = I.GetMousePos(ctx)
          resize_column = {index = j, start_x = mx, start_width = widths[j]}
        end
      end
    end
    if #rows == 0 then
      I.SetCursorScreenPos(ctx, x + 8, y + rh + 8)
      I.TextDisabled(ctx, 'Select tracks or items in REAPER.')
      I.EndChild(ctx)
      return
    end
    -- Capture the fill handle before cell clicks can replace the source selection.
    local sf, sl, sc = nil, nil, 0
    for n in ipairs(rows) do if selected[n] then sf = sf or n; sl = n; sc = sc + 1 end end
    if sl and sc == sl - sf + 1 and not edit and not fill and column ~= 7 then
      local bottom = column == 3 and rows[sl].group.last or sl
      local hx, hy = xs[column + 1] - 8, y + (bottom + 1) * rh - 8
      if I.IsMouseHoveringRect(ctx, hx, hy, hx + 8, hy + 8) and I.IsMouseClicked(ctx, 0) then
        local values, keys = {}, {}
        for _, t in ipairs(selected_targets()) do values[#values + 1] = current(t); keys[t.key] = true end
        if #values > 0 then
          local top = column == 3 and rows[sf].group.first or sf
          fill = {first = top, last = bottom, values = values, keys = keys, column = column}
          drag = nil
        end
      end
    end
    local _, view_y = I.GetWindowPos(ctx)
    local _, view_height = I.GetWindowSize(ctx)
    local visible_first, visible_last = M.viewport_rows(#rows, y, view_y, view_height, rh)
    local prior_edit_key, edit_drawn = edit and edit.key, false
    local function interact(j, first, last, key, original)
      local cy, ch = y + first * rh, (last - first + 1) * rh
      if not M.is_name_column(j) then
        local row = rows[first]
        local navigable = j == 2 or ((j == 4 or j == 5) and row.item)
        if navigable then
          I.SetCursorScreenPos(ctx, xs[j] + 1, cy + 1)
          I.InvisibleButton(ctx, 'navigate_' .. j .. '_' .. row.id, widths[j] - 2, ch - 2)
          hint(j == 2 and 'Double-click: center this track (keep zoom).' or 'Double-click: fit this item in arrange view.')
          if I.IsItemHovered(ctx) and I.IsMouseDoubleClicked(ctx, 0) and not fill and not drag and not resize_column then
            local ok, err
            if j == 2 then ok, err = M.focus_track(project, row.group.track)
            else ok, err = M.focus_item(project, row.item) end
            if not ok then message = err end
          end
        end
        return
      end
      if key and edit and edit.key == key then
        edit_drawn = true
        I.SetCursorScreenPos(ctx, xs[j] + 3, cy + (ch - I.GetFrameHeight(ctx)) / 2)
        I.SetNextItemWidth(ctx, widths[j] - 6)
        if edit.focus then I.SetKeyboardFocusHere(ctx); edit.focus = false end
        I.Function_SetValue(input_callback, 'advance', 0)
        local flags = I.InputTextFlags_CallbackAlways | I.InputTextFlags_CallbackCompletion
        local changed, value = I.InputText(ctx, '##edit_' .. key, edit.value, flags, input_callback)
        edit.value = value
        if changed then M.stage(drafts, key, edit.original, value) end
        if I.Function_GetValue(input_callback, 'advance') ~= 0 then
          pending_navigation = {row=first, direction=(I.GetKeyMods(ctx) & I.Mod_Shift) ~= 0 and -1 or 1}
          keyboard_consumed, edit = true, nil
        elseif I.IsKeyPressed(ctx, I.Key_Enter) then
          keyboard_consumed, edit = true, nil
        elseif I.IsItemDeactivated(ctx) then edit = nil end
      else
        I.SetCursorScreenPos(ctx, xs[j] + 1, cy + 1)
        I.InvisibleButton(ctx, 'cell_' .. j .. '_' .. rows[first].id, widths[j] - 2, ch - 2)
        if I.IsItemClicked(ctx, 0) and not fill and not resize_column then
          local next_mode = 'cells'
          if next_mode ~= selection_mode or (next_mode == 'cells' and column ~= j) then
            selected, anchor = {}, nil
          end
          selection_mode = next_mode
          local mods = I.GetKeyMods(ctx)
          if (mods & I.Mod_Shift) ~= 0 and anchor then select_range(anchor, last)
          elseif (mods & (I.Mod_Ctrl | I.Mod_Super)) ~= 0 then
            for n = first, last do selected[n] = not selected[n] or nil end
            anchor = first
          else select_range(first, last); anchor = first end
          if j == 3 or j == 6 or j == 7 then column = j end
          if M.is_name_column(j) then
            if (mods & (I.Mod_Ctrl | I.Mod_Super)) == 0 then
              drag = {first = (mods & I.Mod_Shift) ~= 0 and anchor or first, column = j}
            end
          end
          if key and I.IsMouseDoubleClicked(ctx, 0) then
            drag = nil
            begin_edit({key = key, original = original})
          end
        end
        if key and I.IsItemHovered(ctx) then
          I.BeginTooltip(ctx)
          I.Text(ctx, M.value(drafts, key, original))
          I.TextDisabled(ctx, 'Click to select a cell. Cmd/Ctrl+C/V to copy/paste. Double-click to edit.')
          I.EndTooltip(ctx)
        end
      end
    end
    for n = visible_first, visible_last do
      local row = rows[n]
      local bg = (n % 2 == 0 and C.alt or C.bg)
      local values = {tostring(n), '', '', row.ordinal and tostring(row.ordinal) or '-',
        row.position_text or (row.position and R.format_timestr_pos(row.position, '', 0)) or '-',
        row.key and M.value(drafts, row.key, row.name) or '-', row.file_name or '-'}
      for _, j in ipairs({1, 4, 5, 6, 7}) do
        cell(dl, xs[j], y + n * rh, widths[j], rh, values[j],
          j == 6 and row.key and drafts[row.key] and C.dirty or (row.item and j ~= 7 and C.text or C.muted),
          selected[n] and (selection_mode == 'rows' or column == j) and C.select or bg)
        interact(j, n, n, j == 6 and row.key or nil, row.name)
      end
    end
    for _, g in ipairs(groups) do
      if g.last >= visible_first and g.first <= visible_last then
      local picked = false
      for n = g.first, g.last do if selected[n] then picked = true end end
      local bg = picked and selection_mode == 'rows' and C.select or C.bg
      cell(dl, xs[2], y + g.first * rh, widths[2], (g.last - g.first + 1) * rh, tostring(g.number), C.muted, bg)
      cell(dl, xs[3], y + g.first * rh, widths[3], (g.last - g.first + 1) * rh,
        M.value(drafts, g.key, g.name), drafts[g.key] and C.dirty or C.text,
        picked and (selection_mode == 'rows' or column == 3) and C.select or C.bg)
      interact(2, g.first, g.last)
      interact(3, g.first, g.last, g.key, g.name)
      end
    end
    if edit and not edit.focus and prior_edit_key == edit.key and not edit_drawn then edit = nil end
    local mx, my = I.GetMousePos(ctx)
    local hovered_row = math.max(1, math.min(#rows, math.floor((my - y) / rh)))
    if drag and not fill and not edit and I.IsMouseDragging(ctx, 0) then
      local a, b = M.span(rows, drag.first, hovered_row, drag.column)
      select_range(a, b)
    end
    if not I.IsMouseDown(ctx, 0) then drag = nil end
    local first, last, count
    count = 0
    for n in ipairs(rows) do if selected[n] then first = first or n; last = n; count = count + 1 end end
    if last and count == last - first + 1 and not edit then
      local targets = selected_targets()
      if #targets > 0 then
        local bottom = column == 3 and rows[last].group.last or last
        local hx, hy = xs[column + 1] - 8, y + (bottom + 1) * rh - 8
        I.DrawList_AddRectFilled(dl, hx, hy, hx + 7, hy + 7, C.green)

      end
    end
    if fill then
      local first, last, changes = M.fill_plan(rows, fill, hovered_row)
      I.DrawList_AddRect(dl, xs[fill.column], y + first * rh,
        xs[fill.column + 1], y + (last + 1) * rh, C.green, 0, 0, 2)
      if I.IsMouseReleased(ctx, 0) then
        for _, t in ipairs(changes) do stage_target(t, t.value) end
        select_range(first, last)
        fill = nil
      end
    end
    -- Keep scroll extent independent of the last positioned widget.
    I.SetCursorScreenPos(ctx, x, y + (#rows + 1) * rh)
    I.Dummy(ctx, total, 1)
    I.EndChild(ctx)
  end
end
local function file_confirmation()
  local cx, cy = I.Viewport_GetCenter(I.GetMainViewport(ctx))
  I.SetNextWindowPos(ctx, cx, cy, I.Cond_Appearing, 0.5, 0.5)
  I.SetNextWindowSize(ctx, 608, 624, I.Cond_Always)
  if I.BeginPopupModal(ctx, 'Rename Source Files / 원본 파일 리네이밍 진행', nil, I.WindowFlags_NoResize) then
    I.TextColored(ctx, 0xE89087FF, 'Actual audio filenames will change. Please use caution.')
    I.Text(ctx, 'Current item names will be applied to source audio files.')
    I.Text(ctx, "If copied to the project's Media folder, the copies will be renamed.")
    I.Spacing(ctx)
    I.TextColored(ctx, 0xE89087FF, '실제 오디오 파일명이 변경됩니다. 주의해 주세요.')
    I.Text(ctx, '현재의 아이템명을 원본 오디오 파일명에 적용합니다.')
    I.Text(ctx, '프로젝트의 미디어 폴더로 파일을 복사했다면 해당 복사본 이름이 바뀝니다.')
    I.Separator(ctx)
    local _, h = I.GetContentRegionAvail(ctx)
    if I.BeginChild(ctx, 'FileRenamePreview', 0, math.max(80, h - I.GetFrameHeight(ctx) - 14), I.ChildFlags_Borders, I.WindowFlags_HorizontalScrollbar) then
      if confirmation.error then
        I.TextWrapped(ctx, confirmation.error)
      else
        for _, f in ipairs(confirmation.plan.files) do
          I.TextDisabled(ctx, M.compact_path(f.old))
          hint(f.old)
          I.TextColored(ctx, C.green, '  > ' .. M.compact_path(f.new))
          hint(f.new)
          I.Separator(ctx)
        end
      end
      I.EndChild(ctx)
    end
    local button_group_width = 248
    local available = I.GetContentRegionAvail(ctx)
    I.SetCursorPosX(ctx, I.GetCursorPosX(ctx) + math.max(0, (available - button_group_width) / 2))
    I.BeginDisabled(ctx, confirmation.error ~= nil)
    I.PushStyleColor(ctx, I.Col_Button, 0x34734CFF)
    I.PushStyleColor(ctx, I.Col_ButtonHovered, 0x469861FF)
    if I.Button(ctx, 'Yes(' .. (confirmation.plan and #confirmation.plan.files or 0) .. ')', 120) then
      -- Rebuild from the frozen rows and revalidate the exact preview at confirmation time.
      local fresh, err
      if project == confirmation.project then fresh, err = Files.build(project, confirmation.rows, drafts, M)
      else err = 'Active project changed. Reopen Rename Files.' end
      if fresh and Files.fingerprint(fresh) ~= Files.fingerprint(confirmation.plan) then
        fresh, err = nil, 'Sources or names changed. Reopen Rename Files to review the new plan.'
      end
      if not fresh then
        confirmation.error = err
      else
        local success, result = Files.execute(fresh)
        message = result
        if success then
          for _, t in ipairs(fresh.targets) do drafts[t.key] = nil end
          confirmation = nil
          I.CloseCurrentPopup(ctx)
        else confirmation.error = result end
      end
    end
    I.PopStyleColor(ctx, 2)
    I.EndDisabled(ctx)
    I.SameLine(ctx)
    I.PushStyleColor(ctx, I.Col_Button, 0x8B3939FF)
    I.PushStyleColor(ctx, I.Col_ButtonHovered, 0xB64C4CFF)
    if I.Button(ctx, 'No', 120) then confirmation = nil; I.CloseCurrentPopup(ctx) end
    I.PopStyleColor(ctx, 2)
    I.EndPopup(ctx)
  end
end
local function window()
  keyboard_consumed = false
  refresh()
  local minimum_total = column_layout()
  I.SetNextWindowSizeConstraints(ctx, minimum_total + 40, 300, 100000, 100000)
  I.SetNextWindowSize(ctx, 1040, 600, I.Cond_FirstUseEver)
  local visible, open = I.Begin(ctx, 'Room404_ReNamer###Room404_Track & Item Rename', true)
  if visible then
    I.TextColored(ctx, C.green, 'Room404_ReNamer')
    I.SameLine(ctx)
    I.TextDisabled(ctx, '  TRACKS / ITEMS')
    I.Separator(ctx)
    I.BeginDisabled(ctx, #selected_targets(3) == 0)
    if I.Button(ctx, 'Folder Prefix') then toolbar_prefix('folder') end
    hint('선택한 트랙 이름을 상위 폴더 경로로 대체합니다. 예: Gun_Rifle_\n최상위 폴더부터 연결하며 현재 트랙 이름은 포함하지 않습니다.\n기존 이름 앞에 추가하지 않고 접두사만 입력합니다. 상위 폴더가 없으면 건너뜁니다.\n변경 내용은 초안이며 Apply를 눌러야 REAPER에 반영됩니다.')
    I.EndDisabled(ctx)
    I.SameLine(ctx)
    I.BeginDisabled(ctx, #selected_targets(6) == 0)
    if I.Button(ctx, 'Track Prefix') then toolbar_prefix('track') end
    hint('선택한 아이템 이름을 현재 표의 트랙 이름 + _로 대체합니다. 예: Rifle_\n편집 중인 트랙 이름도 사용하며 끝의 _는 중복하지 않습니다.\n기존 아이템 이름 앞에 추가하지 않고 접두사만 입력합니다.\n변경 내용은 초안이며 Apply는 아이템 이름만, Rename Files는 실제 파일명도 변경합니다.')
    I.EndDisabled(ctx)
    I.SameLine(ctx)
    I.PushStyleColor(ctx, I.Col_Button, 0x8B3939FF)
    I.PushStyleColor(ctx, I.Col_ButtonHovered, 0xB64C4CFF)
    if I.Button(ctx, 'Rename Files') then
      edit = nil
      local plan, err = Files.build(project, rows, drafts, M)
      confirmation = {plan=plan, error=err, project=project, rows=rows}
      I.OpenPopup(ctx, 'Rename Source Files / 원본 파일 리네이밍 진행')
    end
    I.PopStyleColor(ctx, 2)
    hint('실제 오디오 파일의 이름을 바꾸는 기능입니다.')
    I.SameLine(ctx)
    I.Button(ctx, '?')
    hint(table.concat({
      'Folder Prefix: 선택한 트랙 이름을 폴더 경로 접두사(예: Gun_Rifle_)로 대체합니다. 상위 폴더가 없으면 건너뜁니다.',
      'Track Prefix: 선택한 아이템 이름을 현재 표의 트랙 이름 + _(예: Rifle_)로 대체합니다. 기존 이름은 붙이지 않습니다.',
      'Rename Files: 현재 표의 아이템 이름을 실제 오디오 파일명에 적용합니다.',
      'Revert: 현재 표의 미적용 수정을 취소합니다. 적용한 이름은 되돌리지 않습니다.',
      'Apply: 현재 표의 트랙·아이템 이름을 REAPER에 적용합니다. 파일명은 바꾸지 않습니다.',
      '?: 상단 버튼들의 기능 설명을 표시합니다.',
    }, '\n'))
    I.SameLine(ctx)
    local changes = visible_changes()
    local apply_label = 'Apply (' .. #changes .. ')'
    local revert_width = I.CalcTextSize(ctx, 'Revert') + 24
    local apply_width = I.CalcTextSize(ctx, apply_label) + 32
    local available = I.GetContentRegionAvail(ctx)
    I.SetCursorPosX(ctx, I.GetCursorPosX(ctx) + math.max(0, available - apply_width - revert_width - 8))
    I.BeginDisabled(ctx, #changes == 0)
    if I.Button(ctx, 'Revert', revert_width) then
      for _, t in ipairs(changes) do drafts[t.key] = nil end
      edit, message = nil, ''
    end
    hint('Discard unapplied edits for visible rows. Applied names are not undone.')
    I.SameLine(ctx)
    I.PushStyleColor(ctx, I.Col_Button, 0x3E6155FF)
    I.PushStyleColor(ctx, I.Col_ButtonHovered, 0x507B6BFF)
    if I.Button(ctx, apply_label, apply_width) then edit = nil; apply() end
    I.PopStyleColor(ctx, 2)
    hint('Apply pending names for currently visible tracks and items. REAPER Undo can reverse this.')
    I.EndDisabled(ctx)
    -- Only real notices use space; no reserved footer below the table.
    local pending = 0
    for _ in pairs(drafts) do pending = pending + 1 end
    local hidden = pending - #visible_changes()
    if hidden > 0 then I.TextDisabled(ctx, hidden .. ' hidden draft(s); not included in Apply.') end
    if message ~= '' then I.TextWrapped(ctx, message) end
    I.Spacing(ctx)
    local _, remaining_height = I.GetContentRegionAvail(ctx)
    grid(math.max(1, remaining_height))
    if pending_navigation then
      navigate_name(pending_navigation.row, pending_navigation.direction, true)
      pending_navigation = nil
    end
    if confirmation then file_confirmation() end
    if not confirmation and not keyboard_consumed and I.IsWindowFocused(ctx, I.FocusedFlags_RootAndChildWindows) and not edit then
      local mods = I.GetKeyMods(ctx)
      local first
      for n in ipairs(rows) do if selected[n] then first = n; break end end
      if first and I.IsKeyPressed(ctx, I.Key_Tab, false) then
        navigate_name(first, (mods & I.Mod_Shift) ~= 0 and -1 or 1, false)
      elseif first and (I.IsKeyPressed(ctx, I.Key_Enter, false) or I.IsKeyPressed(ctx, I.Key_KeypadEnter, false)) then
        local target = selected_targets()[1]
        if target then begin_edit(target); reveal_row = first end
      end
      if (mods & (I.Mod_Ctrl | I.Mod_Super)) ~= 0 then
        if I.IsKeyPressed(ctx, I.Key_C) then copy() end
        if I.IsKeyPressed(ctx, I.Key_V) then paste() end
      end
    end
    I.End(ctx)
  end
  if not open then
    local pending = 0
    for _, d in pairs(projects) do for _ in pairs(d) do pending = pending + 1 end end
    if pending > 0 then
      open = R.MB('Discard ' .. pending .. ' unapplied draft(s) and close?', 'Room404_Rename', 4) ~= 6
    end
  end
  return open
end
local function loop()
  I.PushFont(ctx, font, 14)
  for _, entry in ipairs(theme) do I.PushStyleColor(ctx, entry[1], entry[2]) end
  I.PushStyleVar(ctx, I.StyleVar_WindowPadding, 12, 10)
  I.PushStyleVar(ctx, I.StyleVar_FramePadding, 10, 5)
  I.PushStyleVar(ctx, I.StyleVar_ItemSpacing, 8, 7)
  I.PushStyleVar(ctx, I.StyleVar_FrameRounding, 3)
  I.PushStyleVar(ctx, I.StyleVar_ScrollbarSize, 12)
  local success, open = xpcall(window, debug.traceback)
  I.PopStyleVar(ctx, 5)
  I.PopStyleColor(ctx, #theme)
  I.PopFont(ctx)
  if not success then R.MB(tostring(open), 'Room404_Rename error', 0)
  elseif open then R.defer(loop) end
end
R.defer(loop)
