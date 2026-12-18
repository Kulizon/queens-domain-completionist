-- A small stand-in for the UE4SS v4 Lua API and the bits of Queen's Domain
-- the mod touches, so the mod's modules can run outside the game.
--
-- It models behaviour, not memory: objects are Lua tables, properties are
-- fields, UFunctions are Lua functions on fake classes. Calls the mod makes
-- are recorded in M.calls so tests can assert on them.
local M = {}

local ObjMT = {}
local Obj = {}

---------------------------------------------------------------------------
-- state
---------------------------------------------------------------------------

function M.reset()
    if CM_STATE_DIR then os.remove(CM_STATE_DIR .. "/hidden_categories.txt") end
    M.logs, M.calls = {}, {}
    M.keybinds, M.hooks = {}, {}
    M.timers, M.frameFns = {}, {}
    M.nowMs, M.nextHandle = 0, 1
    M.registry, M.objects = {}, {}
    M.paused, M.inputMode = false, "game"
    M.viewW, M.viewH, M.dpi = 1920, 1080, 1.0
    M.traceHit = false
    M.forceLoadWorks, M.teleportFails, M.deltaSeconds, M.namedSlotApiFails, M.focused = nil, nil, nil, nil, nil
    M.levelManagerLoads, M.levelManagerBusy = nil, nil
    M.keysDown = {}
    M.viewport = {}
    M.unhookable = {}
    M.created = 0
    M.classes = {}
    M.defineClasses()
end

local function record(name, args)
    table.insert(M.calls, { name = name, args = args })
end
M.record = record

function M.count(name)
    local n = 0
    for _, c in ipairs(M.calls) do if c.name == name then n = n + 1 end end
    return n
end

function M.last(name)
    for i = #M.calls, 1, -1 do
        if M.calls[i].name == name then return M.calls[i].args end
    end
    return nil
end

function M.all(name)
    local out = {}
    for _, c in ipairs(M.calls) do if c.name == name then table.insert(out, c.args) end end
    return out
end

---------------------------------------------------------------------------
-- FName / FText
---------------------------------------------------------------------------

local FNameMT = {
    __index = { ToString = function(s) return s.__s end },
    __tostring = function(s) return s.__s end,
    __eq = function(a, b) return a.__s == b.__s end,
}
function FName(s) return setmetatable({ __s = tostring(s) }, FNameMT) end

local FTextMT = { __index = { ToString = function(s) return s.__text end }, __tostring = function(s) return s.__text end }
function FText(s) return setmetatable({ __text = tostring(s) }, FTextMT) end

---------------------------------------------------------------------------
-- objects and classes
---------------------------------------------------------------------------

ObjMT.__index = function(t, k)
    local cls = rawget(t, "__class")
    while cls do
        local m = cls.__methods[k]
        if m ~= nil then return m end
        cls = cls.__parent
    end
    return Obj[k]
end
ObjMT.__eq = function(a, b) return rawequal(a, b) end

function Obj.IsValid(self) return not rawget(self, "__destroyed") end
function Obj.GetFName(self) return FName(rawget(self, "__name")) end
function Obj.GetFullName(self)
    local cls = rawget(self, "__class")
    return (cls and cls.__name or "Class") .. " " .. (rawget(self, "__path") or rawget(self, "__name"))
end
function Obj.GetClass(self) return rawget(self, "__class") end
function Obj.GetOuter(self) return rawget(self, "__outer") end
function Obj.IsA(self, cls)
    local c = rawget(self, "__class")
    while c do
        if c == cls then return true end
        c = c.__parent
    end
    return false
end
function Obj.get(self) return self end
function Obj.type(self) return "UObject" end

M.invalid = setmetatable({ __destroyed = true, __name = "None" }, ObjMT)

local function shortName(path)
    return path:match("%.([^.:]+)$") or path:match("([^/]+)$") or path
end

-- Defines (or returns) a class. methods: name -> function(self, ...)
function M.class(path, parent, methods, init)
    local cls = M.classes[path]
    if cls then return cls end
    cls = setmetatable({ __name = shortName(path), __path = path, __parent = parent, __methods = methods or {}, __init = init }, ObjMT)
    M.classes[path] = cls
    M.registry[path] = cls
    return cls
end

local function runInit(cls, obj)
    local chain = {}
    local c = cls
    while c do
        table.insert(chain, 1, c)
        c = c.__parent
    end
    for _, k in ipairs(chain) do
        if k.__init then k.__init(obj) end
    end
end

function M.new(cls, name, props, path)
    M.created = M.created + 1
    local o = setmetatable({ __class = cls, __name = name or (cls.__name .. "_" .. M.created) }, ObjMT)
    o.__path = path or ("/Mock/" .. o.__name)
    runInit(cls, o)
    for k, v in pairs(props or {}) do o[k] = v end
    table.insert(M.objects, o)
    return o
end

-- Registers an object under a path so StaticFindObject finds it.
function M.asset(path, cls, props)
    local o = M.new(cls or M.classes["/Script/CoreUObject.Object"], shortName(path), props, path)
    M.registry[path] = o
    return o
end

local function classChainHas(cls, short)
    while cls do
        if cls.__name == short then return true end
        cls = cls.__parent
    end
    return false
end

function FindFirstOf(short)
    for _, o in ipairs(M.objects) do
        if not rawget(o, "__destroyed") and classChainHas(rawget(o, "__class"), short) then return o end
    end
    return M.invalid
end

function FindAllOf(short)
    local out = {}
    for _, o in ipairs(M.objects) do
        if not rawget(o, "__destroyed") and classChainHas(rawget(o, "__class"), short) then table.insert(out, o) end
    end
    return #out > 0 and out or nil
end

function StaticFindObject(path)
    local o = M.registry[path]
    if o ~= nil then return o end
    if M.autoAssets and path:match("^/Game/") then
        o = M.asset(path, M.classes["/Script/Engine.Texture2D"])
        return o
    end
    return M.invalid
end

function LoadAsset(path) record("LoadAsset", { path }) end

function StaticConstructObject(cls, outer, name, flags, iflags, copyTransients, assumeArchetype, template)
    local o = M.new(cls, name and name:ToString() or nil)
    o.__outer = outer
    if template then
        for k, v in pairs(template) do
            if type(k) == "string" and not k:match("^__") then
                o[k] = type(v) == "table" and getmetatable(v) == nil and M.copy(v) or v
            end
        end
    end
    record("StaticConstructObject", { cls = cls, outer = outer, name = o.__name, template = template })
    return o
end

function M.copy(t)
    local r = {}
    for k, v in pairs(t) do r[k] = (type(v) == "table" and getmetatable(v) == nil) and M.copy(v) or v end
    return r
end

-- TMap with ForEach handing out parameter wrappers like UE4SS does.
function M.TMap(entries)
    local map = { __entries = entries }
    return setmetatable(map, { __index = {
        ForEach = function(self, fn)
            for _, e in ipairs(self.__entries) do
                fn({ get = function() return e.k end }, { get = function() return e.v end })
            end
        end,
    } })
end

-- TArray of structs with ForEach(index, param) like UE4SS.
function M.TArray(entries)
    return setmetatable({ __entries = entries }, { __index = {
        ForEach = function(self, fn)
            for i, e in ipairs(self.__entries) do fn(i, { get = function() return e.k end }) end
        end,
        GetArrayNum = function(self) return #self.__entries end,
    } })
end

-- "AAAAAAAABBBBBBBBCCCCCCCCDDDDDDDD" -> FGuid-like struct with signed int32 fields.
function M.guid(hex)
    local function part(i)
        local v = tonumber(hex:sub(i, i + 7), 16)
        if v >= 0x80000000 then v = v - 0x100000000 end
        return v
    end
    return { A = part(1), B = part(9), C = part(17), D = part(25) }
end

---------------------------------------------------------------------------
-- UE4SS globals: keys, hooks, threads, timers
---------------------------------------------------------------------------

local keyNames = {}
for i = 1, 24 do keyNames["F" .. i] = true end
for c in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch(".") do keyNames[c] = true end
for _, d in ipairs({ "ZERO", "ONE", "TWO", "THREE", "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE" }) do keyNames[d] = true end
for _, k in ipairs({ "UP_ARROW", "DOWN_ARROW", "LEFT_ARROW", "RIGHT_ARROW", "RETURN", "ESCAPE", "BACKSPACE",
    "PAGE_UP", "PAGE_DOWN", "HOME", "END", "INS", "DEL", "SPACE", "TAB", "LEFT_MOUSE_BUTTON", "RIGHT_MOUSE_BUTTON" }) do
    keyNames[k] = true
end
Key = setmetatable({}, { __index = function(_, k) return keyNames[k] and k or nil end })
ModifierKey = { CONTROL = "CONTROL", SHIFT = "SHIFT", ALT = "ALT" }

function RegisterKeyBind(key, a, b)
    local fn = b or a
    M.keybinds[key] = M.keybinds[key] or {}
    table.insert(M.keybinds[key], fn)
end

function M.press(key)
    local fns = M.keybinds[key]
    if not fns then error("no keybind for " .. tostring(key), 2) end
    for _, fn in ipairs(fns) do fn() end
end

function RegisterHook(path, pre, post)
    if M.unhookable[path] then error("Tried to register a hook for a UFunction that doesn't exist: " .. path) end
    M.hooks[path] = M.hooks[path] or {}
    table.insert(M.hooks[path], pre)
    return #M.hooks[path], 0
end

-- Calls the hooks of a function as UE4SS would: self wrapped in a param.
function M.callHook(path, self, ...)
    for _, fn in ipairs(M.hooks[path] or {}) do fn({ get = function() return self end }, ...) end
end

function NotifyOnNewObject() end

function ExecuteInGameThread(fn) fn() end

local function addTimer(ms, fn, loop)
    local h = M.nextHandle
    M.nextHandle = h + 1
    M.timers[h] = { due = M.nowMs + ms, ms = ms, fn = fn, loop = loop }
    return h
end

function ExecuteInGameThreadWithDelay(ms, fn) return addTimer(ms, fn, false) end
function LoopInGameThreadWithDelay(ms, fn) return addTimer(ms, fn, true) end
function LoopInGameThreadAfterFrames(n, fn)
    table.insert(M.frameFns, fn)
    return #M.frameFns
end
function CancelDelayedAction(h) M.timers[h] = nil end
EngineTickAvailable = true

-- Advances the clock, running due timers in order.
function M.advance(ms)
    local target = M.nowMs + ms
    while true do
        local nextH, nextT = nil, nil
        for h, t in pairs(M.timers) do
            if t.due <= target and (not nextT or t.due < nextT.due or (t.due == nextT.due and h < nextH)) then
                nextH, nextT = h, t
            end
        end
        if not nextH then break end
        M.nowMs = math.max(M.nowMs, nextT.due)
        if nextT.loop then nextT.due = nextT.due + nextT.ms else M.timers[nextH] = nil end
        nextT.fn()
    end
    M.nowMs = target
end

function M.frame(n)
    for _ = 1, n or 1 do
        for _, fn in ipairs(M.frameFns) do fn() end
    end
end

local realTime = os.time
os.time = function(t)
    if t then return realTime(t) end
    return 1700000000 + math.floor(M.nowMs / 1000)
end

print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    table.insert(M.logs, (table.concat(parts, " "):gsub("\n$", "")))
end

function M.logged(pattern)
    for _, l in ipairs(M.logs) do if l:find(pattern) then return l end end
    return nil
end

---------------------------------------------------------------------------
-- classes the mod uses
---------------------------------------------------------------------------

local function vec(v) return { X = v.X, Y = v.Y, Z = v.Z } end

-- FSlateBrush-like struct
local function brush()
    return { ResourceObject = nil, DrawAs = 3, Tiling = 0, ImageSize = { X = 32, Y = 32 },
        Margin = { Left = 0, Top = 0, Right = 0, Bottom = 0 }, TintColor = { SpecifiedColor = { R = 1, G = 1, B = 1, A = 1 } } }
end
M.brush = brush

function M.defineClasses()
    local C = M.class
    local Object = C("/Script/CoreUObject.Object")
    C("/Script/Engine.Texture2D", Object)
    C("/Script/Engine.MaterialInterface", Object)
    C("/Script/Engine.MaterialInstanceConstant", M.classes["/Script/Engine.MaterialInterface"])
    C("/Script/Engine.Font", Object)
    C("/Script/Engine.MaterialParameterCollection", Object)
    C("/Script/Engine.TextureRenderTarget2D", Object)

    -- UMG
    local Widget = C("/Script/UMG.Widget", Object, {
        SetVisibility = function(s, v) s.Visibility = v end,
        GetVisibility = function(s) return s.Visibility or 0 end,
        IsVisible = function(s) return (s.Visibility or 0) ~= 1 and (s.Visibility or 0) ~= 2 end,
        GetParent = function(s) return s.__panel or M.invalid end,
        RemoveFromParent = function(s)
            if s.__panel then s.__panel:RemoveChildAt(s.__panel:GetChildIndex(s)) end
            M.viewport[s] = nil
            s.__inViewport = false
        end,
        SetKeyboardFocus = function(s) M.focused = s end,
        SetFocus = function(s) M.focused = s end,
        HasKeyboardFocus = function(s) return M.focused == s end,
        HasAnyUserFocus = function(s) return M.focused == s end,
        IsHovered = function(s) return s.__hovered == true end,
        SetRenderOpacity = function(s, a) s.RenderOpacity = a end,
        ForceLayoutPrepass = function() end,
        GetDesiredSize = function(s)
            if s.Text and s.Font then return { X = #s.Text * s.Font.Size * 0.72, Y = s.Font.Size * 1.3 } end
            return { X = 0, Y = 0 }
        end,
    }, function(o) o.Visibility = 0; o.RenderOpacity = 1; o.Clipping = 0 end)
    local PanelSlot = C("/Script/UMG.PanelSlot", Object)
    C("/Script/UMG.CanvasPanelSlot", PanelSlot, {
        SetAutoSize = function(s, v) s.AutoSize = v end,
        SetSize = function(s, v) s.Size = vec({ X = v.X, Y = v.Y, Z = 0 }) end,
        SetAlignment = function(s, v) s.Alignment = { X = v.X, Y = v.Y } end,
        SetPosition = function(s, v) s.Position = { X = v.X, Y = v.Y } end,
        SetZOrder = function(s, v) s.ZOrder = v end,
    })
    C("/Script/UMG.VerticalBoxSlot", PanelSlot, {
        SetPadding = function(s, m) s.Padding = { Left = m.Left, Top = m.Top, Right = m.Right, Bottom = m.Bottom } end,
        SetHorizontalAlignment = function(s, v) s.HorizontalAlignment = v end,
        SetVerticalAlignment = function(s, v) s.VerticalAlignment = v end,
        SetSize = function(s, v) s.Size = { SizeRule = v.SizeRule, Value = v.Value } end,
    }, function(o)
        o.Padding = { Left = 0, Top = 0, Right = 0, Bottom = 0 }
        o.HorizontalAlignment, o.VerticalAlignment = 0, 0
        o.Size = { SizeRule = 0, Value = 1 }
    end)
    local Panel = C("/Script/UMG.PanelWidget", Widget, {
        AddChild = function(s, w)
            local slot = M.new(M.classes[s.__slotClass or "/Script/UMG.PanelSlot"])
            w.Slot, w.__panel = slot, s
            table.insert(s.__children, w)
            record("AddChild", { panel = s, widget = w })
            return slot
        end,
        GetChildIndex = function(s, w)
            for i, c in ipairs(s.__children) do if c == w then return i - 1 end end
            return -1
        end,
        GetChildrenCount = function(s) return #s.__children end,
        GetChildAt = function(s, i) return s.__children[i + 1] or M.invalid end,
        RemoveChildAt = function(s, i)
            local w = table.remove(s.__children, i + 1)
            if w then w.__panel = nil end
            return w ~= nil
        end,
    }, function(o) o.__children = {} end)
    C("/Script/UMG.CanvasPanel", Panel, {
        AddChildToCanvas = function(s, w)
            local slot = M.new(M.classes["/Script/UMG.CanvasPanelSlot"])
            w.Slot, w.__panel = slot, s
            table.insert(s.__children, w)
            return slot
        end,
    })
    C("/Script/UMG.VerticalBox", Panel, nil, function(o) o.__slotClass = "/Script/UMG.VerticalBoxSlot" end)
    C("/Script/UMG.TextBlock", Widget, {
        SetText = function(s, t) s.Text = t.__text end,
        GetText = function(s) return FText(s.Text or "") end,
    }, function(o)
        o.Text = ""
        o.ColorAndOpacity = { SpecifiedColor = { R = 1, G = 1, B = 1, A = 1 }, ColorUseRule = 0 }
        o.ShadowColorAndOpacity = { R = 0, G = 0, B = 0, A = 0 }
        o.ShadowOffset = { X = 1, Y = 1 }
        o.Font = { Size = 24, PixelateConfig = {} }
        o.Justification = 0
    end)
    C("/Script/UMG.Image", Widget, {
        SetBrushFromTexture = function(s, t) s.Brush.ResourceObject = t end,
        SetBrushFromMaterial = function(s, m) s.Brush.ResourceObject = m end,
        SetColorAndOpacity = function(s, c) s.Color = { R = c.R, G = c.G, B = c.B, A = c.A } end,
    }, function(o)
        o.Brush = brush()
        o.RenderTransform = { Angle = 0 }
    end)
    C("/Script/UMG.WidgetTree", Object)
    -- one-child panels: AddChild fails when they already have content (like UContentWidget)
    local Content = C("/Script/UMG.ContentWidget", Panel, {
        AddChild = function(s, w)
            if #s.__children > 0 then return M.invalid end
            local slot = M.new(M.classes[s.__slotClass or "/Script/UMG.PanelSlot"])
            w.Slot, w.__panel = slot, s
            table.insert(s.__children, w)
            return slot
        end,
        SetContent = function(s, w)
            for _, c in ipairs(s.__children) do c.__panel = nil end
            s.__children = {}
            return s:AddChild(w)
        end,
        GetContent = function(s) return s.__children[1] or M.invalid end,
    })
    C("/Script/UMG.SizeBox", Content, {
        SetWidthOverride = function(s, v) s.WidthOverride, s.bOverride_WidthOverride = v, true end,
        SetHeightOverride = function(s, v) s.HeightOverride, s.bOverride_HeightOverride = v, true end,
    }, function(o) o.WidthOverride, o.HeightOverride = 0, 0; o.bOverride_WidthOverride, o.bOverride_HeightOverride = false, false end)
    C("/Script/UMG.BorderSlot", PanelSlot, {
        SetPadding = function(s, m) s.Padding = { Left = m.Left, Top = m.Top, Right = m.Right, Bottom = m.Bottom } end,
        SetHorizontalAlignment = function(s, v) s.HorizontalAlignment = v end,
        SetVerticalAlignment = function(s, v) s.VerticalAlignment = v end,
    }, function(o) o.Padding = { Left = 0, Top = 0, Right = 0, Bottom = 0 }; o.HorizontalAlignment, o.VerticalAlignment = 0, 0 end)
    C("/Script/UMG.ButtonSlot", PanelSlot, {
        SetPadding = function(s, m) s.Padding = { Left = m.Left, Top = m.Top, Right = m.Right, Bottom = m.Bottom } end,
        SetHorizontalAlignment = function(s, v) s.HorizontalAlignment = v end,
        SetVerticalAlignment = function(s, v) s.VerticalAlignment = v end,
    })
    C("/Script/UMG.Button", Content, nil, function(o)
        o.__slotClass = "/Script/UMG.ButtonSlot"
        o.WidgetStyle = { Normal = brush(), Hovered = brush(), Pressed = brush(), Disabled = brush(),
            NormalPadding = { Left = 12, Top = 2, Right = 12, Bottom = 2 }, PressedPadding = { Left = 12, Top = 3, Right = 12, Bottom = 1 } }
        o.IsFocusable = true
    end)
    C("/Script/UMG.ScrollBox", Panel, {
        ScrollWidgetIntoView = function(s, w) s.__scrolledTo = w; record("ScrollWidgetIntoView", { widget = w }) end,
        ScrollToStart = function(s) s.__scrolledTo = nil; record("ScrollToStart", {}) end,
    }, function(o)
        o.WidgetStyle = { TopShadowBrush = brush(), BottomShadowBrush = brush() }
        o.WidgetBarStyle = { NormalThumbImage = brush(), HoveredThumbImage = brush(), DraggedThumbImage = brush() }
        o.ScrollbarThickness = { X = 8, Y = 8 }
        o.ScrollbarPadding = { Left = 2, Top = 2, Right = 2, Bottom = 2 }
    end)
    C("/Script/UMG.Border", Content, {
        SetPadding = function(s, m) s.Padding = { Left = m.Left, Top = m.Top, Right = m.Right, Bottom = m.Bottom } end,
        SetHorizontalAlignment = function(s, v) s.HorizontalAlignment = v end,
        SetVerticalAlignment = function(s, v) s.VerticalAlignment = v end,
        SetBrushColor = function(s, c) s.BrushColor = { R = c.R, G = c.G, B = c.B, A = c.A } end,
    }, function(o)
        o.__slotClass = "/Script/UMG.BorderSlot"
        o.Padding = { Left = 4, Top = 2, Right = 4, Bottom = 2 }
        o.HorizontalAlignment, o.VerticalAlignment = 0, 0
        o.BrushColor = { R = 1, G = 1, B = 1, A = 1 }
        o.Background = { TintColor = { SpecifiedColor = { R = 1, G = 1, B = 1, A = 1 } } }
    end)
    C("/Script/UMG.UserWidget", Widget, {
        AddToViewport = function(s, z)
            M.viewport[s] = z or 0
            s.__inViewport = true
        end,
        IsInViewport = function(s) return s.__inViewport == true end,
        SetColorAndOpacity = function(s, c) s.ColorAndOpacity = { R = c.R, G = c.G, B = c.B, A = c.A } end,
        GetContentForSlot = function(s, name) return s.__slots[name:ToString()] or M.invalid end,
        SetContentForSlot = function(s, name, w) s.__slots[name:ToString()] = w end,
    }, function(o) o.__slots = {} end)

    -- Engine
    local Actor = C("/Script/Engine.Actor", Object, {
        K2_GetActorLocation = function(s) return vec(s.__loc) end,
        K2_GetActorRotation = function(s) return { Pitch = 0, Yaw = s.__yaw or 0, Roll = 0 } end,
        K2_TeleportTo = function(s, loc, rot)
            record("K2_TeleportTo", { loc = vec(loc) })
            if M.teleportFails then return false end
            s.__loc = vec(loc)
            return true
        end,
        K2_SetActorLocation = function(s, loc)
            record("K2_SetActorLocation", { loc = vec(loc) })
            s.__loc = vec(loc)
            return true
        end,
        K2_SetActorRotation = function(s, r) s.__rot = r return true end,
        SetActorEnableCollision = function(s, b) s.__collision = b end,
        K2_DestroyActor = function(s) s.__destroyed = true end,
    }, function(o) o.__loc = { X = 0, Y = 0, Z = 0 }; o.__collision = true end)
    C("/Script/Engine.CharacterMovementComponent", Object, {
        SetMovementMode = function(s, mode) s.MovementMode = mode; record("SetMovementMode", { mode = mode }) end,
        StopMovementImmediately = function(s) s.Velocity = { X = 0, Y = 0, Z = 0 } end,
    }, function(o) o.MovementMode = 1; o.MaxFlySpeed = 600; o.BrakingDecelerationFlying = 0 end)
    local Pawn = C("/Script/Engine.Character", Actor, {
        GetController = function(s) return s.__controller or M.invalid end,
        AddMovementInput = function(s, dir, scale) record("AddMovementInput", { dir = vec(dir), scale = scale }) end,
    })
    C("/Game/Player/FS_PlayerChar.FS_PlayerChar_C", Pawn, {
        RefreshRuneVisionEffect = function() record("RefreshRuneVisionEffect", {}) end,
        OpenPauseMenu = function() record("OpenPauseMenu", {}) M.pauseMenu() end,
    }, function(o) o.CharacterMovement = M.new(M.classes["/Script/Engine.CharacterMovementComponent"]) end)
    -- a hidden wall: Opened is the game's own state of it
    C("/Game/Blueprints/SecretWall.SecretWall_C", Actor, {}, function(o) o.Opened = false end)
    -- the title screen: picking a save slot loads it
    C("/Game/UI/Title/TitleScreenUI.TitleScreenUI_C", Object, {
        SaveSlotSelected = function(s, index, backup, backupSlot)
            record("SaveSlotSelected", { index = index, backup = backup, backupSlot = backupSlot })
            if s.__onLoad then s.__onLoad(index) end
        end,
    })
    C("/Script/Engine.PlayerCameraManager", Actor, {
        GetCameraLocation = function(s) return vec(s.__loc) end,
        GetCameraRotation = function(s) return { Pitch = 0, Yaw = s.__yaw or 0, Roll = 0 } end,
    })
    C("/Script/Engine.PlayerController", Actor, {
        GetControlRotation = function(s) return { Pitch = s.__pitch or 0, Yaw = s.__yaw or 0, Roll = 0 } end,
        SetControlRotation = function(s, r) s.__pitch, s.__yaw = r.Pitch, r.Yaw; record("SetControlRotation", r) end,
        IsInputKeyDown = function(_, k) return M.keysDown[k.KeyName:ToString()] == true end,
        -- simple pinhole camera: 90 deg FOV looking along the camera yaw, no pitch
        ProjectWorldLocationToScreen = function(s, loc, out)
            local cam = s.PlayerCameraManager
            local cx, cy, cz = cam.__loc.X, cam.__loc.Y, cam.__loc.Z
            local yaw = math.rad(cam.__yaw or 0)
            local dx, dy, dz = loc.X - cx, loc.Y - cy, loc.Z - cz
            local fwd = dx * math.cos(yaw) + dy * math.sin(yaw)
            local right = -dx * math.sin(yaw) + dy * math.cos(yaw)
            if fwd <= 1 then return false end
            out.X = M.viewW / 2 + (right / fwd) * (M.viewW / 2)
            out.Y = M.viewH / 2 - (dz / fwd) * (M.viewW / 2)
            return true
        end,
    })
    C("/Script/Engine.GameInstance", Object)
    C("/Game/Blueprints/FS_GameInstance.FS_GameInstance_C", M.classes["/Script/Engine.GameInstance"])
    C("/Game/Blueprints/SaveSystem/FS_SaveSlot.FS_SaveSlot_C", Object)
    C("/Game/UI/Menus/PauseMenu.PauseMenu_C", M.classes["/Script/UMG.UserWidget"])
    C("/Script/CommonUI.CommonTextBlock", M.classes["/Script/UMG.TextBlock"], {
        SetStyle = function(s, st)
            s.Style = st
            s.Font.Size = M.styleSizes[st.__name] or 20
            s.Font.FontObject = M.registry["/Game/UI/UI_Style/FontStyles/Rockwell.Rockwell"]
            s.Font.PixelateConfig.bPixelate = true
        end,
    })
    M.styleSizes = { DefaultTextStyle_C = 20, BigTextStyle_C = 26, ExtraLargeTextStyle_C = 42, HeavyTextStyle_C = 20, UpgradedTextStyle_C = 20 }
    for name in pairs(M.styleSizes) do
        local base = name:gsub("_C$", "")
        C("/Game/UI/UI_Style/FontStyles/" .. base .. "." .. name, Object)
    end
    C("/Script/UMG.NamedSlot", M.classes["/Script/UMG.ContentWidget"])
    C("/Game/UI/UI_Style/UIArea.UIArea_C", M.classes["/Script/UMG.UserWidget"])
    C("/Script/CommonUI.CommonButtonBase", M.classes["/Script/UMG.UserWidget"], {
        SetStyle = function(s, st) s.Style = st end,
        BP_OnClicked = function(s) M.callHook("/Game/UI/UI_Style/FS_Button.FS_Button_C:BP_OnClicked", s) end,
    })
    C("/Game/UI/UI_Style/FS_Button.FS_Button_C", M.classes["/Script/CommonUI.CommonButtonBase"], {
        -- in the real game GetContentForSlot didn't work from Lua; NamedSlotBindings did
        GetContentForSlot = function(s, name)
            if M.namedSlotApiFails then error("GetContentForSlot failed") end
            return s.__slots[name:ToString()] or M.invalid
        end,
        -- in the real game this isn't a callable function ("attempt to call a TrivialObject value")
        SetContentForSlot = function() error("attempt to call a TrivialObject value (method 'SetContentForSlot')") end,
    })
    C("/Game/UI/UI_Style/ButtonStyles/HighlightButton.HighlightButton_C", Object)
    C("/Game/UI/UI_Style/FontStyles/DefaultTextStyle.DefaultTextStyle_C", Object)
    local LS = C("/Script/Engine.LevelStreaming", Object, {
        GetWorldAssetPackageFName = function(s) return FName("/Game/RuinsLevel/Maps/" .. s.__map) end,
        IsLevelVisible = function(s) return s.__visible == true end,
        IsLevelLoaded = function(s) return s.__visible == true end,
        SetShouldBeLoaded = function(s, b) record("SetShouldBeLoaded", { map = s.__map, b = b }) end,
        SetShouldBeVisible = function(s, b)
            record("SetShouldBeVisible", { map = s.__map, b = b })
            if M.forceLoadWorks then s.__visible = b end
        end,
    })
    C("/Script/Engine.LevelStreamingDynamic", LS)

    -- function libraries (default objects)
    local function lib(path, methods)
        local cls = C(path:gsub("Default__", ""), Object, methods)
        M.registry[path] = M.new(cls, shortName(path), nil, path)
    end
    lib("/Script/Engine.Default__GameplayStatics", {
        IsGamePaused = function() return M.paused end,
        GetRealTimeSeconds = function() return M.nowMs / 1000 end,
        GetWorldDeltaSeconds = function() return M.deltaSeconds or (1 / 60) end,
        SetGamePaused = function(_, _, b) M.paused = b; record("SetGamePaused", { b }) return true end,
        BeginDeferredActorSpawnFromClass = function(_, _, cls, xf)
            local a = M.new(cls)
            a.__loc = vec(xf.Translation)
            record("SpawnActor", { cls = cls, loc = vec(xf.Translation) })
            return a
        end,
        FinishSpawningActor = function(_, a) return a end,
    })
    lib("/Script/Engine.Default__KismetSystemLibrary", {
        LineTraceSingle = function(_, ctx, from, to) record("LineTraceSingle", { from = vec(from), to = vec(to) }) return M.traceHit end,
        QuitGame = function(_, ctx, pc, pref, ignore) record("QuitGame", { pref = pref }) end,
        ExecuteConsoleCommand = function(_, ctx, cmd, pc) record("ExecuteConsoleCommand", { cmd = cmd }) end,
    })
    lib("/Script/Engine.Default__KismetMathLibrary", {})
    lib("/Script/UMG.Default__WidgetBlueprintLibrary", {
        Create = function(_, ctx, cls, pc)
            local w = M.new(cls)
            if cls == M.classes["/Game/UI/UI_Style/FS_Button.FS_Button_C"] then
                w.WidgetTree = M.new(M.classes["/Script/UMG.WidgetTree"])
                local overlay = M.new(M.classes["/Script/UMG.VerticalBox"], "Overlay")
                overlay:AddChild(M.new(M.classes["/Script/UMG.Image"], "Background"))
                overlay:AddChild(M.new(M.classes["/Script/UMG.NamedSlot"], "Subcontent"))
                w.WidgetTree.RootWidget = overlay
            end
            record("CreateWidget", { cls = cls, widget = w })
            return w
        end,
        SetInputMode_UIOnlyEx = function(_, pc, w) M.inputMode = "ui"; record("SetInputMode_UIOnlyEx", { widget = w }) end,
        SetInputMode_GameOnly = function() M.inputMode = "game"; record("SetInputMode_GameOnly", {}) end,
    })
    lib("/Script/UMG.Default__WidgetLayoutLibrary", {
        GetViewportSize = function() return { X = M.viewW, Y = M.viewH } end,
        GetViewportScale = function() return M.dpi end,
    })
    lib("/Script/Engine.Default__KismetRenderingLibrary", {
        CreateRenderTarget2D = function(_, _, w, h) return M.new(M.classes["/Script/Engine.TextureRenderTarget2D"], nil, { SizeX = w, SizeY = h }) end,
        ExportRenderTarget = function(_, _, rt, dir, file) record("ExportRenderTarget", { dir = dir, file = file }) end,
    })
    lib("/Script/Engine.Default__KismetMaterialLibrary", {
        SetScalarParameterValue = function(_, _, mpc, name, v) record("SetScalarParameterValue", { mpc = mpc, name = name:ToString(), value = v }) end,
    })
    -- Queen's Domain's level manager: static functions, called on its default object.
    -- M.levelManagerLoads: RunPriorityLoad makes the list's levels visible (M.levelListLevels).
    M.levelListLevels = {
        ["/Game/RuinsLevel/Maps/LevelLists/AutumnIsland.AutumnIsland"] = { "500_AUT" },
        ["/Game/RuinsLevel/Maps/LevelLists/GreenRuins.GreenRuins"] = { "100_GR" },
    }
    lib("/Script/QueensDomain.Default__FS_LevelManager", {
        RunPriorityLoad = function(_, ctx, list, fromTriggers)
            record("RunPriorityLoad", { list = list and list.__path, fromTriggers = fromTriggers, ctx = ctx })
            if M.levelManagerLoads then
                local want = {}
                for _, m in ipairs(M.levelListLevels[list.__path] or {}) do want[m] = true end
                for _, o in ipairs(M.objects) do
                    if want[rawget(o, "__map") or ""] then o.__visible = true end
                end
            end
        end,
        ClearTriggerLevelLists = function(_, ctx) record("ClearTriggerLevelLists", { ctx = ctx }) end,
        IsProcessingLevelChanges = function() return M.levelManagerBusy == true end,
    })

    M.asset("/Game/UI/UI_Style/FontStyles/Rockwell.Rockwell", M.classes["/Script/Engine.Font"])
    M.asset("/Game/UI/UI_Style/UIBG_MI.UIBG_MI", M.classes["/Script/Engine.MaterialInstanceConstant"])
    for _, path in ipairs({ "/Game/UI/UI_Style/GoldBoxChisel.GoldBoxChisel", "/Game/UI/UI_Style/GoldSpacerChisel.GoldSpacerChisel",
        "/Game/UI/UI_Style/SpacerChisel_Vertical_MI.SpacerChisel_Vertical_MI", "/Game/UI/UI_Style/FontStyles/UpgradedFontMat.UpgradedFontMat" }) do
        M.asset(path, M.classes["/Script/Engine.MaterialInstanceConstant"])
    end
    M.autoAssets = true -- any other /Game/ texture path resolves to a fake texture
    M.asset("/Game/UI/HUD/HUD_Content/QuickSelectIcon.QuickSelectIcon", M.classes["/Script/Engine.Texture2D"])
    M.asset("/Game/UI/UI_Style/EquippedDot.EquippedDot", M.classes["/Script/Engine.Texture2D"])
end

---------------------------------------------------------------------------
-- a small world: player, controller, camera, game instance with a save
---------------------------------------------------------------------------

-- A hidden wall placed in a level, e.g. M.wall("100_GR", "SecretWall6", true).
function M.wall(map, name, opened)
    local path = string.format("/Game/RuinsLevel/Maps/%s.%s:PersistentLevel.%s", map, map, name)
    return M.new(M.classes["/Game/Blueprints/SecretWall.SecretWall_C"], name, { Opened = opened == true }, path)
end

-- opts.collected = { "GUIDHEX", ... }, opts.at = {X,Y,Z}, opts.yaw,
-- opts.counters = { TotalChestsOpened = 0, ... } (the game's counters in the save)
function M.world(opts)
    opts = opts or {}
    local W = {}
    W.cam = M.new(M.classes["/Script/Engine.PlayerCameraManager"])
    W.pc = M.new(M.classes["/Script/Engine.PlayerController"], "PlayerController_0", { PlayerCameraManager = W.cam })
    W.pawn = M.new(M.classes["/Game/Player/FS_PlayerChar.FS_PlayerChar_C"], "FS_PlayerChar_C_0", { __controller = W.pc })
    W.pc.Pawn = W.pawn
    W.pc.bShowMouseCursor = false
    W.levels = {}
    for map, vis in pairs(opts.levels or { ["100_GR"] = true, ["500_AUT"] = false }) do
        W.levels[map] = M.new(M.classes["/Script/Engine.LevelStreamingDynamic"], "LevelStreamingDynamic_" .. map, { __map = map, __visible = vis })
    end
    local at = opts.at or { X = 0, Y = 0, Z = 0 }
    W.pawn.__loc = vec(at)
    W.cam.__loc = { X = at.X, Y = at.Y, Z = at.Z + 60 }
    W.cam.__yaw = opts.yaw or 0
    W.pc.__yaw = opts.yaw or 0
    local entries = {}
    for _, g in ipairs(opts.collected or {}) do table.insert(entries, { k = M.guid(g), v = 1 }) end
    local counters = {}
    for k, v in pairs(opts.counters or { TotalChestsOpened = 0, TotalSecretDoorsOpened = 0 }) do
        table.insert(counters, { k = FName(k), v = v })
    end
    table.sort(counters, function(a, b) return a.k:ToString() < b.k:ToString() end)
    W.slot = M.new(M.classes["/Game/Blueprints/SaveSystem/FS_SaveSlot.FS_SaveSlot_C"], "FS_SaveSlot_C_0",
        { SavableActorStates = M.TMap(entries), NamedSaveData = M.TMap(counters) })
    W.gi = M.new(M.classes["/Game/Blueprints/FS_GameInstance.FS_GameInstance_C"], "FS_GameInstance_C_0",
        { ActiveSaveSlot = opts.noSave and M.invalid or W.slot })
    return W
end

-- Pause menu like the game's (PauseMenu.uasset): VerticalBox_4 holding SizeBox
-- wrappers (height 50) around FS_Buttons whose "Subcontent" named slot holds a
-- Border with a CommonTextBlock label; plus a spacer image and a title text.
function M.pauseMenu()
    local C = M.classes
    local pm = M.new(C["/Game/UI/Menus/PauseMenu.PauseMenu_C"], "PauseMenu_C_" .. M.created)
    pm.WidgetTree = M.new(C["/Script/UMG.WidgetTree"], "WidgetTree")
    local list = M.new(C["/Script/UMG.VerticalBox"], "VerticalBox_4")
    local highlight = C["/Game/UI/UI_Style/ButtonStyles/HighlightButton.HighlightButton_C"]
    local textStyle = C["/Game/UI/UI_Style/FontStyles/DefaultTextStyle.DefaultTextStyle_C"]
    local layout = {
        { "SizeBox_4", "ContinueButton" }, { "SizeBox_2", "OptionsButton" }, { "TitleSpacer" }, { "ItemActioNText" },
        { "SkipCutsceneBox", "SkipCutsceneButton" }, { "SizeBox_1", "QuitTomenuButton" }, { "QuitToDesktopBox", "QuitToDesktopButton" },
        { "StatusBox", "Statusbutton" }, { "GuideBox", "Guides" }, { "ChallengesBox", "Challenges" },
        { "BestiaryBox", "Bestiary" }, { "PhotoModeBox", "PhotoMode" },
    }
    for i, e in ipairs(layout) do
        local w
        if e[2] then
            w = M.new(C["/Script/UMG.SizeBox"], e[1], { WidthOverride = 500, HeightOverride = 50, bOverride_HeightOverride = true })
            local b = M.new(C["/Game/UI/UI_Style/FS_Button.FS_Button_C"], e[2], { Style = highlight, SpecialSounds = true })
            local border = M.new(C["/Script/UMG.Border"], "Border_" .. i, {
                Padding = { Left = 0, Top = 1, Right = 0, Bottom = 0 }, HorizontalAlignment = 2, VerticalAlignment = 2,
                BrushColor = { R = 1, G = 1, B = 1, A = 0 }, Visibility = 3,
                Background = { TintColor = { SpecifiedColor = { R = 0.122632, G = 0.545139, B = 0.16667, A = 0.5 } } } })
            local label = M.new(C["/Script/CommonUI.CommonTextBlock"], e[2] .. "Label", { Text = e[2], Style = textStyle })
            local ls = border:AddChild(label)
            ls.Padding, ls.HorizontalAlignment, ls.VerticalAlignment = { Left = 0, Top = 1, Right = 0, Bottom = 0 }, 2, 2
            b.__slots["Subcontent"] = border
            b.NamedSlotBindings = M.TArray({ { k = { Name = FName("Subcontent"), Content = border } } })
            w:AddChild(b)
            pm[e[2]] = b
        elseif e[1] == "TitleSpacer" then
            w = M.new(C["/Script/UMG.Image"], e[1])
        else
            w = M.new(C["/Script/CommonUI.CommonTextBlock"], e[1], { Text = "Paused" })
        end
        local slot = list:AddChild(w)
        slot.Padding = { Left = 0, Top = i * 2, Right = 0, Bottom = 4 }
        pm[e[1]] = w
    end
    pm.__list = list
    pm.BndEvt__PauseMenu_ContinueButton_K2Node_ComponentBoundEvent_9_CommonButtonBaseClicked__DelegateSignature = function(self)
        record("Continue", {})
        self:RemoveFromParent()
        M.paused = false
    end
    pm:AddToViewport(10)
    M.namedSlotApiFails = true
    M.paused = true
    return pm
end

-- Clears loaded mod modules so the next require starts fresh.
function M.unloadMod()
    for name in pairs(package.loaded) do
        if name:match("^cm%.") or name == "config" or name == "main" or name == "local_config" then
            package.loaded[name] = nil
        end
    end
end

-- Small fake collectible data set.
function M.fakeData()
    return {
        version = "test",
        categories = {
            { id = "skull", name = "Silver Skulls", icon = "/Game/Icons/Skull" },
            { id = "egg", name = "Orbewa Eggs", icon = "/Game/Icons/Egg" },
            { id = "chest", name = "Chests", icon = "" },
        },
        spots = {
            { n = "Camp", l = "/Game/RuinsLevel/Maps/LevelLists/GreenRuins.GreenRuins", x = 0, y = 0, z = 0 },
            { n = "Overlook", l = "/Game/RuinsLevel/Maps/LevelLists/AutumnIsland.AutumnIsland", t = true, x = -88000, y = 0, z = 0 },
        },
        items = {
            { c = "skull", n = "Skull A", m = "100_GR", a = "Isle", x = 1000, y = 0, z = 0, r = 0, d = "", i = "", id = "s1", g = { "00000000000000000000000000000001" }, s = 1 },
            { c = "skull", n = "Skull B", m = "100_GR", a = "Isle", x = 5000, y = 0, z = 500, r = 0, d = "hidden", i = "", id = "s2", g = { "00000000000000000000000000000002" }, s = 1 },
            { c = "skull", n = "Skull C", m = "500_AUT", a = "Ancient", x = -90000, y = 0, z = 0, r = 0, d = "later", i = "", id = "s3", g = { "FFFFFFFF80000000000000000000ABCD" }, s = 2 },
            { c = "egg", n = "Egg A", m = "100_GR", a = "Isle", x = 0, y = 2000, z = 0, r = 0, d = "", i = "/Game/Icons/EggItem", id = "e1", g = { "000000000000000000000000000000E1" }, s = 1 },
            { c = "chest", n = "Chest", m = "100_GR", a = "Isle", x = 300, y = 300, z = 0, r = 0, d = "", i = "", id = "c1", g = { "000000000000000000000000000000C1", "000000000000000000000000000000C2" }, s = 1 },
        },
    }
end

M.reset()
return M
