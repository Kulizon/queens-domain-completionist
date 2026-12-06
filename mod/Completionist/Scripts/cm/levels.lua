-- Which of the game's streamed sublevels (areas) are loaded right now.
--
-- The world is Ruins_Level_00 with ~50 streamed sublevels (500_AUT,
-- 760_Dekanima, ...); the game loads them through its own level lists. A
-- collectible only exists while its sublevel is loaded and visible, so reveal
-- shows only those, and a teleport waits for (or asks for) the item's level.
local U = require("cm.util")

local LV = { visible = {}, streams = {}, stamp = nil }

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

-- Asks the engine to load and show a sublevel (used when a teleport lands in
-- an area the game hasn't streamed in).
function LV.ForceLoad(map)
    if not LV.streams[map] then LV.Refresh() end
    local ls = LV.streams[map]
    if not U.Valid(ls) then
        U.Log("levels: no streaming level called " .. tostring(map))
        return false
    end
    U.Try("SetShouldBeLoaded", function() ls:SetShouldBeLoaded(true) end)
    U.Try("SetShouldBeVisible", function() ls:SetShouldBeVisible(true) end)
    U.Log("levels: asked the engine to load " .. map)
    return true
end

function LV.List()
    local out = {}
    for name in pairs(LV.visible) do out[#out + 1] = name end
    table.sort(out)
    return out
end

return LV
