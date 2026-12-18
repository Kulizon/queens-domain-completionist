local M = require("ue4ss_mock")

describe("live self-test (against the mock)", function()
    it("runs every check once the player has been in the world for a while", function()
        M.reset()
        M.unloadMod()
        package.loaded["qd_data"] = M.fakeData()
        package.loaded["local_config"] = { SelfTest = true, SelfTestDelaySeconds = 3 }
        M.world({ collected = { "00000000000000000000000000000001" } })
        M.traceHit = true -- there is floor below after teleports
        dofile(SCRIPTS .. "/main.lua")
        for _ = 1, 120 do
            M.advance(500)
            M.frame(2)
        end
        local summary = M.logged("SELFTEST SUMMARY")
        truthy(summary, "self-test finished")
        local failed = {}
        for _, l in ipairs(M.logs) do
            if l:find("SELFTEST FAIL") then failed[#failed + 1] = l end
        end
        eq(#failed, 0, table.concat(failed, "\n"))
        eq(M.paused, false, "game unpaused afterwards")
        eq(M.count("QuitGame"), 0, "stays open unless asked")
        falsy(M.logged("walls:"), "the wall check only runs when asked")
    end)

    it("unattended: loads the save from the title, checks every hidden wall, then quits", function()
        M.reset()
        M.unloadMod()
        local data = M.fakeData()
        table.insert(data.categories, { id = "wall", name = "Hidden Walls", icon = "" })
        table.insert(data.items, { c = "wall", n = "Hidden wall", m = "100_GR", a = "Isle", x = 800, y = 0, z = 0, r = 0,
            d = "", i = "", id = "100_GR:SecretWall3", g = { "0000000000000000000000000000AA03" }, s = 1 })
        table.insert(data.items, { c = "wall", n = "Hidden wall", m = "500_AUT", a = "Ancient", x = -90000, y = 0, z = 0,
            r = 0, d = "", i = "", id = "500_AUT:SecretWall9_5", g = { "0000000000000000000000000000AA09" }, s = 2 })
        package.loaded["qd_data"] = data
        package.loaded["local_config"] = { SelfTest = true, SelfTestDelaySeconds = 3, SelfTestLoadSlot = 0,
            SelfTestLoadDelaySeconds = 2, SelfTestWalls = true, SelfTestQuit = true }
        local title = M.new(M.classes["/Game/UI/Title/TitleScreenUI.TitleScreenUI_C"], "TitleScreenUI_C_0")
        local W
        title.__onLoad = function()
            title.__destroyed = true
            W = M.world({ collected = { "00000000000000000000000000000001", "0000000000000000000000000000AA03" },
                counters = { TotalSecretDoorsOpened = 1, TotalChestsOpened = 0 } })
            M.wall("100_GR", "SecretWall3", true)
        end
        M.traceHit, M.levelManagerLoads = true, true
        dofile(SCRIPTS .. "/main.lua")
        local farWall
        for _ = 1, 400 do
            M.advance(500)
            M.frame(2)
            -- the far wall exists only once the game has loaded its level
            if W and W.levels["500_AUT"].__visible and not farWall then farWall = M.wall("500_AUT", "SecretWall9_5", false) end
            if M.count("QuitGame") > 0 then break end
        end
        eq(M.last("SaveSlotSelected").index, 0, "slot 0 picked on the title screen")
        truthy(M.logged("SELFTEST SUMMARY"), "self-test finished")
        local failed = {}
        for _, l in ipairs(M.logs) do
            if l:find("SELFTEST FAIL") then failed[#failed + 1] = l end
        end
        eq(#failed, 0, table.concat(failed, "\n"))
        truthy(M.logged("SELFTEST PASS hidden walls vs the game%s+2/2 walls read %(1 open in the game%), 0 differ"))
        truthy(M.logged("SELFTEST PASS counts match the game%s+chest: mod 0, game 0; wall: mod 1, game 1"))
        truthy(M.logged("SELFTEST walls: 500_AUT:SecretWall9_5 %(Ancient%) %- %d walls loaded here, landed after %d s, the game loaded the area"))
        truthy(M.logged("SELFTEST PASS back at the start"))
        eq(M.count("QuitGame"), 1, "closed the game at the end")
    end)

    it("visits every area fast travel loads and says who loaded it", function()
        M.reset()
        M.unloadMod()
        package.loaded["qd_data"] = M.fakeData()
        package.loaded["local_config"] = { SelfTest = true, SelfTestDelaySeconds = 3, SelfTestAreas = true }
        M.world({ collected = { "00000000000000000000000000000001" } })
        M.traceHit, M.levelManagerLoads = true, true
        dofile(SCRIPTS .. "/main.lua")
        for _ = 1, 400 do
            M.advance(500)
            M.frame(2)
            if M.logged("SELFTEST SUMMARY") then break end
        end
        local failed = {}
        for _, l in ipairs(M.logs) do
            if l:find("SELFTEST FAIL") then failed[#failed + 1] = l end
        end
        eq(#failed, 0, table.concat(failed, "\n"))
        truthy(M.logged("SELFTEST areas: 500_AUT%s+via Overlook %(t%)%s+landed after %d+ s, the game loaded it, shown 2 s later: true"))
        truthy(M.logged("SELFTEST PASS areas the game loads%s+2 areas, the game showed 2 by itself"))
    end)

    it("screenshot tour: sets up each scene, marks it and restores what it changed", function()
        M.reset()
        M.unloadMod()
        local data = M.fakeData()
        -- a cluster of missing items (chest, egg, skull), and a collected item 25 m away to look from
        local function add(c, id, x, y, guid)
            table.insert(data.items, { c = c, n = id, m = "100_GR", a = "Isle", x = x, y = y, z = 0, r = 0, d = "", i = "",
                id = "100_GR:" .. id, g = { guid }, s = 1 })
        end
        add("chest", "Chest1", 3500, 0, "0000000000000000000000000000CC01")
        add("egg", "Egg1", 3700, 0, "0000000000000000000000000000CC02")
        add("skull", "Skull1", 3600, 200, "0000000000000000000000000000CC03")
        add("key", "Key1", 6000, 0, "0000000000000000000000000000CC04")
        add("wall", "SecretWall1", 6000, 100, "0000000000000000000000000000CC05")
        package.loaded["qd_data"] = data
        package.loaded["local_config"] = { SelfTest = true, SelfTestDelaySeconds = 3, SelfTestShots = true }
        M.world({ collected = { "00000000000000000000000000000001", "0000000000000000000000000000CC04",
            "0000000000000000000000000000CC05" } })
        M.traceHit, M.levelManagerLoads = true, true
        dofile(SCRIPTS .. "/main.lua")
        local Markers = require("cm.markers")
        Markers.hiddenCats = { meal = true }
        for _ = 1, 400 do
            M.advance(500)
            M.frame(2)
            if M.logged("SELFTEST SUMMARY") then break end
        end
        local failed = {}
        for _, l in ipairs(M.logs) do
            if l:find("SELFTEST FAIL") then failed[#failed + 1] = l end
        end
        eq(#failed, 0, table.concat(failed, "\n"))
        for _, name in ipairs({ "reveal_1", "tracking_1", "menu_mixed", "menu_skulls", "help", "pausemenu" }) do
            truthy(M.logged("SELFTEST SCREENSHOT " .. name), name)
        end
        falsy(M.logged("SELFTEST PASS menu opens"), "only the tour runs")
        truthy(M.count("ExecuteConsoleCommand") >= 6, "the engine takes each picture too")
        eq(Markers.hiddenCats.meal, true, "hidden categories restored")
        eq(Markers.hiddenCats.wall, nil)
        truthy(M.logged("SELFTEST PASS shots: done"), "back at the start")
        truthy(M.logged("SELFTEST PASS shots: reveal 1%s+%d+ missing in Isle, seen from Key1 %(100_GR:Key1%)"),
            "looked at from a collected item, never from a hidden wall")
        truthy(M.logged("SELFTEST PASS shots: track 1%s+Chest1 %(100_GR:Chest1%) seen from Key1"))
        falsy(M.logged("turned collected"), "nothing changed")
    end)
end)
