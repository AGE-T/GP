-- Videók beolvasása mappákból, és a címük kiolvasása a fájl- vagy mappanévből.
-- Alapszabály: minden videofájl pontosan egyszer szerepel az eredményben.
-- Amit nem ismerünk fel, az az "other" listába kerül, nem marad ki.
local utils = require "mp.utils"

local M = {}

local VIDEO = {}
for e in ("mkv mp4 avi mov webm m4v ts m2ts mpg mpeg wmv flv vob ogv 3gp"):gmatch("%S+") do VIDEO[e] = true end

-- Innentől a név már nem a cím része.
local TAGS = {}
for t in ([[2160p 1080p 1080i 720p 576p 480p 4k uhd bluray bdrip brrip webrip web webdl hdtv dvdrip dvd
    x264 x265 h264 h265 hevc xvid divx hdr hdr10 dv dovi hun eng multi remux extended imax proper repack
    unrated custom com internal readnfo atvp amzn nf dsnp hmax pcok skst it ma]]):gmatch("%S+") do TAGS[t] = true end
-- Rövid vagy hétköznapi szavak: csak akkor jelölnek kiadást, ha utánuk is címke jön.
local WEAK = { it = true, ma = true, com = true, web = true, dv = true, nf = true, extended = true,
               multi = true, custom = true, internal = true, proper = true, eng = true, dvd = true }

local function trim(s) return (s:gsub("^[%s%-_%.]+", ""):gsub("[%s%-_%.]+$", "")) end

-- Pontok és aláhúzások helyett szóköz, zárójeles azonosítók nélkül.
local function words(s)
    s = s:gsub("%b{}", " "):gsub("%b[]", " "):gsub("_", " ")
    if not s:find(" ") or select(2, s:gsub("%.", "")) > 3 then s = s:gsub("%.", " ") end
    return trim((s:gsub("%s+", " ")))
end

local function is_tag(w)
    w = w:lower():gsub("^%(", ""):gsub("%)$", "")
    return TAGS[w] or TAGS[(w:gsub("%-.*$", ""))], WEAK[w]
end

-- A név eleje az első kiadási címkéig; második érték: volt-e címke.
local function before_tags(s)
    local list = {}
    for w in s:gmatch("%S+") do list[#list + 1] = w end
    local out = {}
    for i, w in ipairs(list) do
        local tag, weak = is_tag(w)
        if tag and weak then tag = list[i + 1] ~= nil and is_tag(list[i + 1]) end
        if tag then return trim(table.concat(out, " ")), true end
        out[#out + 1] = w
    end
    return trim(s), false
end

local function capitalize(s)
    if s:find("%u") then return s end
    return (s:gsub("(%S)(%S*)", function(a, b) return a:upper() .. b end))
end

-- "Cím 2026 1080p ..." -> cím, év, volt-e kiadási címke
local function parse_title(name)
    local s = words(name)
    local best
    local from = 2                                  -- a cím elején álló szám nem évszám
    while true do
        local a, b, y = s:find("%f[%d]([12][09]%d%d)%f[%D]", from)
        if not a then break end
        local n = tonumber(y)
        if n >= 1900 and n <= 2099 then
            local head = s:sub(1, a - 1)
            if best and select(2, before_tags(head)) then break end
            best = { head = head, year = n }
        end
        from = b + 1
    end
    if best then
        local title = trim((best.head:gsub("[%(%[]%s*$", "")))
        local cut = before_tags(title)
        if cut ~= "" then title = cut end
        if title ~= "" then return capitalize(title), best.year, true end
    end
    local title, tagged = before_tags(s)
    return capitalize(title), nil, tagged
end

local function quality(name)
    -- Az ékezetes betű is betű: a "Ködváros" közepe nem Dolby Vision (dv).
    local s = name:lower():gsub("[\128-\255]", "x")
    local q = (s:find("2160p") or s:find("%f[%w]4k%f[%W]")) and "4K" or s:match("%f[%d](%d%d%d%d?p)%f[%W]")
    if s:find("%f[%w]hdr") or s:find("%f[%w]dovi%f[%W]") or s:find("%f[%w]dv%f[%W]") then
        q = (q and q .. " " or "") .. "HDR"
    end
    return q
end

-- Évad és epizód a névből: előtte lévő rész, évad, epizód, utána lévő rész.
local function find_episode(s)
    local a, b, se, ep = s:find("%f[%w][Ss](%d%d?)[%. _%-]?[Ee](%d%d?%d?)%f[%D]")
    if not a then a, b, se, ep = s:find("%f[%w](%d%d?)[xX](%d%d%d?)%f[%W]") end
    if a then return s:sub(1, a - 1), tonumber(se), tonumber(ep), s:sub(b + 1) end
    a, b, se, ep = s:find("[Cc]hapter%s*(%d+)%s*%-%s*[Ee]pisode%s*(%d+)")
    if a then return "", tonumber(se), tonumber(ep), s:sub(b + 1) end
end

-- "Sorozat.S06.HDTV..." mappanév: cím és évad.
local function season_folder(s)
    local a, _, se = s:find("%f[%w][Ss](%d%d?)%f[%W]")
    if a and a > 1 then return s:sub(1, a - 1), tonumber(se) end
end

local function is_sample(stem, parent)
    return stem:lower():find("%f[%w]sample%f[%W]") ~= nil or (parent or ""):lower() == "sample"
end

function M.key(title)
    local s = title:gsub("%s*%(?[12][09]%d%d%)?$", "")
    if s == "" then s = title end
    s = s:lower():gsub("[%s%.%-_:'!,&]", "")
    return s
end

-- item: { path, dirs = a gyökér alatti mappanevek, name, siblings = videók száma a mappában }
function M.parse(item)
    local stem = item.name:gsub("%.[^.]+$", "")
    local dirs = item.dirs
    local parent = dirs[#dirs]
    local r = { path = item.path, name = item.name, quality = quality(stem) or (parent and quality(parent)) }

    if is_sample(stem, parent) then
        r.kind, r.title, r.note = "other", (parse_title(stem)), "Mintavideó"
        if r.title:lower() == "sample" and #dirs > 1 then r.title = parse_title(dirs[#dirs - 1]) end
        return r
    end

    local head, se, ep, tail = find_episode(stem)
    if not head then
        -- Rövidített név (sln-ahs.601): az évadot a mappa mondja meg.
        for i = #dirs, 1, -1 do
            local h, s = season_folder(dirs[i])
            if h then
                local n
                for d in stem:gmatch("%f[%d](%d+)%f[%D]") do
                    local v = tonumber(d)
                    if #d >= 3 and math.floor(v / 100) == s then n = v % 100 break end
                    if #d <= 2 then n = n or v end
                end
                if n then head, se, ep, tail = h, s, n, "" end
                break
            end
        end
    end
    if head then
        local title = before_tags(words(head))
        if title == "" then
            local h = parent and season_folder(parent)
            title = words(h or dirs[1] or stem)
        end
        local bare = title:gsub("%s+%(?[12][09]%d%d%)?$", "")
        if bare ~= "" then
            r.year = tonumber(title:sub(#bare + 1):match("%d%d%d%d"))
            title = bare
        end
        r.kind, r.title, r.season, r.episode = "episode", capitalize(title), se, ep
        local et = before_tags(words(tail))
        r.episode_title = et ~= "" and not et:find("^[Ee]%d+$") and et or nil
        return r
    end

    local title, year, tagged = parse_title(stem)
    if parent and item.siblings == 1 then
        -- A film saját mappájának neve általában pontosabb a fájlénál.
        local t, y, g = parse_title(parent)
        if y or (g and not year) then title, year, tagged = t, y, true end
    end
    if title == "" then title, tagged = words(stem), false end
    r.title, r.year = title, year
    r.kind = (year or tagged) and "movie" or "other"
    if r.kind == "other" then r.title, r.note = words(stem), parent end
    return r
end

-- Mappák bejárása. Visszaad: { movies, series, other, total, failed = nem elérhető mappák }
function M.scan(roots)
    local files, seen, failed = {}, {}, {}

    local function walk(dir, dirs)
        local names = utils.readdir(dir, "files")
        if not names then return false end
        local here = {}
        for _, n in ipairs(names) do
            local ext = n:match("%.([^.]+)$")
            if ext and VIDEO[ext:lower()] then
                local path = utils.join_path(dir, n):gsub("/", "\\")
                if not seen[path:lower()] then
                    seen[path:lower()] = true
                    here[#here + 1] = { path = path, name = n, dirs = dirs }
                end
            end
        end
        local count = 0
        for _, f in ipairs(here) do
            if not is_sample(f.name:gsub("%.[^.]+$", ""), dirs[#dirs]) then count = count + 1 end
        end
        for _, f in ipairs(here) do
            f.siblings = count
            files[#files + 1] = f
        end
        if #dirs < 10 then
            for _, d in ipairs(utils.readdir(dir, "dirs") or {}) do
                if not d:find("^[%.%$]") and d ~= "System Volume Information" then
                    local sub = { unpack(dirs) }
                    sub[#sub + 1] = d
                    if not walk(utils.join_path(dir, d), sub) then failed[#failed + 1] = utils.join_path(dir, d) end
                end
            end
        end
        return true
    end

    for _, root in ipairs(roots) do
        if not walk(root, {}) then failed[#failed + 1] = root end
    end

    local lib = { movies = {}, series = {}, other = {}, total = #files, failed = failed }
    local by_key = {}
    for _, f in ipairs(files) do
        local r = M.parse(f)
        local info = utils.file_info(f.path)
        r.time = info and info.mtime or 0
        if r.kind == "movie" then
            lib.movies[#lib.movies + 1] = r
        elseif r.kind == "other" then
            lib.other[#lib.other + 1] = r
        else
            local k = M.key(r.title)
            local s = by_key[k]
            if not s then
                s = { kind = "series", title = r.title, time = 0, episodes = {}, seasons = {} }
                by_key[k] = s
                lib.series[#lib.series + 1] = s
            end
            s.time = math.max(s.time, r.time)
            s.year = s.year or r.year
            s.episodes[#s.episodes + 1] = r
        end
    end
    for _, s in ipairs(lib.series) do
        table.sort(s.episodes, function(a, b)
            if a.season ~= b.season then return a.season < b.season end
            if a.episode ~= b.episode then return a.episode < b.episode end
            return a.path < b.path
        end)
        for _, e in ipairs(s.episodes) do
            if s.seasons[#s.seasons] ~= e.season then s.seasons[#s.seasons + 1] = e.season end
        end
    end
    return lib
end

return M
