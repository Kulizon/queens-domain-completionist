-- Minimal test framework: describe / it / assertions. Results in T.results.
local T = { results = {}, suite = "" }

function describe(name, fn)
    local prev = T.suite
    T.suite = (prev ~= "" and (prev .. " > ") or "") .. name
    fn()
    T.suite = prev
end

local beforeEach = {}
function before_each(fn) table.insert(beforeEach, fn) end

function it(name, fn)
    for _, b in ipairs(beforeEach) do b() end
    local ok, err = xpcall(fn, debug.traceback)
    table.insert(T.results, { suite = T.suite, name = name, ok = ok, err = (not ok) and tostring(err) or nil })
end

local function fmt(v)
    if type(v) == "string" then return string.format("%q", v) end
    return tostring(v)
end

function eq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%sexpected %s, got %s", msg and (msg .. ": ") or "", fmt(expected), fmt(actual)), 2)
    end
end

function truthy(v, msg)
    if not v then error((msg or "expected a truthy value") .. ", got " .. fmt(v), 2) end
end

function falsy(v, msg)
    if v then error((msg or "expected a falsy value") .. ", got " .. fmt(v), 2) end
end

function near(actual, expected, eps, msg)
    if type(actual) ~= "number" or math.abs(actual - expected) > (eps or 1e-6) then
        error(string.format("%sexpected %s +- %s, got %s", msg and (msg .. ": ") or "", fmt(expected), fmt(eps), fmt(actual)), 2)
    end
end

function contains(s, sub, msg)
    if type(s) ~= "string" or not s:find(sub, 1, true) then
        error(string.format("%sexpected %s to contain %s", msg and (msg .. ": ") or "", fmt(s), fmt(sub)), 2)
    end
end

function T.summary()
    local passed, failed = 0, 0
    for _, r in ipairs(T.results) do
        if r.ok then passed = passed + 1 else failed = failed + 1 end
    end
    return passed, failed
end

return T
