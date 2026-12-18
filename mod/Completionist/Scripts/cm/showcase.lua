-- Screenshot tour for the README (install.ps1 -SelfTest -SelfTestShots): sets
-- up scenes in the real game and marks each moment with a SELFTEST SCREENSHOT
-- line for the watcher on the PC. Picks its places from the data: clusters of
-- missing items of several kinds for reveal, a missing chest seen from a few
-- dozen metres for tracking, a category with both collected and missing items
-- for the menu. Changes nothing that lasts: hidden categories are restored and
-- it ends where it started.
local U = require("cm.util")
local Data = require("qd_data")
local Progress = require("cm.progress")
local Menu = require("cm.menu")
local Move = require("cm.movement")
local Markers = require("cm.markers")
local PauseMenu = require("cm.pausemenu")
local Levels = require("cm.levels")

local SC = { REVEAL = 6, TRACK = 5 }

local function Centroid(items)
    local x, y, z = 0, 0, 0
    for _, it in ipairs(items) do x, y, z = x + it.x, y + it.y, z + it.z end
    return { X = x / #items, Y = y / #items, Z = z / #items }
end


-- Missing items that fast travel can reach (their area has a save point).
local function Reachable()
    local out = {}
    for _, it in ipairs(Data.items) do
        if not Progress.IsCollected(it) and Levels.SpotFor(it) then out[#out + 1] = it end
    end
    return out
end

local function Pos(it) return { X = it.x, Y = it.y, Z = it.z } end

-- Where to stand to look at `target` from `minD`-`maxD` units: an item you have
-- already collected (it lies where you can walk, and draws no icon at your feet),
-- not a hidden wall, on about the same height, with no missing item right there.
function SC.StandPoint(target, map, minD, maxD, missing)
    local best, bestD
    for _, o in ipairs(Data.items) do
        if o.m == map and o.c ~= "wall" and Progress.IsCollected(o) and math.abs(o.z - target.Z) < 400 then
            local d = U.Dist(Pos(o), target)
            if d >= minD and d <= maxD then
                local clear = true
                for _, m in ipairs(missing) do
                    if U.Dist(Pos(o), Pos(m)) < 800 then clear = false break end
                end
                local off = math.abs(d - (minD + maxD) / 2)
                if clear and (not bestD or off < bestD) then best, bestD = o, off end
            end
        end
    end
    return best
end

-- Places where missing items of several kinds lie close together, best first,
-- at most one per sublevel, each with a spot 15-35 m away to look from.
function SC.RevealSpots(n)
    local items, scored = Reachable(), {}
    for _, c in ipairs(items) do
        local kinds, near = {}, {}
        for _, o in ipairs(items) do
            if o.m == c.m and U.Dist(Pos(c), Pos(o)) < 2500 then
                kinds[o.c] = true
                near[#near + 1] = o
            end
        end
        local k = 0
        for _ in pairs(kinds) do k = k + 1 end
        if #near >= 3 and k >= 2 then scored[#scored + 1] = { near = near, score = k * 10 + #near, m = c.m } end
    end
    table.sort(scored, function(a, b) return a.score > b.score end)
    local out, maps = {}, {}
    for _, s in ipairs(scored) do
        if not maps[s.m] then
            local centre = Centroid(s.near)
            local stand = SC.StandPoint(centre, s.m, 1500, 3500, items)
            if stand then
                maps[s.m] = true
                out[#out + 1] = { at = stand, look = centre, near = s.near }
                if #out >= n then break end
            end
        end
    end
    return out
end

-- Missing chests, each seen from 18-40 m away.
function SC.TrackSpots(n)
    local items, out, maps = Reachable(), {}, {}
    for _, chest in ipairs(items) do
        if chest.c == "chest" and not maps[chest.m] then
            local stand = SC.StandPoint(Pos(chest), chest.m, 1800, 4000, items)
            if stand then
                out[#out + 1] = { at = stand, target = chest }
                maps[chest.m] = true
                if #out >= n then break end
            end
        end
    end
    return out
end

-- The category whose list shows both: a few missing items on top and the
-- collected ones greyed out below.
function SC.MixedCategory()
    local best, bestScore
    for i, c in ipairs(Data.categories) do
        local have, total = 0, 0
        for _, it in ipairs(Data.items) do
            if it.c == c.id then
                total = total + 1
                if Progress.IsCollected(it) then have = have + 1 end
            end
        end
        local missing = total - have
        if missing >= 2 and have >= 6 then
            local score = -math.abs(missing - 4)
            if not bestScore or score > bestScore then best, bestScore = i, score end
        end
    end
    return best
end

local function CategoryIndex(id)
    for i, c in ipairs(Data.categories) do if c.id == id then return i end end
end

-- Turns the camera to look at `pos`.
function SC.LookAt(pos)
    local pc = U.Controller()
    local cam = pc.PlayerCameraManager:GetCameraLocation()
    local dx, dy, dz = pos.X - cam.X, pos.Y - cam.Y, pos.Z - cam.Z
    local yaw = math.deg(math.atan(dy, dx))
    local pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy)))
    pitch = math.max(-35, math.min(35, pitch))
    pc:SetControlRotation({ Pitch = pitch, Yaw = yaw, Roll = 0 })
    return yaw, pitch
end

local function SelectCategory(target)
    Menu.OnKey("LEFT_ARROW")
    for _ = 1, #Data.categories do
        if Menu.cat == target then break end
        Menu.OnKey(Menu.cat < target and "DOWN_ARROW" or "UP_ARROW")
    end
    Menu.OnKey("RIGHT_ARROW")
    Menu.OnKey("HOME")
end

-- Adds the tour's steps to the self-test runner.
return function(step, Shot, ST)
    local landed = 0
    local function WaitLanded(extraPolls)
        landed = 0
        return function()
            if Move.flying then return false end
            landed = landed + 1
            return landed >= (extraPolls or 4)
        end
    end

    step("shots: start", function()
        ST.shotFrom = U.Location(U.Pawn())
        ST.hiddenBefore = {}
        for k, v in pairs(Markers.hiddenCats) do ST.hiddenBefore[k] = v end
        Markers.hiddenCats = {} -- every kind shows in reveal for the pictures
        Markers.Track(nil)
        Markers.SetReveal(false)
        Move.tipShown = true -- no first-teleport tip over the pictures
        -- pick the places now: only now is the save's progress there to read
        local ok = Progress.Refresh()
        -- log anything that turns collected while the tour runs (it shouldn't)
        ST.had = {}
        for _, it in ipairs(Data.items) do ST.had[it.id] = Progress.IsCollected(it) end
        ST.Changed = function(where)
            Progress.Refresh()
            for _, it in ipairs(Data.items) do
                if Progress.IsCollected(it) and not ST.had[it.id] then
                    ST.had[it.id] = true
                    U.Log(string.format("SELFTEST shots: %s turned collected (by %s)", it.id, where))
                end
            end
        end
        ST.revealSpots, ST.trackSpots = SC.RevealSpots(SC.REVEAL), SC.TrackSpots(SC.TRACK)
        return ok, string.format("%d reveal and %d tracking places", #ST.revealSpots, #ST.trackSpots)
    end)

    -- reveal: the icons and distances of the missing items around you
    for i = 1, SC.REVEAL do
        local s
        step("shots: reveal " .. i, function()
            s = ST.revealSpots[i]
            if not s then return "skip" end
            Markers.SetReveal(false)
            Move.TeleportTo(s.at)
            return true, string.format("%d missing in %s, seen from %s (%s)", #s.near, s.at.a, s.at.n, s.at.id),
                WaitLanded(4)
        end)
        step("shots: reveal " .. i .. " aim", function()
            if not s then return "skip" end
            SC.LookAt(s.look)
            Markers.SetReveal(true)
            return "skip", nil, 3000
        end)
        step("shots: reveal " .. i .. " picture", function()
            if not s then return "skip" end
            SC.LookAt(s.look)
            U.After(400, function() Shot("reveal_" .. i) end)
            ST.Changed("reveal " .. i)
            return "skip", nil, 3500
        end)
    end

    -- tracking: one missing chest, its icon and distance in the world
    for i = 1, SC.TRACK do
        local s
        step("shots: track " .. i, function()
            s = ST.trackSpots[i]
            if not s then return "skip" end
            Markers.SetReveal(false)
            Markers.Track(nil)
            Move.TeleportTo(s.at)
            return true, string.format("%s (%s) seen from %s (%s)", s.target.n, s.target.id, s.at.n, s.at.id),
                WaitLanded(4)
        end)
        step("shots: track " .. i .. " aim", function()
            if not s then return "skip" end
            Markers.Track(s.target)
            SC.LookAt({ X = s.target.x, Y = s.target.y, Z = s.target.z })
            return "skip", nil, 3000
        end)
        step("shots: track " .. i .. " picture", function()
            if not s then return "skip" end
            SC.LookAt(Pos(s.target))
            U.After(400, function() Shot("tracking_" .. i) end)
            ST.Changed("tracking " .. i)
            return "skip", nil, 3500
        end)
    end

    step("shots: menu", function()
        Markers.Track(nil)
        Markers.SetReveal(false)
        -- a few kinds hidden from reveal, as players do: greyed out in the list
        for _, id in ipairs({ "wall", "weapon", "lizard", "upgrade" }) do Markers.hiddenCats[id] = true end
        Menu.showCollected = true
        Menu.Open(false)
        local mixed = SC.MixedCategory()
        ST.mixedCat = mixed
        SelectCategory(mixed or 1)
        return Menu.IsOpen(), "category " .. tostring(mixed and Data.categories[mixed].name), 1500
    end)
    step("shots: menu picture", function()
        Shot("menu_mixed")
        return "skip", nil, 3500
    end)
    step("shots: menu skulls", function()
        SelectCategory(CategoryIndex("skull") or 1)
        return "skip", nil, 1500
    end)
    step("shots: menu skulls picture", function()
        Shot("menu_skulls")
        return "skip", nil, 3500
    end)
    step("shots: help", function()
        Menu.ShowHelp(true)
        return "skip", nil, 1200
    end)
    step("shots: help picture", function()
        Shot("help")
        return "skip", nil, 3500
    end)
    step("shots: menu closes", function()
        Menu.OnKey("ESCAPE")
        Menu.Close()
        return not Menu.IsOpen(), "closed", 1500
    end)

    step("shots: pause menu", function()
        local p = U.Pawn()
        local ok, err = pcall(function() p:OpenPauseMenu() end)
        if not ok then
            ok, err = pcall(function() p:InpActEvt_Pause_K2Node_InputActionEvent_3({ KeyName = FName("Escape") }) end)
        end
        return ok, ok and "opened" or tostring(err), 1500
    end)
    step("shots: pause menu focus", function()
        PauseMenu.Poll()
        local btn = PauseMenu.Button()
        if btn then
            pcall(function() btn:SetKeyboardFocus() end)
            pcall(function() btn:SetFocus() end)
        end
        return "skip", nil, 1000
    end)
    step("shots: pause menu picture", function()
        Shot("pausemenu")
        return "skip", nil, 3500
    end)
    step("shots: pause menu closes", function()
        local pm = PauseMenu.Menu() or FindFirstOf("PauseMenu_C")
        pcall(function()
            pm:BndEvt__PauseMenu_ContinueButton_K2Node_ComponentBoundEvent_9_CommonButtonBaseClicked__DelegateSignature(pm.ContinueButton)
        end)
        if U.IsPaused() then
            pcall(function() pm:RemoveFromParent() end)
            pcall(function() U.Statics():SetGamePaused(U.Pawn(), false) end)
            pcall(function() U.WBL():SetInputMode_GameOnly(U.Controller()) end)
        end
        return not U.IsPaused(), "game resumed", 1000
    end)

    step("shots: back to the start", function()
        Markers.hiddenCats = ST.hiddenBefore or {}
        Markers.Track(nil)
        Markers.SetReveal(false)
        Move.backStack = { ST.shotFrom }
        Move.Back()
        return "skip", nil, function() return not Move.flying end
    end)
    step("shots: done", function()
        ST.Changed("the end of the tour")
        local d = U.Dist(U.Location(U.Pawn()), ST.shotFrom)
        return d < 300, string.format("%.0f units from the start", d)
    end)
end
