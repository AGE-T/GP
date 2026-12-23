-- Hol tartasz az egyes videókban, és melyiket láttad már. Csak helyben tárolódik.
-- Bejegyzés: { pos, dur, time = utolsó nézés, seen, hide = levéve a Folytatásról }
local utils = require "mp.utils"

local M = {}
local STORE = mp.command_native({ "expand-path", "~~home/filmtar-allapot.json" })
local DONE = 0.92                 -- innentől megnézettnek számít (stáblista)
local db, dirty = {}, false

do
    local f = io.open(STORE, "r")
    if f then
        local t = utils.parse_json(f:read("*a"))
        f:close()
        if type(t) == "table" then db = t end
    end
end

local function key(path) return (path:gsub("/", "\\"):lower()) end

local function save()
    if not dirty then return end
    local s = utils.format_json(db)
    local f = s and io.open(STORE, "w")
    if not f then return end
    f:write(s)
    f:close()
    dirty = false
end

function M.get(path) return db[key(path)] end

function M.mark(list, seen)
    for _, it in ipairs(list) do
        local k = key(it.path)
        db[k] = db[k] or {}
        db[k].seen, db[k].pos = seen or nil, nil
    end
    dirty = true
    save()
end

function M.hide(path)
    local e = db[key(path)]
    if e then e.hide, dirty = true, true end
    save()
end

-- A sorozat következő része: a félbehagyott, vagy az utoljára látott utáni.
-- Második érték: az utoljára nézett rész, ha volt ilyen.
function M.next(series)
    local last, at
    for i, e in ipairs(series.episodes) do
        local s = M.get(e.path)
        if s and s.time and (not last or s.time >= last.time) then last, at = s, i end
    end
    if last and last.pos then return at, series.episodes[at] end
    for i = (at or 0) + 1, #series.episodes do
        local s = M.get(series.episodes[i].path)
        if not s or not s.seen then return i, at and series.episodes[at] end
    end
    return nil, at and series.episodes[at]
end

-- Félbehagyott videók és folytatható sorozatok, a legutóbbi elöl.
function M.resume(lib)
    local out = {}
    for _, list in ipairs({ lib.movies, lib.other }) do
        for _, it in ipairs(list) do
            local s = M.get(it.path)
            if s and s.pos and not s.hide then
                out[#out + 1] = { kind = "resume", base = it, title = it.title, state = s, time = s.time, hide = it.path }
            end
        end
    end
    for _, sr in ipairs(lib.series) do
        local i, last = M.next(sr)
        local s = last and M.get(last.path)
        if i and s and not s.hide then
            local e = sr.episodes[i]
            out[#out + 1] = { kind = "resume", base = sr, title = sr.title, index = i, episode = e,
                              state = s.pos and s or nil, time = s.time, hide = last.path }
        end
    end
    table.sort(out, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.title < b.title
    end)
    return out
end

local function update()
    local path = mp.get_property("path")
    if not path or not (path:find("^%a:[/\\]") or path:find("^\\\\")) then return end
    local pos, dur = mp.get_property_number("time-pos"), mp.get_property_number("duration")
    local eof = mp.get_property_native("eof-reached") == true
    if not dur or dur <= 0 or not (pos or eof) then return end
    local done = eof or pos / dur >= DONE
    -- Egy rövid belenézés még ne számítson félbehagyott filmnek.
    if not done and pos < math.min(60, dur * 0.05) then return end
    local k = key(path)
    local e = db[k] or {}
    db[k] = e
    e.time, e.dur, e.hide = os.time(), dur, nil
    if done then e.seen, e.pos = true, nil else e.pos = pos end
    dirty = true
end

mp.add_periodic_timer(5, function()
    if not mp.get_property_native("idle-active") and not mp.get_property_native("pause") then update() end
end)
mp.add_periodic_timer(30, save)
mp.observe_property("eof-reached", "bool", function(_, v) if v then update(); save() end end)
mp.add_hook("on_unload", 50, function() update(); save() end)

-- Filmtár megnyitásakor a mostani pillanat is számítson.
function M.sync() update(); save() end

return M
