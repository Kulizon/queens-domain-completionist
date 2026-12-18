local M = require("ue4ss_mock")
local LC = require("layout_check")

local function load(opts, realData)
    M.reset()
    M.unloadMod()
    package.loaded["qd_data"] = (not realData) and M.fakeData() or nil
    local W = M.world(opts)
    local Menu = require("cm.menu")
    -- main.lua routes the mouse buttons to the menu
    M.keybinds["LEFT_MOUSE_BUTTON"] = { function() Menu.OnKey("LEFT_MOUSE_BUTTON") end }
    M.keybinds["RIGHT_MOUSE_BUTTON"] = { function() Menu.OnKey("RIGHT_MOUSE_BUTTON") end }
    return Menu, W
end

local function texts()
    local out = {}
    for _, o in ipairs(M.objects) do
        local n = o.__class and o.__class.__name
        if (n == "TextBlock" or n == "CommonTextBlock") and o.Text ~= "" and o.Visibility ~= 1 then out[#out + 1] = o.Text end
    end
    return table.concat(out, " | ")
end

local function click(btn, button)
    btn.__hovered = true
    M.press(button or "LEFT_MOUSE_BUTTON")
    btn.__hovered = false
end

describe("menu", function()
    it("opens: pauses, shows the mouse cursor, shows progress", function()
        local Menu, W = load({ collected = { "00000000000000000000000000000001" } })
        Menu.Open(false)
        truthy(Menu.IsOpen())
        eq(M.paused, true)
        eq(M.inputMode, "ui")
        eq(W.pc.bShowMouseCursor, true)
        local t = texts()
        contains(t, "Completionist")
        contains(t, "1 / 5   20%")
        contains(t, "Silver Skulls")
        contains(t, "2 missing of 3")
    end)
    it("lists missing items nearest first, then collected ones greyed out", function()
        local Menu = load({ collected = { "00000000000000000000000000000001" } })
        Menu.Open(false)
        local w, list = Menu.Widgets()
        eq(list[1].n, "Skull B")
        eq(list[2].n, "Skull C")
        eq(list[3].n, "Skull A", "collected one last")
        eq(w.rows[1].box.RenderOpacity, 1)
        truthy(w.rows[3].box.RenderOpacity < 0.5, "collected row greyed out")
        eq(w.rows[1].tag, nil, "no hidden / later column")
        falsy(texts():find("Hidden spot", 1, true))
        falsy(texts():find("Reach later", 1, true))
        eq(w.rows[4].box.Visibility, 1, "unused rows collapsed")
    end)
    it("uses the game's text styles (CommonTextBlock) for every text", function()
        local Menu = load()
        Menu.Open(false)
        local n, plain = 0, 0
        for _, o in ipairs(M.objects) do
            local c = o.__class and o.__class.__name
            if c == "CommonTextBlock" then
                n = n + 1
                truthy(o.Style and o.Style.__name:match("TextStyle_C$"), "style on " .. tostring(o.Text))
            elseif c == "TextBlock" then
                plain = plain + 1
            end
        end
        eq(plain, 0, "no plain text blocks")
        truthy(n > 100, "styled texts: " .. n)
    end)
    it("selects with a click, tracks with a double-click, teleports with a right-click", function()
        local Menu = load()
        local Markers = require("cm.markers")
        Menu.Open(false)
        local w = Menu.Widgets()
        click(w.rows[2].btn)
        eq(Menu.sel, 2)
        eq(w.rows[2].bar.Visibility, 3, "selection bar on row 2")
        M.advance(1000)
        click(w.rows[1].btn)
        M.advance(200)
        click(w.rows[1].btn)
        eq(Markers.tracked.n, "Skull A", "double-click tracks")
        eq(w.rows[1].tracked.Visibility, 3, "tracked mark on the row")
        truthy(Menu.IsOpen(), "tracking keeps the menu open")
        M.advance(1000)
        click(w.rows[1].btn)
        M.advance(100)
        click(w.rows[1].btn)
        eq(Markers.tracked, nil, "double-click again untracks")
        click(w.rows[2].btn, "RIGHT_MOUSE_BUTTON")
        falsy(Menu.IsOpen(), "right-click closes the menu...")
        M.advance(200)
        eq(M.last("K2_TeleportTo").loc.X, 5000, "...and teleports to that item")
    end)
    it("hides a category from reveal with a double-click (greyed out, remembered)", function()
        local Menu = load()
        local Markers = require("cm.markers")
        Menu.Open(false)
        local w = Menu.Widgets()
        click(w.cats[1].btn)
        M.advance(150)
        click(w.cats[1].btn)
        truthy(Markers.hiddenCats.skull, "double-click hides Silver Skulls from reveal")
        eq(Menu.cat, 1, "and keeps it selected")
        truthy(w.cats[1].name.RenderOpacity < 0.5, "greyed out")
        truthy(w.cats[1].icon.RenderOpacity < 0.5)
        eq(w.cats[2].name.RenderOpacity, 1)
        -- remembered: a fresh load reads it back
        M.unloadMod()
        package.loaded["qd_data"] = M.fakeData()
        truthy(require("cm.markers").hiddenCats.skull, "saved between sessions")
        -- F does the same for the focused category list
        Menu = require("cm.menu")
        Menu.Open(false)
        Menu.OnKey("LEFT_ARROW")
        Menu.OnKey("F")
        falsy(require("cm.markers").hiddenCats.skull, "F shows it again")
    end)
    it("shows the mouse hint at the top (unless there is a status message)", function()
        local Menu = load()
        Menu.Open(false)
        contains(texts(), "Double-click: track / untrack")
        contains(texts(), "Right-click: teleport")
        contains(texts(), "F2: free-fly")
        Menu.OnKey("F")
        contains(texts(), "Tracking Skull A")
    end)
    it("fits the help headings", function()
        local Menu = load()
        Menu.Open(false)
        Menu.ShowHelp(true)
        for _, o in ipairs(M.objects) do
            if o.__class.__name == "CommonTextBlock" and o.Visibility ~= 1 and o.Slot and o.Slot.AutoSize == false and o.Text ~= "" and not o.AutoWrapText then
                truthy(#o.Text * o.Font.Size * 0.8 <= o.Slot.Size.X + 1, "fits: " .. o.Text)
            end
        end
    end)
    it("selects a category by clicking it", function()
        local Menu = load()
        Menu.Open(false)
        local w = Menu.Widgets()
        click(w.cats[2].btn)
        eq(Menu.cat, 2)
        eq(Menu.focus, "cats")
        contains(texts(), "Orbewa Eggs")
        contains(texts(), "1 missing of 1")
    end)
    it("Left / Right pick the list, Up / Down browse it", function()
        local Menu = load()
        Menu.Open(false)
        eq(Menu.focus, "items")
        Menu.OnKey("DOWN_ARROW")
        eq(Menu.sel, 2, "Down moves in the item list")
        truthy(M.last("ScrollWidgetIntoView"), "keeps the selection in view")
        Menu.OnKey("LEFT_ARROW")
        eq(Menu.focus, "cats")
        Menu.OnKey("DOWN_ARROW")
        eq(Menu.cat, 2, "Down moves in the categories now")
        eq(Menu.sel, 1)
        local w = Menu.Widgets()
        near(w.cats[2].bar.Color.A, 0.5, 1e-6, "focused list: bright bar")
        near(w.rows[1].bar.Color.A, 0.2, 1e-6, "other list: dim bar")
        Menu.OnKey("RIGHT_ARROW")
        eq(Menu.focus, "items")
        Menu.OnKey("ESCAPE")
        falsy(Menu.IsOpen())
    end)
    it("has Settings-style toggles for reveal and collected", function()
        local Menu = load({ collected = { "00000000000000000000000000000001" } })
        local Markers = require("cm.markers")
        Menu.Open(false)
        local w = Menu.Widgets()
        local function grey(t) return math.abs(t.area.ColorAndOpacity.R - 0.362847) < 1e-6 end
        local function green(t) return math.abs(t.area.ColorAndOpacity.G - 0.611111) < 1e-6 end
        truthy(grey(w.reveal) and grey(w.collected), "both grey, although Collected is on")
        local knobOff = w.reveal.handleSlot.Position.X
        click(w.reveal.btn)
        truthy(Markers.reveal)
        truthy(w.reveal.handleSlot.Position.X > knobOff, "on: the knob moves to On")
        eq(w.reveal.onText.RenderOpacity, 1)
        Menu.Tick()
        truthy(grey(w.reveal), "still grey when the mouse isn't over it")
        w.reveal.btn.__hovered = true
        Menu.Tick()
        truthy(green(w.reveal), "green while the mouse is over it, like the game's switches")
        truthy(grey(w.collected))
        w.reveal.btn.__hovered = false
        Menu.Tick()
        truthy(grey(w.reveal), "grey again")
        click(w.collected.btn)
        eq(w.rows[3].box.Visibility, 1, "collected row hidden")
        falsy(w.collected.on)
    end)
    it("Help opens a panel that Esc closes; Go back and Close work", function()
        local Menu, W = load()
        Menu.Open(false)
        local w = Menu.Widgets()
        eq(w.helpClose.btn.Visibility, 1, "help hidden at first")
        click(w.help.btn)
        truthy(Menu.helpOpen)
        contains(texts(), "Right-click an item")
        contains(texts(), "Space up, Alt down")
        click(w.rows[1].btn)
        truthy(Menu.helpOpen, "clicks behind the help panel are ignored")
        Menu.OnKey("ESCAPE")
        falsy(Menu.helpOpen)
        truthy(Menu.IsOpen(), "Esc closes the help first")
        click(w.close.btn)
        falsy(Menu.IsOpen())
        eq(W.pc.bShowMouseCursor, false, "cursor restored")
        eq(M.paused, false)
    end)
    it("from the pause menu it leaves pausing to the game", function()
        local Menu = load()
        M.paused = true
        Menu.Open(true)
        eq(M.count("SetGamePaused"), 0)
        Menu.Close()
        eq(M.paused, true)
    end)
    it("is drawn with the game's own UI pieces", function()
        local Menu = load()
        Menu.Open(false)
        local w = Menu.Widgets()
        local used = {}
        local function use(br) if br and br.ResourceObject then used[br.ResourceObject.__path] = true end end
        local areas = 0
        for _, o in ipairs(M.objects) do
            use(o.Brush)
            if o.WidgetBarStyle then use(o.WidgetBarStyle.NormalThumbImage) end
            if o.__class and o.__class.__name == "UIArea_C" then areas = areas + 1 end
        end
        for _, path in ipairs({ "/Game/UI/UI_Style/UIBG_MI.UIBG_MI", "/Game/UI/UI_Style/GoldBoxChisel.GoldBoxChisel",
            "/Game/UI/UI_Style/GoldSpacerChisel.GoldSpacerChisel", "/Game/UI/UI_Style/SpacerChisel_Vertical_MI.SpacerChisel_Vertical_MI",
            "/Game/UI/UI_Style/ButtonStyles/ScrollThumbBar.ScrollThumbBar", "/Game/UI/UI_Elements/Toggle_Handle.Toggle_Handle",
            "/Game/UI/Menus/Challenges/Challenge_ico_Incomplete.Challenge_ico_Incomplete", "/Game/Icons/Skull.Skull" }) do
            truthy(used[path], "uses " .. path)
        end
        eq(areas, 2, "Settings switches (UIArea) for the two toggles")
        -- every button state is a flat colour on the game's white mask (no engine default texture)
        for _, b in ipairs({ w.help.btn, w.back.btn, w.close.btn, w.helpClose.btn, w.reveal.btn, w.collected.btn }) do
            for _, state in ipairs({ "Normal", "Hovered", "Pressed" }) do
                eq(b.WidgetStyle[state].ResourceObject.__path, "/Game/UI/Menus/StatusMenu/IconMasks/WhiteMask.WhiteMask", state)
            end
        end
        -- the right edge of the buttons lines up with the item list
        near(w.close.btn.Slot.Position.X + w.close.btn.Slot.Size.X, 1770, 0.01)
        -- one highlight for every button: the menus' green focus bar (switches turn their own background green)
        for _, b in ipairs({ w.help.btn, w.back.btn, w.close.btn, w.helpClose.btn }) do
            near(b.WidgetStyle.Hovered.TintColor.SpecifiedColor.G, 0.545139, 1e-6, "green hover")
            near(b.WidgetStyle.Hovered.TintColor.SpecifiedColor.A, 0.5, 1e-6)
        end
        for path in pairs(used) do
            falsy(path:find("/UI/Input/Images/"), "key prompt image " .. path)
            falsy(path:find("QuickSelectIcon") or path:find("Crosshair"), "no circles / diamonds in the menu: " .. path)
        end
    end)
end)

describe("menu layout (real data)", function()
    it("has no overlapping texts or icons in any category, on the main screen or in the help", function()
        local Menu = load({}, true)
        Menu.Open(false)
        local Data = require("qd_data")
        local w = Menu.Widgets()
        local problems = {}
        local function check(cv, what)
            for _, o in ipairs(LC.Overlaps(cv)) do problems[#problems + 1] = what .. ": " .. o end
        end
        check(w.header.__panel, "main screen")
        for _, e in ipairs(w.cats) do check(e.name.__panel, "category row") end
        Menu.OnKey("LEFT_ARROW")
        for i = 1, #Data.categories do
            if i > 1 then Menu.OnKey("DOWN_ARROW") end
            for _, row in ipairs(w.rows) do
                if row.box.Visibility ~= 1 then check(row.name.__panel, Data.categories[i].id) end
            end
        end
        eq(#problems, 0, table.concat(problems, "\n", 1, math.min(#problems, 15)))
    end)
end)

describe("help texts", function()
    it("each fits in its two lines (about 130 characters)", function()
        local src = io.open("mod/Completionist/Scripts/cm/menu.lua"):read("a")
        local n = 0
        for text in src:gmatch('{ "[^"]+", "([^"]+)" },') do
            n = n + 1
            truthy(#text <= 130, #text .. " characters: " .. text)
        end
        truthy(n >= 6, "found the help texts")
    end)
end)
