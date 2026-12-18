-- Checks the mod's progress against the game's own state, for diagnostics and
-- the self-test (it only reads, never changes anything):
--   * the game's counters in the live save (NamedSaveData) against the mod's
--     counts of the categories the game counts the same way;
--   * each loaded hidden wall's own Opened flag against what the mod shows.
local U = require("cm.util")
local Data = require("qd_data")
local Progress = require("cm.progress")
local Levels = require("cm.levels")

local A = {}

-- category -> the game's counter that should equal the mod's "collected" count
A.COUNTERS = { wall = "TotalSecretDoorsOpened", chest = "TotalChestsOpened" }

-- The game's named counters in the live save (name -> number), or nil.
function A.Counters()
    local gi = U.GameInstance()
    if not gi then return nil end
    local out, n = {}, 0
    local ok = pcall(function()
        local slot = gi.ActiveSaveSlot
        if not U.Valid(slot) then return end
        slot.NamedSaveData:ForEach(function(k, v)
            local key = k:get()
            key = type(key) == "string" and key or key:ToString()
            out[key] = v:get()
            n = n + 1
        end)
    end)
    return ok and n > 0 and out or nil
end

-- { {cat=, mod=, game=}, ... } for each counted category, or nil and why not.
function A.CompareCounters()
    local game = A.Counters()
    if not game then return nil, "the game's counters can't be read" end
    local stats = Progress.Stats()
    local rows = {}
    for cat, key in pairs(A.COUNTERS) do
        if stats[cat] then rows[#rows + 1] = { cat = cat, key = key, mod = stats[cat].have, game = game[key] } end
    end
    table.sort(rows, function(a, b) return a.cat < b.cat end)
    return rows
end

-- "100_GR:SecretWall6" (the id the data uses) for an actor placed in a level:
-- the level's world name (it keeps the map's name even when the level is
-- loaded as a renamed instance) and the actor's name.
function A.ItemId(actor)
    local full = U.FullName(actor)
    local map, name = full:match("%.([%w_]+):PersistentLevel%.([%w_]+)$")
    if not map then return nil end
    return map:gsub("^UEDPIE_%d+_", "") .. ":" .. name
end

local wallsById
local function WallItems()
    if not wallsById then
        wallsById = {}
        for _, it in ipairs(Data.items) do
            if it.c == "wall" then wallsById[it.id] = it end
        end
    end
    return wallsById
end

-- Records the Opened flag of every hidden wall whose level is shown right now
-- into seen[id] (once open, it stays open). Returns how many walls it read.
-- Walls of levels the game keeps loaded but hidden haven't restored their
-- state from the save yet (they all say closed), so those are left out.
function A.ReadWalls(seen)
    local items = WallItems()
    local n = 0
    for _, w in ipairs(FindAllOf("SecretWall_C") or {}) do
        local id = U.Valid(w) and A.ItemId(w)
        if id and items[id] and Levels.IsLoaded(items[id].m) then
            local ok, opened = pcall(function() return w.Opened end)
            if ok and type(opened) == "boolean" then
                seen[id] = seen[id] or opened
                n = n + 1
            end
        end
    end
    return n
end

-- Compares what A.ReadWalls saw with the mod: { mismatches = { "id: ..." }, unseen = { id }, seen = n, open = n }
function A.CompareWalls(seen)
    local res = { mismatches = {}, unseen = {}, seen = 0, open = 0 }
    local ids = {}
    for id in pairs(WallItems()) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local game = seen[id]
        if game == nil then
            table.insert(res.unseen, id)
        else
            res.seen = res.seen + 1
            if game then res.open = res.open + 1 end
            local mod = Progress.IsCollected(WallItems()[id])
            if mod ~= game then
                table.insert(res.mismatches, string.format("%s (game: %s, mod: %s)", id, game and "open" or "closed",
                    mod and "open" or "closed"))
            end
        end
    end
    return res
end

return A
