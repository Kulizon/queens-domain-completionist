-- On-screen markers, drawn on the HUD so they show through walls:
--   * Reveal: each missing collectible in the loaded area shown with its own
--     item icon (necklace, star sack, skull, ...) and its distance; icons
--     grow as you get closer.
--   * Track: the item picked in the menu, with its icon, name, distance and
--     height difference - also for areas that aren't loaded.
--   * Flash: a short message under the compass (e.g. "Collected: ...").
local U = require("cm.util")
local UI = require("cm.ui")
local Config = require("config")
local Data = require("qd_data")
local Progress = require("cm.progress")
local Levels = require("cm.levels")

local MK = {
    tracked = nil,     -- item being tracked
    reveal = false,    -- reveal mode on
    hiddenCats = {},   -- category id -> true when hidden from reveal (saved in hidden_categories.txt)
    hidden = false,    -- e.g. while the Completionist menu is open
    message = nil,     -- short line under the compass
    messageUntil = 0,
}

local root, rootLayout = nil, nil
local trackMarker = nil
local pool = {}          -- reveal markers: { icon, iconSlot, text, textSlot, ... }
local flashLine = nil
local revealItems = {}

local catIcon = {}
for _, c in ipairs(Data.categories) do catIcon[c.id] = c.icon end

function MK.IconPath(item)
    return (item.i ~= "" and item.i) or catIcon[item.c]
end

local function Destroy()
    if U.Valid(root) then pcall(function() root:RemoveFromParent() end) end
    root, rootLayout, pool, trackMarker, flashLine = nil, nil, {}, nil, nil
end

local function Build(L)
    Destroy()
    local w, tree, canvas = UI.NewRoot("Markers")
    for i = 1, Config.RevealMax do
        local m = {}
        m.icon, m.iconSlot = UI.Image(tree, canvas, 0, 0, 32, 32, {})
        pcall(function() m.iconSlot:SetAlignment({ X = 0.5, Y = 0.5 }) end)
        m.text, m.textSlot = UI.Text(L, tree, canvas, 0, 0, "", { justify = 1 })
        UI.Show(m.icon, false)
        UI.Show(m.text, false)
        pool[i] = m
    end
    local size = UI.Len(L, Config.MarkerIconSize)
    local t = {}
    t.icon, t.iconSlot = UI.Image(tree, canvas, 0, 0, size, size, {})
    pcall(function() t.iconSlot:SetAlignment({ X = 0.5, Y = 0.5 }) end)
    t.text, t.textSlot = UI.Text(L, tree, canvas, 0, 0, "", { justify = 1 })
    UI.Show(t.icon, false)
    UI.Show(t.text, false)
    trackMarker = t
    -- under the compass (144x144 slot, 30 in from the top-right corner), right-aligned
    -- to the compass edge so a long line grows to the left, never off the screen
    flashLine = UI.Text(L, tree, canvas, UI.X(L, UI.HUD_W - 30), UI.Y(L, 30 + 144 + 70), "", { justify = 2 })
    UI.Show(flashLine, false)
    w:AddToViewport(900)
    w:SetVisibility(3)
    root, rootLayout = w, L.key
    MK.L, MK.root = L, w
end

local function Ensure()
    local L = UI.Layout()
    if not L then return nil end
    if not U.Valid(root) or rootLayout ~= L.key then
        local ok, err = pcall(Build, L)
        if not ok then
            U.LogOnce("could not create markers: " .. tostring(err))
            return nil
        end
    end
    return L
end

local function ShowPart(m, key, on)
    if m["_" .. key] ~= on then
        m["_" .. key] = on
        UI.Show(m[key], on)
    end
end

local function HideReveal(from)
    for i = from or 1, #pool do
        ShowPart(pool[i], "icon", false)
        ShowPart(pool[i], "text", false)
    end
end

local function HideAll()
    HideReveal(1)
    if trackMarker then
        ShowPart(trackMarker, "icon", false)
        ShowPart(trackMarker, "text", false)
    end
    if flashLine and MK.flashShown then
        MK.flashShown = false
        UI.Show(flashLine, false)
    end
end

-- Projects a world position; returns slate x, y, onScreen.
local function Project(pc, L, item, camLoc, camYaw)
    local out = {}
    local ok, vis = pcall(function()
        return pc:ProjectWorldLocationToScreen({ X = item.x, Y = item.y, Z = item.z + 40 }, out, false)
    end)
    local W, H = L.W / L.dpi, L.H / L.dpi
    local margin = 40
    if ok and vis and out.X then
        local x, y = UI.FromPixels(L, out.X), UI.FromPixels(L, out.Y)
        if x >= margin and x <= W - margin and y >= margin and y <= H - margin then
            return x, y, true
        end
        return math.max(margin, math.min(W - margin, x)), math.max(margin, math.min(H - margin, y)), false
    end
    local yaw = math.deg(math.atan(item.y - camLoc.Y, item.x - camLoc.X))
    local d = (yaw - camYaw + 540) % 360 - 180
    return (d < 0) and margin or (W - margin), H * 0.5, false
end
MK.Project = Project

-- Icon size in HUD units: big up close, small far away.
function MK.IconSize(distUU)
    local m = distUU / 100
    local s = Config.RevealIconMax - (Config.RevealIconMax - Config.RevealIconMin) * math.min(1, m / Config.RevealRadiusMeters)
    return math.floor(s + 0.5)
end

local function SetIcon(m, item)
    if m.item ~= item then
        m.item = item
        local tex = UI.Get(MK.IconPath(item))
        if tex then pcall(function() m.icon:SetBrushFromTexture(tex, false) end) end
    end
end

local function SetReveal(m, L, item, x, y, dist)
    SetIcon(m, item)
    local size = UI.Len(L, MK.IconSize(dist))
    if m.size ~= size then
        m.size = size
        pcall(function() m.iconSlot:SetSize({ X = size, Y = size }) end)
    end
    UI.Move(m.iconSlot, x, y)
    UI.Move(m.textSlot, x, y + size * 0.5)
    local label = U.Meters(dist)
    if m.label ~= label then
        m.label = label
        UI.SetText(m.text, label)
    end
    ShowPart(m, "icon", true)
    ShowPart(m, "text", true)
end

local function Vertical(item, from)
    local dz = (item.z - from.Z) / 100
    if dz > 3 then return string.format(", %d m above", math.floor(dz + 0.5)) end
    if dz < -3 then return string.format(", %d m below", math.floor(-dz + 0.5)) end
    return ""
end

local function ShowFlash()
    local line = (MK.message and os.time() < MK.messageUntil) and MK.message or nil
    if not line then MK.message = nil end
    local on = line ~= nil
    if MK.flashShown ~= on then
        MK.flashShown = on
        UI.Show(flashLine, on)
    end
    if on and line ~= MK.lastLine then
        MK.lastLine = line
        UI.SetText(flashLine, line)
    end
end

function MK.Tick()
    if not MK.tracked and not MK.reveal and not MK.message then
        if root then HideAll() end
        return
    end
    local L = Ensure()
    if not L then return end
    local p, pc = U.Pawn(), U.Controller()
    if MK.hidden or not p or not pc or U.IsPaused() then
        HideAll()
        return
    end
    ShowFlash()
    local here = U.Location(p)
    if not here then return end
    local cam = pc.PlayerCameraManager
    local camLoc = (U.Valid(cam) and U.Try("camera", function()
        local c = cam:GetCameraLocation()
        return { X = c.X, Y = c.Y, Z = c.Z }
    end)) or here
    local camYaw = (U.Valid(cam) and U.Try("camera yaw", function() return cam:GetCameraRotation().Yaw end)) or 0

    if MK.tracked then
        local it = MK.tracked
        local d = U.Dist(here, { X = it.x, Y = it.y, Z = it.z })
        local x, y = Project(pc, L, it, camLoc, camYaw)
        local t = trackMarker
        SetIcon(t, it)
        UI.Move(t.iconSlot, x, y)
        -- keep the label on screen: grow left near the right edge, right near the left edge
        local W = L.W / L.dpi
        local ax = (x > W * 0.8 and 1) or (x < W * 0.2 and 0) or 0.5
        if t.ax ~= ax then
            t.ax = ax
            pcall(function() t.textSlot:SetAlignment({ X = ax, Y = 0 }) end)
        end
        local half = UI.Len(L, Config.MarkerIconSize) * 0.5
        local textH = UI.Len(L, 28)
        local ty = y + half + 2
        if ty + textH > L.H / L.dpi - 10 then ty = y - half - textH end -- near the bottom: above the icon
        UI.Move(t.textSlot, x + (ax == 1 and half or (ax == 0 and -half or 0)), ty)
        local label = string.format("%s  %s%s", it.n, U.Meters(d), Vertical(it, here))
        if not Levels.IsLoaded(it.m) then label = label .. " (area not loaded)" end
        if t.label ~= label then
            t.label = label
            UI.SetText(t.text, label)
        end
        ShowPart(t, "icon", true)
        ShowPart(t, "text", true)
    elseif trackMarker then
        ShowPart(trackMarker, "icon", false)
        ShowPart(trackMarker, "text", false)
    end

    local used = 0
    if MK.reveal then
        for _, it in ipairs(revealItems) do
            if used >= #pool then break end
            if it ~= MK.tracked and not MK.hiddenCats[it.c] then
                local x, y, onScreen = Project(pc, L, it, camLoc, camYaw)
                if onScreen then
                    used = used + 1
                    SetReveal(pool[used], L, it, x, y, U.Dist(here, { X = it.x, Y = it.y, Z = it.z }))
                end
            end
        end
    end
    HideReveal(used + 1)
end

-- Every ~2 s: refresh what is around and notice when the tracked item is collected.
function MK.Slow()
    if not MK.tracked and not MK.reveal then return end
    Progress.Refresh()
    if MK.tracked and Progress.IsCollected(MK.tracked) then
        MK.Flash("Collected: " .. MK.tracked.n)
        MK.tracked = nil
    end
    if MK.reveal then
        -- only items whose area is loaded: anything else isn't in the world right now
        local p = U.Pawn()
        local here = p and U.Location(p)
        local near = here and Progress.Nearby(here, Config.RevealRadiusMeters * 100, Config.RevealMax * 4) or {}
        revealItems = {}
        for _, it in ipairs(near) do
            if Levels.IsLoaded(it.m) then
                revealItems[#revealItems + 1] = it
                if #revealItems >= Config.RevealMax then break end
            end
        end
    end
end

function MK.Flash(msg, seconds)
    MK.message = msg
    MK.messageUntil = os.time() + (seconds or 3)
end

function MK.Track(item)
    MK.tracked = item
end

function MK.SetReveal(on)
    MK.reveal = on
    revealItems = {}
    if on then MK.Slow() end
    U.Log("reveal " .. (on and "ON" or "OFF"))
end

function MK.ToggleReveal() MK.SetReveal(not MK.reveal) end

-- Hidden categories are remembered between sessions in the mod folder.
local function StateFile()
    if CM_STATE_DIR then return CM_STATE_DIR .. "/hidden_categories.txt" end -- tests
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = src:match("^(.*)[/\\]Scripts[/\\]cm[/\\]markers%.lua$") or "."
    return dir .. "/hidden_categories.txt"
end

function MK.LoadHidden()
    MK.hiddenCats = {}
    local f = io.open(StateFile(), "r")
    if not f then return end
    for id in (f:read("a") or ""):gmatch("[%w_]+") do MK.hiddenCats[id] = true end
    f:close()
end

function MK.SaveHidden()
    local ids = {}
    for id in pairs(MK.hiddenCats) do ids[#ids + 1] = id end
    table.sort(ids)
    local f = io.open(StateFile(), "w")
    if f then
        f:write(table.concat(ids, "\n"), "\n")
        f:close()
    end
end

function MK.ToggleCategory(catId)
    MK.hiddenCats[catId] = not MK.hiddenCats[catId] or nil
    MK.SaveHidden()
    return not MK.hiddenCats[catId]
end

MK.LoadHidden()

function MK.RevealCount() return #revealItems end
function MK.TrackLabel() return trackMarker and trackMarker.label end

return MK
