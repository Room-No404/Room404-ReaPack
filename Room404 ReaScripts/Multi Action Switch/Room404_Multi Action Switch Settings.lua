-- @description Room404_Multi Action Switch Settings
-- @version 1.0.0
-- @author Minseok Bang
-- @requires ReaImGui (API 0.10)
-- @provides
--   [main] Room404_Multi Action Switch 1.lua
--   [main] Room404_Multi Action Switch 2.lua
--   [main] Room404_Multi Action Switch 3.lua
--   [main] Room404_Multi Action Switch 4.lua
--   [nomain] lib/switch.lua

local r = reaper
local folder = debug.getinfo(1, "S").source:sub(2):match("^(.*[/\\])")
local switch = dofile(folder .. "lib/switch.lua")
local window = "Multi Action Switch Settings"
if not r.ImGui_GetBuiltinPath then return r.MB("Install ReaImGui to open these settings.", window, 0) end
package.path = r.ImGui_GetBuiltinPath() .. "/?.lua;" .. package.path
local ImGui = require("imgui")("0.10")
local ctx = ImGui.CreateContext(window)
local font = ImGui.CreateFont(r.GetOS():match("OSX") and "Apple SD Gothic Neo" or "sans-serif")
ImGui.Attach(ctx, font)
local clipper = ImGui.CreateListClipper(ctx)
ImGui.Attach(ctx, clipper)
local slot, selected, picker = 1, nil, nil
local states, refresh_at = {}, 0
local warning_until = 0

local accent = 0x2DC8A5FF
local colors = {
  {ImGui.Col_WindowBg, 0x323232FF},
  {ImGui.Col_Border, 0x505050FF},
  {ImGui.Col_Text, 0xF5F5F5FF},
  {ImGui.Col_TextDisabled, 0xAAAAAAFF},
  {ImGui.Col_Button, 0x0A0A0AFF},
  {ImGui.Col_ButtonHovered, 0x242424FF},
  {ImGui.Col_ButtonActive, 0x181818FF},
  {ImGui.Col_Header, 0x347D74FF},
  {ImGui.Col_HeaderHovered, 0x405F5BFF},
  {ImGui.Col_HeaderActive, 0x39897EFF},
  {ImGui.Col_TableHeaderBg, 0xDEDEDEFF},
  {ImGui.Col_TableBorderStrong, 0x777777FF},
  {ImGui.Col_TableBorderLight, 0x505050FF},
  {ImGui.Col_Separator, 0x505050FF},
}
local style = {
  {ImGui.StyleVar_WindowPadding, 12, 10},
  {ImGui.StyleVar_FramePadding, 8, 4},
  {ImGui.StyleVar_ItemSpacing, 8, 4},
  {ImGui.StyleVar_FrameRounding, 4},
  {ImGui.StyleVar_FrameBorderSize, 1},
}

local function choice(label, selected, width)
  if selected then
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, accent)
    ImGui.PushStyleColor(ctx, ImGui.Col_Border, accent)
  end
  local clicked = ImGui.Button(ctx, label, width)
  if selected then ImGui.PopStyleColor(ctx, 2) end
  return clicked
end

local function draw_groups()
  local available = ImGui.GetContentRegionAvail(ctx)
  local width = math.floor((available - 24) / 4)
  ImGui.BeginDisabled(ctx, picker ~= nil)
  for n = 1, 4 do
    if n > 1 then ImGui.SameLine(ctx) end
    local label = ("Group %d · %s###group%d"):format(n, switch.mode(n), n)
    if choice(label, n == slot, width) and n ~= slot then
      slot, selected, warning_until = n, nil, 0
    end
  end
  ImGui.EndDisabled(ctx)
end

local function draw_mode()
  local mode = switch.mode(slot)
  local members = switch.load(slot, mode)
  ImGui.BeginDisabled(ctx, picker ~= nil and #members == 0)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  local height = ImGui.GetFrameHeight(ctx)
  local width = height * 1.85
  if ImGui.InvisibleButton(ctx, "##mode", width, height) then
    if #members > 0 then
      warning_until = r.time_precise() + 5
    elseif not picker then
      mode = mode == "Toggle" and "Action" or "Toggle"
      switch.set_mode(slot, mode)
      members = switch.load(slot, mode)
      selected, warning_until = nil, 0
    end
  end
  local dl = ImGui.GetWindowDrawList(ctx)
  local radius = height / 2
  local toggle = mode == "Toggle"
  local track = toggle and 0x08B97EFF or 0xDF475AFF
  ImGui.DrawList_AddRectFilled(dl, x, y, x + width, y + height, track, radius)
  local cx = x + (toggle and width - radius or radius)
  ImGui.DrawList_AddCircleFilled(dl, cx, y + radius, radius - 3, 0xFFFFFFFF)
  ImGui.SameLine(ctx)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.Text(ctx, mode)
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx)
  if #members > 0 and r.time_precise() < warning_until then
    ImGui.PushFont(ctx, font, 13)
    ImGui.TextColored(ctx, 0xFF7979FF, "Remove all actions to switch modes.")
    ImGui.PopFont(ctx)
  else
    ImGui.TextDisabled(ctx, ("Actions: %d"):format(#members))
  end
  return mode, members
end

local function open_picker()
  local actions = {}
  local section = r.SectionFromUniqueID(0)
  local index = 0
  while true do
    local id, name = r.kbd_enumerateActions(section, index)
    if not id or id <= 0 then break end
    if name and name ~= "" then
      actions[#actions + 1] = {id = id, name = name, search = name:lower()}
    end
    index = index + 1
  end
  table.sort(actions, function(a, b) return a.search < b.search end)
  picker = {all = actions, results = actions, query = "", focus = true,
    slot = slot, mode = switch.mode(slot)}
end

local function filter_actions()
  picker.results = {}
  local words = {}
  for word in picker.query:lower():gmatch("%S+") do words[#words + 1] = word end
  for _, action in ipairs(picker.all) do
    local match = true
    for _, word in ipairs(words) do
      if not action.search:find(word, 1, true) then
        match = false
        break
      end
    end
    if match then picker.results[#picker.results + 1] = action end
  end
end

local function draw_picker()
  ImGui.SetNextWindowSizeConstraints(ctx, 380, 220, 8192, 8192)
  ImGui.SetNextWindowSize(ctx, 600, 400, ImGui.Cond_FirstUseEver)
  local title = ("Main Actions · Group %d · %s###MultiActionPicker"):format(picker.slot, picker.mode)
  local visible, open = ImGui.Begin(ctx, title, true, ImGui.WindowFlags_NoCollapse)
  if visible then
    if ImGui.Button(ctx, "Done") then open = false end
    ImGui.SameLine(ctx)
    ImGui.SetNextItemWidth(ctx, -1)
    if picker.focus then
      ImGui.SetKeyboardFocusHere(ctx)
      picker.focus = false
    end
    local changed, query = ImGui.InputTextWithHint(ctx, "##search", "Search actions and scripts", picker.query)
    if changed then
      picker.query = query
      filter_actions()
    end
    ImGui.Text(ctx, picker.message or "Click each action once to add it. Click Done when finished.")
    if picker.message and ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, picker.message) end
    if ImGui.BeginChild(ctx, "results", 0, 0, ImGui.ChildFlags_Borders) then
      if changed then ImGui.SetScrollY(ctx, 0) end
      if #picker.results == 0 then ImGui.TextDisabled(ctx, "No matching actions.") end
      ImGui.ListClipper_Begin(clipper, #picker.results)
      while ImGui.ListClipper_Step(clipper) do
        local first, last = ImGui.ListClipper_GetDisplayRange(clipper)
        for i = first + 1, last do
          local action = picker.results[i]
          ImGui.PushID(ctx, tostring(action.id))
          if ImGui.Selectable(ctx, action.name, picker.last == action.id) then
            local ok, err = switch.add(picker.slot, action.id, picker.mode)
            picker.message = err or ("Added: " .. action.name)
            if ok then
              picker.last = action.id
              selected = #switch.load(picker.slot, picker.mode)
            end
          end
          if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, action.name) end
          ImGui.PopID(ctx)
        end
      end
      ImGui.EndChild(ctx)
    end
    ImGui.End(ctx)
  end
  if not open then picker = nil end
end

local function draw_members(members, mode)
  local toggle = mode == "Toggle"
  local flags = ImGui.TableFlags_ScrollY + ImGui.TableFlags_Resizable + ImGui.TableFlags_BordersInnerV
  local x, y = ImGui.GetCursorScreenPos(ctx)
  local width, height = ImGui.GetContentRegionAvail(ctx)
  ImGui.DrawList_AddRectFilled(ImGui.GetWindowDrawList(ctx), x, y, x + width, y + height, 0x444444FF)
  if not ImGui.BeginTable(ctx, "list" .. mode, toggle and 3 or 2, flags) then return end
  ImGui.TableSetupScrollFreeze(ctx, 0, 1)
  ImGui.TableSetupColumn(ctx, "#", ImGui.TableColumnFlags_WidthFixed, 40)
  ImGui.TableSetupColumn(ctx, "Action Name", ImGui.TableColumnFlags_WidthStretch)
  if toggle then ImGui.TableSetupColumn(ctx, "State", ImGui.TableColumnFlags_WidthFixed, 60) end
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, 0x191919FF)
  ImGui.TableHeadersRow(ctx)
  ImGui.PopStyleColor(ctx)
  local now = r.time_precise()
  if now >= refresh_at then
    states = {}
    refresh_at = now + 0.25
  end
  local source, destination
  local payload_type = "ROOM404_" .. mode .. slot
  for index, token in ipairs(members) do
    local id = switch.resolve(token)
    local name = id > 0 and switch.name(id) or ""
    if name == "" then name = "Missing action: " .. token end
    ImGui.TableNextRow(ctx)
    ImGui.TableNextColumn(ctx)
    if ImGui.Selectable(ctx, tostring(index), selected == index, ImGui.SelectableFlags_SpanAllColumns) then
      selected = index
    end
    if ImGui.BeginDragDropSource(ctx) then
      ImGui.SetDragDropPayload(ctx, payload_type, tostring(index))
      ImGui.Text(ctx, name)
      ImGui.EndDragDropSource(ctx)
    end
    if ImGui.BeginDragDropTarget(ctx) then
      local accepted, payload = ImGui.AcceptDragDropPayload(ctx, payload_type)
      if accepted then source, destination = tonumber(payload), index end
      ImGui.EndDragDropTarget(ctx)
    end
    if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, name) end
    ImGui.TableNextColumn(ctx)
    ImGui.Text(ctx, name)
    if toggle then
      ImGui.TableNextColumn(ctx)
      if states[id] == nil then
        states[id] = id > 0 and r.GetToggleCommandStateEx(0, id) or -1
      end
      local state = states[id]
      ImGui.TextColored(ctx, state == 1 and accent or 0xDDDDDDFF,
        state == 1 and "On" or state == 0 and "Off" or "?")
    end
  end
  ImGui.EndTable(ctx)
  if source and members[source] and source ~= destination then
    local moved = table.remove(members, source)
    table.insert(members, destination, moved)
    switch.save(slot, members, mode)
    selected = destination
  end
end

local function draw()
  ImGui.PushFont(ctx, font, 15)
  for _, entry in ipairs(colors) do ImGui.PushStyleColor(ctx, entry[1], entry[2]) end
  for _, entry in ipairs(style) do ImGui.PushStyleVar(ctx, table.unpack(entry)) end
  ImGui.SetNextWindowSizeConstraints(ctx, 540, 230, 8192, 8192)
  ImGui.SetNextWindowSize(ctx, 660, 320, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, window, true, ImGui.WindowFlags_NoCollapse)
  if visible then
    draw_groups()
    ImGui.Spacing(ctx)
    if choice("Add Action", picker ~= nil, 96) then
      if picker then picker = nil else open_picker() end
    end
    ImGui.SameLine(ctx, 0, 16)
    local mode, members = draw_mode()
    ImGui.SameLine(ctx)
    ImGui.SetCursorPosX(ctx, ImGui.GetCursorPosX(ctx) + ImGui.GetContentRegionAvail(ctx) - 52)
    ImGui.BeginDisabled(ctx, not selected or not members[selected])
    if ImGui.Button(ctx, "DEL", 52) then
      table.remove(members, selected)
      switch.save(slot, members, mode)
      selected = nil
      if #members == 0 then warning_until = 0 end
    end
    ImGui.EndDisabled(ctx)
    local hint = picker and "Click actions to add them. Click Add Action again to finish."
      or "Click Add Action to select actions. Drag rows to change their order."
    ImGui.TextDisabled(ctx, hint)
    draw_members(members, mode)
    ImGui.End(ctx)
  end
  if open and picker then draw_picker() end
  ImGui.PopStyleVar(ctx, #style)
  ImGui.PopStyleColor(ctx, #colors)
  ImGui.PopFont(ctx)
  if open then r.defer(draw) end
end
r.defer(draw)
