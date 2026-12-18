--[[
  Completionist - 100% helper for Queen's Domain (UE4SS v4 Lua mod)

  * "Completionist" in the pause menu (and F1): progress per category and every
    missing collectible, nearest first, read live from your save.
  * Teleport to any of them, go back, track one with an on-screen marker.
  * Reveal (Home): the icons of missing items around you, through walls.
  * Free-fly / noclip (F2) to get out of bad spots.

  The collectible list (positions, save GUIDs, names) is generated from the
  game files by extractor/extract.py into qd_data.lua.
]]
local U = require("cm.util")
local Config = require("config")
local Data = require("qd_data")
local Menu = require("cm.menu")
local Move = require("cm.movement")
local Markers = require("cm.markers")
local PauseMenu = require("cm.pausemenu")
local Diag = require("cm.diag")

U.Log(string.format("loaded: %d collectibles in %d categories (game data %s). %s = menu, %s = free-fly, %s = reveal",
    #Data.items, #Data.categories, Data.version, Config.MenuKey, Config.FlyKey, Config.RevealKey))

Menu.actions.Diag = Diag.Dump
Move.Flash = Markers.Flash -- teleport tips on screen

-- Pause menu button -> open the screen on top of the pause menu.
PauseMenu.onClick = function(pm)
    if Menu.IsOpen() then return end
    local vis = PauseMenu.HideMenu(pm)
    Menu.onClose = function() PauseMenu.RestoreMenu(pm, vis) end
    Menu.Open(true)
end

-- One handler per key: the menu gets everything while it is open.
local function OnKey(k)
    if Menu.IsOpen() then
        Menu.OnKey(k)
    elseif k == Config.MenuKey then
        Menu.Open(U.IsPaused())
    elseif k == Config.FlyKey then
        Move.ToggleFreeFly()
    elseif k == Config.RevealKey then
        if not U.IsPaused() then Markers.ToggleReveal() end
    else
        PauseMenu.OnKey(k)
    end
end

local keys = { Config.MenuKey, Config.FlyKey, Config.RevealKey, "LEFT_MOUSE_BUTTON" }
for _, k in ipairs(Menu.Keys) do table.insert(keys, k) end
local bound = {}
for _, name in ipairs(keys) do
    if not bound[name] then
        bound[name] = true
        if Key[name] then
            RegisterKeyBind(Key[name], function() U.Game(function() OnKey(name) end) end)
        else
            U.Log("unknown key name: " .. tostring(name))
        end
    end
end

-- Frame / timer work
U.EveryFrame(function()
    Move.Tick()
    Markers.Tick()
    Menu.Tick()
end)
U.Every(250, PauseMenu.Poll)
U.Every(2000, Markers.Slow)

-- Machine-specific settings written by install.ps1 (save path, self-test switch).
local okLC, LocalConfig = pcall(require, "local_config")
if not okLC or type(LocalConfig) ~= "table" then LocalConfig = {} end

-- Start-up toggles once the player exists; the live self-test once you have
-- been in the world (not paused) for a few seconds.
local started, inWorld = false, 0
local titleFor, loadAsked = 0, false

-- Unattended self-test (install.ps1 -SelfTestLoadSlot N): on the title screen,
-- load save slot N the way clicking it in Load Game does.
local function LoadSlotFromTitle()
    local slot = LocalConfig.SelfTestLoadSlot
    if not LocalConfig.SelfTest or type(slot) ~= "number" or loadAsked then return end
    local ui = FindFirstOf("TitleScreenUI_C")
    if not U.Valid(ui) then return end
    titleFor = titleFor + 1
    if titleFor < (LocalConfig.SelfTestLoadDelaySeconds or 12) then return end
    loadAsked = true
    U.Log("self-test: loading save slot " .. slot .. " from the title screen")
    U.Try("SaveSlotSelected", function() ui:SaveSlotSelected(slot, false, 0) end)
end

U.Every(1000, function()
    PauseMenu.HookConstruct()
    local p = U.Pawn()
    if not p then
        inWorld = 0
        LoadSlotFromTitle()
        return
    end
    if not started then
        started = true
        if Config.RevealAtStart then Markers.SetReveal(true) end
    end
    if LocalConfig.SelfTest then
        inWorld = U.IsPaused() and 0 or inWorld + 1
        if inWorld >= (LocalConfig.SelfTestDelaySeconds or 8) then require("cm.selftest").Start() end
    end
end)
