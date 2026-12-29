-- Két rész közös hangszakaszának (a főcímzenének) megkeresése. Minden 64 ezredmásodperc
-- hangból egy 32 bites ujjlenyomat készül abból, hogyan változik az energia eloszlása a
-- hangmagasságok között. Hangerőtől és tömörítéstől függetlenül hasonló hangra hasonló.
local ffi, bit = require "ffi", require "bit"
local bxor, band, rshift, bor, lshift = bit.bxor, bit.band, bit.rshift, bit.bor, bit.lshift

local M = { RATE = 8000, HOP = 512 }
local N = 2048
local BANDS, LOW, HIGH = 33, 250, 3000
local STEP = M.HOP / M.RATE              -- egy ujjlenyomat hossza másodpercben
local WIN = 40                           -- ennyi egymás utáni mintát átlagolunk (2,5 mp)
local LIMIT = 0.33                       -- a bitek legfeljebb ekkora része térhet el
local GAP = math.floor(3 / STEP)         -- ekkora kihagyás még nem töri meg a szakaszt
M.MIN, M.MAX = 12, 150                   -- ennyi másodperc lehet egy főcím

local cos, sin, window, rev, edge

local function prepare()
    cos, sin = ffi.new("double[?]", N / 2), ffi.new("double[?]", N / 2)
    window, rev, edge = ffi.new("double[?]", N), ffi.new("int[?]", N), {}
    for i = 0, N / 2 - 1 do
        cos[i], sin[i] = math.cos(2 * math.pi * i / N), -math.sin(2 * math.pi * i / N)
    end
    local bits = 11                      -- 2^11 = N
    for i = 0, N - 1 do
        window[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / N)
        local r = 0
        for b = 0, bits - 1 do
            if band(i, lshift(1, b)) ~= 0 then r = bor(r, lshift(1, bits - 1 - b)) end
        end
        rev[i] = r
    end
    for b = 0, BANDS do edge[b] = math.floor(LOW * (HIGH / LOW) ^ (b / BANDS) * N / M.RATE) end
    for b = 1, BANDS do edge[b] = math.max(edge[b], edge[b - 1] + 1) end
end

local function fft(re, im)
    local size = 2
    while size <= N do
        local half, step = size / 2, N / size
        for start = 0, N - 1, size do
            for k = 0, half - 1 do
                local c, s = cos[k * step], sin[k * step]
                local a, b = start + k, start + k + half
                local x, y = re[b] * c - im[b] * s, re[b] * s + im[b] * c
                re[b], im[b] = re[a] - x, im[a] - y
                re[a], im[a] = re[a] + x, im[a] + y
            end
        end
        size = size * 2
    end
end

-- 8 kHz-es, egycsatornás, 16 bites WAV -> { n, [0..n-1] minták, loud: szól-e valami }
function M.read(path)
    local f = io.open(path, "rb")
    if not f then return end
    local data = f:read("*a")
    f:close()
    local at = data:find("data", 13, true)
    if not at then return end
    local pcm = ffi.cast("const int16_t *", ffi.cast("const char *", data) + at + 7)
    local n = math.floor(((#data - at - 7) / 2 - N) / M.HOP)
    if n < 100 then return end
    if not cos then prepare() end

    local prints, loud = ffi.new("int32_t[?]", n), ffi.new("uint8_t[?]", n)
    local re, im = ffi.new("double[?]", N), ffi.new("double[?]", N)
    local now, last = ffi.new("double[?]", BANDS), ffi.new("double[?]", BANDS)
    for i = 0, n - 1 do
        for j = 0, N - 1 do
            re[rev[j]] = pcm[i * M.HOP + j] * window[j]
        end
        ffi.fill(im, ffi.sizeof(im))
        fft(re, im)
        local total = 0
        for b = 0, BANDS - 1 do
            local e = 0
            for k = edge[b], edge[b + 1] - 1 do e = e + re[k] * re[k] + im[k] * im[k] end
            now[b] = e
            total = total + e
        end
        local p = 0
        for b = 0, BANDS - 2 do
            if (now[b] - now[b + 1]) - (last[b] - last[b + 1]) > 0 then p = bor(p, lshift(1, b)) end
        end
        prints[i], loud[i] = p, total > 1e9 and 1 or 0
        now, last = last, now
    end
    return { n = n, prints = prints, loud = loud }
end

local function differ(x)
    x = x - band(rshift(x, 1), 0x55555555)
    x = band(x, 0x33333333) + band(rshift(x, 2), 0x33333333)
    x = band(x + rshift(x, 4), 0x0F0F0F0F)
    return band(rshift(x + rshift(x, 8) + rshift(x, 16) + rshift(x, 24), 0), 0x3F)
end

-- A leghosszabb közös szakasz: kezdet és vég az a, majd a b felvételben, másodpercben.
function M.common(a, b)
    local best, from, shift = 0, 0, 0
    local ap, al, bp, bl = a.prints, a.loud, b.prints, b.loud
    local err = ffi.new("int[?]", WIN)
    local max_sum = LIMIT * 32 * WIN
    local least = M.MIN / STEP
    for d = -(b.n - 1), a.n - 1 do       -- a[i] és b[i - d]
        local i1, i2 = math.max(0, d), math.min(a.n, b.n + d)
        if i2 - i1 > least then
            for k = 0, WIN - 1 do err[k] = 32 end
            local sum, start, last = 32 * WIN, -1, 0
            for i = i1, i2 - 1 do
                local e = 20
                if al[i] == 1 and bl[i - d] == 1 then e = differ(bxor(ap[i], bp[i - d])) end
                local k = i % WIN
                sum = sum - err[k] + e
                err[k] = e
                if sum < max_sum then
                    if start < 0 or i - last > GAP then start = i end
                    last = i
                    if last - start > best then best, from, shift = last - start, start, d end
                end
            end
        end
    end
    -- Az átlagolás miatt a szakasz eleje fél ablakkal korábban van, a vége ugyanennyivel.
    local s, e = (from - WIN * 0.7) * STEP, (from + best - WIN * 0.3) * STEP
    if e - s < M.MIN or e - s > M.MAX then return nil, e - s end
    return { math.max(0, s), e, math.max(0, s - shift * STEP), e - shift * STEP }
end

return M
