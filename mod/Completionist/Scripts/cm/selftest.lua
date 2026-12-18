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
local Levels = require("cm.levels")
local Audit = require("cm.audit")

local okLC, LC = pcall(require, "local_config")
if not okLC or type(LC) ~= "table" then LC = {} end

local ST = { done = false, running = false }

-- Marks a moment worth a screenshot: an outside watcher (the test runner on
-- the PC) captures the screen when this line appears in UE4SS.log.
local function Screenshot(name)
    U.Log("SELFTEST SCREENSHOT " .. name)
    if LC.SelfTestShots then
        -- the engine's own picture too (Saved/Screenshots), UI included
        U.Try("shot", function() U.KSL():ExecuteConsoleCommand(U.Pawn(), "shot showui", U.Controller()) end)
    end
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

-- Steps run one after another; each returns ok, detail and may ask for a wait
-- before the next: milliseconds, or a function polled every 0.5 s until it
-- returns true (at most 25 s). ok == "skip" runs the step without a report line.
local steps = {}
local function step(name, fn) table.insert(steps, { name = name, fn = fn }) end

step("player", function()
    local p, pc = U.Pawn(), U.Controller()
    local ok, mc = pcall(function() return p.CharacterMovement end)
    return p ~= nil and pc ~= nil and ok and U.Valid(mc),
        string.format("pawn %s, controller %s, movement %s", p and U.Name(p) or "-", pc and U.Name(pc) or "-",
            ok and U.Valid(mc) and U.Name(mc) or "-")
end)

step("game level loading", function()
    -- only looks things up: the level manager, its functions and every save point's level list
    local lm = Levels.Manager()
    if not lm then return false, "FS_LevelManager default object not found" end
    local fns = {}
    for _, f in ipairs({ "RunPriorityLoad", "ClearTriggerLevelLists", "IsProcessingLevelChanges" }) do
        local ok, fn = pcall(function() return lm[f] end)
        if not ok or fn == nil then table.insert(fns, f) end
    end
    local found, missing, seen = 0, {}, {}
    for _, s in ipairs(Data.spots or {}) do
        if not seen[s.l] then
            seen[s.l] = true
            if U.Asset(s.l) then found = found + 1 else table.insert(missing, s.l:match("([^.]+)$")) end
        end
    end
    local here = U.Location(U.Pawn())
    local spot = Levels.SpotNear(here)
    return #fns == 0 and #missing == 0,
        string.format("%d level lists found%s%s; busy %s; save point here: %s", found,
            #missing > 0 and (", missing " .. table.concat(missing, ", ")) or "",
            #fns > 0 and ("; missing functions " .. table.concat(fns, ", ")) or "",
            tostring(Levels.Busy()), spot and spot.n or "-")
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

step("counts match the game", function()
    -- the game's own counters in the save: walls and chests the mod must agree with
    local rows, why = Audit.CompareCounters()
    if not rows then return false, why end
    local ok, parts = true, {}
    for _, r in ipairs(rows) do
        ok = ok and r.mod == r.game
        table.insert(parts, string.format("%s: mod %d, game %s", r.cat, r.mod, tostring(r.game)))
    end
    return ok, table.concat(parts, "; ")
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

step("no damage just after a teleport", function()
    local p = U.Pawn()
    local okA, a = pcall(function() return p.bCanBeDamaged end)
    local okB, b = pcall(function() return p.HasPitInvincibility end)
    return Move.Protected() and okA and a == false and okB and b == true,
        string.format("bCanBeDamaged %s, HasPitInvincibility %s", tostring(okA and a), tostring(okB and b)), 7500
end)

step("damage protection ends", function()
    local p = U.Pawn()
    local ok, a = pcall(function() return p.bCanBeDamaged end)
    return not Move.Protected() and ok and a == true, "bCanBeDamaged " .. tostring(ok and a)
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
    ST.forcedBefore = Levels.forcedCount
    Move.TeleportTo(best)
    local spot = Levels.SpotFor(best)
    return true, string.format("%s in %s (%s), %.0f m away; the game loads the areas of save point %s", best.n, best.a,
        best.m, best._dist / 100, spot and spot.n or "- (none)"), 13000
end)

step("unloaded area loads and we land", function()
    local it = ST.farItem
    if not it then return true, "skipped" end
    local Levels = require("cm.levels")
    local loaded = Levels.IsLoaded(it.m)
    local byGame = Levels.forcedCount == ST.forcedBefore
    Screenshot("far_teleport")
    return loaded and not Move.flying, string.format("%s loaded: %s (%s), landed: %s, status: %s", it.m, tostring(loaded),
        byGame and "by the game's level manager" or "we had to force it", tostring(not Move.flying), tostring(Move.status)), 1500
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

-- Every hidden wall (install.ps1 -SelfTestWalls): teleport to each area that has
-- walls, read every loaded wall's own Opened flag and compare it with the mod.
-- Only reads: it opens nothing. Ends back where it started.
if LC.SelfTestWalls then
    -- SelfTestWalls = "720_SZ" checks only the walls whose id starts with it
    local only = type(LC.SelfTestWalls) == "string" and LC.SelfTestWalls or ""
    local walls = {}
    for _, it in ipairs(Data.items) do
        if it.c == "wall" and it.id:sub(1, #only) == only then table.insert(walls, it) end
    end
    table.sort(walls, function(a, b) return a.id < b.id end)
    ST.wallSeen, ST.wallHops, ST.wallForced = {}, 0, 0

    step("walls: start", function()
        ST.wallFrom = U.Location(U.Pawn())
        Audit.ReadWalls(ST.wallSeen)
        return "skip"
    end)
    for _, it in ipairs(walls) do
        step("walls: " .. it.id, function()
            if ST.wallSeen[it.id] ~= nil then return "skip" end -- already read while visiting a neighbour
            local forced = Levels.forcedCount
            ST.wallHops = ST.wallHops + 1
            Move.TeleportTo(it)
            local landedFor, started = 0, os.time()
            return "skip", nil, function()
                if Move.flying then return false end
                landedFor = landedFor + 1
                if landedFor < 3 then return false end -- let the walls restore their state
                if Levels.forcedCount > forced then ST.wallForced = ST.wallForced + 1 end
                local n = Audit.ReadWalls(ST.wallSeen)
                U.Log(string.format("SELFTEST walls: %s (%s) - %d walls loaded here, landed after %d s, %s", it.id, it.a,
                    n, os.time() - started,
                    Levels.forcedCount > forced and "we had to load the level" or "the game loaded the area"))
                if ST.wallSeen[it.id] == nil then
                    -- not read although we are there: show what the game has under that name
                    local name = it.id:match(":(.+)$")
                    U.Log(string.format("SELFTEST walls:   %s not read; level %s shown: %s", it.id, it.m,
                        tostring(Levels.IsLoaded(it.m))))
                    for _, w in ipairs(FindAllOf("SecretWall_C") or {}) do
                        if U.Valid(w) and U.Name(w) == name then
                            local ok, o = pcall(function() return w.Opened end)
                            U.Log("SELFTEST walls:   found " .. U.FullName(w) .. " Opened=" .. tostring(ok and o))
                        end
                    end
                end
                return true
            end
        end)
    end
    step("hidden walls vs the game", function()
        Audit.ReadWalls(ST.wallSeen)
        Progress.Refresh()
        local r = Audit.CompareWalls(ST.wallSeen)
        for _, m in ipairs(r.mismatches) do U.Log("SELFTEST wall differs: " .. m) end
        return #r.mismatches == 0 and #r.unseen == 0,
            string.format("%d/%d walls read (%d open in the game), %d differ from the mod%s; %d teleports, %d needed a forced load",
                r.seen, r.seen + #r.unseen, r.open, #r.mismatches,
                #r.unseen > 0 and (", never loaded: " .. table.concat(r.unseen, ", ")) or "", ST.wallHops, ST.wallForced)
    end)
    step("walls: back to the start", function()
        if not ST.wallFrom then return true, "skipped" end
        Move.backStack = { ST.wallFrom }
        Move.Back()
        return "skip", nil, function() return not Move.flying end
    end)
    step("back at the start", function()
        local d = ST.wallFrom and U.Dist(U.Location(U.Pawn()), ST.wallFrom) or 0
        return d < 300 and not Move.flying, string.format("%.0f units from the start", d)
    end)
end

-- Every area the game's fast travel can load (install.ps1 -SelfTestAreas):
-- teleport to one item in each sublevel and check that the game's level
-- manager showed it, and that it is still shown a moment after landing.
if LC.SelfTestAreas then
    local firstIn, maps = {}, {}
    for _, it in ipairs(Data.items) do
        if it.m and not firstIn[it.m] and Levels.SpotFor(it) then
            firstIn[it.m] = it
            table.insert(maps, it.m)
        end
    end
    table.sort(maps)
    ST.areaBad, ST.areaHops = {}, 0
    step("areas: start", function()
        ST.areaFrom = U.Location(U.Pawn())
        return "skip"
    end)
    for _, m in ipairs(maps) do
        local it = firstIn[m]
        step("areas: " .. m, function()
            local forced, started, landedFor = Levels.forcedCount, os.time(), 0
            ST.areaHops = ST.areaHops + 1
            Move.TeleportTo(it)
            return "skip", nil, function()
                if Move.flying then return false end
                landedFor = landedFor + 1
                if landedFor < 5 then return false end -- 2 s after landing: did the gates hide it again?
                local byGame, shown = Levels.forcedCount == forced, Levels.IsLoaded(m)
                if not byGame or not shown then table.insert(ST.areaBad, m) end
                local spot = Levels.SpotFor(it)
                U.Log(string.format("SELFTEST areas: %-22s via %-24s landed after %d s, %s, shown 2 s later: %s", m,
                    spot.n .. (spot.t and " (t)" or ""), os.time() - started,
                    byGame and "the game loaded it" or "WE HAD TO LOAD IT", tostring(shown)))
                return true
            end
        end)
    end
    step("areas the game loads", function()
        return #ST.areaBad == 0, string.format("%d areas, the game showed %d by itself%s", ST.areaHops,
            ST.areaHops - #ST.areaBad, #ST.areaBad > 0 and ("; not: " .. table.concat(ST.areaBad, ", ")) or "")
    end)
    step("areas: back to the start", function()
        Move.backStack = { ST.areaFrom }
        Move.Back()
        return "skip", nil, function() return not Move.flying end
    end)
end

-- Screenshot tour for the README (install.ps1 -SelfTestShots): only the tour runs.
if LC.SelfTestShots then
    for i = #steps, 1, -1 do steps[i] = nil end
    require("cm.showcase")(step, Screenshot, ST)
end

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
    if LC.SelfTestQuit then
        -- unattended run: close the game once the results are written
        U.After(4000, function()
            U.Log("SELFTEST quitting the game")
            U.Try("QuitGame", function() U.KSL():QuitGame(U.Pawn(), U.Controller(), 0, false) end)
        end)
    end
end

-- Waits `wait` (ms, or a function polled until true) and then calls `nextFn`.
local function After(wait, nextFn)
    if type(wait) ~= "function" then return U.After(wait or 300, nextFn) end
    local polled = 0
    local function poll()
        polled = polled + 1
        local ok, done = pcall(wait)
        if (ok and done) or not ok or polled >= 50 then return nextFn() end
        U.After(500, poll)
    end
    U.After(500, poll)
end

local function run(i)
    local s = steps[i]
    if not s then return finish() end
    local ok, res, detail, wait = pcall(s.fn)
    if not ok then
        report(false, s.name, "error: " .. tostring(res))
        wait = 500
    elseif res == "skip" then
        wait = wait or 0
    else
        report(res and true or false, s.name, detail)
    end
    After(wait, function() run(i + 1) end)
end

function ST.Start()
    if ST.running or ST.done then return end
    ST.running = true
    U.Log("SELFTEST starting (" .. #steps .. " checks)")
    Markers.Flash("Completionist self-test running - please don't touch the controls", 8)
    U.After(500, function() run(1) end)
end

return ST
