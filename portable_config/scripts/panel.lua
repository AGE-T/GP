-- Lejátszási lista és beállítások a videó felett, az mpv vezérlősávjának
-- stílusában (áttetsző fekete, fehér szöveg), légegérhez méretezett sorokkal.
local utils = require "mp.utils"
package.path = mp.command_native({ "expand-path", "~~home/script-modules/?.lua" }) .. ";" .. package.path
local R = require "rajz"
local L = require "nyelv"
local T = L.t
local I, box, text, zone, button = R.icons, R.box, R.text, R.zone, R.button
local width, hit, track, clamp, mouse, H = R.width, R.hit, R.track, R.clamp, R.mouse, R.H

local ROW, HEAD, FOOT, PAD = 68, 72, 76, 20
local FAILED = {
    driver = "Tartalék mód: az illesztőprogram skálázza a képet",
    ki = "Az RTX-javítás hibára futott, eredeti kép látszik",
}
local LEVELS = {
    { "Kikapcsolva",     "Eredeti kép, RTX-javítás nélkül" },
    { "Takarékos",       "Enyhe javítás, alig terheli a videókártyát" },
    { "Kiegyensúlyozott", "Szebb kép, mérsékelt terheléssel" },
    { "Szép",            "Éles, tiszta kép" },
    { "Legszebb",        "A legjobb képminőség, nagyobb terheléssel" },
}
local FILL = {
    { "ki",     "Ki",     "A teljes képkocka látszik, a beégetett fekete sávokkal" },
    { "okos",   "Okos",   "Eltünteti a beégetett fekete sávokat, a képből alig vág" },
    { "teljes", "Teljes", "Teljes képernyőn sáv sosem marad, de a kép széle lelóghat" },
}
local STORE = mp.command_native({ "expand-path", "~~home/panel.conf" })

local HISTORY_MAX = 200
local view = nil              -- nil, "list" vagy "settings"
local tab = "queue"           -- a lista füle: "queue" (lejátszási lista) vagy "recent"
local recent = {}             -- korábbi videók, legfrissebb elöl
local idle = false
local came_from_list = false
local sel, top = 1, 1         -- kijelölt sor, legfelső látható sor (1-től)
local set_sel = 1
local close_on_play = true
local pressed, dragging = nil, false
local saved = {}
local library = false         -- a filmtár (filmtar.lua) van elöl
local overlay = mp.create_osd_overlay("ass-events")
local render, open_view, close

do
    local f = io.open(STORE, "r")
    if f then
        close_on_play = not f:read("*a"):find("bezaras=nem", 1, true)
        f:close()
    end
end

local function store()
    local f = io.open(STORE, "w")
    if f then
        f:write("bezaras=", close_on_play and "igen" or "nem", "\n")
        f:close()
    end
end

---------------------------------------------------------------- korábbi videók
-- Az mpv naplójából (save-watch-history), soronként egy JSON: time, path, title.

local function history_path()
    return mp.command_native({ "expand-path", mp.get_property("options/watch-history-path") })
end

local function load_recent()
    recent = {}
    local f = io.open(history_path(), "r")
    if not f then return end
    local all, seen = {}, {}
    for line in f:lines() do
        local e = utils.parse_json(line)
        if type(e) == "table" and type(e.path) == "string" then all[#all + 1] = e end
    end
    f:close()
    for i = #all, 1, -1 do
        local e = all[i]
        if not seen[e.path] and #recent < HISTORY_MAX then
            seen[e.path] = true
            recent[#recent + 1] = { filename = e.path, title = e.title }
        end
    end
end

local function forget(path)
    local f = io.open(history_path(), "r")
    if not f then return end
    local keep = {}
    for line in f:lines() do
        local e = utils.parse_json(line)
        if type(e) ~= "table" or e.path ~= path then keep[#keep + 1] = line .. "\n" end
    end
    f:close()
    f = io.open(history_path(), "w")
    if not f then return end
    f:write(table.concat(keep))
    f:close()
    load_recent()
end

-- Leválasztott meghajtó vagy törölt fájl. Hálózati útvonalat nem ellenőrzünk,
-- mert egy alvó gép másodpercekre megakasztaná a felületet.
local function missing(item)
    if item.missing == nil then
        local p = item.filename
        item.missing = p:match("^%a:[/\\]") ~= nil and utils.file_info(p) == nil
    end
    return item.missing
end

-- Az aktuális fül elemei.
local function playlist()
    if tab == "recent" then return recent end
    return mp.get_property_native("playlist") or {}
end

local function name_of(item)
    if item.title and item.title ~= "" then return item.title end
    local _, file = utils.split_path(item.filename)
    return file ~= "" and file or item.filename
end

---------------------------------------------------------------- rajzolás

local function frame(w, h, title)
    local sw = width()
    local x1 = (sw - w) / 2
    local y1 = (H - h) / 2
    box(x1, y1, x1 + w, y1 + h, "000000", 0x38, 12)
    zone("panel", x1, y1, x1 + w, y1 + h, nil)
    if title then text(x1 + PAD, y1 + HEAD / 2, 4, 30, title, { bold = true }) end
    button("close", x1 + w - 62, y1 + 11, x1 + w - 12, y1 + 61, I.close, nil, function() close() end)
    return x1, y1
end

local function visible_rows() return 7 end

local function play(index)
    if tab == "recent" then
        local item = recent[index]
        if not item then return end
        item.missing = nil
        if missing(item) then return end
        mp.commandv("loadfile", item.filename)
    else
        mp.commandv("playlist-play-index", index - 1)
    end
    mp.set_property_native("pause", false)
    if close_on_play then close() end
end

local function remove(index)
    if tab == "recent" then
        if recent[index] then forget(recent[index].filename) end
    else
        mp.commandv("playlist-remove", index - 1)
    end
    render()
end

local function set_tab(name)
    tab = name
    if tab == "recent" then
        load_recent()
        sel, top = 1, 1
    else
        sel = math.max(1, mp.get_property_number("playlist-pos-1", 1))
        top = sel - 3
    end
    render()
end

local function scroll(n)
    top = clamp(top + n, 1, math.max(1, #playlist() - visible_rows() + 1))
end

local function draw_list()
    local items, rows = playlist(), visible_rows()
    sel = clamp(sel, 1, math.max(1, #items))
    top = clamp(top, 1, math.max(1, #items - rows + 1))
    local w = math.min(1000, width() - 40)
    local h = HEAD + rows * ROW + FOOT
    local pos = tab == "queue" and mp.get_property_number("playlist-pos-1", 0) or 0
    local x1, y1 = frame(w, h)
    R.tab("tab_queue", x1 + 12, y1 + 11, 330, pos > 0
        and string.format(T"Lejátszási lista  %d / %d", pos, #items) or T"Lejátszási lista",
        tab == "queue", function() set_tab("queue") end)
    R.tab("tab_recent", x1 + 350, y1 + 11, 240, T"Korábbi videók", tab == "recent", function() set_tab("recent") end)
    local scrollable = #items > rows
    local rx2 = x1 + w - (scrollable and 74 or 12)

    if #items == 0 then
        text(x1 + w / 2, y1 + HEAD + rows * ROW / 2, 5, 26, tab == "recent" and T"Itt jelennek meg a megnézett videóid"
            or T"A lista üres – adj hozzá videókat", { alpha = 0x40 })
    end
    for i = top, math.min(#items, top + rows - 1) do
        local item = items[i]
        local y = y1 + HEAD + (i - top) * ROW
        local cy = y + ROW / 2
        zone("row" .. i, x1 + 12, y, rx2, y + ROW, function() play(i) end)
        if i == sel then box(x1 + 12, y + 2, rx2, y + ROW - 2, "FFFFFF", 0xC0, 8) end
        local now = item.current or i == pos
        local gone = tab == "recent" and missing(item)
        if now then
            text(x1 + 42, cy, 5, 24, I.play, { icon = true })
        else
            text(x1 + 42, cy, 5, 22, tostring(i), { alpha = 0x60 })
        end
        text(x1 + 74, cy, 4, 27, name_of(item),
            { bold = now, alpha = gone and 0x90 or 0, clip = { x1 + 74, y, rx2 - (gone and 260 or 66), y + ROW } })
        if gone then text(rx2 - 72, cy, 6, 20, T"nem elérhető", { alpha = 0x70 }) end
        if i == sel then
            local hover = zone("del" .. i, rx2 - 60, y + 6, rx2 - 6, y + ROW - 6, function() remove(i) end)
            text(rx2 - 33, cy, 5, 22, I.remove, { icon = true, alpha = hover and 0 or 0x70 })
        end
    end
    if scrollable then
        R.scrollbar(x1 + w - 62, y1 + HEAD, rows * ROW, #items, rows, top, function(n) scroll(n * 3) end)
    end
    local by = y1 + h - FOOT + 12
    if tab == "recent" then
        button("open", x1 + 12, by, x1 + 262, by + 52, I.folder, T"Videó megnyitása", function()
            mp.commandv("script-binding", "megnyitas/open")
        end)
    else
        button("add", x1 + 12, by, x1 + 262, by + 52, I.add, T"Videók hozzáadása", function()
            mp.commandv("script-binding", "megnyitas/add")
        end)
    end
    button("library", x1 + 274, by, x1 + 434, by + 52, I.library, T"Filmtár", function()
        close()
        mp.commandv("script-binding", "filmtar/library")
    end)
    button("gear", x1 + w - 202, by, x1 + w - 12, by + 52, I.gear, T"Beállítások", function()
        came_from_list = true
        open_view("settings")
    end)
end

local function level() return mp.get_property_number("user-data/rtx/level", 4) end

local function set_level(n)
    n = clamp(n, 0, 4)
    if n ~= level() then mp.commandv("script-message-to", "rtx", "set-level", tostring(n)) end
end

local slider = { x1 = 0, x2 = 1 }

local function slide()
    set_level(math.floor((mouse.x - slider.x1) / (slider.x2 - slider.x1) * 4 + 0.5))
end

local function toggle_close()
    close_on_play = not close_on_play
    store()
end

local function fill_index()
    local now = mp.get_property_native("user-data/kitoltes/mod")
    for i, f in ipairs(FILL) do if f[1] == now then return i end end
    return 2
end

local function set_fill(i)
    mp.commandv("script-message-to", "kitoltes", "set-mode", FILL[clamp(i, 1, #FILL)][1])
end

local function step_language(n)
    for i, l in ipairs(L.LIST) do
        if l[1] == L.code() then return L.set(L.LIST[clamp(i + n, 1, #L.LIST)][1]) end
    end
end

local function toggle_night() mp.commandv("script-binding", "ejszaka/toggle") end

-- Kapcsolós sor: név, magyarázat, jobb szélen a kapcsoló.
local function switch(id, index, x1, y, w, name, note, on, action)
    if set_sel == index then box(x1 + 12, y, x1 + w - 12, y + 88, "FFFFFF", 0xE0, 8) end
    zone(id, x1 + 12, y, x1 + w - 12, y + 88, action)
    text(x1 + 32, y + 28, 4, 27, name)
    text(x1 + 32, y + 62, 4, 22, note, { alpha = 0x40 })
    local tx = x1 + w - 112
    box(tx, y + 24, tx + 80, y + 64, "FFFFFF", on and 0x10 or 0xA0, 20)
    local k = on and tx + 60 or tx + 20
    box(k - 15, y + 29, k + 15, y + 59, on and "000000" or "FFFFFF", 0, 15)
end

local function draw_settings()
    local w = math.min(860, width() - 40)
    local x1, y1 = frame(w, 668, T"Beállítások")
    if came_from_list then
        button("back", x1 + w - 242, y1 + 11, x1 + w - 72, y1 + 61, I.back, T"Lista", function() open_view("list") end)
    end

    -- Képminőség
    local y, l = y1 + HEAD, level()
    if set_sel == 1 then box(x1 + 12, y, x1 + w - 12, y + 186, "FFFFFF", 0xE0, 8) end
    text(x1 + 32, y + 32, 4, 27, T"Képminőség")
    text(x1 + w - 32, y + 32, 6, 27, T(LEVELS[l + 1][1]), { bold = true })
    slider.x1, slider.x2 = x1 + 60, x1 + w - 60
    local sy = y + 92
    local kx = slider.x1 + (slider.x2 - slider.x1) * l / 4
    zone("slider", x1 + 12, sy - 34, x1 + w - 12, sy + 34, slide)
    box(slider.x1, sy - 5, slider.x2, sy + 5, "FFFFFF", 0xB0, 5)
    box(slider.x1, sy - 5, kx + 1, sy + 5, "FFFFFF", 0x10, 5)
    for i = 0, 4 do
        local px = slider.x1 + (slider.x2 - slider.x1) * i / 4
        box(px - 7, sy - 7, px + 7, sy + 7, i <= l and "FFFFFF" or "999999", 0, 7)
    end
    box(kx - 19, sy - 19, kx + 19, sy + 19, "FFFFFF", 0, 19)
    local note = l > 0 and FAILED[mp.get_property_native("user-data/rtx/failed") or ""]
    text(x1 + 32, y + 152, 4, 22, T(note or LEVELS[l + 1][2]), { alpha = 0x40 })

    -- Kitöltés
    y = y + 202
    local fill = fill_index()
    if set_sel == 2 then box(x1 + 12, y, x1 + w - 12, y + 112, "FFFFFF", 0xE0, 8) end
    text(x1 + 32, y + 36, 4, 27, T"Kitöltés")
    text(x1 + 32, y + 82, 4, 22, T(FILL[fill][3]), { alpha = 0x40 })
    for i, f in ipairs(FILL) do
        local bx = x1 + w - 32 - (#FILL - i + 1) * 124
        local hover = zone("fill" .. i, bx, y + 10, bx + 118, y + 62, function() set_sel = 2; set_fill(i) end)
        box(bx, y + 10, bx + 118, y + 62, "FFFFFF", i == fill and 0x10 or hover and 0xB0 or 0xD8, 8)
        text(bx + 59, y + 36, 5, 24, T(f[2]), { bold = i == fill, color = i == fill and "000000" or nil })
    end

    -- Éjszakai hang, lista viselkedése
    y = y + 128
    local night = mp.get_property_native("user-data/ejszaka/be") == true
    switch("night", 3, x1, y, w, T"Éjszakai hang", night and T"Érthetőbb párbeszéd, halkabb robbanások"
        or T"Eredeti hang, a teljes hangerő-különbséggel", night, toggle_night)
    switch("toggle", 4, x1, y + 94, w, T"Lista bezárása videó indításakor", close_on_play
        and T"Kattintás után a lista eltűnik" or T"A lista nyitva marad, a videó mögötte indul el",
        close_on_play, toggle_close)

    -- Nyelv
    y = y + 188
    if set_sel == 5 then box(x1 + 12, y, x1 + w - 12, y + 72, "FFFFFF", 0xE0, 8) end
    text(x1 + 32, y + 36, 4, 27, T"Nyelv")
    for i, l in ipairs(L.LIST) do
        local bx, now = x1 + w - 32 - (#L.LIST - i + 1) * 144, l[1] == L.code()
        local hover = zone("lang" .. i, bx, y + 10, bx + 138, y + 62, function() set_sel = 5; L.set(l[1]) end)
        box(bx, y + 10, bx + 138, y + 62, "FFFFFF", now and 0x10 or hover and 0xB0 or 0xD8, 8)
        text(bx + 69, y + 36, 5, 24, l[2], { bold = now, color = now and "000000" or nil })
    end
end

-- Gombok a nyitóképernyőn, a logó és a felirat alatt.
local function draw_start()
    local x, y = width() / 2 - 402, 588
    button("start_library", x, y, x + 260, y + 60, I.library, T"Filmtár", function()
        mp.commandv("script-binding", "filmtar/library")
    end)
    button("start_recent", x + 272, y, x + 532, y + 60, I.history, T"Korábbi videók", function()
        open_view("list", "recent")
    end)
    button("start_open", x + 544, y, x + 804, y + 60, I.folder, T"Videó megnyitása", function()
        mp.commandv("script-binding", "megnyitas/open")
    end)
end

render = function()
    if not view and (library or not idle) then return end
    R.begin()
    if view == "list" then draw_list() elseif view then draw_settings() else draw_start() end
    R.show(overlay, 1500)
end

---------------------------------------------------------------- vezérlés

local function move(n)
    if view == "settings" then
        set_sel = clamp(set_sel + n, 1, 5)
    else
        local count, rows = #playlist(), visible_rows()
        sel = clamp(sel + n, 1, math.max(1, count))
        if sel < top then top = sel elseif sel > top + rows - 1 then top = sel - rows + 1 end
    end
    render()
end

local function side(n)
    if view == "list" then return set_tab(n > 0 and "recent" or "queue") end
    if set_sel == 1 then
        set_level(level() + n)
    elseif set_sel == 2 then
        set_fill(fill_index() + n)
    elseif set_sel == 3 then
        toggle_night()
    elseif set_sel == 4 then
        toggle_close()
    else
        step_language(n)
    end
    render()
end

local function enter()
    if view == "settings" then
        if set_sel == 3 then toggle_night() elseif set_sel == 4 then toggle_close() end
    elseif #playlist() > 0 then
        play(sel)
    end
    render()
end

local function click(e)
    -- A mouse-pos értesítés késhet a kattintáshoz képest, ezért itt frissen olvassuk.
    track(mp.get_property_native("mouse-pos"))
    if e.event == "down" then
        pressed = hit()
        dragging = pressed ~= nil and pressed.id == "slider"
        if dragging then set_sel = 1; slide(); render() end
    elseif e.event == "up" then
        if dragging then slide() end
        local z = hit()
        if not dragging and pressed and z and z.id == pressed.id then
            if z.id == "night" then set_sel = 3 elseif z.id == "toggle" then set_sel = 4 end
            if z.action then z.action() end
        elseif not pressed and not z then
            close()               -- kattintás a panel mellé
        end
        pressed, dragging = nil, false
        render()
    end
end

local KEYS = {
    { "UP", function() move(-1) end, true }, { "DOWN", function() move(1) end, true },
    { "PGUP", function() move(-7) end, true }, { "PGDWN", function() move(7) end, true },
    { "HOME", function() move(-1e6) end }, { "END", function() move(1e6) end },
    { "LEFT", function() side(-1) end, true }, { "RIGHT", function() side(1) end, true },
    { "ENTER", enter }, { "KP_ENTER", enter },
    { "DEL", function() if view == "list" then remove(sel) end end },
    { "ESC", function() close() end }, { "MBTN_BACK", function() close() end },
    { "WHEEL_UP", function() if view == "list" then scroll(-1); render() end end },
    { "WHEEL_DOWN", function() if view == "list" then scroll(1); render() end end },
    -- Gyors dupla kattintás ne váltson teljes képernyőre a panel alatt.
    { "MBTN_LEFT_DBL", function() end },
}

close = function()
    if not view then return end
    view, pressed, dragging = nil, nil, false
    for i in ipairs(KEYS) do mp.remove_key_binding("panel" .. i) end
    mp.remove_key_binding("panel_click")
    overlay:remove()
    mp.set_property_native("window-dragging", saved.drag)
    mp.commandv("script-message-to", "osc", "osc-visibility", saved.osc, "no-osd")
    mp.set_property_native("user-data/panel/open", false)
    render()
end

open_view = function(name, which)
    if not view then
        saved.drag = mp.get_property_native("window-dragging")
        saved.osc = mp.get_property_native("user-data/osc/visibility") or "auto"
        -- A csúszka húzása különben az ablakot mozgatná.
        mp.set_property_native("window-dragging", false)
        mp.commandv("script-message-to", "osc", "osc-visibility", "never", "no-osd")
        mp.set_property_native("user-data/panel/open", true)
        for i, k in ipairs(KEYS) do
            mp.add_forced_key_binding(k[1], "panel" .. i, k[2], { repeatable = k[3] })
        end
        mp.add_forced_key_binding("MBTN_LEFT", "panel_click", click, { complex = true })
    end
    -- Ha a megnyitó kattintás felengedése már ide érkezik, ne számítson.
    pressed = { id = "" }
    view = name
    if name == "list" then
        -- A beállításokból visszatérve a korábbi fül marad.
        if came_from_list then which = which or tab end
        came_from_list = false
        if not which then
            which = mp.get_property_number("playlist-count", 0) > 0 and "queue" or "recent"
        end
        set_tab(which)
    end
    render()
end

mp.observe_property("mouse-pos", "native", function(_, m)
    track(m)
    if not m or not (view or idle) then return end
    if dragging then
        slide()
    else
        local z = hit()
        local row = z and z.id:match("^row(%d+)$")
        if row then sel = tonumber(row) end
    end
    render()
end)

for _, prop in ipairs({ "playlist", "playlist-pos-1", "osd-dimensions", "user-data/rtx/level", "user-data/rtx/failed",
    "user-data/kitoltes/mod", "user-data/ejszaka/be" }) do
    mp.observe_property(prop, "native", function() render() end)
end

-- A nyitóképernyő feliratát az mpv vezérlősávja rajzolja, a szövegét innen kapja.
local function start_text()
    mp.set_property_native("user-data/nyito-felirat", T"Húzz ide egy videót, vagy kattints a megnyitáshoz")
end
start_text()
L.on_change(function()
    start_text()
    render()
end)

-- Üres lejátszónál a kattintás a gomboké, bárhol máshol a fájlválasztót nyitja.
local function start_click()
    if idle and not view and not library then
        mp.add_forced_key_binding("MBTN_LEFT", "start_click", function()
            track(mp.get_property_native("mouse-pos"))
            local z = hit()
            if z then z.action() else mp.commandv("script-binding", "megnyitas/open") end
        end)
        render()
    else
        mp.remove_key_binding("start_click")
        if not view then overlay:remove() end
    end
end

mp.observe_property("idle-active", "bool", function(_, v)
    idle = v == true
    start_click()
    render()
end)
mp.observe_property("user-data/panel/open", "native", start_click)
mp.observe_property("user-data/filmtar/open", "native", function(_, v)
    library = v == true
    start_click()
end)

mp.add_key_binding(nil, "playlist", function()
    if view == "list" then close() else open_view("list") end
end)
mp.add_key_binding(nil, "settings", function()
    if view == "settings" then close() else came_from_list = false; open_view("settings") end
end)
