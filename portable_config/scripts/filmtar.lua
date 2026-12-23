-- Filmtár: a megadott mappák videói Filmek, Sorozatok és Egyéb füleken.
-- A lista mindig a mappák aktuális tartalma, külön adatbázis nincs.
local utils = require "mp.utils"
package.path = mp.command_native({ "expand-path", "~~home/script-modules/?.lua" }) .. ";" .. package.path
local R = require "rajz"
local scanner = require "felismer"
local data = require "adatok"
local I, box, text, zone, button, clamp = R.icons, R.box, R.text, R.zone, R.button, R.clamp

local STORE = mp.command_native({ "expand-path", "~~home/filmtar-mappak.txt" })
local TOP, FOOT, SIDE = 96, 46, 40        -- fejléc, lábléc, oldalmargó
local CARD_W, CARD_H, GAP, ROW = 290, 134, 12, 68
local TABS = { { "movies", "Filmek" }, { "series", "Sorozatok" }, { "other", "Egyéb" } }

local open_, idle = false, false
local lib, scanning = nil, false
local tab, by_time, query = "movies", false, ""
local page = "grid"                       -- "grid", "movie", "series" vagy "folders"
local sel, top = 1, 1                     -- kijelölt elem, legfelső látható sor
local series, season, grid_pos
local movie
local posters = {}                        -- a képernyőn lévő borítók, hely szerint
local items = {}
local pressed
local saved = {}
local playing = false                     -- a mostani videót a filmtár indította
local overlay = mp.create_osd_overlay("ass-events")
local render, close, open

---------------------------------------------------------------- mappák

local function load_folders()
    local out = {}
    local f = io.open(STORE, "r")
    if not f then return out end
    for line in f:lines() do
        line = line:gsub("^\239\187\191", ""):gsub("[\r\n]", "")
        if line ~= "" then out[#out + 1] = line end
    end
    f:close()
    return out
end

local folders = load_folders()

local function save_folders()
    local f = io.open(STORE, "w")
    if not f then return end
    for _, p in ipairs(folders) do f:write(p, "\n") end
    f:close()
end

---------------------------------------------------------------- lista

-- Kis- és nagybetű, ékezet ne számítson a keresésnél és a sorrendnél.
local FOLD = { ["á"] = "a", ["é"] = "e", ["í"] = "i", ["ó"] = "o", ["ö"] = "o", ["ő"] = "o", ["ú"] = "u",
    ["ü"] = "u", ["ű"] = "u", ["Á"] = "a", ["É"] = "e", ["Í"] = "i", ["Ó"] = "o", ["Ö"] = "o", ["Ő"] = "o",
    ["Ú"] = "u", ["Ü"] = "u", ["Ű"] = "u" }
local function fold(s) return (s:lower():gsub("[\195\197][\128-\191]", FOLD)) end

local function refresh()
    items = {}
    if not lib then return end
    if query ~= "" then
        -- A keresés mindhárom fülön egyszerre keres, a fájlnevekben is.
        local q = fold(query)
        for _, t in ipairs(TABS) do
            for _, it in ipairs(lib[t[1]]) do
                local d = data.get(it)
                if fold(it.title .. " " .. (d and d.title or "") .. " " .. (it.name or "")):find(q, 1, true) then items[#items + 1] = it end
            end
        end
    else
        for _, it in ipairs(lib[tab]) do items[#items + 1] = it end
    end
    table.sort(items, function(a, b)
        if by_time and a.time ~= b.time then return a.time > b.time end
        local x, y = fold(a.title), fold(b.title)
        if x ~= y then return x < y end
        return (a.path or "") < (b.path or "")
    end)
end

local function season_items()
    local out = {}
    for _, e in ipairs(series.episodes) do
        if e.season == season then out[#out + 1] = e end
    end
    return out
end

local function scan()
    if scanning then return end
    scanning = true
    render()
    -- A "Beolvasás" felirat előbb jelenjen meg, mint hogy a munka elindul.
    mp.add_timeout(0.05, function()
        lib = scanner.scan(folders)
        scanning = false
        if series then
            local k = scanner.key(series.title)
            series = nil
            for _, s in ipairs(lib.series) do
                if scanner.key(s.title) == k then series = s end
            end
            if not series and page == "series" then page, sel, top = "grid", 1, 1 end
        end
        refresh()
        render()
        data.fetch(lib, function() refresh(); render() end)
    end)
end

local function add_folder()
    mp.command_native_async({
        name = "subprocess", playback_only = false, capture_stdout = true,
        args = { "powershell", "-NoProfile", "-STA", "-WindowStyle", "Hidden", "-Command", [[
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName System.Windows.Forms
$owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false }
$d = New-Object System.Windows.Forms.FolderBrowserDialog
if ($d.ShowDialog($owner) -eq 'OK') { [Console]::Write($d.SelectedPath) }
]] },
    }, function(ok, res)
        local p = ok and res.stdout and res.stdout:gsub("^\239\187\191", ""):gsub("[\r\n]", "") or ""
        if p == "" then return end
        for _, f in ipairs(folders) do if f:lower() == p:lower() then return end end
        folders[#folders + 1] = p
        save_folders()
        scan()
    end)
end

---------------------------------------------------------------- lejátszás

local function start(list, index)
    -- A félbehagyott videó helye megmaradjon, amikor másikra váltunk.
    if not idle then mp.command("write-watch-later-config") end
    -- A sorozat részeit mi adjuk meg, a mappa többi videója ne keveredjen közéjük.
    mp.set_property("options/autocreate-playlist", "no")
    mp.commandv("loadfile", list[index].path, "replace")
    for i = index + 1, #list do mp.commandv("loadfile", list[i].path, "append") end
    mp.set_property_native("pause", false)
    playing, saved.pause = true, false
    close()
end

mp.register_event("file-loaded", function() mp.set_property("options/autocreate-playlist", "filter") end)

-- A film vagy az utolsó rész végén vissza a filmtárba, ugyanoda.
mp.observe_property("eof-reached", "bool", function(_, v)
    if v and playing and mp.get_property_number("playlist-pos-1", 0) >= mp.get_property_number("playlist-count", 0) then
        mp.add_timeout(1, function()
            if playing and mp.get_property_native("eof-reached") then
                playing = false
                mp.command("stop")
                open()
            end
        end)
    end
end)

local function open_series(s)
    grid_pos = { sel, top }
    series, page = s, "series"
    season, sel, top = s.seasons[1], 1, 1
    render()
end

local function open_movie(m)
    grid_pos = { sel, top }
    movie, page, sel, top = m, "movie", 1, 1
    render()
end

local function activate(i)
    if page == "grid" then
        local it = items[i]
        if not it then return end
        if it.kind == "series" then open_series(it) elseif data.get(it) then open_movie(it) else start({ it }, 1) end
    elseif page == "movie" then
        start({ movie }, 1)
    elseif page == "series" then
        -- A kiválasztott rész után a sorozat többi része is sorra kerül.
        local e = season_items()[i]
        for n, x in ipairs(series.episodes) do
            if x == e then return start(series.episodes, n) end
        end
    end
end

---------------------------------------------------------------- rajzolás

local function length(s) return select(2, s:gsub("[^\128-\191]", "")) end

-- Tördelés legfeljebb limit sorba, becsült betűszélességgel.
local function wrap(s, max, limit)
    limit = limit or 2
    local lines, cur = {}, ""
    for w in s:gmatch("%S+") do
        if cur ~= "" and length(cur) + 1 + length(w) > max then
            lines[#lines + 1] = cur
            cur = w
        else
            cur = cur == "" and w or cur .. " " .. w
        end
    end
    lines[#lines + 1] = cur
    if #lines > limit then
        lines[limit] = lines[limit] .. "…"
        for i = #lines, limit + 1, -1 do lines[i] = nil end
    end
    return lines
end

-- Borítós rács, ha van TMDB-kulcs; az Egyéb fülön nincs mihez borítót keresni.
local covers = false
local COVER_W, COVER_H, COVER_ROW = 150, 225, 286
local function use_covers() return covers and (tab ~= "other" or query ~= "") end

local function columns()
    local w, gap = CARD_W, GAP
    if use_covers() then w, gap = COVER_W, 18 end
    return math.max(1, math.floor((R.width() - 2 * SIDE - 62 + gap) / (w + gap)))
end

-- A képek az mpv külön rétegére kerülnek, ezért csak változáskor küldjük újra.
local wanted
local function poster(d, x, y, w, h)
    local _, k = R.width()
    wanted[#wanted + 1] = { file = d.file, x = math.floor(x / k + 0.5), y = math.floor(y / k + 0.5),
                            w = math.floor(w / k + 0.5), h = math.floor(h / k + 0.5) }
end

local function show_posters()
    for i = 1, math.max(#wanted, #posters) do
        local p, old = wanted[i], posters[i]
        if not p then
            mp.commandv("overlay-remove", i - 1)
        elseif not old or old.file ~= p.file or old.x ~= p.x or old.y ~= p.y or old.w ~= p.w or old.h ~= p.h then
            mp.command_native({ name = "overlay-add", id = i - 1, x = p.x, y = p.y, file = p.file, offset = 0,
                fmt = "bgra", w = data.W, h = data.H, stride = data.W * 4, dw = p.w, dh = p.h })
        end
    end
    posters = wanted
end

-- Oldal adatai: elemszám, elem soronként, látható sorok
local function layout()
    if page == "movie" then return 1, 1, 1 end
    if page == "grid" and use_covers() then return #items, columns(), 2 end
    if page == "grid" then return #items, columns(), 3 + (CARD_H * 4 + GAP * 3 <= R.H - TOP - FOOT and 1 or 0) end
    if page == "series" then return #season_items(), 1, data.get(series) and 6 or 7 end
    return #folders, 1, 7
end

local function scroll(n)
    local count, per, rows = layout()
    top = clamp(top + n, 1, math.max(1, math.ceil(count / per) - rows + 1))
    render()
end

local function draw_card(it, i, x, y, w)
    zone("item" .. i, x, y, x + w, y + CARD_H, function() activate(i) end)
    box(x, y, x + w, y + CARD_H, "FFFFFF", i == sel and 0xA8 or 0xE4, 10)
    local clip = { x + 16, y, x + w - 12, y + CARD_H }
    for n, line in ipairs(wrap(it.title, math.floor((w - 32) / 14.5))) do
        text(x + 16, y + 14 + (n - 1) * 32, 7, 28, line, { bold = true, clip = clip })
    end
    local info = {}
    if it.kind == "series" then
        info[1] = #it.seasons > 1 and #it.seasons .. " évad" or it.seasons[1] .. ". évad"
        info[2] = #it.episodes .. " rész"
    else
        if it.year then info[#info + 1] = tostring(it.year) end
        if it.quality then info[#info + 1] = it.quality end
        if it.note then info[#info + 1] = it.note end
    end
    text(x + 16, y + CARD_H - 14, 1, 21, table.concat(info, "  ·  "), { alpha = 0x50, clip = clip })
end

-- Borítós kártya; borító nélkül a cím kerül a kép helyére.
local function draw_cover(it, i, x, y)
    zone("item" .. i, x - 6, y - 4, x + COVER_W + 6, y + COVER_ROW - 8, function() activate(i) end)
    if i == sel then box(x - 6, y - 6, x + COVER_W + 6, y + COVER_H + 6, "FFFFFF", 0x20, 6) end
    local d = data.get(it)
    if d and d.file then
        poster(d, x, y, COVER_W, COVER_H)
    else
        box(x, y, x + COVER_W, y + COVER_H, "303030", 0, 4)
        for n, line in ipairs(wrap(it.title, 12, 6)) do
            text(x + 10, y + 12 + (n - 1) * 27, 7, 22, line, { bold = true, clip = { x + 8, y, x + COVER_W - 4, y + COVER_H } })
        end
    end
    local info = it.kind == "series" and #it.episodes .. " rész"
        or table.concat({ it.year or "", it.quality or "" }, it.year and it.quality and "  ·  " or "")
    local clip = { x, y, x + COVER_W, y + COVER_ROW }
    text(x, y + COVER_H + 8, 7, 20, it.title, { bold = i == sel, clip = clip })
    text(x, y + COVER_H + 31, 7, 17, info, { alpha = 0x60, clip = clip })
end

local function tab_label(t)
    return lib and string.format("%s  %d", t[2], #lib[t[1]]) or t[2]
end

local function set_tab(name)
    tab, query, page, sel, top = name, "", "grid", 1, 1
    refresh()
    render()
end

local function set_query(q)
    if page ~= "grid" then return end
    query, sel, top = q, 1, 1
    refresh()
    render()
end

local function back()
    if page ~= "grid" then
        page = "grid"
        sel, top = unpack(grid_pos or { 1, 1 })
        grid_pos = nil
        render()
    elseif query ~= "" then
        set_query("")
    else
        close()
    end
end

local function draw_header(sw)
    local x, y = SIDE, 24
    if page == "grid" and query == "" then
        for _, t in ipairs(TABS) do
            R.tab("tab_" .. t[1], x, y, 200, tab_label(t), tab == t[1], function() set_tab(t[1]) end)
            x = x + 208
        end
    else
        button("back", x, y, x + 130, y + 50, I.back, "Vissza", back)
        local title = page == "series" and series.title or page == "movie" and movie.title or page == "folders" and "Filmtár mappái"
            or string.format("„%s”  –  %d találat", query, #items)
        text(x + 150, y + 25, 4, 32, title, { bold = true, clip = { x + 150, 0, sw - (page == "folders" and 600 or page == "grid" and 420 or 110), TOP } })
    end
    x = sw - SIDE
    button("close", x - 50, y, x, y + 50, I.close, nil, function() close() end)
    if page == "grid" then
        button("folders", x - 112, y, x - 62, y + 50, I.folder, nil, function()
            grid_pos = { sel, top }
            page, sel, top = "folders", 1, 1
            render()
        end)
        button("sort", x - 304, y, x - 124, y + 50, I.sort, by_time and "Legújabb" or "Név szerint", function()
            by_time, sel, top = not by_time, 1, 1
            refresh()
            render()
        end)
    elseif page == "folders" then
        button("add", x - 312, y, x - 62, y + 50, I.add, "Mappa hozzáadása", add_folder)
        button("key", x - 542, y, x - 324, y + 50, I.picture, covers and "TMDB-kulcs" or "Borítók bekapcs.", function()
            data.edit_key(function()
                covers = data.has_key()
                data.status = nil
                scan()
            end)
        end)
    end
end

local function draw_grid(sw)
    local count, per, rows = layout()
    local lines = math.ceil(count / per)
    top = clamp(top, 1, math.max(1, lines - rows + 1))
    if use_covers() then
        local gap = per > 1 and (sw - 2 * SIDE - 70 - per * COVER_W) / (per - 1) or 0
        for i = (top - 1) * per + 1, math.min(count, (top + rows - 1) * per) do
            local c, r = (i - 1) % per, math.floor((i - 1) / per) - top + 1
            draw_cover(items[i], i, SIDE + 6 + c * (COVER_W + math.min(gap, 40)), TOP + 4 + r * COVER_ROW)
        end
        if lines > rows then R.scrollbar(sw - SIDE - 50, TOP, 2 * COVER_ROW - 12, lines, rows, top, scroll) end
        return
    end
    local w = (sw - 2 * SIDE - 62 + GAP) / per - GAP
    for i = (top - 1) * per + 1, math.min(count, (top + rows - 1) * per) do
        local c, r = (i - 1) % per, math.floor((i - 1) / per) - top + 1
        draw_card(items[i], i, SIDE + c * (w + GAP), TOP + r * (CARD_H + GAP), w)
    end
    if lines > rows then
        R.scrollbar(sw - SIDE - 50, TOP, rows * (CARD_H + GAP) - GAP, lines, rows, top, scroll)
    end
end

local function draw_rows(sw, y0, count, rows, draw, left)
    left = left or SIDE
    top = clamp(top, 1, math.max(1, count - rows + 1))
    local x2 = sw - SIDE - (count > rows and 62 or 0)
    for i = top, math.min(count, top + rows - 1) do
        local y = y0 + (i - top) * ROW
        zone("item" .. i, left, y, x2, y + ROW, function() activate(i) end)
        if i == sel then box(left, y + 2, x2, y + ROW - 2, "FFFFFF", 0xC0, 8) end
        draw(i, y, x2)
    end
    if count > rows then
        R.scrollbar(sw - SIDE - 50, y0, rows * ROW, count, rows, top, function(n) scroll(n * 3) end)
    end
end

local function set_season(s)
    season, sel, top = s, 1, 1
    render()
end

-- Év, műfaj, hossz, értékelés egy sorban
local function facts(d, it)
    local t = {}
    if d.year or it.year then t[#t + 1] = tostring(d.year or it.year) end
    if d.runtime and d.runtime > 0 then t[#t + 1] = d.runtime .. " perc" end
    if d.genres and d.genres ~= "" then t[#t + 1] = d.genres end
    if d.rating then t[#t + 1] = string.format("★ %.1f", d.rating) end
    if it.quality then t[#t + 1] = it.quality end
    return table.concat(t, "   ·   ")
end

local function draw_movie(sw)
    local d = data.get(movie)
    if not d then page = "grid" return draw_grid(sw) end
    local x, w = SIDE + 380, sw - 2 * SIDE - 380
    if d.file then poster(d, SIDE, TOP + 10, 340, 510) else x, w = SIDE, sw - 2 * SIDE end
    local y = TOP + 6
    if d.title and d.title ~= movie.title then
        text(x, y, 7, 34, d.title, { bold = true, clip = { x, y, x + w, y + 50 } })
        y = y + 50
    end
    text(x, y, 7, 23, facts(d, movie), { alpha = 0x40, clip = { x, y, x + w, y + 40 } })
    button("item1", x, y + 48, x + 230, y + 116, I.play, "Lejátszás", function() activate(1) end)
    y = y + 142
    for n, line in ipairs(wrap(d.overview or "", math.floor(math.min(w, 1000) / 11.6), 11)) do
        text(x, y + (n - 1) * 34, 7, 25, line, { alpha = 0x18 })
    end
end

local function draw_series(sw)
    local d = data.get(series)
    local left, y0 = SIDE, TOP
    if d then
        if d.file then
            poster(d, SIDE, TOP, 240, 360)
            left = SIDE + 270
        end
        text(left, TOP - 2, 7, 20, facts(d, series), { alpha = 0x50, clip = { left, TOP - 4, sw - SIDE, TOP + 24 } })
        for n, line in ipairs(wrap(d.overview or "", math.floor((sw - left - SIDE) / 9.6), 2)) do
            text(left, TOP + 24 + (n - 1) * 26, 7, 20, line, { alpha = 0x20 })
        end
        y0 = TOP + 84
    end
    -- Ha nem fér ki minden évad, a kiválasztott körüliek látszanak.
    local fit = math.max(1, math.floor((sw - left - SIDE) / 138))
    local at = 1
    for i, s in ipairs(series.seasons) do if s == season then at = i end end
    local first = clamp(at - math.floor(fit / 2), 1, math.max(1, #series.seasons - fit + 1))
    for i = first, math.min(#series.seasons, first + fit - 1) do
        local s = series.seasons[i]
        R.tab("season" .. s, left + (i - first) * 138, y0, 130, s .. ". évad", s == season, function() set_season(s) end)
    end
    local list = season_items()
    local names = d and d.seasons and d.seasons[tostring(season)] or {}
    draw_rows(sw, y0 + 60, #list, select(3, layout()), function(i, y, x2)
        local e, cy = list[i], y + ROW / 2
        text(left + 40, cy, 5, 26, tostring(e.episode), { bold = true, alpha = 0x30 })
        text(left + 84, cy, 4, 27, names[tostring(e.episode)] or e.episode_title or e.episode .. ". rész", { clip = { left + 84, y, x2 - 130, y + ROW } })
        if e.quality then text(x2 - 20, cy, 6, 21, e.quality, { alpha = 0x60 }) end
    end, left)
end

local function draw_folders(sw)
    if #folders == 0 then
        text(sw / 2, 330, 5, 28, "Add hozzá azokat a mappákat, ahol a filmjeid és sorozataid vannak", { alpha = 0x30 })
    end
    draw_rows(sw, TOP, #folders, 7, function(i, y, x2)
        text(SIDE + 24, y + ROW / 2, 4, 27, folders[i], { clip = { SIDE + 24, y, x2 - 70, y + ROW } })
        local hover = zone("del" .. i, x2 - 60, y + 6, x2 - 6, y + ROW - 6, function()
            table.remove(folders, i)
            save_folders()
            scan()
        end)
        text(x2 - 33, y + ROW / 2, 5, 22, I.remove, { icon = true, alpha = hover and 0 or 0x70 })
    end)
end

local function draw_footer(sw)
    local y = R.H - 22
    if scanning then
        text(SIDE, y, 4, 20, "Mappák beolvasása…", { alpha = 0x40 })
    elseif lib and #lib.failed > 0 then
        text(SIDE, y, 4, 20, "Nem elérhető: " .. table.concat(lib.failed, ", "), { color = "50B0FF" })
    elseif data.status == "badkey" then
        text(SIDE, y, 4, 20, "A TMDB nem fogadta el a kulcsot. A mappa ikon alatt javíthatod.", { color = "50B0FF" })
    elseif data.status then
        text(SIDE, y, 4, 20, "A borítók letöltése megszakadt. F5: újra", { color = "50B0FF" })
    elseif data.busy then
        text(SIDE, y, 4, 20, string.format("Borítók és leírások letöltése, még %d cím…", data.left), { alpha = 0x40 })
    elseif page == "folders" then
        text(SIDE, y, 4, 20, "A törlés csak a filmtárból veszi ki a mappát, a videók megmaradnak", { alpha = 0x70 })
        text(sw - SIDE, y, 6, 15, "This product uses the TMDB API but is not endorsed or certified by TMDB.", { alpha = 0x70 })
    elseif lib then
        text(SIDE, y, 4, 20, string.format("%d videó a mappákban, mind szerepel a filmtárban", lib.total), { alpha = 0x70 })
    end
    if page == "grid" then text(sw - SIDE, y, 6, 20, "Kereséshez kezdj el gépelni", { alpha = 0x70 }) end
end

render = function()
    if not open_ then return end
    R.begin()
    wanted = {}
    local sw = R.width()
    local count = layout()
    sel = clamp(sel, 1, math.max(1, count))
    box(0, 0, sw, R.H, "101010", idle and 0 or 0x18)
    zone("background", 0, 0, sw, R.H, nil)
    draw_header(sw)
    if page == "folders" then
        draw_folders(sw)
    elseif page == "movie" then
        draw_movie(sw)
    elseif page == "series" then
        draw_series(sw)
    elseif #folders == 0 then
        text(sw / 2, 310, 5, 28, "A filmtár még üres", { bold = true })
        button("first", sw / 2 - 130, 350, sw / 2 + 130, 410, I.add, "Mappa hozzáadása", add_folder)
    elseif #items == 0 and not scanning then
        text(sw / 2, 340, 5, 28, query ~= "" and "Nincs találat" or "Itt most nincs semmi", { alpha = 0x40 })
    else
        draw_grid(sw)
    end
    draw_footer(sw)
    R.show(overlay, 1400)
    show_posters()
end

---------------------------------------------------------------- vezérlés

local function move(dx, dy)
    local count, per, rows = layout()
    if count == 0 then return end
    if page == "grid" then
        local n = sel + dx + dy * per
        -- Lefelé a csonka utolsó sorba is át lehet lépni.
        if dy > 0 and n > count and math.ceil(sel / per) < math.ceil(count / per) then n = count end
        if n >= 1 and n <= count then sel = n elseif math.abs(dy) > 1 then sel = clamp(n, 1, count) end
    elseif dx ~= 0 and page == "series" then
        for i, s in ipairs(series.seasons) do
            if s == season and series.seasons[i + dx] then return set_season(series.seasons[i + dx]) end
        end
    else
        sel = clamp(sel + dy, 1, count)
    end
    local line = math.ceil(sel / per)
    if line < top then top = line elseif line > top + rows - 1 then top = line - rows + 1 end
    render()
end

local function click(e)
    R.track(mp.get_property_native("mouse-pos"))
    if e.event == "down" then
        pressed = R.hit()
    elseif e.event == "up" then
        local z = R.hit()
        if pressed and z and z.id == pressed.id and z.action then z.action() end
        pressed = nil
        render()
    end
end

local KEYS = {
    { "UP", function() move(0, -1) end, true }, { "DOWN", function() move(0, 1) end, true },
    { "LEFT", function() move(-1, 0) end, true }, { "RIGHT", function() move(1, 0) end, true },
    { "PGUP", function() move(0, -3) end, true }, { "PGDWN", function() move(0, 3) end, true },
    { "HOME", function() sel, top = 1, 1; render() end },
    { "END", function() sel = layout(); move(0, 0) end },
    { "ENTER", function() activate(sel) end }, { "KP_ENTER", function() activate(sel) end },
    { "ESC", back }, { "MBTN_BACK", back }, { "HOMEPAGE", function() close() end },
    { "BS", function()
        if page ~= "grid" then back() elseif query ~= "" then set_query((query:gsub("[%z\1-\127\194-\244][\128-\191]*$", ""))) end
    end, true },
    { "TAB", function()
        if page ~= "grid" then return end
        for i, t in ipairs(TABS) do if t[1] == tab then return set_tab(TABS[i % #TABS + 1][1]) end end
    end },
    { "F5", function() scan() end },
    { "WHEEL_UP", function() scroll(-1) end }, { "WHEEL_DOWN", function() scroll(1) end },
    { "MBTN_LEFT_DBL", function() end }, { "MBTN_RIGHT", back },
    { "SPACE", function() if query ~= "" then set_query(query .. " ") end end },
}

close = function()
    if not open_ then return end
    open_, pressed = false, nil
    for i in ipairs(KEYS) do mp.remove_key_binding("filmtar" .. i) end
    mp.remove_key_binding("filmtar_click")
    mp.remove_key_binding("filmtar_text")
    overlay:remove()
    wanted = {}
    show_posters()
    mp.set_property_native("window-dragging", saved.drag)
    mp.commandv("script-message-to", "osc", "osc-visibility", saved.osc, "no-osd")
    mp.set_property_native("user-data/filmtar/open", false)
    -- Ha a lejátszás ment, amikor a filmtár megnyílt, folytatódjon.
    if saved.pause == false then mp.set_property_native("pause", false) end
end

open = function()
    if open_ then return end
    open_ = true
    covers = data.has_key()
    mp.set_property_native("user-data/filmtar/open", true)
    saved.drag = mp.get_property_native("window-dragging")
    saved.osc = mp.get_property_native("user-data/osc/visibility") or "auto"
    saved.pause = mp.get_property_native("pause")
    mp.set_property_native("window-dragging", false)
    if not mp.get_property_native("idle-active") then mp.set_property_native("pause", true) end
    mp.commandv("script-message-to", "osc", "osc-visibility", "never", "no-osd")
    -- A betűk a keresőbe mennek; a később felvett billentyűk erősebbek nála.
    mp.add_forced_key_binding("any_unicode", "filmtar_text", function(e)
        if e.event ~= "up" and e.key_text and e.key_text ~= " " then set_query(query .. e.key_text) end
    end, { complex = true, repeatable = true })
    for i, k in ipairs(KEYS) do
        mp.add_forced_key_binding(k[1], "filmtar" .. i, k[2], { repeatable = k[3] })
    end
    mp.add_forced_key_binding("MBTN_LEFT", "filmtar_click", click, { complex = true })
    pressed = nil
    render()
    if #folders > 0 then scan() end
end

mp.observe_property("mouse-pos", "native", function(_, m)
    if not m or not open_ then return end
    R.track(m)
    local z = R.hit()
    local i = z and z.id:match("^item(%d+)$")
    if i then sel = tonumber(i) end
    render()
end)
mp.observe_property("osd-dimensions", "native", function() render() end)
mp.observe_property("idle-active", "bool", function(_, v) idle = v == true; render() end)
mp.observe_property("user-data/panel/open", "native", function(_, v) if v == true then close() end end)

mp.add_key_binding(nil, "library", function() if open_ then close() else open() end end)
