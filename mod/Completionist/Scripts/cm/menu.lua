-- The Completionist screen, opened from the pause menu button or F1.
--   Mouse: click a category or an item; double-click an item to track /
--   untrack it, double-click a category to show / hide it in reveal (hidden
--   categories are greyed out); right-click an item to teleport; wheel scrolls.
--   Keys: Left / Right pick the list (categories or items), Up / Down browse
--   it, Enter teleports, Esc closes.
--   Bottom bar in the Settings menu's style: Reveal and Collected toggles,
--   Help, Go back, Close.
-- Built from the game's own UI pieces (see ui.lua).
local U = require("cm.util")
local UI = require("cm.ui")
local Config = require("config")
local Data = require("qd_data")
local Progress = require("cm.progress")
local Move = require("cm.movement")
local Markers = require("cm.markers")

local Menu = {
    open = false,
    cat = 1,              -- selected category index
    sel = 1,              -- selected item (index into the list)
    focus = "items",      -- "cats" or "items": the list Up / Down browse
    showCollected = true, -- collected items greyed out below the missing ones
    helpOpen = false,
    onClose = nil,        -- set by whoever opened it (pause menu)
    actions = {},         -- injected: Diag
}

-- Layout in HUD units (1920x1080).
local CAT_X, CAT_Y, CAT_W, CAT_VIEW_H, CAT_H = 150, 198, 552, 716, 60
local LIST_X, LIST_Y, LIST_W, LIST_H, ROW_H = 744, 264, 1026, 650, 68
local POOL = 110 -- item rows built once; the biggest category has 104 items
local BAR_Y, BAR_H = 930, 58
local DOUBLE_CLICK = 0.4

local root, w = nil, {}
local builtFor = nil
local list = {}
local missingCount = 0
local stats, have, total = {}, 0, 0
local pausedByUs = false
local cursorBefore = nil
local here = nil
local status = ""
local lastClick = { row = nil, t = -1 }
local lastCatClick = { row = nil, t = -1 }

local catIndex = {}
for i, c in ipairs(Data.categories) do catIndex[c.id] = i end

local HELP = {
    { "Teleport", "Right-click an item to land by it, with its area loaded as fast travel would (at hidden walls, on the side that opens). Stuck? F2." },
    { "Track", "Double-click an item. Its icon, distance and height stay on screen until you collect it. Double-click again to stop." },
    { "Reveal", "Shows the icons of the missing items in the area around you, through walls. Toggle it here or with Home in the game." },
    { "Categories", "Double-click a category to show or hide its items in reveal. Hidden categories are greyed out." },
    { "Free-fly", "F2. Fly where you look: WASD, Space up, Alt down, Shift faster, F2 lands. Areas may not load as you fly: to go far, teleport." },
    { "Lists", "Left / Right switch between categories and items, Up / Down browse, Enter teleports, Esc closes." },
}

-- shown under the total when there is no status message
local HINT = "Double-click: track / untrack       Right-click: teleport       F2: free-fly"

local function Now()
    local ok, t = pcall(function() return U.Statics():GetRealTimeSeconds(U.Pawn()) end)
    if ok and type(t) == "number" then return t end
    return os.clock()
end

local function Build(L)
    if U.Valid(root) then pcall(function() root:RemoveFromParent() end) end
    w = { rows = {}, cats = {} }
    local r, tree, c = UI.NewRoot("Menu")
    local X, Y, Len = function(v) return UI.X(L, v) end, function(v) return UI.Y(L, v) end, function(v) return UI.Len(L, v) end

    UI.Backdrop(L, tree, c)
    UI.Panel(L, tree, c, 110, 50, 1700, 980)

    UI.Text(L, tree, c, X(170), Y(78), "Completionist", { style = "xl" })
    w.medal = { UI.Icon(tree, c, X(1770), Y(70), Len(64), UI.Assets.notDone, 1, 0) }
    w.total = UI.Text(L, tree, c, X(1694), Y(86), "", { style = "big", justify = 2 })
    w.totalDone = UI.Text(L, tree, c, X(1694), Y(86), "", { style = "upgraded", justify = 2 })
    -- hint (or a status message) under the title, with room above and below
    w.status = UI.Text(L, tree, c, X(172), Y(138), "", { dim = true, width = Len(1520) })
    UI.HLine(L, tree, c, 150, 172, 1620)

    -- categories (scrolls)
    w.catScroll = UI.ScrollBox(L, tree, c, X(CAT_X), Y(CAT_Y), Len(CAT_W), Len(CAT_VIEW_H))
    local catW = CAT_W - 22
    for i, cat in ipairs(Data.categories) do
        local e = {}
        local cv = UI.New("CanvasPanel", tree, "CatCanvas")
        e.bar = UI.Rect(tree, cv, 0, 0, Len(catW), Len(CAT_H - 4), UI.Colors.focus)
        e.medal = UI.Icon(tree, cv, Len(6), Len(13), Len(34), UI.Assets.notDone)
        e.icon = UI.Icon(tree, cv, Len(46), Len(3), Len(52), cat.icon)
        e.name = UI.Text(L, tree, cv, Len(108), Len(17), cat.name, { width = Len(300) })
        e.count = UI.Text(L, tree, cv, Len(catW - 10), Len(17), "", { justify = 2 })
        e.btn = UI.HitButton(tree, nil, 0, 0, 0, 0, nil, cv)
        e.box = UI.New("SizeBox", tree, "CatRow")
        pcall(function() e.box:SetHeightOverride(Len(CAT_H)) end)
        pcall(function() e.box:SetWidthOverride(Len(catW)) end)
        e.box:SetContent(e.btn)
        w.catScroll:AddChild(e.box)
        w.cats[i] = e
    end
    UI.VLine(L, tree, c, 714, 194, 726)

    -- item list (scrolls)
    w.header = UI.Text(L, tree, c, X(LIST_X + 6), Y(190), "", { style = "big", width = Len(640) })
    w.headerCount = UI.Text(L, tree, c, X(LIST_X + LIST_W - 10), Y(196), "", { justify = 2, dim = true })
    UI.Text(L, tree, c, X(LIST_X + 80), Y(234), "ITEM", { dim = true })
    UI.Text(L, tree, c, X(LIST_X + 580), Y(234), "AREA", { dim = true })
    UI.Text(L, tree, c, X(LIST_X + LIST_W - 30), Y(234), "DISTANCE", { dim = true, justify = 2 })
    w.scroll = UI.ScrollBox(L, tree, c, X(LIST_X), Y(LIST_Y), Len(LIST_W), Len(LIST_H))
    local rowW = LIST_W - 30
    for i = 1, POOL do
        local e = {}
        local cv = UI.New("CanvasPanel", tree, "RowCanvas")
        e.bar = UI.Rect(tree, cv, 0, 0, Len(rowW), Len(ROW_H - 4), UI.Colors.focus)
        e.icon = UI.Icon(tree, cv, Len(8), Len(2), Len(60), "")
        e.tracked = UI.Image(tree, cv, Len(54), Len(42), Len(20), Len(20),
            { resource = UI.Get(UI.Assets.dot), tint = UI.Colors.gold })
        -- column widths from the real font: longest name ~350, longest area ("Tower of Knowledge") 256
        e.name = UI.Text(L, tree, cv, Len(80), Len(22), "", { width = Len(480) })
        e.area = UI.Text(L, tree, cv, Len(580), Len(22), "", { dim = true, width = Len(300) })
        e.dist = UI.Text(L, tree, cv, Len(rowW - 14), Len(22), "", { justify = 2 })
        e.btn = UI.HitButton(tree, nil, 0, 0, 0, 0, nil, cv)
        e.box = UI.New("SizeBox", tree, "Row")
        pcall(function() e.box:SetHeightOverride(Len(ROW_H)) end)
        pcall(function() e.box:SetWidthOverride(Len(rowW)) end)
        e.box:SetContent(e.btn)
        w.scroll:AddChild(e.box)
        w.rows[i] = e
    end

    -- bottom bar, Settings style
    w.reveal = UI.SettingsToggle(L, tree, c, X(150), Y(BAR_Y), "Reveal", Len(100), Len(190), Len(BAR_H))
    w.collected = UI.SettingsToggle(L, tree, c, X(470), Y(BAR_Y), "Collected", Len(130), Len(190), Len(BAR_H))
    -- flush with the right edge of the item list
    local right = LIST_X + LIST_W
    w.close = UI.MenuButton(L, tree, c, X(right - 200), Y(BAR_Y), Len(200), Len(BAR_H), "Close")
    w.back = UI.MenuButton(L, tree, c, X(right - 415), Y(BAR_Y), Len(200), Len(BAR_H), "Go back")
    w.help = UI.MenuButton(L, tree, c, X(right - 630), Y(BAR_Y), Len(200), Len(BAR_H), "Help")

    -- help panel (hidden until Help is clicked)
    w.helpWidgets = {}
    local function H(widget) table.insert(w.helpWidgets, widget) return widget end
    H(UI.Rect(tree, c, 0, 0, L.W / L.dpi, L.H / L.dpi, UI.Colors.shade))
    -- the pause menu's dark blue panel with the gold frame: plain and readable
    local hx, hy, hw, hh = 360, 190, 1200, 700
    local before = c:GetChildrenCount()
    UI.Panel(L, tree, c, hx, hy, hw, hh)
    for i = before, c:GetChildrenCount() - 1 do H(c:GetChildAt(i)) end
    H(UI.Text(L, tree, c, X(hx + 50), Y(hy + 36), "Help", { style = "big" }))
    H(UI.HLine(L, tree, c, hx + 40, hy + 76, hw - 80))
    for i, h in ipairs(HELP) do
        local y = hy + 108 + (i - 1) * 86
        H(UI.Text(L, tree, c, X(hx + 50), Y(y), h[1], { width = Len(200) }))
        local d = UI.Text(L, tree, c, X(hx + 260), Y(y), h[2], { width = Len(hw - 310) })
        pcall(function() d.AutoWrapText = true end)
        pcall(function() d.Slot:SetSize({ X = Len(hw - 310), Y = Len(70) }) end)
        H(d)
    end
    w.helpClose = UI.MenuButton(L, tree, c, X(hx + hw - 250), Y(hy + hh - 78), Len(200), Len(BAR_H), "Close")
    for _, k in ipairs({ "text", "btn" }) do H(w.helpClose[k]) end

    pcall(function() r.bIsFocusable = true end)
    r:AddToViewport(1000)
    root, builtFor = r, L.key
    Menu.L = L
end

local function catId() return Data.categories[Menu.cat].id end

local function Rebuild()
    local cid = catId()
    local missing = Progress.Missing(cid, here)
    missingCount = #missing
    list = missing
    if Menu.showCollected then
        local got = {}
        for _, it in ipairs(Progress.byCategory[cid] or {}) do
            if Progress.IsCollected(it) then
                it._dist = here and U.Dist(here, { X = it.x, Y = it.y, Z = it.z }) or 0
                got[#got + 1] = it
            end
        end
        table.sort(got, function(a, b) return a._dist < b._dist end)
        for _, it in ipairs(got) do list[#list + 1] = it end
    end
    Menu.sel = math.max(1, math.min(Menu.sel, #list))
end

local function ShowHelp(on)
    Menu.helpOpen = on
    for _, wd in ipairs(w.helpWidgets) do UI.Show(wd, on, false) end
    UI.Show(w.helpClose.btn, on, true)
end

local function Render()
    local pct = total > 0 and math.floor(have * 100 / total) or 0
    local allDone = total > 0 and have >= total
    local totalText = string.format("%d / %d   %d%%", have, total, pct)
    UI.SetText(w.total, allDone and "" or totalText)
    UI.SetText(w.totalDone, allDone and totalText or "")
    UI.SetIcon(w.medal[1], allDone and UI.Assets.done or UI.Assets.notDone)
    local src = Progress.source == "memory" and "" or (Progress.source == "save file"
        and "From your last save (the live read failed)" or ("Progress unavailable: " .. tostring(Progress.error)))
    UI.SetText(w.status, status ~= "" and status or (src ~= "" and src or HINT))

    local catBar = Menu.focus == "cats" and UI.Colors.focus or UI.Colors.focusDim
    local rowBar = Menu.focus == "items" and UI.Colors.focus or UI.Colors.focusDim
    for i, cat in ipairs(Data.categories) do
        local e = w.cats[i]
        local s = stats[cat.id] or { have = 0, total = 0 }
        UI.SetIcon(e.medal, (s.total > 0 and s.have >= s.total) and UI.Assets.done or UI.Assets.notDone)
        UI.SetText(e.count, string.format("%d/%d", s.have, s.total))
        UI.Show(e.bar, i == Menu.cat)
        if i == Menu.cat then UI.SetTint(e.bar, catBar) end
        -- hidden from reveal: greyed out
        local hidden = Markers.hiddenCats[cat.id] and true or false
        if e.greyed ~= hidden then
            e.greyed = hidden
            for _, part in ipairs({ e.medal, e.icon, e.name, e.count }) do UI.SetOpacity(part, hidden and 0.35 or 1) end
        end
    end

    local cat = Data.categories[Menu.cat]
    UI.SetText(w.header, cat.name)
    UI.SetText(w.headerCount, string.format("%d missing of %d", missingCount, (stats[cat.id] or {}).total or 0))
    for i = 1, POOL do
        local e = w.rows[i]
        local it = list[i]
        if it then
            UI.SetIcon(e.icon, Markers.IconPath(it))
            UI.SetText(e.name, it.n)
            UI.SetText(e.area, it.a ~= "" and it.a or it.m)
            UI.SetText(e.dist, it._dist and U.Meters(it._dist) or "")
            UI.Show(e.tracked, Markers.tracked == it)
            UI.SetOpacity(e.box, Progress.IsCollected(it) and 0.38 or 1)
            UI.Show(e.bar, i == Menu.sel)
            if i == Menu.sel then UI.SetTint(e.bar, rowBar) end
            UI.Show(e.box, true, true)
        else
            UI.Show(e.box, false)
        end
    end
    w.reveal:Set(Markers.reveal)
    w.collected:Set(Menu.showCollected)
end

local function ScrollToSelected()
    local e = w.rows[Menu.sel]
    if e then pcall(function() w.scroll:ScrollWidgetIntoView(e.box, false, 0, 0) end) end
end

local function ScrollToCategory()
    local e = w.cats[Menu.cat]
    if e then pcall(function() w.catScroll:ScrollWidgetIntoView(e.box, false, 0, 0) end) end
end

function Menu.IsOpen() return Menu.open end

function Menu.Open(fromPauseMenu)
    if Menu.open then return end
    local L = UI.Layout()
    if not L then
        U.Log("menu: viewport not ready")
        return
    end
    if not U.Valid(root) or builtFor ~= L.key then
        local ok, err = pcall(Build, L)
        if not ok then
            U.Log("could not build the menu: " .. tostring(err))
            return
        end
    end
    Progress.Refresh()
    stats, have, total = Progress.Stats()
    local p = U.Pawn()
    here = p and U.Location(p)
    if not Menu.visited then
        Menu.visited = true
        for i, c in ipairs(Data.categories) do
            local s = stats[c.id]
            if s and s.have < s.total then Menu.cat = i break end
        end
    end
    Menu.sel = 1
    -- carry over teleport messages (e.g. an area that did not load), not free-fly on / off
    status = (Move.status and not Move.status:find("^Free%-fly")) and Move.status or ""
    Rebuild()
    ShowHelp(false)
    Render()
    pcall(function() w.scroll:ScrollToStart() end)
    ScrollToCategory()
    UI.Show(root, true, true)

    local pc = U.Controller()
    pausedByUs = false
    if not fromPauseMenu and p and not U.IsPaused() then
        U.Try("pause", function() U.Statics():SetGamePaused(p, true) end)
        pausedByUs = true
    end
    if pc then
        U.Try("input mode", function() U.WBL():SetInputMode_UIOnlyEx(pc, root, 0) end)
        pcall(function()
            cursorBefore = pc.bShowMouseCursor
            pc.bShowMouseCursor = true
        end)
    end
    pcall(function() root:SetKeyboardFocus() end)
    Markers.hidden = true
    Menu.open = true
    Menu.fromPauseMenu = fromPauseMenu
    U.Log("menu opened (" .. (fromPauseMenu and "pause menu" or "hotkey") .. ")")
end

function Menu.Close()
    if not Menu.open then return end
    Menu.open = false
    Markers.hidden = false
    ShowHelp(false)
    UI.Show(root, false)
    local p, pc = U.Pawn(), U.Controller()
    if pc and cursorBefore ~= nil then
        local before = cursorBefore
        pcall(function() pc.bShowMouseCursor = before end)
    end
    cursorBefore = nil
    if pausedByUs and p then
        U.Try("unpause", function() U.Statics():SetGamePaused(p, false) end)
        if pc then U.Try("input mode", function() U.WBL():SetInputMode_GameOnly(pc) end) end
    end
    pausedByUs = false
    local cb = Menu.onClose
    Menu.onClose = nil
    if cb then pcall(cb) end
end

function Menu.Toggle()
    if Menu.open then Menu.Close() else Menu.Open(false) end
end

local function Selected() return list[Menu.sel] end

local function SetCat(i)
    Menu.cat = (i - 1) % #Data.categories + 1
    Menu.sel = 1
    Rebuild()
    pcall(function() w.scroll:ScrollToStart() end)
    ScrollToCategory()
end

local function Teleport(it)
    it = it or Selected()
    if not it then return false end
    Menu.Close()
    U.After(100, function() Move.TeleportTo(it) end)
    return true
end

local function ToggleTrack(it)
    it = it or Selected()
    if not it then return end
    if Markers.tracked == it then
        Markers.Track(nil)
        status = "Stopped tracking " .. it.n
    else
        Markers.Track(it)
        status = "Tracking " .. it.n
    end
end

local function GoBack()
    Menu.Close()
    U.After(100, Move.Back)
end

-- Shows / hides a category in reveal (remembered between sessions).
function Menu.ToggleCategory(i)
    local cat = Data.categories[i]
    local shown = Markers.ToggleCategory(cat.id)
    status = cat.name .. (shown and " shown in reveal" or " hidden from reveal")
end

local function Hovered(btn)
    local ok, h = pcall(function() return btn:IsHovered() end)
    return ok and h
end

local function RowUnderMouse()
    for i, e in ipairs(w.rows) do
        if list[i] and Hovered(e.btn) then return i end
    end
    return nil
end

-- Left click (from the UE4SS key bind): act on whatever is under the mouse.
function Menu.OnClick()
    if not Menu.open then return end
    if Menu.helpOpen then
        if Hovered(w.helpClose.btn) then ShowHelp(false) end
        return
    end
    status = ""
    if Hovered(w.reveal.btn) then
        Markers.ToggleReveal()
        return Render()
    elseif Hovered(w.collected.btn) then
        Menu.showCollected = not Menu.showCollected
        Rebuild()
        return Render()
    elseif Hovered(w.help.btn) then
        return ShowHelp(true)
    elseif Hovered(w.back.btn) then
        return GoBack()
    elseif Hovered(w.close.btn) then
        return Menu.Close()
    end
    local i = RowUnderMouse()
    if i then
        local t = Now()
        local double = lastClick.row == i and (t - lastClick.t) <= DOUBLE_CLICK
        lastClick = { row = i, t = double and -1 or t }
        Menu.sel, Menu.focus = i, "items"
        if double then ToggleTrack(list[i]) end
        return Render()
    end
    for ci, e in ipairs(w.cats) do
        if Hovered(e.btn) then
            local t = Now()
            local double = lastCatClick.row == ci and (t - lastCatClick.t) <= DOUBLE_CLICK
            lastCatClick = { row = ci, t = double and -1 or t }
            Menu.focus = "cats"
            if ci ~= Menu.cat then SetCat(ci) end
            if double then Menu.ToggleCategory(ci) end
            return Render()
        end
    end
end

-- Right click: teleport to the item under the mouse.
function Menu.OnRightClick()
    if not Menu.open or Menu.helpOpen then return end
    local i = RowUnderMouse()
    if i then
        Menu.sel = i
        Teleport(list[i])
    end
end

-- Keys the menu handles (UE4SS key names).
Menu.Keys = { "UP_ARROW", "DOWN_ARROW", "LEFT_ARROW", "RIGHT_ARROW", "PAGE_UP", "PAGE_DOWN", "HOME", "END",
    "RETURN", "F", "ESCAPE", "BACKSPACE", "D", "LEFT_MOUSE_BUTTON", "RIGHT_MOUSE_BUTTON" }

local function MoveIn(delta)
    if Menu.focus == "cats" then
        local n = #Data.categories
        local i = math.max(1, math.min(n, Menu.cat + delta))
        if i ~= Menu.cat then SetCat(i) end
    else
        local n = math.max(#list, 1)
        Menu.sel = math.max(1, math.min(n, Menu.sel + delta))
        ScrollToSelected()
    end
end

function Menu.OnKey(k)
    if not Menu.open then return end
    if k == "LEFT_MOUSE_BUTTON" then return Menu.OnClick() end
    if k == "RIGHT_MOUSE_BUTTON" then return Menu.OnRightClick() end
    if Menu.helpOpen then
        if k == "ESCAPE" or k == "BACKSPACE" or k == "RETURN" then ShowHelp(false) end
        return
    end
    status = ""
    if k == "ESCAPE" or k == "BACKSPACE" or k == Config.MenuKey then
        Menu.Close()
        return
    elseif k == "LEFT_ARROW" then
        Menu.focus = "cats"
    elseif k == "RIGHT_ARROW" then
        Menu.focus = "items"
    elseif k == "UP_ARROW" then
        MoveIn(-1)
    elseif k == "DOWN_ARROW" then
        MoveIn(1)
    elseif k == "PAGE_UP" then
        MoveIn(-8)
    elseif k == "PAGE_DOWN" then
        MoveIn(8)
    elseif k == "HOME" then
        MoveIn(-1000)
    elseif k == "END" then
        MoveIn(1000)
    elseif k == "RETURN" then
        if Menu.focus == "cats" then
            Menu.focus = "items"
        elseif Teleport() then
            return
        end
    elseif k == "F" then
        if Menu.focus == "cats" then Menu.ToggleCategory(Menu.cat) else ToggleTrack() end
    elseif k == "D" and Menu.actions.Diag then
        Menu.actions.Diag()
        status = "Diagnostics written to UE4SS.log"
    else
        return
    end
    Render()
end

-- Every frame while open: the switches turn green while the mouse is over them.
function Menu.Tick()
    if not Menu.open or not w.reveal then return end
    for _, t in ipairs({ w.reveal, w.collected }) do
        local ok, h = pcall(function() return t.btn:IsHovered() end)
        t:SetHover(ok and h and not Menu.helpOpen or false)
    end
end

-- For the self-test and tests.
function Menu.Widgets() return w, list end
function Menu.ShowHelp(on) ShowHelp(on) end

return Menu
