-- Jobbklikkes menü: rövid, a lejátszó saját funkcióival és a beállított nyelven.
-- (Az mpv beépített menüjét a script-opts/select.conf kapcsolja ki.)
package.path = mp.command_native({ "expand-path", "~~home/script-modules/?.lua" }) .. ";" .. package.path
local L = require "nyelv"
local T = L.t
local get, num = mp.get_property_native, mp.get_property_number

local function item(title, cmd, key, checked, disabled)
    local state = {}
    if checked then state[#state + 1] = "checked" end
    if disabled then state[#state + 1] = "disabled" end
    -- Az & a menükben aláhúzást jelentene.
    return { title = (title:gsub("&", "&&")), cmd = cmd, shortcut = key, state = state }
end

-- Az érték állítása után a mostani érték a képen, a beállított nyelven.
local function tell(cmd, name, value)
    return "no-osd " .. cmd .. '; show-text "' .. name .. ": " .. value .. '"'
end

local LINE = { type = "separator" }

local function sub(title, list)
    return { title = title, type = "submenu", submenu = list, state = #list == 0 and { "disabled" } or {} }
end

local function clock(t)
    t = math.floor(t)
    if t >= 3600 then return string.format("%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) end
    return string.format("%d:%02d", t / 60, t % 60)
end

local function tracks(kind, prop)
    local out = {}
    for _, t in ipairs(get("track-list") or {}) do
        if t.type == kind then
            local parts = {}
            if t.lang then parts[#parts + 1] = t.lang:upper() end
            if t.title and t.title ~= "" then parts[#parts + 1] = t.title end
            if #parts == 0 then parts[1] = string.format(T"%d. sáv", t.id) end
            if kind == "audio" and t["demux-channel-count"] then
                local n = t["demux-channel-count"]
                parts[#parts + 1] = n == 6 and "5.1" or n == 8 and "7.1" or n == 2 and "2.0" or n .. ".0"
            end
            out[#out + 1] = item(table.concat(parts, "  ·  "), "no-osd set " .. prop .. " " .. t.id, nil,
                t.selected and (t["main-selection"] or 0) == 0)
        end
    end
    return out
end

local function subtitles()
    local out = tracks("sub", "sid")
    if #out == 0 then return out end
    table.insert(out, 1, item(T"Nincs felirat", "no-osd set sid no", nil, not get("sid")))
    for _, i in ipairs({ LINE,
        item(T"Nagyobb", tell("add sub-scale 0.1", T"Felirat", "${sub-scale}×")), item(T"Kisebb", tell("add sub-scale -0.1", T"Felirat", "${sub-scale}×")),
        item(T"Később (+0,1 mp)", tell("add sub-delay 0.1", T"Felirat", "${sub-delay}"), "x"), item(T"Előbb (−0,1 mp)", tell("add sub-delay -0.1", T"Felirat", "${sub-delay}"), "z"),
    }) do out[#out + 1] = i end
    return out
end

local function chapters()
    local out, now = {}, num("chapter", -1)
    for i, c in ipairs(get("chapter-list") or {}) do
        if i > 60 then break end
        local name = c.title and c.title ~= "" and c.title or string.format(T"%d. fejezet", i)
        out[i] = item(clock(c.time) .. "   " .. name, "no-osd set chapter " .. i - 1, nil, i - 1 == now)
    end
    return out
end

local function speeds()
    local out, now = {}, num("speed", 1)
    for _, s in ipairs({ 0.5, 0.75, 1, 1.25, 1.5, 2 }) do
        out[#out + 1] = item(math.floor(s * 100) .. "%", "no-osd set speed " .. s, nil, math.abs(now - s) < 0.01)
    end
    return out
end

local function picture()
    local level, fill = num("user-data/rtx/level", 4), get("user-data/kitoltes/mod")
    local quality, fills = {}, {}
    for i, name in ipairs({ "Kikapcsolva", "Takarékos", "Kiegyensúlyozott", "Szép", "Legszebb" }) do
        quality[i] = item(T(name), "script-message-to rtx set-level " .. i - 1, nil, i - 1 == level)
    end
    for i, f in ipairs({ { "ki", "Ki" }, { "okos", "Okos" }, { "teljes", "Teljes" } }) do
        fills[i] = item(T(f[2]), "script-message-to kitoltes set-mode " .. f[1], nil, f[1] == fill)
    end
    local ratio = num("video-aspect-override", -2)
    local function aspect(name, value, r)
        return item(name, "no-osd set video-aspect-override " .. value, nil,
            r and math.abs(ratio - r) < 1e-3 or not r and ratio < 0)
    end
    return {
        sub(T"Képminőség", quality), sub(T"Kitöltés", fills),
        sub(T"Nagyítás", {
            item(T"Alaphelyzet", "script-message-to kitoltes reset"), LINE,
            item(T"Nagyobb", "no-osd add video-zoom 0.1", "Alt++"), item(T"Kisebb", "no-osd add video-zoom -0.1", "Alt+-"),
        }),
        sub(T"Képarány", { aspect(T"Eredeti", "no"), aspect("16:9", "16:9", 16 / 9), aspect("4:3", "4:3", 4 / 3),
            aspect("2.39:1", "2.39", 2.39) }),
        LINE,
        item(T"Forgatás jobbra", "no-osd cycle-values video-rotate 90 180 270 0"),
        item(T"Forgatás balra", "no-osd cycle-values video-rotate 270 180 90 0"),
        LINE,
        item(T"Színátmenetek simítása", "no-osd cycle deband", "b", get("deband")),
        item(T"Csíkmentesítés", "no-osd set deinterlace " .. (get("deinterlace-active") and "no" or "yes"), "d", get("deinterlace-active")),
    }
end

local function sound()
    local devices, now = {}, get("audio-device")
    for _, d in ipairs(get("audio-device-list") or {}) do
        -- A többi meghajtó ugyanazokat az eszközöket sorolná fel újra.
        if d.name == "auto" or d.name:find("^wasapi/") then
            devices[#devices + 1] = item(d.name == "auto" and "Windows" or d.description,
                string.format("no-osd set audio-device %q", d.name), nil, d.name == now)
        end
    end
    return {
        item(T"Éjszakai hang", "script-binding ejszaka/toggle", "n", get("user-data/ejszaka/be")),
        item(T"Némítás", "no-osd cycle mute", "m", get("mute")), LINE,
        item(T"Később (+0,1 mp)", tell("add audio-delay 0.1", T"Hang", "${audio-delay}")), item(T"Előbb (−0,1 mp)", tell("add audio-delay -0.1", T"Hang", "${audio-delay}")), LINE,
        sub(T"Hangkimenet", devices),
    }
end

local function build()
    local idle = get("idle-active")
    local video = not idle and get("current-tracks/video") ~= nil
    local menu = {}
    local function add(i) menu[#menu + 1] = i end
    if not idle then
        add(item(get("pause") and T"Lejátszás" or T"Szünet", "cycle pause", "Space"))
        add(LINE)
    end
    add(item(T"Videó megnyitása", "script-binding megnyitas/open", "Ctrl+O"))
    add(item(T"Filmtár", "script-binding filmtar/library", "h"))
    add(item(T"Lejátszási lista", "script-binding panel/playlist", "Tab"))
    if not idle then
        add(LINE)
        add(sub(T"Hangsáv", tracks("audio", "aid")))
        add(sub(T"Felirat", subtitles()))
        add(sub(T"Fejezetek", chapters()))
        add(sub(T"Sebesség", speeds()))
        add(item(T"Ismétlés", "no-osd cycle-values loop-file inf no", "L", get("loop-file") == "inf" or get("loop-file") == true))
        add(LINE)
        if video then add(sub(T"Kép", picture())) end
        add(sub(T"Hang", sound()))
        if video then add(item(T"Képernyőkép", "screenshot", "s")) end
        add(item(T"Lejátszási adatok", "script-binding stats/display-stats-toggle", "I"))
    end
    add(LINE)
    add(item(T"Teljes képernyő", "cycle fullscreen", "f", get("fullscreen")))
    add(item(T"Mindig felül", "no-osd cycle ontop", nil, get("ontop")))
    add(item(T"Beállítások", "script-binding panel/settings", "c"))
    add(LINE)
    add(item(T"Kilépés", "quit", "q"))
    mp.set_property_native("menu-data", menu)
end

-- Egyszerre több minden változhat: elég a végén egyszer összerakni.
local timer
local function refresh()
    if timer then timer:kill() end
    timer = mp.add_timeout(0.05, build)
end

for _, p in ipairs({ "idle-active", "pause", "track-list", "sid", "chapter-list", "chapter", "speed", "loop-file",
    "user-data/rtx/level", "user-data/kitoltes/mod", "user-data/ejszaka/be", "video-aspect-override", "deband",
    "deinterlace-active", "mute", "audio-device", "audio-device-list", "fullscreen", "ontop" }) do
    mp.observe_property(p, "native", refresh)
end
L.on_change(refresh)
