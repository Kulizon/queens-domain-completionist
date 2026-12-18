-- Sanity checks on the generated qd_data.lua (the real one).
describe("generated data", function()
    package.loaded["qd_data"] = nil
    local Data = require("qd_data")
    local cats = {}
    for _, c in ipairs(Data.categories) do cats[c.id] = c end

    it("has items in every category", function()
        local count = {}
        for _, it in ipairs(Data.items) do count[it.c] = (count[it.c] or 0) + 1 end
        for _, c in ipairs(Data.categories) do truthy((count[c.id] or 0) > 0, c.id) end
    end)
    it("has well-formed items", function()
        local ids = {}
        for _, it in ipairs(Data.items) do
            truthy(cats[it.c], "category " .. tostring(it.c))
            truthy(type(it.n) == "string" and it.n ~= "", "name of " .. it.id)
            truthy(type(it.x) == "number" and type(it.y) == "number" and type(it.z) == "number", "position of " .. it.id)
            truthy(#it.g > 0, "guids of " .. it.id)
            for _, g in ipairs(it.g) do truthy(g:match("^%x+$") and #g == 32, "guid " .. g) end
            falsy(ids[it.id], "duplicate id " .. it.id)
            ids[it.id] = true
        end
    end)
    it("matches the known totals of this game version", function()
        local count = {}
        for _, it in ipairs(Data.items) do count[it.c] = (count[it.c] or 0) + 1 end
        eq(count.skull, 69, "Strange Silver Etched Skulls")
        eq(count.egg, 50, "Orbewa eggs")
        eq(count.wall, 89, "the game's All Secret Doors challenge needs 89")
        eq(count.chest, 107, "chests + 3 Mimics (the game counts 108)")
    end)
    it("has a save point for every item whose area a level list loads", function()
        truthy(#Data.spots > 30, "save points: " .. #Data.spots)
        for _, s in ipairs(Data.spots) do
            truthy(s.l:match("^/Game/RuinsLevel/Maps/LevelLists/[%w_]+%.[%w_]+$"), "level list " .. s.l)
        end
        for _, it in ipairs(Data.items) do
            if it.m ~= "760_Dekanima" then truthy(Data.spots[it.s], "save point of " .. it.id) end
        end
    end)
    it("knows which switches open the hidden walls that don't save themselves", function()
        local walls = {}
        for _, it in ipairs(Data.items) do
            if it.ga then
                walls[it.id] = it
                eq(it.c, "wall", it.id)
                truthy(it.gn >= 1 and it.gn <= #it.ga, "switches needed for " .. it.id)
            end
        end
        eq(walls["100_GR:SecretWall6"].ga[1][1], "2E16531443954C5990073BB26D23EDE9", "opened by SecretWall5")
        eq(walls["420_MAUS_mid:SecretWall22"].gn, 4, "four runes")
    end)
    it("leaves out pickups that never appear in the game", function()
        for _, it in ipairs(Data.items) do
            falsy(it.id == "500_AUT:EnergyDagger_Pickup2" or it.id == "500_AUT:Vampire_Dagger_Pickup2", it.id)
        end
    end)
end)
