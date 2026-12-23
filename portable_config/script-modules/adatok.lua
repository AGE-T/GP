-- Borítók és leírások a TMDB-ről, helyben tárolva (filmtar-adatok mappa).
-- Csak kiegészíti a listát: ami itt hiányzik, az a filmtárban attól még látszik.
local utils = require "mp.utils"
-- Fordított perjelekkel: a cmd a / jelet kapcsolónak venné.
local function home(p) return (mp.command_native({ "expand-path", "~~home/" .. p }):gsub("/", "\\")) end

local M = { status = nil, busy = false, left = 0 }
local DIR, KEY = home("filmtar-adatok"), home("tmdb-kulcs.txt")
local BATCH = 5
local DAY = 86400
-- A TMDB feltételei szerint 6 hónapnál tovább nem tárolható adat.
local MAX_AGE, RETRY = 150 * DAY, 14 * DAY
M.W, M.H = 300, 450

-- Másik cím csak a teszteléshez.
local opts = { api = "", img = "" }
require("mp.options").read_options(opts, "adatok")

local cache = {}

function M.has_key()
    local f = io.open(KEY, "r")
    if not f then return false end
    local s = f:read("*a")
    f:close()
    return s:find("%w") ~= nil
end

local function id_of(item)
    local s = (item.kind == "series" and "tv|" or "movie|") .. item.title:lower() .. "|" .. (item.year or "")
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format("%08x%02x", h, #s % 256)
end

-- Az elemhez tárolt adat, vagy nil.
function M.get(item)
    if item.kind ~= "movie" and item.kind ~= "series" then return nil end
    local id = id_of(item)
    if cache[id] == nil then
        local f = io.open(utils.join_path(DIR, id .. ".json"), "r")
        cache[id] = f and utils.parse_json(f:read("*a")) or false
        if f then f:close() end
        if cache[id] and cache[id].poster then
            cache[id].file = utils.join_path(DIR, id .. ".bgra")
            local info = utils.file_info(cache[id].file)
            if not info or info.size ~= M.W * M.H * 4 then cache[id].file = nil end
        end
    end
    local d = cache[id]
    return d and d.found and d or nil
end

local function stale(item)
    M.get(item)
    local d = cache[id_of(item)]
    if not d then return true end
    local age = os.time() - (d.time or 0)
    if age > (d.found and MAX_AGE or RETRY) then return true end
    if d.found and item.kind == "series" then
        for _, s in ipairs(item.seasons) do
            if not (d.seasons and d.seasons[tostring(s)]) then return true end
        end
    end
    return false
end

-- A hiányzó adatok letöltése kis csomagokban; minden csomag után changed().
function M.fetch(lib, changed)
    if M.busy or not M.has_key() then return end
    local todo = {}
    for _, list in ipairs({ lib.movies, lib.series }) do
        for _, it in ipairs(list) do if stale(it) then todo[#todo + 1] = it end end
    end
    M.status, M.left = nil, #todo
    if #todo == 0 then return end
    M.busy = true
    mp.command_native({ name = "subprocess", playback_only = false, args = { "cmd", "/c", "mkdir", DIR }, capture_stderr = true })
    local at = 1

    local function step()
        local req = {}
        for i = at, math.min(#todo, at + BATCH - 1) do
            local it = todo[i]
            req[#req + 1] = { id = id_of(it), kind = it.kind == "series" and "tv" or "movie",
                              title = it.title, year = it.year, seasons = it.seasons }
        end
        local file = utils.join_path(DIR, "keres.json")
        local f = io.open(file, "w")
        if not f then M.busy, M.status = false, "error" return changed() end
        f:write((utils.format_json(req)))
        f:close()
        local args = { "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
                       "-File", home("filmtar-adatok.ps1"), "-Request", file, "-Out", DIR, "-KeyFile", KEY }
        if opts.api ~= "" then
            for _, a in ipairs({ "-Api", opts.api, "-Img", opts.img }) do args[#args + 1] = a end
        end
        mp.command_native_async({ name = "subprocess", playback_only = false, capture_stdout = true, args = args },
            function(ok, res)
                local out = ok and res.stdout and res.stdout:match("%a+") or "error"
                for _, r in ipairs(req) do cache[r.id] = nil end
                at = at + #req
                M.left = math.max(0, #todo - at + 1)
                if out ~= "ok" then
                    M.busy, M.status = false, out
                elseif at > #todo then
                    M.busy = false
                else
                    step()
                end
                changed()
            end)
    end
    step()
end

-- A kulcsot a felhasználó a Jegyzettömbbe illeszti be; bezárás után done().
function M.edit_key(done)
    local f = io.open(KEY, "a")
    if f then f:close() end
    mp.command_native_async({ name = "subprocess", playback_only = false, args = { "notepad", KEY } }, done)
end

return M
