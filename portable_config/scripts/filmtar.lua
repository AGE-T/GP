-- Filmtár: a megadott mappák videói Filmek, Sorozatok és Egyéb füleken.
-- A lista mindig a mappák aktuális tartalma, külön adatbázis nincs.
local utils = require "mp.utils"
package.path = mp.command_native({ "expand-path", "~~home/script-modules/?.lua" }) .. ";" .. package.path
local R = require "rajz"
local L = require "nyelv"
local T = L.t
local scanner = require "felismer"
local data = require "adatok"
local state = require "allapot"
local I, box, text, zone, button, clamp = R.icons, R.box, R.text, R.zone, R.button, R.clamp

local STORE = mp.command_native({ "expand-path", "~~home/filmtar-mappak.txt" })
local TOP, FOOT, SIDE = 96, 46, 40        -- fejléc, lábléc, oldalmargó
local CARD_W, CARD_H, GAP, ROW = 290, 134, 12, 68
local TABS = { { "resume", "Folytatás" }, { "movies", "Filmek" }, { "series", "Sorozatok" }, { "other", "Egyéb" } }

local open_, idle = false, false
local lib, scanning = nil, false
local tab, by_time, query = "movies", false, ""
local page = "grid"                       -- "grid", "movie", "series", "match" vagy "folders"
local sel, top = 1, 1                     -- kijelölt elem, legfelső látható sor
local series, season, grid_pos
local movie
local match                               -- kézi borítóválasztás: { item, from, query, list, busy }
local first_scan = true
local ACCENT = "3C8CFF"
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
    lib.resume = state.resume(lib)
    if query ~= "" then
        -- Minden fülön egyszerre keres a címekben. A fájlnév csak akkor számít, ha
        -- címre nincs találat, különben a "ray" minden BluRay kiadást kiadna.
        local q, by_name = fold(query), {}
        for _, t in ipairs({ "movies", "series", "other" }) do
            for _, it in ipairs(lib[t]) do
                local d = data.get(it)
                if fold(it.title .. " " .. (d and d.title or "")):find(q, 1, true) then
                    items[#items + 1] = it
                elseif it.name and fold(it.name):find(q, 1, true) then
                    by_name[#by_name + 1] = it
                end
            end
        end
        if #items == 0 then items = by_name end
    else
        for _, it in ipairs(lib[tab]) do items[#items + 1] = it end
    end
    if tab == "resume" and query == "" then return end      -- ez idő szerint rendezett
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
        -- Indulás után a félbehagyott videók legyenek elöl, ha vannak.
        if first_scan and #lib.resume > 0 and page == "grid" and query == "" then
            tab, sel, top = "resume", 1, 1
            refresh()
        end
        first_scan = false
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

local function start(list, index, from_start)
    -- A félbehagyott videó helye megmaradjon, amikor másikra váltunk.
    if not idle then mp.command("write-watch-later-config") end
    -- A sorozat részeit mi adjuk meg, a mappa többi videója ne keveredjen közéjük.
    mp.set_property("options/autocreate-playlist", "no")
    for i = index, #list do
        local s = state.get(list[i].path)
        local pos = s and s.pos and not (from_start and i == index) and s.pos or 0
        mp.commandv("loadfile", list[i].path, i == index and "replace" or "append", -1, string.format("start=%.1f", pos))
    end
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
    -- A következő résznél nyíljon meg.
    local e = s.episodes[(state.next(s))] or s.episodes[1]
    season, sel, top = e.season, 1, 1
    for i, x in ipairs(season_items()) do if x == e then sel, top = i, math.max(1, i - 2) end end
    render()
end

local function open_movie(m)
    grid_pos = { sel, top }
    movie, page, sel, top = m, "movie", 1, 1
    render()
end

local function clock(t)
    t = math.floor(t)
    if t >= 3600 then return string.format("%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) end
    return string.format("%d:%02d", t / 60, t % 60)
end

local function mark(list, seen)
    state.mark(list, seen)
    refresh()
    render()
end

---------------------------------------------------------------- borító kézi javítása

local match_timer
local function search_match(q)
    match.query = q
    if match_timer then match_timer:kill() end
    match_timer = mp.add_timeout(match.list and 0.8 or 0, function()
        local m = match
        if not m or not q:find("%S") then return end
        m.busy = true
        render()
        data.search(m.item, q, function(list, err)
            -- Közben továbbgépelt vagy kilépett: ez a válasz már nem kell.
            if match ~= m or m.query ~= q then return end
            m.busy, m.list, m.error = false, list or {}, err
            sel, top = 1, 1
            render()
        end)
    end)
    render()
end

local function open_match(item)
    match, page, sel, top = { item = item, from = page }, "match", 1, 1
    search_match(item.title)
end

local function leave_match()
    page, match = match.from, nil
    sel, top = 1, 1
    refresh()
    render()
end

local function choose(i)
    local r = match.list and match.list[i]
    if match.busy or not match.list or i > #match.list + 1 then return end
    local m = match
    m.busy = true
    render()
    data.choose(m.item, r and r.id, function(out)
        if match ~= m then return end
        m.busy = false
        if out == "ok" then leave_match() else m.error = out; render() end
    end)
end

-- Az adatlap gombjai: { ikon, felirat, művelet }
local function movie_buttons()
    local s = state.get(movie.path) or {}
    local b = {}
    if s.pos then
        b[1] = { I.play, T"Folytatás  " .. clock(s.pos), function() start({ movie }, 1) end }
        b[2] = { I.again, T"Elölről", function() start({ movie }, 1, true) end }
    else
        b[1] = { I.play, T"Lejátszás", function() start({ movie }, 1) end }
    end
    b[#b + 1] = { I.check, s.seen and T"Mégsem láttam" or T"Már láttam", function() mark({ movie }, not s.seen) end }
    b[#b + 1] = { I.picture, T"Más borító", function() open_match(movie) end }
    return b
end

local covers = false                      -- van TMDB-kulcs, borítós a rács

local function activate(i)
    if page == "grid" then
        local it = items[i]
        if not it then return end
        if it.kind == "resume" then
            if it.index then start(it.base.episodes, it.index) else start({ it.base }, 1) end
        elseif it.kind == "series" then
            open_series(it)
        elseif it.kind == "movie" and covers then
            open_movie(it)
        else
            start({ it }, 1)
        end
    elseif page == "movie" then
        local b = movie_buttons()[i]
        if b then b[3]() end
    elseif page == "match" then
        choose(i)
    elseif page == "series" then
        -- A kiválasztott rész után a sorozat többi része is sorra kerül.
        local e = season_items()[i]
        for n, x in ipairs(series.episodes) do
            if x == e then return start(series.episodes, n) end
        end
    end
end

local function unresume(it)
    if not it or it.kind ~= "resume" then return end
    state.hide(it.hide)
    refresh()
    render()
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
    wanted[#wanted + 1] = { file = d.file, version = d.time, x = math.floor(x / k + 0.5), y = math.floor(y / k + 0.5),
                            w = math.floor(w / k + 0.5), h = math.floor(h / k + 0.5) }
end

local function show_posters()
    for i = 1, math.max(#wanted, #posters) do
        local p, old = wanted[i], posters[i]
        if not p then
            mp.commandv("overlay-remove", i - 1)
        elseif not old or old.file ~= p.file or old.version ~= p.version or old.x ~= p.x or old.y ~= p.y or old.w ~= p.w or old.h ~= p.h then
            mp.command_native({ name = "overlay-add", id = i - 1, x = p.x, y = p.y, file = p.file, offset = 0,
                fmt = "bgra", w = data.W, h = data.H, stride = data.W * 4, dw = p.w, dh = p.h })
        end
    end
    posters = wanted
end

-- Oldal adatai: elemszám, elem soronként, látható sorok
local function layout()
    if page == "movie" then local n = #movie_buttons() return n, n, 1 end
    if page == "match" then return match.list and #match.list + 1 or 0, 1, 7 end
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

-- Kártya alsó sora
local function info_of(it)
    if it.kind == "resume" then
        local t = {}
        if it.episode then t[1] = string.format("%d×%02d", it.episode.season, it.episode.episode) end
        t[#t + 1] = it.state and math.max(1, math.ceil((it.state.dur - it.state.pos) / 60)) .. T" perc" or T"új rész"
        return table.concat(t, "  ·  "), false
    elseif it.kind == "series" then
        local n = 0
        for _, e in ipairs(it.episodes) do
            local s = state.get(e.path)
            if s and s.seen then n = n + 1 end
        end
        local all = #it.episodes
        return n > 0 and n < all and string.format(T"%d / %d rész", n, all) or all .. T" rész", n == all
    end
    local t = {}
    if it.year then t[#t + 1] = tostring(it.year) end
    if it.quality then t[#t + 1] = it.quality end
    if it.note then t[#t + 1] = T(it.note) end
    local s = state.get(it.path)
    return table.concat(t, "  ·  "), s and s.seen
end

local function progress(s, x, y, w)
    if not s or not s.pos then return end
    box(x, y, x + w, y + 5, "707070", 0, 0)
    box(x, y, x + math.max(4, w * s.pos / s.dur), y + 5, ACCENT, 0, 0)
end

-- Jobb alsó sarok: levétel a Folytatásról, vagy a megnézett jel
local function corner(it, i, x, y, seen)
    if it.kind == "resume" then
        if i ~= sel then return end
        local hover = zone("un" .. i, x - 34, y - 18, x + 4, y + 18, function() unresume(it) end)
        text(x - 13, y, 5, 19, I.close, { icon = true, alpha = hover and 0 or 0x60 })
    elseif seen then
        text(x - 9, y, 5, 18, I.check, { icon = true, color = ACCENT })
    end
end

local function draw_card(it, i, x, y, w)
    zone("item" .. i, x, y, x + w, y + CARD_H, function() activate(i) end)
    box(x, y, x + w, y + CARD_H, "FFFFFF", i == sel and 0xA8 or 0xE4, 10)
    local clip = { x + 16, y, x + w - 12, y + CARD_H }
    for n, line in ipairs(wrap(it.title, math.floor((w - 32) / 14.5))) do
        text(x + 16, y + 14 + (n - 1) * 32, 7, 28, line, { bold = true, clip = clip })
    end
    local info, seen = info_of(it)
    text(x + 16, y + CARD_H - 14, 1, 21, info, { alpha = 0x50, clip = { x + 16, y, x + w - 44, y + CARD_H } })
    progress(it.kind == "resume" and it.state or it.path and state.get(it.path), x + 16, y + CARD_H - 8, w - 32)
    corner(it, i, x + w - 12, y + CARD_H - 26, seen)
end

-- Borítós kártya; borító nélkül a cím kerül a kép helyére.
local function draw_cover(it, i, x, y)
    zone("item" .. i, x - 6, y - 4, x + COVER_W + 6, y + COVER_ROW - 8, function() activate(i) end)
    if i == sel then box(x - 6, y - 6, x + COVER_W + 6, y + COVER_H + 6, "FFFFFF", 0x20, 6) end
    local d = data.get(it.base or it)
    if d and d.file then
        poster(d, x, y, COVER_W, COVER_H)
    else
        box(x, y, x + COVER_W, y + COVER_H, "303030", 0, 4)
        for n, line in ipairs(wrap(it.title, 12, 6)) do
            text(x + 10, y + 12 + (n - 1) * 27, 7, 22, line, { bold = true, clip = { x + 8, y, x + COVER_W - 4, y + COVER_H } })
        end
    end
    local info, seen = info_of(it)
    progress(it.kind == "resume" and it.state or it.path and state.get(it.path), x, y + COVER_H + 1, COVER_W)
    text(x, y + COVER_H + 8, 7, 20, it.title, { bold = i == sel, clip = { x, y, x + COVER_W, y + COVER_ROW } })
    text(x, y + COVER_H + 31, 7, 17, info, { alpha = 0x60, clip = { x, y, x + COVER_W - 28, y + COVER_ROW } })
    corner(it, i, x + COVER_W, y + COVER_H + 40, seen)
end

local function tab_label(t)
    return lib and string.format("%s  %d", T(t[2]), #(lib[t[1]] or {})) or T(t[2])
end

local function set_tab(name)
    tab, query, page, sel, top = name, "", "grid", 1, 1
    refresh()
    render()
end

local function set_query(q)
    if page == "match" then return search_match(q) end
    if page ~= "grid" then return end
    query, sel, top = q, 1, 1
    refresh()
    render()
end

local function back()
    if page == "match" then return leave_match() end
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
        local w = math.min(200, (sw - 2 * SIDE - 316) / #TABS - 8)
        for _, t in ipairs(TABS) do
            R.tab("tab_" .. t[1], x, y, w, tab_label(t), tab == t[1], function() set_tab(t[1]) end)
            x = x + w + 8
        end
    else
        button("back", x, y, x + 130, y + 50, I.back, T"Vissza", back)
        local title = page == "series" and series.title or page == "movie" and movie.title or page == "folders" and T"Filmtár mappái"
            or page == "match" and T"Melyik ez?   " .. match.query .. "_"
            or string.format(T"„%s”  –  %d találat", query, #items)
        text(x + 150, y + 25, 4, 32, title, { bold = true, clip = { x + 150, 0, sw - (page == "folders" and 600 or page == "series" and 520 or page == "grid" and 420 or 110), TOP } })
    end
    x = sw - SIDE
    button("close", x - 50, y, x, y + 50, I.close, nil, function() close() end)
    if page == "grid" then
        button("folders", x - 112, y, x - 62, y + 50, I.folder, nil, function()
            grid_pos = { sel, top }
            page, sel, top = "folders", 1, 1
            render()
        end)
        button("sort", x - 304, y, x - 124, y + 50, I.sort, by_time and T"Legújabb" or T"Név szerint", function()
            by_time, sel, top = not by_time, 1, 1
            refresh()
            render()
        end)
    elseif page == "series" then
        local list, all = season_items(), true
        for _, e in ipairs(list) do
            local s = state.get(e.path)
            all = all and s ~= nil and s.seen == true
        end
        button("season_seen", x - 312, y, x - 62, y + 50, I.check, all and T"Évad: nem láttam" or T"Évad: láttam", function() mark(list, not all) end)
        if covers then
            button("match", x - 500, y, x - 324, y + 50, I.picture, T"Más borító", function() open_match(series) end)
        end
    elseif page == "folders" then
        button("add", x - 312, y, x - 62, y + 50, I.add, T"Mappa hozzáadása", add_folder)
        button("key", x - 542, y, x - 324, y + 50, I.picture, covers and T"TMDB-kulcs" or T"Borítók bekapcs.", function()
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
    if d.runtime and d.runtime > 0 then t[#t + 1] = d.runtime .. T" perc" end
    if d.genres and d.genres ~= "" then t[#t + 1] = d.genres end
    if d.rating then t[#t + 1] = string.format("★ %.1f", d.rating) end
    if it.quality then t[#t + 1] = it.quality end
    return table.concat(t, "   ·   ")
end

local function draw_movie(sw)
    local d = data.get(movie) or {}
    local x, w = SIDE + 380, sw - 2 * SIDE - 380
    if d.file then poster(d, SIDE, TOP + 10, 340, 510) else x, w = SIDE, sw - 2 * SIDE end
    local y = TOP + 6
    if d.title and d.title ~= movie.title then
        text(x, y, 7, 34, d.title, { bold = true, clip = { x, y, x + w, y + 50 } })
        y = y + 50
    end
    text(x, y, 7, 23, facts(d, movie), { alpha = 0x40, clip = { x, y, x + w, y + 40 } })
    y = y + 46
    progress(state.get(movie.path), x, y - 8, 300)
    local bx = x
    for i, b in ipairs(movie_buttons()) do
        local bw = 78 + length(b[2]) * 12.5
        if bx > x and bx + bw > x + w then bx, y = x, y + 72 end
        if i == sel then box(bx - 3, y + 1, bx + bw + 3, y + 67, "FFFFFF", 0x30, 10) box(bx, y + 4, bx + bw, y + 64, "202020", 0, 8) end
        button("item" .. i, bx, y + 4, bx + bw, y + 64, b[1], b[2], function() activate(i) end)
        bx = bx + bw + 12
    end
    y = y + 92
    for n, line in ipairs(wrap(d.overview or "", math.floor(math.min(w, 1000) / 11.6), math.floor((R.H - FOOT - y) / 34))) do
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
        R.tab("season" .. s, left + (i - first) * 138, y0, 130, string.format(T"%d. évad", s), s == season, function() set_season(s) end)
    end
    local list = season_items()
    local names = d and d.seasons and d.seasons[tostring(season)] or {}
    draw_rows(sw, y0 + 60, #list, select(3, layout()), function(i, y, x2)
        local e, cy = list[i], y + ROW / 2
        text(left + 40, cy, 5, 26, tostring(e.episode), { bold = true, alpha = 0x30 })
        text(left + 84, cy, 4, 27, names[tostring(e.episode)] or e.episode_title or string.format(T"%d. rész", e.episode), { clip = { left + 84, y, x2 - 170, y + ROW } })
        if e.quality then text(x2 - 70, cy, 6, 21, e.quality, { alpha = 0x60 }) end
        local s = state.get(e.path)
        progress(s, left + 84, y + ROW - 10, 220)
        -- Pipa: láttam; a kijelölt sorban kattintással kapcsolható.
        if i == sel then
            local hover = zone("seen" .. i, x2 - 58, y + 6, x2 - 6, y + ROW - 6, function() mark({ e }, not (s and s.seen)) end)
            if hover then box(x2 - 58, y + 8, x2 - 6, y + ROW - 8, "FFFFFF", 0xC0, 8) end
        end
        if s and s.seen then
            text(x2 - 32, cy, 5, 24, I.check, { icon = true, color = ACCENT })
        elseif i == sel then
            text(x2 - 32, cy, 5, 24, I.check, { icon = true, alpha = 0x90 })
        end
    end, left)
end

local function draw_match(sw)
    if match.error then
        text(sw / 2, 340, 5, 26, T"Nem sikerült elérni a TMDB-t", { color = "50B0FF" })
    elseif not match.list then
        text(sw / 2, 340, 5, 26, T"Keresés…", { alpha = 0x40 })
    end
    if not match.list then return end
    draw_rows(sw, TOP, #match.list + 1, 7, function(i, y, x2)
        local r = match.list[i]
        local clip = { SIDE + 20, y, x2 - 20, y + ROW }
        if not r then
            text(SIDE + 20, y + ROW / 2, 4, 25, T"Egyik sem: maradjon borító nélkül", { alpha = 0x30 })
            return
        end
        local name = r.title .. (r.year > 0 and "  (" .. r.year .. ")" or "")
        if r.original ~= r.title then name = name .. "   ·   " .. r.original end
        text(SIDE + 20, y + 8, 7, 26, name, { bold = true, clip = clip })
        text(SIDE + 20, y + 38, 7, 19, r.overview ~= "" and r.overview or T"Nincs magyar leírás", { alpha = 0x60, clip = clip })
    end)
end

local function draw_folders(sw)
    if #folders == 0 then
        text(sw / 2, 330, 5, 28, T"Add hozzá azokat a mappákat, ahol a filmjeid és sorozataid vannak", { alpha = 0x30 })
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
        text(SIDE, y, 4, 20, T"Mappák beolvasása…", { alpha = 0x40 })
    elseif lib and #lib.failed > 0 then
        text(SIDE, y, 4, 20, T"Nem elérhető: " .. table.concat(lib.failed, ", "), { color = "50B0FF" })
    elseif data.status == "badkey" then
        text(SIDE, y, 4, 20, T"A TMDB nem fogadta el a kulcsot. A mappa ikon alatt javíthatod.", { color = "50B0FF" })
    elseif data.status then
        text(SIDE, y, 4, 20, T"A borítók letöltése megszakadt. F5: újra", { color = "50B0FF" })
    elseif data.busy then
        text(SIDE, y, 4, 20, string.format(T"Borítók és leírások letöltése, még %d cím…", data.left), { alpha = 0x40 })
    elseif page == "match" then
        text(SIDE, y, 4, 20, match.busy and T"Egy pillanat…" or T"Ha nincs a listán, írd át a címet", { alpha = 0x40 })
    elseif page == "folders" then
        text(SIDE, y, 4, 20, T"A törlés csak a filmtárból veszi ki a mappát, a videók megmaradnak", { alpha = 0x70 })
        text(sw - SIDE, y, 6, 15, "This product uses the TMDB API but is not endorsed or certified by TMDB.", { alpha = 0x70 })
    elseif lib then
        text(SIDE, y, 4, 20, string.format(T"%d videó a mappákban, mind szerepel a filmtárban", lib.total), { alpha = 0x70 })
    end
    if page == "grid" then text(sw - SIDE, y, 6, 20, T"Kereséshez kezdj el gépelni", { alpha = 0x70 }) end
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
    elseif page == "match" then
        draw_match(sw)
    elseif page == "series" then
        draw_series(sw)
    elseif #folders == 0 then
        text(sw / 2, 310, 5, 28, T"A filmtár még üres", { bold = true })
        button("first", sw / 2 - 130, 350, sw / 2 + 130, 410, I.add, T"Mappa hozzáadása", add_folder)
    elseif #items == 0 and not scanning then
        text(sw / 2, 340, 5, 28, query ~= "" and T"Nincs találat"
            or tab == "resume" and T"Itt jelennek meg a félbehagyott videóid" or T"Itt most nincs semmi", { alpha = 0x40 })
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
    if page == "grid" or page == "movie" then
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
        local q = page == "match" and match.query or page == "grid" and query
        if not q then back() elseif q ~= "" then set_query((q:gsub("[%z\1-\127\194-\244][\128-\191]*$", ""))) end
    end, true },
    { "TAB", function()
        if page ~= "grid" then return end
        for i, t in ipairs(TABS) do if t[1] == tab then return set_tab(TABS[i % #TABS + 1][1]) end end
    end },
    { "DEL", function() if page == "grid" then unresume(items[sel]) end end },
    { "F5", function() scan() end },
    { "WHEEL_UP", function() scroll(-1) end }, { "WHEEL_DOWN", function() scroll(1) end },
    { "MBTN_LEFT_DBL", function() end }, { "MBTN_RIGHT", back },
    { "SPACE", function()
        if page == "match" then set_query(match.query .. " ") elseif query ~= "" then set_query(query .. " ") end
    end },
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
    state.sync()
    refresh()
    mp.set_property_native("user-data/filmtar/open", true)
    saved.drag = mp.get_property_native("window-dragging")
    saved.osc = mp.get_property_native("user-data/osc/visibility") or "auto"
    saved.pause = mp.get_property_native("pause")
    mp.set_property_native("window-dragging", false)
    if not mp.get_property_native("idle-active") then mp.set_property_native("pause", true) end
    mp.commandv("script-message-to", "osc", "osc-visibility", "never", "no-osd")
    -- A betűk a keresőbe mennek; a később felvett billentyűk erősebbek nála.
    mp.add_forced_key_binding("any_unicode", "filmtar_text", function(e)
        if e.event ~= "up" and e.key_text and e.key_text ~= " " then
            set_query((page == "match" and match.query or query) .. e.key_text)
        end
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
L.on_change(function() if open_ then render() end end)
