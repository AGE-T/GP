-- Beégetett fekete sávok mérése. A kitoltes.lua indítja egy második, láthatatlan
-- lejátszóban: az a film több pontján belenéz a képbe, és a képtartalom közös
-- határait (0-1 közötti arányban) a kimenetre írja. A futó filmet nem zavarja.
local COUNT, FROM, TO = 24, 0.04, 0.92
local W = 960
local i, n, H = 0, 0, nil
local x1, y1, x2, y2 = 1, 1, 0, 0
local waiting, guard = false, nil

local function finish()
    if n > 0 then
        io.stdout:write(string.format("SAV %d %.5f %.5f %.5f %.5f\n", n, x1, y1, x2, y2))
        io.stdout:flush()
    end
    mp.command("quit")
end

local function next_point()
    if guard then guard:kill() end
    i = i + 1
    local len = mp.get_property_number("duration", 0)
    if i > COUNT or len <= 0 then return finish() end
    waiting = true
    -- Egy hibás pont ne állítsa meg a mérést.
    guard = mp.add_timeout(4, next_point)
    mp.commandv("seek", len * (FROM + (TO - FROM) * (i - 1) / (COUNT - 1)), "absolute+keyframes")
end

local function sample()
    local m = mp.get_property_native("vf-metadata/sav") or {}
    local p = mp.get_property_native("video-out-params")
    local function g(k) return tonumber(m["lavfi.cropdetect." .. k]) end
    local a, b, c, d = g("x1"), g("x2"), g("y1"), g("y2")
    if not (p and p.h and a and b and c and d) then return end
    -- Sötét vagy szinte üres képkockából nem derül ki, hol a kép széle.
    if b - a < W * 0.4 or d - c < p.h * 0.3 then return end
    n = n + 1
    x1, x2 = math.min(x1, a / W), math.max(x2, (b + 1) / W)
    y1, y2 = math.min(y1, c / p.h), math.max(y2, (d + 1) / p.h)
end

mp.register_event("playback-restart", function()
    if waiting then
        waiting = false
        sample()
    end
    next_point()
end)
mp.register_event("end-file", function(e) if e.reason ~= "quit" then finish() end end)
