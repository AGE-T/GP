-- Közös rajzoló- és egérkezelő elemek a lejátszási listához és a filmtárhoz.
-- Minden méret 720 egység magas virtuális képernyőre vonatkozik.
local assdraw = require "mp.assdraw"

local M = { H = 720, ass = nil, zones = {}, mouse = { x = -1, y = -1 } }
local ICON = "{\\fnSegoe Fluent Icons}"
M.icons = { close = "\238\162\187", play = "\238\157\168", add = "\238\156\144",
            gear = "\238\156\147", up = "\238\156\142", down = "\238\156\141",
            back = "\238\156\171", list = "\238\163\189", remove = "\238\157\141",
            history = "\238\160\156", folder = "\238\160\184", library = "\238\162\178",
            sort = "\238\163\139", picture = "\238\174\159",
            check = "\238\156\190", again = "\238\156\172" }

function M.clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

function M.width()
    local d = mp.get_property_native("osd-dimensions")
    if not d or d.h == 0 then return 1280, 1 end
    return M.H * d.w / d.h, M.H / d.h
end

function M.begin() M.ass, M.zones = assdraw.ass_new(), {} end

function M.show(overlay, z)
    overlay.res_x, overlay.res_y = M.width(), M.H
    overlay.data = M.ass.text
    overlay.z = z
    overlay:update()
end

function M.box(x1, y1, x2, y2, color, alpha, r)
    local ass = M.ass
    ass:new_event()
    ass:append(string.format("{\\an7\\pos(0,0)\\bord0\\shad0\\blur0\\1c&H%s&\\1a&H%02X&}", color, alpha))
    ass:draw_start()
    ass:round_rect_cw(x1, y1, x2, y2, r or 0)
    ass:draw_stop()
end

function M.text(x, y, an, size, str, opts)
    opts = opts or {}
    local ass = M.ass
    ass:new_event()
    ass:append(string.format("{\\an%d\\pos(%f,%f)\\bord0\\shad0\\blur0\\q2\\fs%d\\1c&H%s&\\1a&H%02X&%s%s}",
        an, x, y, size, opts.color or "FFFFFF", opts.alpha or 0, opts.bold and "\\b1" or "",
        opts.clip and string.format("\\clip(%f,%f,%f,%f)", unpack(opts.clip)) or ""))
    ass:append((opts.icon and ICON or "") .. (opts.icon and str or mp.command_native({ "escape-ass", str })))
end

local function inside(z)
    local m = M.mouse
    return m.x >= z.x1 and m.x < z.x2 and m.y >= z.y1 and m.y < z.y2
end

function M.zone(id, x1, y1, x2, y2, action)
    local z = { id = id, x1 = x1, y1 = y1, x2 = x2, y2 = y2, action = action }
    M.zones[#M.zones + 1] = z
    return inside(z)
end

function M.hit()
    for i = #M.zones, 1, -1 do
        if inside(M.zones[i]) then return M.zones[i] end
    end
end

function M.track(m)
    if not m then return end
    local _, k = M.width()
    M.mouse.x, M.mouse.y = m.x * k, m.y * k
end

function M.button(id, x1, y1, x2, y2, icon, label, action)
    local hover = M.zone(id, x1, y1, x2, y2, action)
    M.box(x1, y1, x2, y2, "FFFFFF", hover and 0xB0 or 0xE0, 8)
    local cy = (y1 + y2) / 2
    if label then
        M.text(x1 + 18, cy, 4, 24, icon, { icon = true })
        M.text(x1 + 54, cy, 4, 24, label)
    else
        M.text((x1 + x2) / 2, cy, 5, 24, icon, { icon = true })
    end
end

function M.tab(id, x, y, w, label, active, action)
    local hover = M.zone(id, x, y, x + w, y + 50, action)
    if active then M.box(x, y, x + w, y + 50, "FFFFFF", 0xB0, 8)
    elseif hover then M.box(x, y, x + w, y + 50, "FFFFFF", 0xE0, 8) end
    M.text(x + w / 2, y + 25, 5, 27, label, { bold = active, alpha = active and 0 or 0x50 })
end

-- Fel-le gombok és helyzetjelző: count elemből rows látszik, top az első látható.
function M.scrollbar(x, y, h, count, rows, top, scroll)
    M.button("up", x, y, x + 50, y + 90, M.icons.up, nil, function() scroll(-1) end)
    M.button("down", x, y + h - 90, x + 50, y + h, M.icons.down, nil, function() scroll(1) end)
    local ty, th = y + 100, h - 200
    local kh = math.max(30, th * rows / count)
    M.box(x + 22, ty, x + 28, ty + th, "FFFFFF", 0xD8, 3)
    local ky = ty + (th - kh) * (top - 1) / (count - rows)
    M.box(x + 22, ky, x + 28, ky + kh, "FFFFFF", 0x40, 3)
end

return M
