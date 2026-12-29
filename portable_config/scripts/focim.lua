-- Főcím átugrása: sorozatnál gomb jelenik meg, amíg a főcím megy. A helyét a fájl
-- fejezetei adják meg; ha ott nincs jelölve, akkor az, hogy a szomszédos rész elején
-- hol szól ugyanaz a zene (script-modules/hangminta.lua). Az eredmény megmarad, és a
-- következő részt is előre kiméri.
local utils = require "mp.utils"
package.path = mp.command_native({ "expand-path", "~~home/script-modules/?.lua" }) .. ";" .. package.path
local R = require "rajz"
local T = require("nyelv").t
local episodes = require "felismer"

local STORE = mp.command_native({ "expand-path", "~~home/focim.json" })
local STAGES = { 180, 600 }              -- ennyi másodpercet hallgat meg, ha kell, többet
local NEIGHBOURS = 3                     -- ennyi másik résszel veti össze legfeljebb
local SHOW, AFTER_MOUSE = 12, 3          -- meddig látszik a gomb magától és egérmozgás után

local known = {}                         -- útvonal|méret -> { kezdet, vég } vagy false (nincs)
local segments = {}                      -- a mostani videóé: { from, to, label }
local run = 0                            -- a futó keresés sorszáma; növelve a régi leáll
local job = nil
local active, shown_until, visible = nil, 0, false
local hovering = false
local overlay = mp.create_osd_overlay("ass-events")

do
    local f = io.open(STORE, "r")
    if f then
        local t = utils.parse_json(f:read("*a") or "")
        f:close()
        if type(t) == "table" then known = t end
    end
end

local function store()
    local f = io.open(STORE, "w")
    if f then
        f:write(next(known) and utils.format_json(known) or "{}")
        f:close()
    end
end

local function key(path)
    local info = utils.file_info(path)
    return info and info.is_file and path:gsub("/", "\\"):lower() .. "|" .. string.format("%.0f", info.size) or nil
end

---------------------------------------------------------------- a gomb

local function skip()
    local s = active
    if not s then return end
    shown_until = 0
    mp.commandv("seek", s.to, "absolute+exact")
end

local function hide()
    if not visible then return end
    visible, hovering = false, false
    overlay:remove()
    mp.remove_key_binding("focim_enter")
    mp.remove_key_binding("focim_kp_enter")
    mp.remove_key_binding("focim_click")
end

local function draw()
    local sw = R.width()
    local x2, y2 = sw - 36, R.H - 96
    local x1, y1 = x2 - 300, y2 - 60
    R.begin()
    R.box(x1, y1, x2, y2, "000000", 0x38, 10)
    R.button("skip", x1, y1, x2, y2, "\238\162\147", T(active.label), skip)
    R.show(overlay, 1200)
    -- A kattintás csak a gombon a miénk, máshol marad a megszokott.
    local over = R.hit() ~= nil
    if over ~= hovering then
        hovering = over
        if over then
            mp.add_forced_key_binding("MBTN_LEFT", "focim_click", skip)
        else
            mp.remove_key_binding("focim_click")
        end
    end
end

local function update()
    local t = mp.get_property_number("time-pos")
    local now
    if t then
        for _, s in ipairs(segments) do
            if t >= s.from and t < s.to - 2 then now = s end
        end
    end
    if now ~= active then
        active = now
        if now then shown_until = mp.get_time() + SHOW end
    end
    if not active or mp.get_time() > shown_until or mp.get_property_native("user-data/panel/open")
        or mp.get_property_native("user-data/filmtar/open") then
        return hide()
    end
    if not visible then
        visible = true
        mp.add_forced_key_binding("ENTER", "focim_enter", skip)
        mp.add_forced_key_binding("KP_ENTER", "focim_kp_enter", skip)
    end
    draw()
end

local ticker = mp.add_periodic_timer(0.25, update)
ticker:kill()

local function use(list)
    segments = list
    if #list > 0 then ticker:resume() else ticker:kill() end
    update()
end

mp.observe_property("mouse-pos", "native", function(_, m)
    if not active or not m then return end
    R.track(m)
    if m.hover then shown_until = math.max(shown_until, mp.get_time() + AFTER_MOUSE) end
    update()
end)
mp.observe_property("osd-dimensions", "native", function() if visible then update() end end)

---------------------------------------------------------------- fejezetek

local RECAP = { "recap", "previously", "előzmények", "összefoglaló" }
local INTRO = { "intro", "opening", "main title", "title sequence", "főcím" }

local function names(title, list)
    title = title:lower()
    for _, w in ipairs(list) do
        if title:find("^" .. w .. "%f[^%w\128-\255]") then return true end
    end
end

local function from_chapters()
    local list, out = mp.get_property_native("chapter-list") or {}, {}
    for i, c in ipairs(list) do
        local after = list[i + 1]
        local label = names(c.title or "", INTRO) and "Főcím átugrása"
            or names(c.title or "", RECAP) and "Előzmények átugrása"
        local len = after and after.time - c.time or 0
        if label and len >= 5 and len <= 300 then
            out[#out + 1] = { from = c.time, to = after.time, label = label }
        end
    end
    return out
end

---------------------------------------------------------------- hang alapján

local function parse(path)
    path = path:gsub("/", "\\")
    local dirs = {}
    for d in path:gmatch("([^\\]+)\\") do dirs[#dirs + 1] = d end
    local name = path:match("[^\\]+$")
    if not name then return end
    local e = episodes.parse({ path = path, name = name, siblings = 2, dirs = { dirs[#dirs - 1], dirs[#dirs] } })
    return e.kind == "episode" and e or nil
end

-- Ugyanannak az évadnak a többi része, a következővel kezdve.
local function neighbours(me)
    local seen, out = { [me.path:lower()] = true }, {}
    local function add(path)
        path = path:gsub("/", "\\")
        if seen[path:lower()] then return end
        seen[path:lower()] = true
        local e = parse(path)
        if e and e.season == me.season and e.episode ~= me.episode
            and episodes.key(e.title) == episodes.key(me.title) then out[#out + 1] = e end
    end
    for _, p in ipairs(mp.get_property_native("playlist") or {}) do
        if p.filename:match("^%a:[/\\]") or p.filename:match("^\\\\") then add(p.filename) end
    end
    local dir = utils.split_path(me.path)
    for _, n in ipairs(utils.readdir(dir, "files") or {}) do
        if n:lower():match("%.(%w+)$") and not n:lower():match("%.[sn][rfu][tob]$") then add(dir .. n) end
    end
    local function far(e)
        local d = e.episode - me.episode
        return d > 0 and d * 2 - 1 or -d * 2
    end
    table.sort(out, function(a, b)
        if far(a) ~= far(b) then return far(a) < far(b) end
        return a.path < b.path
    end)
    return out
end

-- A videó elejének hangja -> ujjlenyomat. A second példány csak a hangot írja fájlba.
local function listen(path, seconds, done)
    local this, id, begun = nil, run, mp.get_time()
    local tmp = utils.join_path(os.getenv("TEMP") or ".", string.format("guineo-focim-%d-%d.wav",
        utils.getpid(), math.floor(mp.get_time() * 1000)))
    this = mp.command_native_async({
        name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { mp.command_native({ "expand-path", "~~exe_dir/GuineoPlayer.exe" }),
            "--no-config", "--load-scripts=no", "--terminal=no", "--vid=no", "--sid=no",
            "--ao=pcm", "--ao-pcm-file=" .. tmp, "--audio-channels=mono", "--audio-samplerate=8000",
            "--audio-format=s16", "--alang=" .. table.concat(mp.get_property_native("alang") or {}, ","),
            "--length=" .. seconds, "--", path },
    }, function()
        if job == this then job = nil end
        local sound = id == run and require("hangminta").read(tmp)
        os.remove(tmp)
        mp.msg.verbose(string.format("%d mp hang: %.1f mp alatt, %s", seconds, mp.get_time() - begun, path))
        if id == run then done(sound) end
    end)
    job = this
end

-- Megkeresi a főcímet a videóban, és a done(szakasz vagy nil) hívással jelzi.
local function search(me, others, done)
    local mine, n, stage = nil, 1, 1
    local tried = 0
    local step

    local function advance()
        n = n + 1
        -- Az első, rövid kört elég egyetlen részen kipróbálni.
        if n > math.min(stage < #STAGES and 1 or NEIGHBOURS, #others) then
            n, stage, mine = 1, stage + 1, nil
        end
        step()
    end

    step = function()
        if stage > #STAGES then
            -- Kevés résszel összevetve még kiderülhet később, hogy van.
            local k = key(me.path)
            if k and tried >= NEIGHBOURS then
                known[k] = false
                store()
            end
            return done(nil)
        end
        if not mine then
            return listen(me.path, STAGES[stage], function(sound)
                if not sound then return done(nil) end
                mine = sound
                step()
            end)
        end
        listen(others[n].path, STAGES[stage], function(sound)
            if stage == #STAGES then tried = tried + 1 end
            if not sound then return advance() end
            local r = require("hangminta").common(mine, sound)
            local limit = STAGES[stage] - 4
            -- Ami a meghallgatott rész végéig tart, az folytatódhat.
            if not r or stage < #STAGES and (r[2] > limit or r[4] > limit) then return advance() end
            local a, b = key(me.path), key(others[n].path)
            if a then known[a] = { r[1], r[2] } end
            if b and not known[b] then known[b] = { r[3], r[4] } end
            store()
            done(known[a])
        end)
    end
    step()
end

local function stop()
    run = run + 1
    if job then mp.abort_async_command(job) end
    job = nil
end

local function found(s)
    use(s and { { from = s[1], to = s[2], label = "Főcím átugrása" } } or {})
end

local function start()
    stop()
    use(from_chapters())
    if #segments > 0 then return end
    local path = mp.get_property("path", "")
    local len = mp.get_property_number("duration", 0)
    if not path:match("^%a:[/\\]") and not path:match("^\\\\") then return end
    if len < 300 or len > 6600 or not mp.get_property("current-tracks/audio/id") then return end
    local me = parse(path)
    if not me then return end
    local others = neighbours(me)
    if #others == 0 then return end

    -- Ha ez a rész már megvan, a következőt méri ki előre.
    local function ahead()
        local e = others[1]
        if e.episode < me.episode or known[key(e.path) or ""] ~= nil then return end
        local rest = neighbours(e)
        if #rest > 0 then search(e, rest, function() end) end
    end
    local s = known[key(path) or ""]
    if s ~= nil then
        found(s)
        ahead()
    else
        search(me, others, function(r)
            found(r)
            if r then ahead() end
        end)
    end
end

mp.register_event("file-loaded", start)
mp.register_event("end-file", function()
    stop()
    use({})
end)
