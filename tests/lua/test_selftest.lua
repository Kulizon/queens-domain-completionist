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
    end)
end)
