-- Which of the game's streamed sublevels (areas) are loaded right now, and
-- loading them for a teleport the way the game's own fast travel does.
--
-- The world is Ruins_Level_00 with ~40 streamed sublevels (500_AUT,
-- 760_Dekanima, ...). The game's level manager (FS_LevelManager) keeps a stack
-- of level lists (FS_LevelList: a set of sublevels): triggers you walk through
-- push and pop them, and fast travel to a save point loads that save point's
-- list (FS_PlayerChar.QueueTeleportLevelLoad: RunPriorityLoad, then
-- ClearTriggerLevelLists). A teleport skips the triggers, so we do what fast
-- travel to the save point nearest the item would do (qd_data: item.s).
-- A collectible only exists while its sublevel is loaded and visible, so
-- reveal shows only those, and a teleport waits for the item's level.
local U = require("cm.util")
local Data = require("qd_data")

local LV = { visible = {}, streams = {}, stamp = nil, forcedCount = 0 }

-- FS_LevelManager's functions are static; they are called on its default object.
local MANAGER = "/Script/QueensDomain.Default__FS_LevelManager"

local function Short(name)
    return name and (name:match("([^/%.]+)$")) or nil
end

-- Sublevel name of a LevelStreaming object, loaded or not.
local function NameOf(ls)
    local ok, n = pcall(function() return ls:GetWorldAssetPackageFName():ToString() end)
    if ok and n and n ~= "None" and n ~= "" then return Short(n) end
    ok, n = pcall(function() return ls.PackageNameToLoad:ToString() end)
    if ok and n and n ~= "None" and n ~= "" then return Short(n) end
    ok, n = pcall(function() return ls:GetLoadedLevel():GetOuter():GetFName():ToString() end)
    if ok and n and n ~= "None" then return n end
    return nil
end
LV.NameOf = NameOf

function LV.Refresh()
    local visible, streams = {}, {}
    for _, ls in ipairs(FindAllOf("LevelStreaming") or {}) do
        local name = NameOf(ls)
        if name then
            -- strip "UEDPIE"/instance prefixes some builds add
            name = name:gsub("^UEDPIE_%d+_", "")
            streams[name] = ls
            local ok, vis = pcall(function() return ls:IsLevelVisible() end)
            if ok and vis then visible[name] = true end
        end
    end
    LV.visible, LV.streams = visible, streams
    LV.stamp = os.time()
    return visible
end

-- Refreshed at most once a second.
function LV.IsLoaded(map)
    if not LV.stamp or os.time() ~= LV.stamp then LV.Refresh() end
    return LV.visible[map] == true
end

-- Asks the engine to load and show a sublevel (the last resort when a
-- teleport lands in an area the game hasn't streamed in).
function LV.ForceLoad(map)
    if not LV.streams[map] then LV.Refresh() end
    local ls = LV.streams[map]
    if not U.Valid(ls) then
        U.Log("levels: no streaming level called " .. tostring(map))
        return false
    end
    U.Try("SetShouldBeLoaded", function() ls:SetShouldBeLoaded(true) end)
    U.Try("SetShouldBeVisible", function() ls:SetShouldBeVisible(true) end)
    LV.forcedCount = LV.forcedCount + 1
    U.Log("levels: asked the engine to load " .. map)
    return true
end

function LV.List()
    local out = {}
    for name in pairs(LV.visible) do out[#out + 1] = name end
    table.sort(out)
    return out
end

function LV.Manager() return U.CDO(MANAGER) end

-- The save point whose level list loads an item's area.
function LV.SpotFor(item)
    return item and item.s and Data.spots and Data.spots[item.s] or nil
end

-- The save point for any position: that of the nearest collectible (its spot
-- was picked knowing its sublevel), else simply the nearest save point.
function LV.SpotNear(pos, itemRange)
    if not pos or not Data.spots then return nil end
    local best, bestD = nil, math.huge
    for _, it in ipairs(Data.items) do
        if it.s then
            local d = U.Dist(pos, { X = it.x, Y = it.y, Z = it.z })
            if d < bestD then best, bestD = it, d end
        end
    end
    if best and bestD <= (itemRange or 5000) then return Data.spots[best.s] end
    local spot
    bestD = math.huge
    for _, s in ipairs(Data.spots) do
        local d = U.Dist(pos, { X = s.x, Y = s.y, Z = s.z })
        if d < bestD then spot, bestD = s, d end
    end
    return spot
end

-- Has the game take over the level lists for a save point's area, as its fast
-- travel does. Returns true if the level manager accepted the request.
function LV.LoadSpot(spot)
    if not spot then return false end
    local lm, p = LV.Manager(), U.Pawn()
    if not lm or not p then
        U.LogOnce("levels: the game's level manager wasn't found - loading only the item's own area")
        return false
    end
    local list = U.Asset(spot.l)
    if not list then
        U.Log("levels: level list not found: " .. tostring(spot.l))
        return false
    end
    -- exactly FS_PlayerChar.QueueTeleportLevelLoad: the save point's list, handed
    -- over as a trigger list when it is one (most are: bLevelListIsFromTriggers),
    -- then the lists of the gates you walked through before are dropped
    local ok = U.Try("RunPriorityLoad", function()
        lm:RunPriorityLoad(p, list, spot.t == true)
        return true
    end)
    if not ok then return false end
    U.Try("ClearTriggerLevelLists", function() lm:ClearTriggerLevelLists(p) end)
    U.Log(string.format("levels: loading the areas of %s (%s%s)", spot.n, spot.l:match("([^.]+)$") or spot.l,
        spot.t and ", trigger list" or ""))
    return true
end

-- True while the level manager is still streaming levels in or out.
function LV.Busy()
    local lm, p = LV.Manager(), U.Pawn()
    if not lm or not p then return false end
    local ok, v = pcall(function() return lm:IsProcessingLevelChanges(p) end)
    return ok and v == true
end

return LV
