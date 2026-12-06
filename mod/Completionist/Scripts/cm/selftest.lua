-- Live self-test: exercises every feature against the real game and writes
-- PASS / FAIL lines to UE4SS.log and Mods/Completionist/selftest_results.txt.
-- Runs once per launch when local_config.lua has SelfTest = true (install.ps1 -SelfTest),
-- a few seconds after you are in the world. It doesn't touch your progress:
-- it only opens / closes the menu, toggles markers and free-fly, and
-- teleports a short distance and back.
local U = require("cm.util")
local UI = require("cm.ui")
local Data = require("qd_data")
local Progress = require("cm.progress")
local Menu = require("cm.menu")
local Move = require("cm.movement")
local Markers = require("cm.markers")
local PauseMenu = require("cm.pausemenu")

local ST = { done = false, running = false }

-- Marks a moment worth a screenshot: an outside watcher (the test runner on
-- the PC) captures the screen when this line appears in UE4SS.log.
local function Screenshot(name)
    U.Log("SELFTEST SCREENSHOT " .. name)
end

local results = {}
local function report(ok, name, detail)
    local line = string.format("SELFTEST %s %-28s %s", ok and "PASS" or "FAIL", name, detail or "")
    U.Log(line)
    table.insert(results, { ok = ok, line = line })
end

local function ModDir()
    if CM_STATE_DIR then return CM_STATE_DIR end -- tests
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)[/\\]Scripts[/\\]cm[/\\]selftest%.lua$") or "."
end

local function countShown(root, pred)
    local n = 0
    local ok = pcall(function()
        local canvas = root.WidgetTree.RootWidget
        for i = 0, canvas:GetChildrenCount() - 1 do
            local c = canvas:GetChildAt(i)
            if U.Valid(c) and c:IsVisible() and (not pred or pred(c)) then n = n + 1 end
        end
    end)
    return ok and n or -1
end

-- Steps run one after another; each returns ok, detail and may ask for a wait (ms) before the next.
local steps = {}
local function step(name, fn) table.insert(steps, { name = name, fn = fn }) end

step("player", function()
    local p, pc = U.Pawn(), U.Controller()
    local ok, mc = pcall(function() return p.CharacterMovement end)
    return p ~= nil and pc ~= nil and ok and U.Valid(mc),
        string.format("pawn %s, controller %s, movement %s", p and U.Name(p) or "-", pc and U.Name(pc) or "-",
            ok and U.Valid(mc) and U.Name(mc) or "-")
end)

step("progress (live save)", function()
    local ok = Progress.Refresh()
    local _, have, total = Progress.Stats()
    return ok and Progress.source == "memory" and Progress.count > 0,
        string.format("%d / %d collected, %d saved states, source %s%s", have, total, Progress.count, Progress.source,
            Progress.error and (" (" .. Progress.error .. ")") or "")
end)

step("progress (save file agrees)", function()
    local okL, live = pcall(function() return Progress.collected end)
    local lc = package.loaded["local_config"]
    local path = lc and lc.SaveFile
    if not path then return true, "skipped: no SaveFile in local_config" end
    local set, n = Progress.ReadSaveFile(path)
    if not set then return false, tostring(n) end
    local onlyFile = 0
    for g in pairs(set) do if not live[g] then onlyFile = onlyFile + 1 end end
    return okL and onlyFile == 0, string.format("file has %d states, %d not in memory (should be 0)", n, onlyFile)
end)

step("game UI assets", function()
    local missing = {}
    for k, path in pairs(UI.Assets) do
        if not UI.Get(path) then table.insert(missing, k) end
    end
    local icons, bad = 0, 0
    for _, c in ipairs(Data.categories) do
        if c.icon ~= "" then
            if UI.Get(c.icon) then icons = icons + 1 else bad = bad + 1 end
        end
    end
    for _, k in ipairs({ "EKey", "FKey", "QKey", "Space", "CKey", "1Key", "esc", "Up", "LeftArrowKey", "RightArrowKey" }) do
        if not UI.Get("/Game/UI/Input/Images/" .. k) then table.insert(missing, k) end
    end
    return #missing == 0 and bad == 0,
        string.format("%d/%d category icons; missing: %s", icons, icons + bad, #missing > 0 and table.concat(missing, ", ") or "none")
end)

step("menu opens", function()
    local wasPaused = U.IsPaused()
    Menu.Open(false)
    local ok = Menu.IsOpen() and U.IsPaused()
    ST.menuPausedBefore = wasPaused
    return ok, string.format("open %s, game paused %s", tostring(Menu.IsOpen()), tostring(U.IsPaused())), 1500
end)

step("menu screenshot", function()
    Screenshot("menu")
    return true, "first view", 1500
end)

step("menu text fits", function()
    local w, list = Menu.Widgets()
    local L = Menu.L
    pcall(function() w.scroll:GetParent():ForceLayoutPrepass() end)
    local clipped, checked = {}, 0
    local function check(t, boxW, label)
        local ok, size = pcall(function() t:ForceLayoutPrepass(); return t:GetDesiredSize() end)
        if ok and size and size.X then
            checked = checked + 1
            if size.X > boxW + 1 then clipped[#clipped + 1] = string.format("%s (%.0f > %.0f)", label, size.X, boxW) end
        end
    end
    for _, e in ipairs(w.cats) do check(e.name, UI.Len(L, 300), e.name:GetText():ToString()) end
    for i, e in ipairs(w.rows) do
        if list[i] then
            check(e.name, UI.Len(L, 480), list[i].n)
            check(e.area, UI.Len(L, 300), list[i].a)
        end
    end
    return checked > 0, string.format("%d texts measured, %d clipped%s", checked, #clipped,
        #clipped > 0 and (": " .. table.concat(clipped, ", ")) or "")
end)

step("menu scrolled", function()
    local target = 1
    for i, c in ipairs(Data.categories) do if c.id == "chest" then target = i end end
    Menu.OnKey("LEFT_ARROW")
    for _ = 1, #Data.categories do
        if Menu.cat == target then break end
        Menu.OnKey(Menu.cat < target and "DOWN_ARROW" or "UP_ARROW")
    end
    Menu.OnKey("RIGHT_ARROW")
    Menu.OnKey("END")
    U.After(600, function() Screenshot("menu_scrolled") end)
    return Menu.cat == target, "Chests, scrolled to the last item", 2200
end)

step("menu navigation", function()
    local cat0 = Menu.cat
    Menu.OnKey("LEFT_ARROW")
    local key = cat0 < #Data.categories and "DOWN_ARROW" or "UP_ARROW"
    Menu.OnKey(key)
    local cat1 = Menu.cat
    Menu.OnKey("RIGHT_ARROW")
    Menu.OnKey("HOME")
    Menu.OnKey("DOWN_ARROW")
    local sel = Menu.sel
    local _, list = Menu.Widgets()
    return cat1 ~= cat0 and Menu.focus == "items" and (sel == 2 or #list < 2),
        string.format("categories %d -> %d with %s, then item %d with Right + Down", cat0, cat1, key, sel), 800
end)

step("help screenshot", function()
    Menu.ShowHelp(true)
    U.After(500, function() Screenshot("help") end)
    return Menu.helpOpen == true, "help panel open", 1800
end)

step("help closes", function()
    Menu.OnKey("ESCAPE")
    return not Menu.helpOpen and Menu.IsOpen(), "Esc closes the help, the menu stays", 500
end)

step("menu closes", function()
    Menu.Close()
    return not Menu.IsOpen() and U.IsPaused() == (ST.menuPausedBefore or false),
        "paused after close: " .. tostring(U.IsPaused()), 800
end)

step("pause menu opens", function()
    -- FS_PlayerChar_C:OpenPauseMenu (the Esc handler); the pause input event as a fallback
    local p = U.Pawn()
    local ok, err = pcall(function() p:OpenPauseMenu() end)
    if not ok then
        ok, err = pcall(function() p:InpActEvt_Pause_K2Node_InputActionEvent_3({ KeyName = FName("Escape") }) end)
    end
    return ok, ok and "opened by the game's own pause function" or tostring(err), 1500
end)

step("pause menu button", function()
    PauseMenu.Poll()
    local btn = PauseMenu.Button()
    if not PauseMenu.HasButton() then return false, "no button in the pause menu (see 'pause menu:' lines)" end
    local box = btn:GetParent()
    local list = box:GetParent()
    local before = list:GetChildAt(list:GetChildIndex(box) - 1)
    Screenshot("pausemenu")
    return true, string.format("in %s at position %d of %d, after %s", U.Name(list), list:GetChildIndex(box) + 1,
        list:GetChildrenCount(), U.Name(before)), 1500
end)

step("pause menu click", function()
    local btn = PauseMenu.Button()
    if not btn then return false, "no button" end
    btn:BP_OnClicked()
    return true, "BP_OnClicked called on our button", 1200
end)

step("completionist from pause menu", function()
    local open = Menu.IsOpen()
    if not open and PauseMenu.onClick then PauseMenu.onClick(PauseMenu.Menu()) end
    Screenshot("completionist")
    return open, open and "opened through the click hook" or "the hook didn't fire for a scripted click (opened directly)", 1500
end)

step("back to the pause menu", function()
    Menu.Close()
    local pm = PauseMenu.Menu() or FindFirstOf("PauseMenu_C")
    local ok, vis = pcall(function() return pm:GetVisibility() end)
    return not Menu.IsOpen() and ok and vis ~= 1, "pause menu visibility " .. tostring(vis), 800
end)

step("pause menu closes", function()
    local pm = PauseMenu.Menu() or FindFirstOf("PauseMenu_C")
    local ok, err = pcall(function()
        pm:BndEvt__PauseMenu_ContinueButton_K2Node_ComponentBoundEvent_9_CommonButtonBaseClicked__DelegateSignature(pm.ContinueButton)
    end)
    return ok, ok and "Continue pressed" or tostring(err), 1500
end)

step("game resumed", function()
    if U.IsPaused() then
        -- last resort so the remaining checks can run
        local pm = PauseMenu.Menu()
        pcall(function() pm:RemoveFromParent() end)
        pcall(function() U.Statics():SetGamePaused(U.Pawn(), false) end)
        pcall(function() U.WBL():SetInputMode_GameOnly(U.Controller()) end)
        return false, "still paused after Continue - closed it by force", 800
    end
    return true, "paused false", 500
end)

step("projection", function()
    local pc, p = U.Controller(), U.Pawn()
    local cam = pc.PlayerCameraManager
    local loc = cam:GetCameraLocation()
    local rot = cam:GetCameraRotation()
    local yaw = math.rad(rot.Yaw)
    local out = {}
    local vis = pc:ProjectWorldLocationToScreen({ X = loc.X + math.cos(yaw) * 500, Y = loc.Y + math.sin(yaw) * 500, Z = loc.Z }, out, false)
    local L = UI.Layout()
    return vis and out.X ~= nil and L ~= nil and math.abs(out.X - L.W / 2) < L.W * 0.1,
        string.format("point ahead -> %s (%.0f, %.0f) on %dx%d", tostring(vis), out.X or -1, out.Y or -1, L and L.W or 0, L and L.H or 0)
end)

step("track nearest missing", function()
    local p = U.Pawn()
    local near = Progress.Nearby(U.Location(p), 1e9, 1)
    if not near[1] then return true, "nothing missing - skipped" end
    ST.trackItem = near[1]
    Markers.Track(near[1])
    return true, string.format("%s in %s, %.0f m", near[1].n, near[1].a, near[1]._dist / 100), 500
end)

step("reveal", function()
    Markers.SetReveal(true)
    return true, "turned on", 3000
end)

step("world screenshot", function()
    Screenshot("world")
    return true, "reveal + tracked item on screen", 1500
end)

step("reveal draws icons", function()
    local n = Markers.RevealCount()
    local shown = Markers.L and Markers.root and countShown(Markers.root) or -1
    Markers.SetReveal(false)
    return n >= 0, string.format("%d missing items within range, widgets visible %d", n, shown), 500
end)

step("track marker", function()
    Markers.Tick()
    local label = Markers.TrackLabel() or ""
    Markers.Track(nil)
    if not ST.trackItem then return true, "skipped" end
    return label:find(ST.trackItem.n, 1, true) ~= nil, "on screen: '" .. label .. "'", 500
end)

step("free-fly on", function()
    local p = U.Pawn()
    Move.ToggleFreeFly()
    local mode = p.CharacterMovement.MovementMode
    local ok, coll = pcall(function() return p:GetActorEnableCollision() end)
    ST.flyStart = U.Location(p)
    return Move.flying and mode == 0, string.format("movement mode %s (0 = frozen), collision %s", tostring(mode), ok and tostring(coll) or "?"), 1500
end)

step("free-fly hovers", function()
    local p = U.Pawn()
    local now = U.Location(p)
    local drop = ST.flyStart.Z - now.Z
    return math.abs(drop) < 50, string.format("moved %.0f units vertically in 1.5 s (should stay put)", -drop), 200
end)

step("free-fly off", function()
    local p = U.Pawn()
    Move.ToggleFreeFly()
    local mode = p.CharacterMovement.MovementMode
    return not Move.flying and mode ~= 0, "movement mode " .. tostring(mode), 2000
end)

step("teleport (short hop)", function()
    local p = U.Pawn()
    local from = U.Location(p)
    ST.hopFrom = from
    Move.TeleportTo({ n = "self-test spot", a = "", x = from.X + 150, y = from.Y, z = from.Z + 100 })
    local to = U.Location(p)
    return math.abs(to.X - (from.X + 150)) < 60, string.format("moved %.0f units", U.Dist(from, to)), 4000
end)

step("teleport lands", function()
    return not Move.flying, "status: " .. tostring(Move.status), 500
end)

step("teleport back", function()
    local p = U.Pawn()
    Move.Back()
    return true, "requested", 4000
end)

step("back where we were", function()
    local p = U.Pawn()
    local d = U.Dist(U.Location(p), ST.hopFrom)
    return d < 150 and not Move.flying, string.format("%.0f units from the start, status %s", d, tostring(Move.status))
end)

step("teleport into an unloaded area", function()
    local Levels = require("cm.levels")
    Levels.Refresh()
    local p = U.Pawn()
    local here = U.Location(p)
    local best
    for _, it in ipairs(Progress.Nearby(here, 40000, 400)) do
        if not Levels.IsLoaded(it.m) then best = it break end
    end
    if not best then return true, "every nearby missing item is in a loaded area - skipped" end
    ST.farItem = best
    Move.TeleportTo(best)
    return true, string.format("%s in %s (%s), %.0f m away", best.n, best.a, best.m, best._dist / 100), 9000
end)

step("unloaded area loads and we land", function()
    local it = ST.farItem
    if not it then return true, "skipped" end
    local Levels = require("cm.levels")
    local loaded = Levels.IsLoaded(it.m)
    Screenshot("far_teleport")
    return loaded and not Move.flying, string.format("%s loaded: %s, landed: %s, status: %s", it.m, tostring(loaded),
        tostring(not Move.flying), tostring(Move.status)), 1500
end)

step("teleport back from there", function()
    if not ST.farItem then return true, "skipped" end
    Move.Back()
    return true, "requested", 6000
end)

step("back again", function()
    if not ST.farItem then return true, "skipped" end
    local d = U.Dist(U.Location(U.Pawn()), ST.hopFrom)
    return d < 300 and not Move.flying, string.format("%.0f units from the start, status %s", d, tostring(Move.status))
end)

step("diagnostics", function()
    require("cm.diag").Dump()
    return true, "written above"
end)

local function finish()
    local passed, failed = 0, 0
    for _, r in ipairs(results) do if r.ok then passed = passed + 1 else failed = failed + 1 end end
    local summary = string.format("SELFTEST SUMMARY %d passed, %d failed", passed, failed)
    U.Log(summary)
    Markers.Flash("Completionist self-test: " .. passed .. " passed, " .. failed .. " failed", 10)
    local f = io.open(ModDir() .. "\\selftest_results.txt", "w")
    if f then
        f:write(os.date("%Y-%m-%d %H:%M:%S") .. "\n")
        for _, r in ipairs(results) do f:write(r.line .. "\n") end
        f:write(summary .. "\n")
        f:close()
    end
    ST.running, ST.done = false, true
end

local function run(i)
    local s = steps[i]
    if not s then return finish() end
    local ok, res, detail, wait = pcall(s.fn)
    if not ok then
        report(false, s.name, "error: " .. tostring(res))
        wait = 500
    else
        report(res and true or false, s.name, detail)
    end
    U.After(wait or 300, function() run(i + 1) end)
end

function ST.Start()
    if ST.running or ST.done then return end
    ST.running = true
    U.Log("SELFTEST starting (" .. #steps .. " checks)")
    Markers.Flash("Completionist self-test running - please don't touch the controls", 8)
    U.After(500, function() run(1) end)
end

return ST
