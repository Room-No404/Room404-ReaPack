-- @description Room404_Multi Action Switch 4
-- @version 1.0.0
-- @author Minseok Bang
-- @noindex

local folder = debug.getinfo(1, "S").source:sub(2):match("^(.*[/\\])")
local switch = dofile(folder .. "lib/switch.lua")
switch.run(4)
