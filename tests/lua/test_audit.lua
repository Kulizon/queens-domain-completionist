local M = require("ue4ss_mock")

-- fake data with hidden walls: one that saves itself, one opened by two switches, one closed
local function wallData()
    local data = M.fakeData()
    table.insert(data.categories, { id = "wall", name = "Hidden Walls", icon = "" })
    for _, w in ipairs({
        { id = "100_GR:SecretWall3", g = "0000000000000000000000000000AA03", m = "100_GR" },
        { id = "100_GR:SecretWall6", g = "0000000000000000000000000000AA06", m = "100_GR",
          ga = { { "0000000000000000000000000000BB01" }, { "0000000000000000000000000000BB02" } }, gn = 2 },
        { id = "500_AUT:SecretWall9_5", g = "0000000000000000000000000000AA09", m = "500_AUT" },
    }) do
        table.insert(data.items, { c = "wall", n = "Hidden wall", m = w.m, a = "Isle", x = 0, y = 0, z = 0, r = 0, d = "",
            i = "", id = w.id, g = { w.g }, ga = w.ga, gn = w.gn, s = 1 })
    end
    return data
end

local function load(opts)
    M.reset()
    M.unloadMod()
    package.loaded["qd_data"] = wallData()
    M.world(opts)
    local Progress = require("cm.progress")
    Progress.Refresh()
    return require("cm.audit"), Progress
end

local OPEN = { "0000000000000000000000000000AA03", "0000000000000000000000000000BB01", "0000000000000000000000000000BB02" }

describe("audit: the game's counters", function()
    it("matches the mod's counts of walls and chests", function()
        local A = load({ collected = OPEN, counters = { TotalSecretDoorsOpened = 2, TotalChestsOpened = 0, TotalEggs = 7 } })
        local rows = A.CompareCounters()
        eq(#rows, 2)
        eq(rows[1].cat, "chest")
        eq(rows[1].game, 0)
        eq(rows[2].cat, "wall")
        eq(rows[2].mod, 2, "the switch-opened wall counts")
        eq(rows[2].game, 2)
    end)
    it("says when the counters can't be read", function()
        local A = load({ noSave = true })
        local rows, why = A.CompareCounters()
        falsy(rows)
        contains(why, "can't be read")
    end)
    it("shows up in the diagnostics, marked when it differs", function()
        load({ collected = OPEN, counters = { TotalSecretDoorsOpened = 5, TotalChestsOpened = 0 } })
        require("cm.diag").Dump()
        truthy(M.logged("counted wall%s+mod 2, game 5 %(TotalSecretDoorsOpened%)  <%-%- differs"))
        truthy(M.logged("counted chest%s+mod 0, game 0 %(TotalChestsOpened%)$"))
    end)
end)

describe("audit: hidden walls against their own state", function()
    it("reads the id of a wall from where it is placed", function()
        local A = load()
        eq(A.ItemId(M.wall("110_GR_dungeon", "SecretWall40_2", true)), "110_GR_dungeon:SecretWall40_2")
        local inst = M.new(M.classes["/Game/Blueprints/SecretWall.SecretWall_C"], "SecretWall23", {},
            "/Game/RuinsLevel/Maps/720_SZ_LIB_LevelInstance_1.720_SZ_LIB:PersistentLevel.SecretWall23")
        eq(A.ItemId(inst), "720_SZ_LIB:SecretWall23", "a level loaded as a renamed instance keeps its world name")
    end)
    it("finds no difference when the mod agrees with every loaded wall", function()
        local A = load({ collected = OPEN })
        M.wall("100_GR", "SecretWall3", true)
        M.wall("100_GR", "SecretWall6", true)
        M.wall("100_GR", "SomeOtherWall", true) -- not a counted wall: ignored
        local seen = {}
        eq(A.ReadWalls(seen), 2)
        local r = A.CompareWalls(seen)
        eq(#r.mismatches, 0)
        eq(r.seen, 2)
        eq(r.open, 2)
        eq(table.concat(r.unseen, ","), "500_AUT:SecretWall9_5", "its area wasn't loaded")
    end)
    it("lists the walls the mod gets wrong", function()
        local A = load({ collected = { "0000000000000000000000000000AA03", "0000000000000000000000000000BB01" } })
        M.wall("100_GR", "SecretWall6", true) -- open in the game, but only one of its two switches is saved
        M.wall("500_AUT", "SecretWall9_5", false)
        local seen = {}
        A.ReadWalls(seen)
        local r = A.CompareWalls(seen)
        eq(#r.mismatches, 1)
        eq(r.mismatches[1], "100_GR:SecretWall6 (game: open, mod: closed)")
    end)
    it("leaves out walls of levels the game keeps loaded but hidden (their state isn't restored yet)", function()
        local A = load({ collected = { "0000000000000000000000000000AA09" } })
        M.wall("500_AUT", "SecretWall9_5", false) -- 500_AUT is loaded, not shown
        local seen = {}
        eq(A.ReadWalls(seen), 0)
        eq(seen["500_AUT:SecretWall9_5"], nil)
    end)
    it("keeps a wall open once it was seen open", function()
        local A = load()
        local w = M.wall("100_GR", "SecretWall3", true)
        local seen = {}
        A.ReadWalls(seen)
        w.Opened = false -- e.g. read again before its level restored the state
        A.ReadWalls(seen)
        eq(seen["100_GR:SecretWall3"], true)
    end)
end)
