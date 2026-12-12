-- @noindex
local r = reaper
local M = {}
local namespace = "Room404_ToggleSwitch"

function M.mode(slot)
  return r.GetExtState(namespace, "mode." .. slot) == "Action" and "Action" or "Toggle"
end

function M.set_mode(slot, mode)
  r.SetExtState(namespace, "mode." .. slot, mode, true)
end

-- Existing groups use members.N. Keep their lists when switching modes.
local function members_key(slot, mode)
  return (mode == "Action" and "actions." or "members.") .. slot
end

function M.load(slot, mode)
  local list = {}
  for token in r.GetExtState(namespace, members_key(slot, mode)):gmatch("%S+") do
    list[#list + 1] = token
  end
  return list
end

function M.save(slot, list, mode)
  r.SetExtState(namespace, members_key(slot, mode), table.concat(list, " "), true)
end

function M.resolve(token)
  return tonumber(token) or r.NamedCommandLookup(token)
end

function M.name(id)
  return r.kbd_getTextFromCmd(id, 0) or ""
end

local function validate_action(id)
  local name = id > 0 and M.name(id) or ""
  if name == "" then return nil, "Action not found in the Main Action List." end
  if name:find("Room404_Multi Action Switch", 1, true)
      or name:find("Room404_Toggle Group Switch", 1, true) then
    return nil, "A switch cannot be a group member."
  end
  return name
end

function M.toggle_state(id, name)
  -- Take Volume Envelope publishes its toolbar state only after its first run.
  -- Read the same per-project session flag that its own toggle uses.
  local script = name:gsub("^Script:%s*", ""):gsub("%.lua$", "")
  if script == "Room404_Take Volume Envelope - Toggle" then
    local project = r.EnumProjects(-1, "")
    if not project then return -1 end
    return r.HasExtState("Room404_TakeVolumeEnvelope", "enabled:" .. tostring(project)) and 1 or 0
  end
  return r.GetToggleCommandStateEx(0, id)
end

local function inspect(id, mode)
  local name, err = validate_action(id)
  if not name then return nil, err end
  if mode == "Action" then return true end
  local value = M.toggle_state(id, name)
  if value == 0 or value == 1 then return value end
  return nil, "This action does not report an on/off state: " .. name
end

function M.add(slot, id, mode)
  local value, err = inspect(id, mode)
  if value == nil then return nil, err end
  local named = r.ReverseNamedCommandLookup(id)
  local token = named and named ~= "" and ("_" .. named) or tostring(id)
  local list = M.load(slot, mode)
  if mode == "Toggle" then
    for _, entry in ipairs(list) do
      if entry == token then return nil, "This action is already in the group." end
    end
  end
  list[#list + 1] = token
  M.save(slot, list, mode)
  return true
end

function M.run(slot)
  local mode = M.mode(slot)
  local title = "Multi Action Switch " .. slot
  local function warn(msg) r.MB(msg, title, 0) end
  local _, _, section, own = r.get_action_context()
  if section ~= 0 then return warn("Run this switch from the Main Action List.") end
  local list = M.load(slot, mode)
  if #list == 0 then return warn("Add an action to this group in Multi Action Switch Settings first.") end
  local project = r.EnumProjects(-1, "")
  local key = "target." .. slot .. "." .. tostring(project)
  local lock = "busy." .. slot
  if r.HasExtState(namespace, lock) then return end
  local ids, on = {}, 0
  for _, token in ipairs(list) do
    local id = M.resolve(token)
    local value, err = inspect(id, mode)
    if value == nil or id == own then return warn((err or "A switch cannot run itself.") .. "\n" .. token) end
    ids[#ids + 1] = id
    if value == 1 then on = on + 1 end
  end

  r.SetExtState(namespace, lock, "1", false)
  local function unlock() r.DeleteExtState(namespace, lock, false) end
  r.atexit(unlock)
  if mode == "Action" then
    r.SetToggleCommandState(0, own, 0)
    r.RefreshToolbar2(0, own)
    for _, id in ipairs(ids) do
      r.Main_OnCommandEx(id, 0, project)
      if r.EnumProjects(-1, "") ~= project then return warn("The active project changed. Group execution stopped.") end
    end
    return
  end

  local target = 1
  if on == #ids or (on > 0 and r.GetExtState(namespace, key) == "1") then target = 0 end
  for _, id in ipairs(ids) do
    local state, err = inspect(id, mode)
    if state == nil then return warn(err) end
    if state ~= target then r.Main_OnCommandEx(id, 0, project) end
    if r.EnumProjects(-1, "") ~= project then return warn("The active project changed. Group execution stopped.") end
  end

  -- Deferred scripts can publish their new state on a later UI cycle.
  local deadline = r.time_precise() + 1
  local function verify()
    if r.EnumProjects(-1, "") ~= project then return end
    local failed = {}
    for _, id in ipairs(ids) do
      local name = M.name(id)
      if M.toggle_state(id, name) ~= target then failed[#failed + 1] = name end
    end
    if #failed > 0 and r.time_precise() < deadline then return r.defer(verify) end
    local confirmed = #failed == 0
    if confirmed then r.SetExtState(namespace, key, tostring(target), false) end
    r.SetToggleCommandState(0, own, confirmed and target or 0)
    r.RefreshToolbar2(0, own)
    if not confirmed then
      warn("Could not confirm the " .. (target == 1 and "ON" or "OFF") ..
        " state for the following actions:\n" .. table.concat(failed, "\n"))
    end
  end
  r.defer(verify)
end
return M
