-- RTX-felskálázás az RTX Video SDK-val: a videót a GPU az ablak méretére skálázza.
-- Ha a videó legalább akkora, mint az ablak, vagy HDR-es, a szűrő kimarad.
-- Ha az SDK nem indul el, a driver beépített RTX-felskálázása veszi át.
package.path = mp.command_native({ "expand-path", "~~home/script-modules/?.lua" }) .. ";" .. package.path
local T = require("nyelv").t
local LABEL = "rtx"
local QUALITY = { "takarékos", "kiegyensúlyozott", "szép", "legszebb" }
local STORE = mp.command_native({ "expand-path", "~~home/rtx-minoseg.txt" })

-- Amíg az RTX méretez, az mpv saját méretezője csak a váltás pillanatában kell. Az
-- alapbeállítású viszont minden új méretnél akár egy másodpercig fordulna, és addig
-- állna a kép, ezért erre az időre egy gyorsan elkészülőt használunk.
local SCALER, FAST_SCALER = mp.get_property("scale"), "spline36"

local enabled = true
local use_sdk = true
local quality = 4
local failed = nil    -- az SDK hibája után: "driver" vagy "ki"
local current = nil   -- a most beállított szűrő leírása, nil = nincs
local timer = nil

local f = io.open(STORE, "r")
if f then
    local q = tonumber(f:read("*l") or "")
    if q and QUALITY[q] then quality = q end
    enabled = f:read("*l") ~= "ki"
    f:close()
end

-- Mekkorára nagyul a videó a megadott felületen; kitöltésnél és nagyításnál
-- (panscan, video-zoom) a kép nagyobb a felületnél, a széle lelóg.
local function fit(p, dw, dh)
    local w, h = p.dw or p.w, p.dh or p.h
    if (p.rotate or 0) % 180 == 90 then w, h = h, w end
    local a, b = dw / w, dh / h
    local lo, hi = math.min(a, b), math.max(a, b)
    return (lo + (hi - lo) * mp.get_property_number("panscan", 0)) * 2 ^ mp.get_property_number("video-zoom", 0)
end

local function wanted_scale()
    if not enabled then return nil, "kikapcsolva" end
    local p = mp.get_property_native("video-dec-params")
    local d = mp.get_property_native("osd-dimensions")
    if not p or not p.w or not d or d.w == 0 then return nil, "nincs videó" end
    if p.gamma == "pq" or p.gamma == "hlg" then return nil, "HDR videónál nem fut" end

    if mp.get_property("video-unscaled", "no") ~= "no" then return nil, "a videó eredeti méretben látszik" end

    local scale = fit(p, d.w, d.h)
    if scale <= 1.02 then return nil, "nem kell, a videó kitölti az ablakot" end
    return math.min(scale, 4)
end

-- Ablakban sokszor nem kell nagyítani, teljes képernyőn viszont igen. Ilyenkor a
-- szűrő 1-es léptékkel, a képet érintetlenül hagyva vár: az SDK így már a film
-- elején betölt, nem a teljes képernyőre váltáskor akasztja meg a képet.
local function may_need_later()
    if not enabled or not use_sdk or mp.get_property("video-unscaled", "no") ~= "no" then return false end
    local p = mp.get_property_native("video-dec-params")
    local dw, dh = mp.get_property_number("display-width", 0), mp.get_property_number("display-height", 0)
    if not p or not p.w or p.gamma == "pq" or p.gamma == "hlg" then return false end
    return fit(p, dw, dh) > 1.02
end

local function describe(scale)
    if use_sdk then
        return string.format("@%s:d3d11vpp=scaling-mode=rtx-sdk:rtx-quality=%d:scale=%.6f", LABEL, quality, scale)
    end
    return string.format("@%s:d3d11vpp=scaling-mode=nvidia:scale=%.6f", LABEL, scale)
end

local function publish()
    mp.set_property_native("user-data/rtx/level", enabled and quality or 0)
    mp.set_property_native("user-data/rtx/failed", current and failed or "")
    local want = current and failed ~= "ki" and FAST_SCALER or SCALER
    if mp.get_property("scale") ~= want then mp.set_property("scale", want) end
end

local function apply()
    local scale = wanted_scale() or (may_need_later() and 1) or nil
    if not scale then
        if current then mp.commandv("vf", "remove", "@" .. LABEL) end
        current = nil
        publish()
        return
    end
    if describe(scale) == current then return end
    -- A szűrő miatti méretváltás ne méretezze át az ablakot.
    mp.set_property_native("auto-window-resize", false)
    -- Azonos címkével a "vf add" helyben cseréli a régi szűrőt.
    failed = nil
    local ok = mp.commandv("vf", "add", describe(scale))
    if not ok and use_sdk then
        use_sdk = false
        mp.msg.warn("Az RTX Video SDK nem indult el, a driver felskálázását használom.")
        ok = mp.commandv("vf", "add", describe(scale))
    end
    if ok and not use_sdk then failed = "driver" end
    current = ok and describe(scale) or nil
    publish()
end

-- A szűrő a hibáit csak naplózza, ezért onnan tudjuk meg, mi fut valójában.
mp.enable_messages("warn")
mp.register_event("log-message", function(e)
    if e.text:find("using the driver's upscaler", 1, true) then
        failed = "driver"
    elseif e.text:find("Disabling filter " .. LABEL, 1, true) then
        failed = "ki"
    else
        return
    end
    publish()
end)

-- Átméretezés közben ne épüljön újra a szűrő minden képpontnál.
local fullscreen = nil
local function schedule()
    if timer then timer:kill() end
    -- Teljes képernyőre váltáskor egyből a végleges méret jön, nem kell kivárni.
    local fs = mp.get_property_native("fullscreen")
    local wait = fs ~= fullscreen and 0.05 or 0.3
    fullscreen = fs
    timer = mp.add_timeout(wait, apply)
end

local function show()
    local scale, reason = wanted_scale()
    if current and failed == "ki" then
        mp.osd_message(T"RTX: KI – a szűrő hibára futott")
    elseif current and scale then
        mp.osd_message(string.format(T"RTX: BE (%.2f×, %s)", scale,
            failed and T"tartalék: az illesztőprogram skáláz" or T"minőség: " .. T(QUALITY[quality])))
    else
        mp.osd_message(T"RTX: KI – " .. T(reason or "a szűrő nem indult el"))
    end
end

mp.observe_property("video-dec-params", "native", schedule)
mp.observe_property("osd-dimensions", "native", schedule)
mp.observe_property("panscan", "number", schedule)
mp.observe_property("video-zoom", "number", schedule)
mp.observe_property("video-unscaled", "string", schedule)
mp.register_event("end-file", function()
    mp.set_property_native("auto-window-resize", true)
end)

local function save()
    local out = io.open(STORE, "w")
    if out then out:write(quality, "\n", enabled and "be" or "ki", "\n"); out:close() end
end

mp.add_key_binding(nil, "toggle", function()
    enabled = not enabled
    save()
    publish()
    apply()
    show()
end)

-- A panel csúszkája: 0 = ki, 1-4 = minőség.
mp.register_script_message("set-level", function(n)
    n = tonumber(n)
    if not n or n < 0 or n > #QUALITY then return end
    enabled = n > 0
    if enabled then quality = n end
    save()
    publish()
    schedule()
end)

publish()
