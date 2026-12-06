-- Shared helpers: logging, object lookup, game-thread scheduling.
local U = {}

local TAG = "[Completionist] "
local logged = {}

function U.Log(msg)
    print(TAG .. tostring(msg) .. "\n")
end

-- Each distinct message only once (for things that would repeat every tick).
function U.LogOnce(msg)
    msg = tostring(msg)
    if not logged[msg] then
        logged[msg] = true
        U.Log(msg)
    end
end

function U.Valid(o)
    if o == nil then return false end
    local ok, v = pcall(function() return o:IsValid() end)
    return ok and v
end

-- pcall with a logged (once) error; returns the function's results or nil.
function U.Try(what, fn, ...)
    local res = table.pack(pcall(fn, ...))
    if not res[1] then
        U.LogOnce(what .. " failed: " .. tostring(res[2]))
        return nil
    end
    return table.unpack(res, 2, res.n)
end

function U.Name(o)
    local ok, n = pcall(function() return o:GetFName():ToString() end)
    return ok and n or "?"
end

function U.FullName(o)
    local ok, n = pcall(function() return o:GetFullName() end)
    return ok and n or "?"
end

local cdo = {}
-- Default object of a native class, e.g. U.CDO("/Script/Engine.Default__GameplayStatics").
function U.CDO(path)
    local o = cdo[path]
    if U.Valid(o) then return o end
    o = StaticFindObject(path)
    if U.Valid(o) then
        cdo[path] = o
        return o
    end
    return nil
end

function U.Statics() return U.CDO("/Script/Engine.Default__GameplayStatics") end
function U.KSL() return U.CDO("/Script/Engine.Default__KismetSystemLibrary") end
function U.KML() return U.CDO("/Script/Engine.Default__KismetMathLibrary") end
function U.WBL() return U.CDO("/Script/UMG.Default__WidgetBlueprintLibrary") end
function U.WLL() return U.CDO("/Script/UMG.Default__WidgetLayoutLibrary") end
function U.KRL() return U.CDO("/Script/Engine.Default__KismetRenderingLibrary") end
function U.KMatL() return U.CDO("/Script/Engine.Default__KismetMaterialLibrary") end

-- Finds an asset that is loaded, loading it if needed.
function U.Asset(path)
    local o = StaticFindObject(path)
    if U.Valid(o) then return o end
    if LoadAsset then
        pcall(LoadAsset, path)
        o = StaticFindObject(path)
        if U.Valid(o) then return o end
    end
    return nil
end

local pawn, controller, gameInstance = nil, nil, nil

function U.Pawn()
    if U.Valid(pawn) then return pawn end
    pawn = nil
    local p = FindFirstOf("FS_PlayerChar_C")
    if U.Valid(p) then pawn = p end
    return pawn
end

function U.Controller()
    if U.Valid(controller) then return controller end
    controller = nil
    local p = U.Pawn()
    if p then
        local ok, c = pcall(function() return p:GetController() end)
        if ok and U.Valid(c) then controller = c end
    end
    if not controller then
        local c = FindFirstOf("PlayerController")
        if U.Valid(c) then controller = c end
    end
    return controller
end

function U.GameInstance()
    if U.Valid(gameInstance) then return gameInstance end
    gameInstance = nil
    local gi = FindFirstOf("FS_GameInstance_C")
    if not U.Valid(gi) then gi = FindFirstOf("GameInstance") end
    if U.Valid(gi) then gameInstance = gi end
    return gameInstance
end

function U.Location(actor)
    local ok, l = pcall(function() return actor:K2_GetActorLocation() end)
    if ok and l then return { X = l.X, Y = l.Y, Z = l.Z } end
    return nil
end

function U.Dist(a, b)
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Runs fn on the game thread (UE4SS keybinds and timers fire on other threads).
function U.Game(fn)
    ExecuteInGameThread(function()
        local ok, err = pcall(fn)
        if not ok then U.Log("error: " .. tostring(err)) end
    end)
end

-- Repeats fn on the game thread every `ms` milliseconds.
function U.Every(ms, fn)
    local function run()
        local ok, err = pcall(fn)
        if not ok then U.LogOnce("timer error: " .. tostring(err)) end
    end
    if LoopInGameThreadWithDelay then
        return LoopInGameThreadWithDelay(ms, run)
    end
    LoopAsync(ms, function()
        ExecuteInGameThread(run)
        return false
    end)
end

-- Runs fn on the game thread every frame (falls back to ~60 Hz).
function U.EveryFrame(fn)
    local function run()
        local ok, err = pcall(fn)
        if not ok then U.LogOnce("frame error: " .. tostring(err)) end
    end
    if LoopInGameThreadAfterFrames and EngineTickAvailable ~= false then
        local ok, handle = pcall(LoopInGameThreadAfterFrames, 1, run)
        if ok then return handle end
    end
    return U.Every(16, run)
end

function U.After(ms, fn)
    local function run()
        local ok, err = pcall(fn)
        if not ok then U.Log("delayed error: " .. tostring(err)) end
    end
    if ExecuteInGameThreadWithDelay then
        return ExecuteInGameThreadWithDelay(ms, run)
    end
    ExecuteWithDelay(ms, function() ExecuteInGameThread(run) end)
end

function U.IsPaused()
    local p = U.Pawn()
    if not p then return false end
    local ok, v = pcall(function() return U.Statics():IsGamePaused(p) end)
    return ok and v
end

-- Formats Unreal units as metres.
function U.Meters(uu)
    local m = uu / 100
    if m >= 100 then return string.format("%d m", math.floor(m + 0.5)) end
    return string.format("%.1f m", m)
end

return U
