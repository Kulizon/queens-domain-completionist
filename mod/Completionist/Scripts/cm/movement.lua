-- Teleport to collectibles, and free-fly (noclip) like GMod's.
--
-- Both freeze the game's own movement (MOVE_None: no gravity, no momentum,
-- no input from the game) and move the player directly:
--   * free-fly: every frame, along where you look - WASD, Space up, Left Alt
--     down (Ctrl is the game's dash), Shift fast; stops the moment you let go.
--     No collision, so you can pass through walls.
--   * teleport: first have the game load the destination's surroundings the
--     way its fast travel to the nearest save point would (levels.lua), then
--     hover in place (collision on, so the game's level-loading volumes see
--     you) until the item's area is loaded and there is floor below, then
--     drop. If the area still isn't there, we ask the engine for just the
--     item's level. Hidden walls: you arrive in front of the side that opens.
-- While you hover or fly, and a few seconds after you land, you take no
-- damage: the game's own switches (bCanBeDamaged, as in its cutscenes, and
-- the short invincibility after falling into a pit), restored afterwards.
local U = require("cm.util")
local Config = require("config")
local Levels = require("cm.levels")

local M = {
    flying = false,   -- free-fly or hover active
    noclip = false,   -- free-fly (we move the player)
    backStack = {},   -- positions before each teleport
    status = nil,     -- short message for the UI
    tipShown = false, -- the first-teleport tip, once per session
    Flash = function() end, -- on-screen message (main.lua: Markers.Flash)
}

local MOVE_NONE, MOVE_FALLING = 0, 3
local landTimer = nil

-- Damage protection: the pawn, its own values before, and until when.
local guard = { pawn = nil, before = nil, untilT = 0 }

local function SetProtection(p, on, before)
    pcall(function() p.bCanBeDamaged = (not on) and before.canBeDamaged or false end)
    pcall(function() p.HasPitInvincibility = on or before.pit end)
end

-- Keeps the player safe while flying and for Config.ProtectSeconds after;
-- called every frame.
local function Guard()
    if (Config.ProtectSeconds or 0) <= 0 then return end
    local now = os.time()
    if M.flying then
        local p = U.Pawn()
        if p and p ~= guard.pawn then
            if guard.pawn and U.Valid(guard.pawn) then SetProtection(guard.pawn, false, guard.before) end
            local okA, a = pcall(function() return p.bCanBeDamaged end)
            local okB, b = pcall(function() return p.HasPitInvincibility end)
            guard.pawn = p
            guard.before = { canBeDamaged = not okA or a ~= false, pit = okB and b == true }
            U.Log("protected from damage")
        end
        guard.untilT = now + Config.ProtectSeconds
    end
    if not guard.pawn then return end
    if not U.Valid(guard.pawn) then
        guard.pawn = nil
        return
    end
    if now >= guard.untilT and not M.flying then
        SetProtection(guard.pawn, false, guard.before)
        guard.pawn = nil
        U.Log("damage protection off")
        return
    end
    -- again every frame: the game may switch them back (end of a cutscene, pit timer)
    SetProtection(guard.pawn, true, guard.before)
end
M.Protected = function() return guard.pawn ~= nil end

local function MoveComp(p)
    local ok, mc = pcall(function() return p.CharacterMovement end)
    if ok and U.Valid(mc) then return mc end
    return nil
end

local function KeyDown(pc, name)
    local ok, v = pcall(function() return pc:IsInputKeyDown({ KeyName = FName(name) }) end)
    return ok and v
end

local function Freeze(mc)
    pcall(function() mc:StopMovementImmediately() end)
    pcall(function() if mc.MovementMode ~= MOVE_NONE then mc:SetMovementMode(MOVE_NONE, 0) end end)
end

function M.SetFly(on, noclip)
    local p = U.Pawn()
    if not p then return false end
    local mc = MoveComp(p)
    if not mc then
        U.Log("free-fly: the player has no CharacterMovement component")
        return false
    end
    if on then
        Freeze(mc)
        U.Try("collision", function() p:SetActorEnableCollision(not noclip) end)
        M.flying, M.noclip = true, noclip and true or false
    else
        U.Try("collision", function() p:SetActorEnableCollision(true) end)
        pcall(function() mc:StopMovementImmediately() end)
        U.Try("set falling", function() mc:SetMovementMode(MOVE_FALLING, 0) end)
        M.flying, M.noclip = false, false
    end
    U.Log(on and (noclip and "free-fly ON" or "hovering") or "free-fly OFF")
    return true
end

function M.ToggleFreeFly()
    if M.flying and M.noclip then
        M.SetFly(false)
        M.status = "Free-fly off"
    else
        M.CancelLanding()
        M.SetFly(true, true)
        M.status = "Free-fly on"
    end
end

M.Hint = "Free-fly: WASD, Space up, Alt down, Shift fast, F2 lands"

local function Vec(pitch, yaw)
    local cp, sp = math.cos(math.rad(pitch)), math.sin(math.rad(pitch))
    local cy, sy = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
    return { X = cp * cy, Y = cp * sy, Z = sp }, { X = -sy, Y = cy, Z = 0 }
end

-- Every frame: keep the game's movement frozen; in free-fly move the player.
function M.Tick()
    Guard()
    if not M.flying then return end
    local p, pc = U.Pawn(), U.Controller()
    if not p or not pc then return end
    local mc = MoveComp(p)
    if not mc then return end
    Freeze(mc)
    if not M.noclip or U.IsPaused() then return end

    local f, r, u = 0, 0, 0
    if KeyDown(pc, "W") then f = f + 1 end
    if KeyDown(pc, "S") then f = f - 1 end
    if KeyDown(pc, "D") then r = r + 1 end
    if KeyDown(pc, "A") then r = r - 1 end
    if KeyDown(pc, "SpaceBar") then u = u + 1 end
    if KeyDown(pc, "LeftAlt") then u = u - 1 end
    if f == 0 and r == 0 and u == 0 then return end

    local rot = pc:GetControlRotation()
    local pitch = rot.Pitch > 180 and rot.Pitch - 360 or rot.Pitch
    local fwd, right = Vec(pitch, rot.Yaw)
    local d = {
        X = fwd.X * f + right.X * r,
        Y = fwd.Y * f + right.Y * r,
        Z = fwd.Z * f + u,
    }
    local len = math.sqrt(d.X * d.X + d.Y * d.Y + d.Z * d.Z)
    if len < 1e-6 then return end
    local okDt, dt = pcall(function() return U.Statics():GetWorldDeltaSeconds(p) end)
    dt = (okDt and dt and dt > 0) and math.min(dt, 0.1) or (1 / 60)
    local speed = Config.FlySpeed
    if KeyDown(pc, "LeftShift") then speed = speed * Config.FlyFastMultiplier end
    local step = speed * dt / len
    local loc = U.Location(p)
    pcall(function()
        p:K2_SetActorLocation({ X = loc.X + d.X * step, Y = loc.Y + d.Y * step, Z = loc.Z + d.Z * step }, false, {}, true)
    end)
end

local function GroundBelow(p, depth)
    local loc = U.Location(p)
    if not loc then return false end
    local hit = {}
    local ok, wasHit = pcall(function()
        return U.KSL():LineTraceSingle(p, loc, { X = loc.X, Y = loc.Y, Z = loc.Z - depth }, 0, false, { p }, 0, hit, true,
            { R = 0, G = 0, B = 0, A = 0 }, { R = 0, G = 0, B = 0, A = 0 }, 0.0)
    end)
    return ok and wasHit
end

function M.CancelLanding()
    if landTimer and CancelDelayedAction then pcall(CancelDelayedAction, landTimer) end
    landTimer = nil
end

-- After a teleport: hover until the item's area is loaded and there is floor below, then drop.
-- `gameLoads`: the game's level manager is loading the surroundings, so give it time.
local function LandWhenReady(map, gameLoads)
    M.CancelLanding()
    local started = os.time()
    local forced = false
    local wait = gameLoads and Config.GameLoadWaitSeconds or Config.ForceLoadAfterSeconds
    local function check()
        local p = U.Pawn()
        if not p or not M.flying or M.noclip then return end
        local waited = os.time() - started
        -- while the game is still streaming the new areas in, wait (but not forever)
        local settled = not gameLoads or waited >= wait or not Levels.Busy()
        local areaReady = ((not map) or Levels.IsLoaded(map)) and settled
        if map and not Levels.IsLoaded(map) and not forced and waited >= wait then
            forced = true
            Levels.ForceLoad(map)
            M.status = "Loading the area..."
        end
        if areaReady and GroundBelow(p, 5000) then
            M.SetFly(false)
            M.status = "Arrived"
            return
        end
        if waited > Config.LandTimeoutSeconds then
            M.status = areaReady and "No floor below - F2 to free-fly"
                or "This area didn't load - F2 to free-fly, or walk in from nearby"
            U.Log("teleport: " .. M.status .. " (" .. tostring(map) .. ")")
            return
        end
        landTimer = U.After(300, check)
    end
    landTimer = U.After(400, check)
end

local function Face(pc, from, to)
    local yaw = math.deg(math.atan(to.Y - from.Y, to.X - from.X))
    local d = math.sqrt((to.X - from.X) ^ 2 + (to.Y - from.Y) ^ 2)
    local pitch = math.deg(math.atan(to.Z - from.Z, math.max(d, 1)))
    pcall(function() pc:SetControlRotation({ Pitch = pitch, Yaw = yaw, Roll = 0 }) end)
end

local function MoveTo(dest)
    local p = U.Pawn()
    if not p then return false end
    local rot = U.Try("rotation", function() return p:K2_GetActorRotation() end) or { Pitch = 0, Yaw = 0, Roll = 0 }
    local ok = U.Try("K2_TeleportTo", function() return p:K2_TeleportTo(dest, rot) end)
    if not ok then
        U.Try("K2_SetActorLocation", function() p:K2_SetActorLocation(dest, false, {}, true) end)
    end
    return true
end

-- Where a teleport puts you: above the item; for a hidden wall, in front of
-- the side that opens (the wall's forward side - the secret room is behind it).
function M.Destination(item)
    local x, y = item.x, item.y
    if item.c == "wall" and item.r then
        local yaw = math.rad(item.r)
        x = x + math.cos(yaw) * Config.WallFrontDistance
        y = y + math.sin(yaw) * Config.WallFrontDistance
    end
    return { X = x, Y = y, Z = item.z + Config.TeleportHeight }
end

-- Lets the game load the surroundings of `to` (a save point), unless we only
-- hop within an area that is already there (`loaded`: the item's level was
-- shown before the move).
local function LoadAreas(spot, from, to, loaded)
    if not Config.GameLoadsAreas or not spot then return false end
    local near = from and U.Dist(from, to) < Config.SameAreaMeters * 100
    if near and loaded then return false end
    return Levels.LoadSpot(spot)
end

local function Tip()
    if M.tipShown or not Config.FirstTeleportTip then return end
    M.tipShown = true
    M.Flash(string.format("Landed in a closed room or behind a wall? %s: free-fly through walls, %s again to land",
        Config.FlyKey, Config.FlyKey), 10)
end

function M.TeleportTo(item)
    local p = U.Pawn()
    local pc = U.Controller()
    if not p then
        M.status = "No player"
        return false
    end
    local here = U.Location(p)
    if here then
        table.insert(M.backStack, here)
        if #M.backStack > 20 then table.remove(M.backStack, 1) end
    end
    M.CancelLanding()
    M.SetFly(true, false) -- hover
    local dest = M.Destination(item)
    -- like the game's fast travel: move first, then hand the area's list to the level manager
    local loaded = item.m and Levels.IsLoaded(item.m)
    MoveTo(dest)
    local gameLoads = LoadAreas(Levels.SpotFor(item), here, dest, loaded)
    if pc then Face(pc, dest, { X = item.x, Y = item.y, Z = item.z }) end
    U.Log(string.format("teleported to %s (%s, %s) at %.0f %.0f %.0f", item.n, item.a, tostring(item.m), dest.X, dest.Y, dest.Z))
    M.status = "Teleported to " .. item.n
    Tip()
    if Config.AutoLand then LandWhenReady(item.m, gameLoads) end
    return true
end

function M.Back()
    local pos = table.remove(M.backStack)
    if not pos then
        M.status = "Nothing to go back to"
        return false
    end
    M.CancelLanding()
    M.SetFly(true, false)
    local p = U.Pawn()
    local dest = { X = pos.X, Y = pos.Y, Z = pos.Z + 30 }
    local from = p and U.Location(p)
    MoveTo(dest)
    local gameLoads = LoadAreas(Levels.SpotNear(pos), from, dest, true)
    M.status = "Back where you were"
    if Config.AutoLand then LandWhenReady(nil, gameLoads) end
    return true
end

return M
