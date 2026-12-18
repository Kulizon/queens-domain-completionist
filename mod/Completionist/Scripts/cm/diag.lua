-- Diagnostics: writes what the mod can see to UE4SS.log (menu key D).
local U = require("cm.util")
local Data = require("qd_data")
local Progress = require("cm.progress")

local D = {}

local function line(k, v) U.Log(string.format("  %-22s %s", k, tostring(v))) end

function D.Dump()
    U.Log("---- diagnostics ----")
    line("data", string.format("%d items, game data version %s", #Data.items, Data.version))
    local p = U.Pawn()
    line("pawn", p and U.FullName(p) or "none")
    if p then
        local l = U.Location(p)
        if l then line("position", string.format("X %.0f Y %.0f Z %.0f", l.X, l.Y, l.Z)) end
        local ok, mc = pcall(function() return p.CharacterMovement end)
        line("movement", ok and U.Valid(mc) and (U.FullName(mc) .. " mode " .. tostring(mc.MovementMode)) or "no CharacterMovement")
    end
    local pc = U.Controller()
    line("controller", pc and U.FullName(pc) or "none")
    local gi = U.GameInstance()
    line("game instance", gi and U.FullName(gi) or "none")
    if gi then
        local ok, slot = pcall(function() return gi.ActiveSaveSlot end)
        line("ActiveSaveSlot", ok and U.Valid(slot) and U.FullName(slot) or ("not set " .. tostring(slot)))
    end
    Progress.Refresh()
    local _, have, total = Progress.Stats()
    line("progress", string.format("%d / %d from %s (%d saved states)%s", have, total, Progress.source, Progress.count,
        Progress.error and (" - " .. Progress.error) or ""))
    local rows, why = require("cm.audit").CompareCounters()
    for _, r in ipairs(rows or {}) do
        line("counted " .. r.cat, string.format("mod %d, game %s (%s)%s", r.mod, tostring(r.game), r.key,
            r.mod == r.game and "" or "  <-- differs"))
    end
    if not rows then line("game counters", why) end
    line("paused", U.IsPaused())
    for _, cls in ipairs({ "LevelStreamingDynamic", "LevelStreamingAlwaysLoaded", "LevelStreaming" }) do
        local all = FindAllOf(cls)
        if all then
            local loaded, names = 0, {}
            for _, ls in ipairs(all) do
                local ok, vis = pcall(function() return ls:IsLevelVisible() end)
                if ok and vis then
                    loaded = loaded + 1
                    local okn, n = pcall(function() return ls:GetLoadedLevel():GetOuter():GetFName():ToString() end)
                    table.insert(names, okn and n or U.Name(ls))
                end
            end
            line(cls, string.format("%d objects, %d visible: %s", #all, loaded, table.concat(names, ", ")))
        end
    end
    local pm = FindFirstOf("PauseMenu_C")
    if U.Valid(pm) then
        local ok, anchor = pcall(function() return pm.ContinueButton end)
        if ok and U.Valid(anchor) then
            local panel = anchor:GetParent()
            if U.Valid(panel) then
                local kids = {}
                for i = 0, panel:GetChildrenCount() - 1 do
                    local c = panel:GetChildAt(i)
                    table.insert(kids, U.Name(c))
                end
                line("pause menu panel", U.FullName(panel:GetClass()) .. ": " .. table.concat(kids, ", "))
            end
        end
    else
        line("pause menu", "not created yet")
    end
    U.Log("---- end ----")
end

return D
