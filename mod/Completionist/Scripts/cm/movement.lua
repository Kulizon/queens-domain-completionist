-- Teleport to collectibles, and free-fly (noclip) like GMod's.
--
-- Both freeze the game's own movement (MOVE_None: no gravity, no momentum,
-- no input from the game) and move the player directly:
--   * free-fly: every frame, along where you look - WASD, Space up, Left Alt
--     down (Ctrl is the game's dash), Shift fast; stops the moment you let go.
--     No collision, so you can pass through walls.
--   * teleport: hover in place (collision on, so the game's level-loading
--     volumes see you) until the item's area is loaded and there is floor
--     below, then drop. If the game doesn't load the area by itself, we ask
--     the engine to.
local U = require("cm.util")
local Config = require("config")
local Levels = require("cm.levels")

local M = {
    flying = false,   -- free-fly or hover active
    noclip = false,   -- free-fly (we move the player)
    backStack = {},   -- positions before each teleport
    status = nil,     -- short message for the UI
}

local MOVE_NONE, MOVE_FALLING = 0, 3
local landTimer = nil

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
local function LandWhenReady(map)
    M.CancelLanding()
    local started = os.time()
    local forced = false
    local function check()
        local p = U.Pawn()
        if not p or not M.flying or M.noclip then return end
        local waited = os.time() - started
        local areaReady = (not map) or Levels.IsLoaded(map)
        if not areaReady and not forced and waited >= Config.ForceLoadAfterSeconds then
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
    local dest = { X = item.x, Y = item.y, Z = item.z + Config.TeleportHeight }
    MoveTo(dest)
    if pc then Face(pc, dest, { X = item.x, Y = item.y, Z = item.z }) end
    U.Log(string.format("teleported to %s (%s, %s) at %.0f %.0f %.0f", item.n, item.a, tostring(item.m), dest.X, dest.Y, dest.Z))
    M.status = "Teleported to " .. item.n
    if Config.AutoLand then LandWhenReady(item.m) end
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
    MoveTo({ X = pos.X, Y = pos.Y, Z = pos.Z + 30 })
    M.status = "Back where you were"
    if Config.AutoLand then LandWhenReady(nil) end
    return true
end

return M
