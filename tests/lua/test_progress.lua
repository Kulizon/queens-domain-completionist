local M = require("ue4ss_mock")

-- Builds a minimal GVAS save like the game writes (FS_SaveSlot_C, UE 4.27).
local function fstr(s) return string.pack("<i4", #s + 1) .. s .. "\0" end
local function gvas(guids, opts)
    opts = opts or {}
    local b = "GVAS" .. string.pack("<i4i4", 2, 522) .. string.pack("<I2I2I2I4", 4, 27, 2, 0) .. fstr("++UE4+Release-4.27")
    b = b .. string.pack("<i4i4", 3, 1) .. string.rep("\1", 16) .. string.pack("<i4", 7)
    b = b .. fstr("/Game/Blueprints/SaveSystem/FS_SaveSlot.FS_SaveSlot_C")
    -- an unrelated property first
    b = b .. fstr("SomeInt") .. fstr("IntProperty") .. string.pack("<i4i4", 4, 0) .. "\0" .. string.pack("<i4", 42)
    local body = string.pack("<i4i4", 0, #guids)
    for _, g in ipairs(guids) do
        local a, bb, c, d = tonumber(g:sub(1, 8), 16), tonumber(g:sub(9, 16), 16), tonumber(g:sub(17, 24), 16), tonumber(g:sub(25, 32), 16)
        body = body .. string.pack("<I4I4I4I4", a, bb, c, d)
        if opts.structValues then
            body = body .. fstr("IsSet_1") .. fstr("BoolProperty") .. string.pack("<i4i4", 0, 0) .. "\1\0" .. fstr("None")
        else
            body = body .. string.pack("<i4", 1)
        end
    end
    b = b .. fstr("SavableActorStates") .. fstr("MapProperty") .. string.pack("<i4i4", #body, 0)
        .. fstr("StructProperty") .. fstr(opts.structValues and "StructProperty" or "IntProperty") .. "\0" .. body
    b = b .. fstr("None") .. string.pack("<i4", 0)
    return b
end

local function writeTemp(bytes)
    local path = os.tmpname()
    local f = assert(io.open(path, "wb"))
    f:write(bytes)
    f:close()
    return path
end

local function load(opts)
    M.reset()
    M.unloadMod()
    package.loaded["qd_data"] = M.fakeData()
    local W = M.world(opts)
    return require("cm.progress"), W
end

describe("progress: save file reader", function()
    it("reads GUID keys with int values", function()
        local P = load()
        local path = writeTemp(gvas({ "00000000000000000000000000000001", "FFFFFFFF80000000000000000000ABCD" }))
        local set, n = P.ReadSaveFile(path)
        os.remove(path)
        eq(n, 2)
        truthy(set["00000000000000000000000000000001"])
        truthy(set["FFFFFFFF80000000000000000000ABCD"], "high-bit GUID parts")
    end)
    it("skips struct values too", function()
        local P = load()
        local path = writeTemp(gvas({ "000000000000000000000000000000E1" }, { structValues = true }))
        local set, n = P.ReadSaveFile(path)
        os.remove(path)
        eq(n, 1)
        truthy(set["000000000000000000000000000000E1"])
    end)
    it("rejects files that aren't saves", function()
        local P = load()
        local path = writeTemp("not a save at all")
        local set, err = P.ReadSaveFile(path)
        os.remove(path)
        eq(set, nil)
        contains(err, "GVAS")
    end)
    if QD_SAVE and QD_SAVE ~= "" then
        it("reads the real save (" .. QD_SAVE:match("[^/\\]+$") .. ")", function()
            local P = load()
            local set, n = P.ReadSaveFile(QD_SAVE)
            truthy(set, tostring(n))
            truthy(n > 100, "states: " .. tostring(n))
        end)
    end
end)

describe("progress: live memory", function()
    it("reads collected GUIDs from ActiveSaveSlot, including negative int32 parts", function()
        local P = load({ collected = { "00000000000000000000000000000002", "FFFFFFFF80000000000000000000ABCD" } })
        truthy(P.Refresh())
        eq(P.source, "memory")
        eq(P.count, 2)
        local stats, have, total = P.Stats()
        eq(total, 5)
        eq(have, 2)
        eq(stats.skull.have, 2)
        eq(stats.egg.have, 0)
    end)
    it("counts an item with several GUIDs once any of them is saved", function()
        local P = load({ collected = { "000000000000000000000000000000C2" } })
        P.Refresh()
        local stats = P.Stats()
        eq(stats.chest.have, 1)
    end)
    it("falls back to the save file when there is no active slot", function()
        local P = load({ noSave = true })
        local path = writeTemp(gvas({ "000000000000000000000000000000E1" }))
        package.loaded["config"].SaveFile = path
        truthy(P.Refresh())
        os.remove(path)
        eq(P.source, "save file")
        contains(P.error, "ActiveSaveSlot")
        eq(P.Stats().egg.have, 1)
    end)
    it("reports why when nothing is readable", function()
        local P = load({ noSave = true })
        falsy(P.Refresh())
        contains(P.error, "ActiveSaveSlot")
        truthy(M.logged("progress unavailable"))
    end)
end)

describe("progress: hidden walls opened by switches", function()
    -- such a wall saves nothing itself; its levers / runes / the other wall do
    local function loadWall(collected)
        M.reset()
        M.unloadMod()
        local data = M.fakeData()
        data.items = {
            { c = "skull", n = "Wall", m = "100_GR", a = "Isle", x = 0, y = 0, z = 0, r = 0, d = "", i = "", id = "w1",
              g = { "000000000000000000000000000000A0" },
              ga = { { "000000000000000000000000000000A1" }, { "000000000000000000000000000000A2", "000000000000000000000000000000A3" } },
              gn = 2 },
        }
        package.loaded["qd_data"] = data
        M.world({ collected = collected })
        local P = require("cm.progress")
        P.Refresh()
        return P, data.items[1]
    end
    it("is open once enough of its switches are used", function()
        local P, wall = loadWall({ "000000000000000000000000000000A1", "000000000000000000000000000000A3" })
        truthy(P.IsCollected(wall), "both switches (the second one by its other GUID)")
    end)
    it("is still closed with too few switches", function()
        local P, wall = loadWall({ "000000000000000000000000000000A1" })
        falsy(P.IsCollected(wall), "one of two")
    end)
    it("is open when it saved its own state", function()
        local P, wall = loadWall({ "000000000000000000000000000000A0" })
        truthy(P.IsCollected(wall))
    end)
end)

describe("progress: lists", function()
    it("lists missing items nearest first", function()
        local P = load({ collected = { "00000000000000000000000000000001" } })
        P.Refresh()
        local miss = P.Missing("skull", { X = 0, Y = 0, Z = 0 })
        eq(#miss, 2)
        eq(miss[1].n, "Skull B")
        eq(miss[2].n, "Skull C")
        near(miss[1]._dist, math.sqrt(5000 ^ 2 + 500 ^ 2), 0.01)
    end)
    it("finds nearby missing items within a radius, capped", function()
        local P = load()
        P.Refresh()
        local near1 = P.Nearby({ X = 0, Y = 0, Z = 0 }, 2500, 10)
        local names = {}
        for _, it in ipairs(near1) do names[#names + 1] = it.n end
        eq(table.concat(names, ","), "Chest,Skull A,Egg A")
        eq(#P.Nearby({ X = 0, Y = 0, Z = 0 }, 2500, 2), 2)
    end)
end)
