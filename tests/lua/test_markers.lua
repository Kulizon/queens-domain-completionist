local M = require("ue4ss_mock")

local function load(opts)
    M.reset()
    M.unloadMod()
    package.loaded["qd_data"] = M.fakeData()
    local W = M.world(opts)
    return require("cm.markers"), W
end

local function shownImages()
    local out = {}
    for _, o in ipairs(M.objects) do
        if o.__class and o.__class.__name == "Image" and o.Visibility ~= 1 and o.__panel and o.Slot and o.Slot.Position then
            out[#out + 1] = o
        end
    end
    return out
end

local function shownIcons()
    local out = {}
    for _, img in ipairs(shownImages()) do
        local r = img.Brush.ResourceObject
        if r and r.__path:find("^/Game/Icons/") then out[#out + 1] = img end
    end
    return out
end

describe("reveal", function()
    it("shows the items' own icons over missing items in front of you", function()
        local MK = load()
        MK.SetReveal(true)
        MK.Tick()
        -- camera looks along +X with a 90 degree view: Skull A (1000,0,0) and Skull B (5000,0,500)
        -- are in front; the chest at 45 degrees sits on the screen edge and Egg A is beside you
        local icons = shownIcons()
        eq(#icons, 2)
        for _, img in ipairs(icons) do eq(img.Brush.ResourceObject.__path, "/Game/Icons/Skull.Skull") end
    end)
    it("makes close icons bigger than far ones", function()
        local MK = load()
        truthy(MK.IconSize(100) > MK.IconSize(5000))
        eq(MK.IconSize(0), 72)
        eq(MK.IconSize(100000), 34)
    end)
    it("skips categories hidden from reveal", function()
        local MK = load()
        MK.ToggleCategory("skull")
        MK.SetReveal(true)
        MK.Tick()
        eq(#shownIcons(), 0, "both skulls hidden")
    end)
    it("only shows items whose area is loaded", function()
        local MK, W = load()
        W.levels["100_GR"].__visible = false
        M.advance(1500)
        MK.SetReveal(true)
        MK.Tick()
        eq(#shownIcons(), 0)
    end)
    it("hides everything while the game is paused", function()
        local MK = load()
        MK.SetReveal(true)
        MK.Tick()
        M.paused = true
        MK.Tick()
        eq(#shownImages(), 0)
    end)
end)

describe("tracking", function()
    it("shows the tracked item's name, distance and height on its marker - no line under the compass", function()
        local MK = load()
        local Data = package.loaded["qd_data"]
        MK.Track(Data.items[2]) -- Skull B, 5000 ahead, 500 up
        MK.Tick()
        local label, compass
        for _, o in ipairs(M.objects) do
            if o.Text and o.Text:find("^Skull B") and o.Visibility ~= 1 then label = o.Text end
            if o.Text and o.Text:find("Skull B %-") then compass = o end
        end
        eq(label, "Skull B  50.2 m, 5 m above")
        eq(compass, nil)
    end)
    it("keeps the tracked label on screen at the edges", function()
        local MK = load()
        local Data = package.loaded["qd_data"]
        MK.Track(Data.items[3]) -- Skull C, far behind: pinned to an edge
        MK.Tick()
        local label
        for _, o in ipairs(M.objects) do
            if o.Text and o.Text:find("^Skull C  ") then label = o end
        end
        truthy(label, "label shown")
        local ax, x = label.Slot.Alignment.X, label.Slot.Position.X
        truthy((x > 960 and ax == 1) or (x < 960 and ax == 0), "label grows away from the edge it's pinned to")
        contains(label.Text, "(area not loaded)", "500_AUT isn't loaded in the test world")
    end)
    it("flashes short messages under the compass, right-aligned, then hides them", function()
        local MK = load()
        MK.Flash("Collected: Skull A", 2)
        MK.Tick()
        local line
        for _, o in ipairs(M.objects) do if o.Text == "Collected: Skull A" then line = o end end
        eq(line.Justification, 2)
        eq(line.Visibility, 3)
        M.advance(3000)
        MK.Tick()
        eq(line.Visibility, 1, "gone after a few seconds")
    end)
    it("pins items behind you to the screen edge", function()
        local MK, W = load()
        local L = require("cm.ui").Layout()
        local x, y, on = MK.Project(W.pc, L, { x = -5000, y = 100, z = 0 }, { X = 0, Y = 0, Z = 60 }, 0)
        falsy(on)
        truthy(x == 40 or x == 1920 - 40, "edge x " .. tostring(x))
        eq(y, 540)
    end)
    it("stops tracking once the item is collected", function()
        local MK, W = load()
        local Data = package.loaded["qd_data"]
        MK.Track(Data.items[1])
        table.insert(W.slot.SavableActorStates.__entries, { k = M.guid(Data.items[1].g[1]), v = 1 })
        MK.Slow()
        eq(MK.tracked, nil)
        contains(MK.message, "Collected: Skull A")
    end)
end)
