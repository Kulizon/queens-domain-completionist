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
    end)
end)
