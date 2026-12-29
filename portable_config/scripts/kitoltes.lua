-- Okos kitöltés: a filmbe égetett fekete sávokat a kijelzőn kívülre tolja, hogy a
-- képtartalom töltse ki a felületet. A sávokat a script-modules/savmero.lua méri ki
-- néhány másodperc alatt; az eredmény megmarad, másodszorra már azonnal a jó kép jön.
local utils = require "mp.utils"
package.path = mp.command_native({ "expand-path", "~~home/script-modules/?.lua" }) .. ";" .. package.path
local T = require("nyelv").t

local MODES = { "ki", "okos", "teljes" }
local NAMES = { ki = "Ki", okos = "Okos", teljes = "Teljes" }
-- Okos módban legfeljebb ennyit vág le a képből azért, hogy ne maradjon vékony csík.
local MAX_LOSS = 0.05
local FULL = { x1 = 0, y1 = 0, x2 = 1, y2 = 1 }
local STORE = mp.command_native({ "expand-path", "~~home/kitoltes.json" })
local METER = mp.command_native({ "expand-path", "~~home/script-modules/savmero.lua" })

local mode, cache = "okos", {}
local box, job = FULL, nil
local fresh = false                     -- új film, a sávjait még nem néztük meg
local sub_base, sub_set = nil, nil      -- a felirat eredeti és általunk beállított helye

do
    local f = io.open(STORE, "r")
    if f then
        local t = utils.parse_json(f:read("*a") or "")
        f:close()
        if type(t) == "table" then
            if NAMES[t.mod] then mode = t.mod end
            if type(t.filmek) == "table" then cache = t.filmek end
        end
    end
end

local function store()
    local f = io.open(STORE, "w")
    if f then
        -- Az üres táblát az mpv listának írná.
        f:write(utils.format_json({ mod = mode, filmek = next(cache) and cache or nil }))
        f:close()
    end
end

-- Amit mi állítottunk be. Ha más érték áll ott, a néző nagyított vagy mozgatta a képet
-- (jobbklikkes menü, Alt++, Alt+nyilak): ahhoz a film végéig nem nyúlunk.
local ours = { ["video-zoom"] = 0, ["video-pan-x"] = 0, ["video-pan-y"] = 0 }
local manual, base_state = false, nil

local function set(name, value)
    if math.abs(mp.get_property_number(name, 0) - value) > 1e-4 then mp.set_property_number(name, value) end
    ours[name] = mp.get_property_number(name, 0)
end

local function by_hand()
    -- A kitöltés (w, W, Fill) és az eredeti méret (Unscaled) váltása újraszámolást kér,
    -- a menü ilyenkor a nagyítást is nullázza.
    local state = mp.get_property("panscan", "") .. mp.get_property("video-unscaled", "")
    if state ~= base_state then
        base_state, manual = state, false
        return false
    end
    for name, value in pairs(ours) do
        if math.abs(mp.get_property_number(name, 0) - value) > 1e-4 then manual = true end
    end
    return manual
end

-- A képfelirat (Blu-ray, DVD) a képhez van rögzítve, gyakran épp a fekete sávba.
-- Annyival kerül feljebb, amennyi a kép aljából lelóg.
local function move_bitmap_sub(hidden)
    local codec = mp.get_property("current-tracks/sub/codec", "")
    local now = mp.get_property_number("sub-pos", 100)
    if now ~= sub_set then sub_base = now end
    local bitmap = codec:find("pgs") or codec:find("dvd") or codec:find("dvb") or codec:find("xsub")
    local want = bitmap and hidden > 0.005 and math.max(0, sub_base - hidden * 100) or sub_base
    if want ~= now then mp.set_property_number("sub-pos", want) end
    sub_set = mp.get_property_number("sub-pos", 100)
end

local function apply()
    local p = mp.get_property_native("video-dec-params")
    local d = mp.get_property_native("osd-dimensions")
    if not p or not p.w or not d or d.w == 0 or by_hand() then return end
    local w, h = p.dw or p.w, p.dh or p.h
    local turn = mp.get_property_number("video-params/rotate", p.rotate or 0) % 360
    if turn % 180 == 90 then w, h = h, w end

    -- Ekkora lenne a kép nélkülünk: teljes képkocka, a kézi kitöltéssel (w / W) együtt.
    local a, b = d.w / w, d.h / h
    local lo, hi = math.min(a, b), math.max(a, b)
    local base = lo + (hi - lo) * mp.get_property_number("panscan", 0)
    local scale, c = base, FULL
    local unscaled = mp.get_property("video-unscaled", "no") ~= "no"
    if mode ~= "ki" and not unscaled then
        -- A sávokat az elforgatatlan képen mértük.
        if turn == 0 then c = box end
        a, b = d.w / (w * (c.x2 - c.x1)), d.h / (h * (c.y2 - c.y1))
        local fit, fill = math.min(a, b), math.max(a, b)
        local full = mode == "teljes" and mp.get_property_native("fullscreen")
        scale = math.max(base, (full or 1 - fit / fill <= MAX_LOSS) and fill or fit)
    end
    local px, py = 0.5 - (c.x1 + c.x2) / 2, 0.5 - (c.y1 + c.y2) / 2
    if math.abs(px) < 0.004 then px = 0 end
    if math.abs(py) < 0.004 then py = 0 end
    set("video-zoom", math.log(scale / base) / math.log(2))
    set("video-pan-x", px)
    set("video-pan-y", py)
    move_bitmap_sub(unscaled and 0 or math.max(0, (1 - d.h / (h * scale)) / 2 + py))
end

local function key(path)
    local info = utils.file_info(path)
    return info and info.is_file and path:lower() .. "|" .. string.format("%.0f", info.size)
end

local function stop()
    if job then mp.abort_async_command(job) end
    job = nil
end

local function use(b)
    box = { x1 = b[1], y1 = b[2], x2 = b[3], y2 = b[4] }
    apply()
end

local function measure()
    stop()
    box = FULL
    apply()
    if mode == "ki" then return end
    local path = mp.get_property("path", "")
    local p = mp.get_property_native("video-dec-params")
    -- Csak helyi, valódi videó: kép, albumborító, netes adás és elforgatott felvétel nem.
    if not path:match("^%a:[/\\]") and not path:match("^\\\\") then return end
    if not p or not p.w or (p.rotate or 0) ~= 0 or mp.get_property_number("duration", 0) < 60 then return end
    if mp.get_property_native("current-tracks/video/image") then return end
    local k = key(path)
    if not k then return end
    if cache[k] then return use(cache[k]) end

    local this
    this = mp.command_native_async({
        name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { mp.command_native({ "expand-path", "~~exe_dir/GuineoPlayer.exe" }),
            "--no-config", "--load-scripts=no", "--terminal=no", "--vo=null", "--ao=null", "--aid=no", "--sid=no",
            "--hwdec=d3d11va-copy", "--pause", "--keep-open=yes", "--hr-seek=no", "--cache=no",
            "--script=" .. METER,
            "--vf=@sav:lavfi=[scale=960:-2:flags=area,format=gray,cropdetect=limit=0.1:round=2:reset=1:skip=0]",
            "--", path },
    }, function(ok, res)
        if job ~= this then return end         -- közben másik film indult
        job = nil
        local n, x1, y1, x2, y2 = (ok and res.stdout or ""):match("SAV (%d+) (%S+) (%S+) (%S+) (%S+)")
        -- Néhány képkockából még nem biztos, hogy tényleg sáv van a szélén.
        if not n or tonumber(n) < 6 then
            mp.msg.info("Nem sikerült megmérni a fekete sávokat, a teljes képkocka látszik.")
            return
        end
        cache[k] = { tonumber(x1), tonumber(y1), tonumber(x2), tonumber(y2) }
        store()
        use(cache[k])
    end)
    job = this
end

local function set_mode(m)
    if not NAMES[m] or m == mode then return end
    mode, manual, base_state = m, false, nil
    store()
    mp.set_property_native("user-data/kitoltes/mod", mode)
    measure()
end

mp.register_event("start-file", function() fresh, box, base_state = true, FULL, nil end)
mp.register_event("end-file", stop)
-- A képméret csak az első képkocka dekódolása után ismert.
mp.observe_property("video-dec-params", "native", function(_, p)
    if fresh and p and p.w then
        fresh = false
        measure()
    else
        apply()
    end
end)
for _, name in ipairs({ "osd-dimensions", "panscan", "fullscreen",
    "video-zoom", "video-pan-x", "video-pan-y", "video-unscaled", "video-params/rotate", "current-tracks/sub/codec" }) do
    mp.observe_property(name, "native", apply)
end

mp.register_script_message("set-mode", set_mode)
-- A menü Nagyítás / Alaphelyzet pontja: minden kézi állítás törlése.
mp.register_script_message("reset", function()
    mp.set_property("panscan", 0)
    mp.set_property("video-unscaled", "no")
    manual, base_state = false, nil
    apply()
end)
mp.add_key_binding(nil, "cycle", function()
    for i, m in ipairs(MODES) do
        if m == mode then
            set_mode(MODES[i % #MODES + 1])
            break
        end
    end
    mp.osd_message(T"Kitöltés: " .. T(NAMES[mode]))
end)
mp.set_property_native("user-data/kitoltes/mod", mode)
