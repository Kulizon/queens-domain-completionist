-- What has been collected: the save-tracked GUIDs of the current game.
--
-- Primary source: the live save object in memory
--   FS_GameInstance_C.ActiveSaveSlot (FS_SaveSlot_C) .SavableActorStates (TMap<FGuid, SavableActorState>)
-- Fallback: World0.sav on disk (only as fresh as the last save).
-- An item counts as collected when any of its GUIDs is in that map (or, for a
-- hidden wall opened by switches, when enough of its switches are).
local U = require("cm.util")
local Config = require("config")
local Data = require("qd_data")

local P = {
    collected = {},   -- GUID hex -> true
    count = 0,
    source = "none",
    error = nil,
    stamp = 0,
}

local byCat = {}
for _, it in ipairs(Data.items) do
    byCat[it.c] = byCat[it.c] or {}
    table.insert(byCat[it.c], it)
end
P.byCategory = byCat

local function hex32(v)
    return string.format("%08X", math.tointeger(v) & 0xFFFFFFFF)
end

-- FGuid struct (fields A, B, C, D) -> "AAAAAAAABBBBBBBBCCCCCCCCDDDDDDDD"
local function GuidHex(g)
    if g == nil then return nil end
    -- TMap:ForEach hands out parameter wrappers; unwrap with :get() when there is one
    local ok, inner = pcall(function() return g:get() end)
    if ok and inner ~= nil then g = inner end
    local ok, s = pcall(function() return hex32(g.A) .. hex32(g.B) .. hex32(g.C) .. hex32(g.D) end)
    return ok and s or nil
end
P.GuidHex = GuidHex

local function FromMemory()
    local gi = U.GameInstance()
    if not gi then return nil, "no game instance" end
    local slot = gi.ActiveSaveSlot
    if not U.Valid(slot) then return nil, "ActiveSaveSlot not set (no save loaded?)" end
    local map = slot.SavableActorStates
    if map == nil then return nil, "SavableActorStates missing" end
    local set, n, bad = {}, 0, 0
    map:ForEach(function(k, _v)
        local s = GuidHex(k)
        if s then
            set[s] = true
            n = n + 1
        else
            bad = bad + 1
        end
    end)
    if n == 0 and bad > 0 then return nil, "could not read GUID keys (" .. bad .. ")" end
    return set, n
end

---------------------------------------------------------------------------
-- World0.sav (GVAS) fallback
---------------------------------------------------------------------------

local function fstring(b, pos)
    local n
    n, pos = string.unpack("<i4", b, pos)
    if n == 0 then return "", pos end
    if n > 0 then return b:sub(pos, pos + n - 2), pos + n end
    -- UTF-16: keep ASCII only, good enough for property names
    local raw = b:sub(pos, pos - n * 2 - 1)
    return raw:gsub("(.)%z", "%1"):sub(1, -n - 1), pos - n * 2
end

-- Reads one tag; returns name, type, size, position of the value, and for
-- maps the key and value types (name is nil at "None").
local function tag(b, pos)
    local name, typ, size, kt, vt
    name, pos = fstring(b, pos)
    if name == "None" or name == "" then return nil, nil, nil, pos end
    typ, pos = fstring(b, pos)
    size, pos = string.unpack("<i4", b, pos)
    pos = pos + 4 -- array index
    if typ == "StructProperty" then
        _, pos = fstring(b, pos)
        pos = pos + 16
    elseif typ == "BoolProperty" then
        pos = pos + 1
    elseif typ == "ByteProperty" or typ == "EnumProperty" or typ == "ArrayProperty" or typ == "SetProperty" then
        _, pos = fstring(b, pos)
    elseif typ == "MapProperty" then
        kt, pos = fstring(b, pos)
        vt, pos = fstring(b, pos)
    end
    local hasGuid
    hasGuid, pos = string.unpack("<B", b, pos)
    if hasGuid ~= 0 then pos = pos + 16 end
    return name, typ, size, pos, kt, vt
end

local function skipStruct(b, pos)
    while true do
        local name, _, size, vpos = tag(b, pos)
        if not name then return vpos end
        pos = vpos + size
    end
end

function P.ReadSaveFile(path)
    local f = io.open(path, "rb")
    if not f then return nil, "can't open " .. path end
    local b = f:read("a")
    f:close()
    if b:sub(1, 4) ~= "GVAS" then return nil, "not a GVAS save" end
    local pos = 5
    local ver
    ver, pos = string.unpack("<i4", b, pos)
    pos = pos + 4 -- UE4 package version
    if ver >= 3 then pos = pos + 4 end
    pos = pos + 6 + 4 -- engine version major/minor/patch, changelist
    _, pos = fstring(b, pos) -- branch
    pos = pos + 4 -- custom version format
    local nCustom
    nCustom, pos = string.unpack("<i4", b, pos)
    pos = pos + nCustom * 20
    _, pos = fstring(b, pos) -- save game class
    while pos < #b do
        local name, typ, size, vpos, _, vt = tag(b, pos)
        if not name then break end
        -- TMap<FGuid, int32>: 16-byte GUID key, then the state value.
        if name == "SavableActorStates" and typ == "MapProperty" then
            local p = vpos
            local removed, count
            removed, p = string.unpack("<i4", b, p)
            if removed ~= 0 then return nil, "unexpected removed keys" end
            count, p = string.unpack("<i4", b, p)
            local set = {}
            for _ = 1, count do
                local a, bb, c, d
                a, bb, c, d, p = string.unpack("<I4I4I4I4", b, p)
                set[string.format("%08X%08X%08X%08X", a, bb, c, d)] = true
                if vt == "IntProperty" then
                    p = p + 4
                elseif vt == "StructProperty" then
                    p = skipStruct(b, p)
                else
                    return nil, "unsupported value type " .. tostring(vt)
                end
            end
            return set, count
        end
        pos = vpos + size
    end
    return nil, "SavableActorStates not found"
end

local function SaveFilePath()
    if Config.SaveFile and Config.SaveFile ~= "" then return Config.SaveFile end
    local ok, lc = pcall(require, "local_config")
    if ok and type(lc) == "table" and lc.SaveFile then return lc.SaveFile end
    return nil
end

---------------------------------------------------------------------------

function P.Refresh()
    local set, n = nil, nil
    local okMem, a, b = pcall(FromMemory)
    if okMem and a then
        set, n = a, b
        P.source = "memory"
        P.error = nil
    else
        local memErr = okMem and b or a
        local path = SaveFilePath()
        if path then
            local okFile, fa, fb = pcall(P.ReadSaveFile, path)
            if okFile and fa then
                set, n = fa, fb
                P.source = "save file"
                P.error = "memory: " .. tostring(memErr)
            else
                P.error = "memory: " .. tostring(memErr) .. "; file: " .. tostring(okFile and fb or fa)
            end
        else
            P.error = "memory: " .. tostring(memErr)
        end
    end
    if set then
        P.collected, P.count = set, n
        P.stamp = os.time()
    else
        U.LogOnce("progress unavailable: " .. tostring(P.error))
    end
    return set ~= nil
end

function P.IsCollected(item)
    for _, g in ipairs(item.g) do
        if P.collected[g] then return true end
    end
    -- A hidden wall that levers, runes or another wall open saves nothing
    -- itself: it is open once `gn` of its switches (`ga`, GUIDs per switch) are.
    if item.ga then
        local used = 0
        for _, switch in ipairs(item.ga) do
            for _, g in ipairs(switch) do
                if P.collected[g] then
                    used = used + 1
                    break
                end
            end
        end
        if used >= (item.gn or #item.ga) then return true end
    end
    return false
end

-- { [cat] = { have = n, total = n } } and overall totals.
function P.Stats()
    local stats, have, total = {}, 0, 0
    for _, cat in ipairs(Data.categories) do
        local list = byCat[cat.id] or {}
        local h = 0
        for _, it in ipairs(list) do
            if P.IsCollected(it) then h = h + 1 end
        end
        stats[cat.id] = { have = h, total = #list }
        have, total = have + h, total + #list
    end
    return stats, have, total
end

-- Missing items of a category, nearest first (if a position is given).
function P.Missing(catId, from)
    local out = {}
    for _, it in ipairs(byCat[catId] or {}) do
        if not P.IsCollected(it) then table.insert(out, it) end
    end
    if from then
        for _, it in ipairs(out) do
            local dx, dy, dz = it.x - from.X, it.y - from.Y, it.z - from.Z
            it._dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        end
        table.sort(out, function(a, b) return a._dist < b._dist end)
    end
    return out
end

-- All missing items within `radius` of `from`, nearest first.
function P.Nearby(from, radius, limit, catFilter)
    local out = {}
    for _, it in ipairs(Data.items) do
        if (not catFilter or it.c == catFilter) then
            local dx, dy, dz = it.x - from.X, it.y - from.Y, it.z - from.Z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d <= radius and not P.IsCollected(it) then
                it._dist = d
                table.insert(out, it)
            end
        end
    end
    table.sort(out, function(a, b) return a._dist < b._dist end)
    while #out > limit do table.remove(out) end
    return out
end

return P
