-- Lejátszási lista és beállítások a videó felett, az mpv vezérlősávjának
-- stílusában (áttetsző fekete, fehér szöveg), légegérhez méretezett sorokkal.
local assdraw = require "mp.assdraw"

local H = 720                 -- virtuális képmagasság, minden méret ehhez igazodik
local ROW, HEAD, FOOT, PAD = 68, 72, 76, 20
local ICON = "{\\fnSegoe Fluent Icons}"
local I = { close = "\238\162\187", play = "\238\157\168", add = "\238\156\144",
            gear = "\238\156\147", up = "\238\156\142", down = "\238\156\141",
            back = "\238\156\171", list = "\238\163\189", remove = "\238\157\141" }
local LEVELS = {
    { "Kikapcsolva",     "Eredeti kép, RTX-javítás nélkül" },
    { "Takarékos",       "Enyhe javítás, alig terheli a videókártyát" },
    { "Kiegyensúlyozott", "Szebb kép, mérsékelt terheléssel" },
    { "Szép",            "Éles, tiszta kép" },
    { "Legszebb",        "A legjobb képminőség, nagyobb terheléssel" },
}
local STORE = mp.command_native({ "expand-path", "~~home/panel.conf" })

local view = nil              -- nil, "list" vagy "settings"
local came_from_list = false
local sel, top = 1, 1         -- kijelölt sor, legfelső látható sor (1-től)
local set_sel = 1
local close_on_play = true
local pressed, dragging = nil, false
local saved = {}
local zones = {}
local mouse = { x = -1, y = -1 }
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

local function width()
    local d = mp.get_property_native("osd-dimensions")
    if not d or d.h == 0 then return 1280, 1 end
    return H * d.w / d.h, H / d.h
end

local function playlist() return mp.get_property_native("playlist") or {} end

local function name_of(item)
    if item.title and item.title ~= "" then return item.title end
    local _, file = require("mp.utils").split_path(item.filename)
    return file ~= "" and file or item.filename
end

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

---------------------------------------------------------------- rajzolás

local ass

local function box(x1, y1, x2, y2, color, alpha, r)
    ass:new_event()
    ass:append(string.format("{\\an7\\pos(0,0)\\bord0\\shad0\\blur0\\1c&H%s&\\1a&H%02X&}", color, alpha))
    ass:draw_start()
    ass:round_rect_cw(x1, y1, x2, y2, r or 0)
    ass:draw_stop()
end

local function text(x, y, an, size, str, opts)
    opts = opts or {}
    ass:new_event()
    ass:append(string.format("{\\an%d\\pos(%f,%f)\\bord0\\shad0\\blur0\\q2\\fs%d\\1c&H%s&\\1a&H%02X&%s%s}",
        an, x, y, size, opts.color or "FFFFFF", opts.alpha or 0, opts.bold and "\\b1" or "",
        opts.clip and string.format("\\clip(%f,%f,%f,%f)", unpack(opts.clip)) or ""))
    ass:append((opts.icon and ICON or "") .. (opts.icon and str or mp.command_native({ "escape-ass", str })))
end

local function inside(z) return mouse.x >= z.x1 and mouse.x < z.x2 and mouse.y >= z.y1 and mouse.y < z.y2 end

local function zone(id, x1, y1, x2, y2, action)
    local z = { id = id, x1 = x1, y1 = y1, x2 = x2, y2 = y2, action = action }
    zones[#zones + 1] = z
    return inside(z)
end

local function button(id, x1, y1, x2, y2, icon, label, action)
    local hover = zone(id, x1, y1, x2, y2, action)
    box(x1, y1, x2, y2, "FFFFFF", hover and 0xB0 or 0xE0, 8)
    local cy = (y1 + y2) / 2
    if label then
        text(x1 + 18, cy, 4, 24, icon, { icon = true })
        text(x1 + 54, cy, 4, 24, label)
    else
        text((x1 + x2) / 2, cy, 5, 24, icon, { icon = true })
    end
end

local function frame(w, h, title)
    local sw = width()
    local x1 = (sw - w) / 2
    local y1 = (H - h) / 2
    box(x1, y1, x1 + w, y1 + h, "000000", 0x38, 12)
    zone("panel", x1, y1, x1 + w, y1 + h, nil)
    text(x1 + PAD, y1 + HEAD / 2, 4, 30, title, { bold = true })
    button("close", x1 + w - 62, y1 + 11, x1 + w - 12, y1 + 61, I.close, nil, function() close() end)
    return x1, y1
end

local function visible_rows() return 7 end

local function play(index)
    mp.commandv("playlist-play-index", index - 1)
    mp.set_property_native("pause", false)
    if close_on_play then close() end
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
    local pos = mp.get_property_number("playlist-pos-1", 0)
    local x1, y1 = frame(w, h, pos > 0 and string.format("Lejátszási lista   %d / %d", pos, #items)
                               or "Lejátszási lista")
    local scrollable = #items > rows
    local rx2 = x1 + w - (scrollable and 74 or 12)

    if #items == 0 then
        text(x1 + w / 2, y1 + HEAD + rows * ROW / 2, 5, 26, "A lista üres – adj hozzá videókat", { alpha = 0x40 })
    end
    for i = top, math.min(#items, top + rows - 1) do
        local item = items[i]
        local y = y1 + HEAD + (i - top) * ROW
        local cy = y + ROW / 2
        zone("row" .. i, x1 + 12, y, rx2, y + ROW, function() play(i) end)
        if i == sel then box(x1 + 12, y + 2, rx2, y + ROW - 2, "FFFFFF", 0xC0, 8) end
        local now = item.current or i == pos
        if now then
            text(x1 + 42, cy, 5, 24, I.play, { icon = true })
        else
            text(x1 + 42, cy, 5, 22, tostring(i), { alpha = 0x60 })
        end
        text(x1 + 74, cy, 4, 27, name_of(item),
            { bold = now, clip = { x1 + 74, y, rx2 - 66, y + ROW } })
        if i == sel then
            local hover = zone("del" .. i, rx2 - 60, y + 6, rx2 - 6, y + ROW - 6, function()
                mp.commandv("playlist-remove", i - 1)
            end)
            text(rx2 - 33, cy, 5, 22, I.remove, { icon = true, alpha = hover and 0 or 0x70 })
        end
    end
    if scrollable then
        local bx, by, bh = x1 + w - 62, y1 + HEAD, rows * ROW
        button("up", bx, by, bx + 50, by + 90, I.up, nil, function() scroll(-3) end)
        button("down", bx, by + bh - 90, bx + 50, by + bh, I.down, nil, function() scroll(3) end)
        local ty, th = by + 100, bh - 200
        local kh = math.max(30, th * rows / #items)
        box(bx + 22, ty, bx + 28, ty + th, "FFFFFF", 0xD8, 3)
        local ky = ty + (th - kh) * (top - 1) / (#items - rows)
        box(bx + 22, ky, bx + 28, ky + kh, "FFFFFF", 0x40, 3)
    end
    local by = y1 + h - FOOT + 12
    button("add", x1 + 12, by, x1 + 262, by + 52, I.add, "Videók hozzáadása", function()
        mp.commandv("script-binding", "megnyitas/add")
    end)
    button("gear", x1 + w - 202, by, x1 + w - 12, by + 52, I.gear, "Beállítások", function()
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

local function draw_settings()
    local w = math.min(860, width() - 40)
    local x1, y1 = frame(w, 440, "Beállítások")
    if came_from_list then
        button("back", x1 + w - 242, y1 + 11, x1 + w - 72, y1 + 61, I.back, "Lista", function() open_view("list") end)
    end

    -- Képminőség
    local y, l = y1 + HEAD, level()
    if set_sel == 1 then box(x1 + 12, y, x1 + w - 12, y + 186, "FFFFFF", 0xE0, 8) end
    text(x1 + 32, y + 32, 4, 27, "Képminőség")
    text(x1 + w - 32, y + 32, 6, 27, LEVELS[l + 1][1], { bold = true })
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
    text(x1 + 32, y + 152, 4, 22, LEVELS[l + 1][2], { alpha = 0x40 })

    -- Lista viselkedése
    y = y + 202
    if set_sel == 2 then box(x1 + 12, y, x1 + w - 12, y + 112, "FFFFFF", 0xE0, 8) end
    zone("toggle", x1 + 12, y, x1 + w - 12, y + 112, toggle_close)
    text(x1 + 32, y + 36, 4, 27, "Lista bezárása videó indításakor")
    text(x1 + 32, y + 76, 4, 22, close_on_play and "Kattintás után a lista eltűnik"
        or "A lista nyitva marad, a videó mögötte indul el", { alpha = 0x40 })
    local tx = x1 + w - 112
    box(tx, y + 36, tx + 80, y + 76, "FFFFFF", close_on_play and 0x10 or 0xA0, 20)
    local k = close_on_play and tx + 60 or tx + 20
    box(k - 15, y + 41, k + 15, y + 71, close_on_play and "000000" or "FFFFFF", 0, 15)
end

render = function()
    if not view then return end
    ass, zones = assdraw.ass_new(), {}
    if view == "list" then draw_list() else draw_settings() end
    overlay.res_x, overlay.res_y = width(), H
    overlay.data = ass.text
    overlay.z = 1500
    overlay:update()
end

---------------------------------------------------------------- vezérlés

local function hit()
    for i = #zones, 1, -1 do
        if inside(zones[i]) then return zones[i] end
    end
end

local function move(n)
    if view == "settings" then
        set_sel = clamp(set_sel + n, 1, 2)
    else
        local count, rows = #playlist(), visible_rows()
        sel = clamp(sel + n, 1, math.max(1, count))
        if sel < top then top = sel elseif sel > top + rows - 1 then top = sel - rows + 1 end
    end
    render()
end

local function side(n)
    if view ~= "settings" then return end
    if set_sel == 1 then set_level(level() + n) else toggle_close() end
    render()
end

local function enter()
    if view == "settings" then
        if set_sel == 2 then toggle_close() end
    elseif #playlist() > 0 then
        play(sel)
    end
    render()
end

local function track(m)
    if not m then return end
    local _, k = width()
    mouse.x, mouse.y = m.x * k, m.y * k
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
            if z.id == "toggle" then set_sel = 2 end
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
    { "DEL", function() if view == "list" then mp.commandv("playlist-remove", sel - 1) end end },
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
end

open_view = function(name)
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
    if name == "list" then
        came_from_list = false
        sel = math.max(1, mp.get_property_number("playlist-pos-1", 1))
        top = sel - 3
    end
    view = name
    render()
end

mp.observe_property("mouse-pos", "native", function(_, m)
    track(m)
    if not m or not view then return end
    if dragging then
        slide()
    else
        local z = hit()
        local row = z and z.id:match("^row(%d+)$")
        if row then sel = tonumber(row) end
    end
    render()
end)

for _, prop in ipairs({ "playlist", "playlist-pos-1", "osd-dimensions", "user-data/rtx/level" }) do
    mp.observe_property(prop, "native", function() render() end)
end

mp.add_key_binding(nil, "playlist", function()
    if view == "list" then close() else open_view("list") end
end)
mp.add_key_binding(nil, "settings", function()
    if view == "settings" then close() else came_from_list = false; open_view("settings") end
end)
